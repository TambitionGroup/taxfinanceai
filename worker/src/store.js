// Step 6 (OD-168, OD-169; R-212 to R-214): the files in the Drive of the platform. The database says who may do what, which file is
// which, and whether what Google reports is the file that was announced (tfai_store_step, on the backup module's login); this file carries
// it out in Google Drive. A person never gets an address of that Drive: a file is opened with a ticket for one minute that the
// database gave for exactly this file, and its bytes pass through here without being kept.
//
// deps: { query (the tfai_backup login) or null, binding, env (with STORE_KEY and the Google client), fetchImpl, wait }
import { Buffer } from 'node:buffer';
import { sha256Hex } from './util.js';
import { GOOGLE_TOKEN } from './google.js';
import { driveClient, driveError } from './drive.js';
import { hasStoreKey, openBytes, openText, sealBytes, sealText, storeKeyMark } from './seal.js';
import { openSins } from './sin.js';
import { csvBytes, zipStream } from './archive.js';
import { NEEDS_PRINT, digest, fileOf, orderOf, readPdf } from './store_write.js';

export const STORE_VERSION = 'platform-store/1';
export const JOBS = 12;          // one run does at most this many jobs and starts none after RUN_MS; the next run goes on
export const RUN_MS = 20_000;
const STEP = 'SELECT tfai_bk.store_step($1::jsonb, $2, $3::jsonb) AS r';
const RECEIPT = /^E-[A-Z0-9-]{1,56}$/;
const codeOf = (x, other) => (RECEIPT.test(x?.code ?? '') ? x.code : other);
const permission = (purpose, account) => `drive:${purpose}:${account}`;
const tokens = new Map();        // the short-lived access of this isolate: id of the connection -> { access, until }

export const sealPermission = (env, purpose, account, refresh) => sealText(env, permission(purpose, account), refresh);

export function platformStore(deps) {
  const { query, binding, env, fetchImpl } = deps;
  const step = async (name, p = {}) => {
    if (!query) throw driveError('E-UNAVAILABLE');
    const r = (await query(STEP, [JSON.stringify(binding), name, JSON.stringify(p)]))[0].r;
    if (r?.ok !== true) throw driveError(codeOf(r, 'E-UNAVAILABLE'));
    return r.result;
  };

  // the Drive in force for this purpose, or null while none is connected
  async function open(purpose) {
    const d = await step('DRIVE', { purpose });
    if (!d) return null;
    const token = async (again) => {
      const has = tokens.get(d.id);
      if (!again && has && has.until > Date.now()) return has.access;
      const refresh = await openText(env, permission(purpose, d.account), d.sealed);
      if (!refresh) {
        if (hasStoreKey(env) && await storeKeyMark(env) !== d.key_mark) await step('DRIVE_ENDED', { id: d.id, code: 'E-STORE-KEY' });
        throw driveError('E-STORE-KEY');
      }
      const res = await fetchImpl(GOOGLE_TOKEN, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, client_secret: env.GOOGLE_CLIENT_SECRET, refresh_token: refresh, grant_type: 'refresh_token' }).toString() });
      const t = await res.json().catch(() => ({}));
      if (res.ok && t.access_token) {
        tokens.set(d.id, { access: t.access_token, until: Date.now() + (Number(t.expires_in) || 600) * 1000 - 120_000 });
        return t.access_token;
      }
      if (t.error !== 'invalid_grant') throw driveError('E-STORE-BUSY');
      tokens.delete(d.id);
      await step('DRIVE_ENDED', { id: d.id, code: 'E-STORE-PERMISSION' });
      throw driveError('E-STORE-ENDED');
    };
    return { drive: driveClient({ token, fetchImpl, wait: deps.wait }), root: d.root_id };
  }
  const files = async () => {
    const f = await open('FILES');
    if (!f) throw driveError('E-STORE-ENDED');
    return f;
  };

  // what Google says of a file; the fingerprints from the bytes while Google has none yet
  async function seen(drive, id) {
    const m = await drive.meta(id);
    if (!m || m.trashed || (m.sha256 && m.md5)) return m;
    const bytes = await drive.read(id);
    return { ...m, size: String(bytes.length), sha256: digest(bytes), md5: digest(bytes, 'md5') };
  }
  // The folder of a path. Its number is fixed in the database before it is made, so that two runs make one folder.
  async function folder({ drive, root }, f, look = false) {
    const paths = ['', ...f.path.split('/').map((_, i, all) => all.slice(0, i + 1).join('/'))];
    const known = await step('FOLDERS', { company_id: f.company_id, root_id: root, paths });
    let parent = root;
    for (const path of paths) {
      let id = known[path];
      const gone = look && id ? await drive.meta(id).then((m) => !m || m.trashed) : false;
      if (!id || gone) {
        const at = { company_id: f.company_id, path, root_id: root };
        const r = await step('FOLDER', { ...at, drive_id: (await drive.ids(1))[0], ...(gone ? { again: true } : {}) });
        id = r.drive_id;
        if (!r.made) {
          await drive.folder(id, path === '' ? f.key : path.split('/').pop(), parent);
          await step('FOLDER', { ...at, drive_id: id, made: true });
        }
      }
      parent = id;
    }
    return parent;
  }
  // a folder that somebody removed in the Drive is made again, once
  async function into(place, f, work) {
    try {
      return await work(await folder(place, f));
    } catch (x) {
      if (x.code !== 'E-STORE-NOT-THERE') throw x;
      return work(await folder(place, f, true));
    }
  }
  const planned = async (drive, f) => f.drive_id ?? step('PLAN', { company_id: f.company_id, file_id: f.file_id, drive_id: (await drive.ids(1))[0] });
  const checked = async (drive, f) => step('CHECKED', { company_id: f.company_id, file_id: f.file_id, meta: await seen(drive, f.drive_id) ?? {} });

  // ---------------------------------------------------------------- uploads
  const received = async (drive, u, upload) => step('RECEIVED', { company_id: u.company_id, upload_id: upload, meta: u.drive_id ? await seen(drive, u.drive_id) ?? {} : {} });
  // An announced upload -> { state, url }: the address that takes the bytes of exactly this file and nothing else. It is a secret of the person who uploads.
  async function begin(company, upload, origin) {
    const place = await files();
    const u = await step('UPLOAD', { company_id: company, upload_id: upload });
    if (!u) return { state: 'CLOSED' };
    u.drive_id = await planned(place.drive, u);
    if (await place.drive.meta(u.drive_id)) return received(place.drive, u, upload);
    const url = await into(place, u, (parent) => place.drive.session({ id: u.drive_id, name: u.name, mimeType: u.media_type, parents: [parent], appProperties: { tfai_file: u.file_id } },
      { type: u.media_type, size: u.size, origin }));
    return url ? { state: 'OPEN', url } : received(place.drive, u, upload);
  }
  async function finish(company, upload) {
    const u = await step('UPLOAD', { company_id: company, upload_id: upload }) ?? { company_id: company };
    const { drive } = u.drive_id ? await files() : {};
    return received(drive, u, upload);
  }
  // the second way: the file passes through here and is not kept
  async function send(company, upload, bytes) {
    const u = await step('UPLOAD', { company_id: company, upload_id: upload });
    if (!u || u.size !== bytes.length || digest(bytes) !== u.sha256) throw driveError('E-UPLOAD-DIFFERENT');
    const b = await begin(company, upload);
    if (b.state !== 'OPEN') return b;
    await (await files()).drive.put(b.url, bytes, u.media_type);
    return finish(company, upload);
  }

  // ---------------------------------------------------------------- one file for one ticket -> { name, media_type, bytes } or null
  async function redeem(ticket) {
    if (!/^[0-9a-f]{64}$/.test(ticket ?? '')) return null;
    const f = await step('TICKET', { ticket_sha256: await sha256Hex(ticket) });
    if (!f) return null;
    const { drive } = await files();
    const bytes = await drive.read(f.drive_id).catch((x) => {
      if (x.code === 'E-STORE-NOT-THERE') return new Uint8Array();
      throw x;
    });
    if (bytes.length === f.size && digest(bytes) === f.sha256) return { name: f.name, media_type: f.media_type, bytes };
    await checked(drive, f);
    return null;
  }
  // the bytes of files of one company, for a package or for the system AI; one that is gone or differs is left out
  async function bytesOf(company, ids) {
    const out = new Map();
    if (!ids.length) return out;
    const { drive } = await files();
    for (const f of await step('FILES', { company_id: company, file_ids: ids })) {
      const bytes = await drive.read(f.drive_id).catch(() => null);
      if (bytes && digest(bytes) === f.sha256) out.set(f.file_id, bytes);
    }
    return out;
  }

  // ---------------------------------------------------------------- the work in the background
  const JOB = {
    async COPY(place, { from, to }) {
      const answer = { company_id: to.company_id, file_id: to.file_id, release_digest: await sha256Hex(STORE_VERSION) };
      try {
        const id = await planned(place.drive, to);
        const meta = await into(place, to, async (parent) => {
          await place.drive.copy(from.drive_id, { id, name: to.name, parent });
          return seen(place.drive, id);
        });
        await step('COPIED', { ...answer, meta: meta ?? {} });
      } catch (x) {
        await step('COPIED', { ...answer, code: codeOf(x, 'E-STORE-DRIVE') });
        if (x.code === 'E-STORE-NOT-THERE') await checked(place.drive, from);
      }
    },
    async READ({ drive }, { file, work }) {
      const answer = { company_id: work.company_id, source_id: work.source_id, copy_file_id: work.copy_file_id, copy_revision: work.copy_revision };
      try {
        const bytes = await drive.read(file.drive_id);
        if (digest(bytes) !== file.sha256) {
          await checked(drive, file);
          throw driveError('E-PARSER-COPY');
        }
        if (work.action === 'READ') {
          const r = readPdf(bytes);
          await step('READ', { ...answer, sha256: file.sha256, parser_version: r.version, pages: r.pages || 0, ...(r.why ? { no_text: r.why } : { text: r.text }) });
        } else {
          await step('READ', { ...answer, parser_version: 'TEXT@1', bytes_base64: Buffer.from(bytes).toString('base64'), ...(work.parse_request_id ? { parse_request_id: work.parse_request_id } : {}) });
        }
      } catch (x) {
        await step('READ', { ...answer, code: codeOf(x, 'E-STORE-READ') });
      }
    },
    async OUTPUT(place, { output: o, files: list }) {
      try {
        const order = orderOf(o, await openSins(env, o.company_id, o.secrets));
        const kept = { printed: new Map(), members: o.formats.includes('ZIP') ? await bytesOf(o.company_id, order.spec.members.map((m) => m.file_id)) : new Map() };
        const done = [];
        for (const format of o.formats) {
          const f = list.find((x) => x.name === `${o.name}.${format.toLowerCase()}`);
          if (!f) throw driveError('E-OUTPUT-FILES');
          const id = await planned(place.drive, f);
          const made = await into(place, f, async (parent) => {
            let bytes;
            try {
              bytes = fileOf(order, format, o.name, kept);
            } catch (x) {
              if (x.code !== NEEDS_PRINT) throw x;
              kept.printed.set(x.html, await place.drive.print(x.html, parent));
              bytes = fileOf(order, format, o.name, kept);
            }
            await place.drive.write({ id, name: f.name, parent, type: f.media_type, bytes });
            return { format, file_id: f.file_id, sha256: digest(bytes), meta: await seen(place.drive, id) ?? {} };
          });
          done.push(made);
        }
        await step('OUTPUT', { output_id: o.output_id, spec_sha256: o.spec_sha256, totals: order.totals, files: done });
      } catch (x) {
        await step('OUTPUT', { output_id: o.output_id, code: codeOf(x, 'E-OUTPUT-WRITE') });
      }
    },
    async TRASH({ drive }, { drive_id: id }) {
      await drive.trash(id);
      await step('TRASHED', { drive_id: id });
    },
    async RECOVER(place, { file, from, copy }) {
      const [id] = await place.drive.ids(1);
      let bytes = null;
      if (!from) {
        const backup = await open('BACKUP');
        if (!backup || copy.key_mark !== await storeKeyMark(env)) return;
        bytes = await openBytes(env, `file:${file.company_id}:${file.file_id}`, await backup.drive.read(copy.drive_id));
        if (!bytes || digest(bytes) !== file.sha256) return;
      }
      await into(place, file, async (parent) => (from ? place.drive.copy(from.drive_id, { id, name: file.name, parent })
        : place.drive.write({ id, name: file.name, parent, type: file.media_type, bytes })));
      await step('RECOVERED', { company_id: file.company_id, file_id: file.file_id, meta: await seen(place.drive, id) ?? {} });
    },
    async CHECK({ drive }, { file }) { await checked(drive, file); },
  };
  // a new file goes, encrypted, into the other Google account
  async function backup(place, f) {
    const other = await open('BACKUP');
    const bytes = await place.drive.read(f.drive_id);
    if (digest(bytes) !== f.sha256) {
      await checked(place.drive, f);
      return;
    }
    const at = { company_id: f.company_id, file_id: f.file_id };
    const id = f.copy_id ?? await step('BACKUP_PLAN', { ...at, drive_id: (await other.drive.ids(1))[0] });
    const cipher = await sealBytes(env, `file:${f.company_id}:${f.file_id}`, bytes);
    await other.drive.write({ id, name: `${f.file_id}.tfai`, parent: other.root, type: 'application/octet-stream', bytes: cipher });
    const m = await seen(other.drive, id);
    if (m?.sha256 !== digest(cipher)) throw driveError('E-STORE-COPY');
    await step('BACKUP_DONE', { ...at, drive_id: id, sha256: f.sha256, cipher_sha256: m.sha256, key_mark: await storeKeyMark(env) });
  }
  // Never throws. -> the number of jobs done, or null: no Drive is connected, or the database cannot be reached
  // left: called when a run stopped at its limit, so that the timer goes on with the rest
  async function run({ check = false, jobs = JOBS, ms = RUN_MS, left } = {}) {
    const until = Date.now() + ms;
    let n = 0;
    try {
      const place = query ? await open('FILES') : null;
      if (!place) return null;
      for (const next of [() => step('NEXT', { check }), async () => {
        const f = await step('BACKUP_NEXT');
        return f && { kind: 'BACKUP', f };
      }]) {
        while (n < jobs && Date.now() < until) {
          const job = await next();
          if (!job) break;
          n += 1;
          // one job that fails is tried again later (the database counts); the others go on
          try {
            await (job.kind === 'BACKUP' ? backup(place, job.f) : JOB[job.kind](place, job));
          } catch (x) {
            if (['E-STORE-ENDED', 'E-STORE-KEY', 'E-UNAVAILABLE'].includes(x.code)) return n;
          }
        }
      }
      if (n >= jobs || Date.now() >= until) await left?.();
      return n;
    } catch {
      return n || null;
    }
  }
  // One part of the archive of a company (R-231): its files as they come from the Drive, and in the first part the records as tables and the list of
  // the fingerprints. A file that is not there, or is not what the database recorded, is left out and named. -> { name, stream }
  async function archive(company, leave, part) {
    const at = { company_id: company, leave_id: leave, part };
    const p = await step('LEAVE', at);
    const { drive } = await files();
    const missing = [];
    async function* all() {
      for (const r of p.records ?? []) yield { name: `Records/${r.name}`, bytes: csvBytes(r.columns, r.rows) };
      if (p.list) yield { name: 'Records/Files and fingerprints.csv', bytes: csvBytes(['Part', 'File', 'Bytes', 'SHA-256'], p.list.map((f) => [f.part, f.name, f.size, f.sha256])) };
      for (const f of p.files) {
        const bytes = f.drive_id ? await drive.read(f.drive_id).catch((x) => { if (x.code === 'E-STORE-BUSY') throw x; return null; }) : null;
        if (bytes && digest(bytes) === f.sha256) yield { name: f.name, bytes };
        else missing.push(f.id);
      }
    }
    return { name: `${p.company}${p.parts > 1 ? ` - ${part} of ${p.parts}` : ''}.zip`, stream: zipStream(all(), () => step('LEAVE_DONE', { ...at, missing })) };
  }
  return { begin, finish, send, redeem, bytesOf, archive, run };
}
