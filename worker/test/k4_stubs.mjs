// Stand-ins for the Google Apps Script services K4 uses (agent/k4/backup.js), for Node tests only. They follow the
// documented Apps Script behaviour where K4 depends on it: byte arrays are arrays of signed bytes (-128..127), Drive
// iterators include items in the trash, trashing a folder trashes what it holds, the Advanced Drive service returns
// Drive's own sha256Checksum, a one-off trigger stays listed until it is deleted. The K2 calls of UrlFetchApp go
// through a synchronous bridge to the real Worker (k4_k2_thread.mjs). For the intake module (agent/k4/intake.js, WP-02)
// the Advanced Drive service also answers files.get with the fields asked for, files.list with the queries K4 sends
// (parents, trashed, appProperties), files.copy and files.create, and the Drive v3 export endpoint is served through
// UrlFetchApp; files carry a head revision and Drive's MD5, Google Docs and Sheets a version and no bytes. For the
// formats of WP-03 E: Utilities.unzip and base64Encode, a Blob's HTML printed to PDF (the HTML kept in ``printed``),
// and Drive's conversion of a workbook into a Google Sheet by files.copy (its sheets are the archive's
// xl/worksheets/*.xml entries, each holding the sheet's CSV); makeZip builds the synthetic archives. For the desk
// module (agent/k4/desk.js, WP-12): Utilities.zip, files.update that moves a file, and files.create of an empty Google
// Doc, which a FakeDocs given as ``drive.docs`` then opens. Synthetic data only.
import { crc32, deflateRawSync, inflateRawSync } from 'node:zlib';
import { createHash, createHmac, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { Worker } from 'node:worker_threads';

export const signed = (buf) => Array.from(buf, (b) => (b > 127 ? b - 256 : b));
export const unsigned = (arr) => {
  if (!Array.isArray(arr)) throw new TypeError('expected a byte array');
  return Buffer.from(arr.map((b) => {
    if (!Number.isInteger(b) || b < -128 || b > 127) throw new TypeError(`not a signed byte: ${b}`);
    return b < 0 ? b + 256 : b;
  }));
};
const sha256hex = (buf) => createHash('sha256').update(buf).digest('hex');
const md5hex = (buf) => createHash('md5').update(buf).digest('hex');
export const FOLDER_MIME = 'application/vnd.google-apps.folder';
const SHEET_MIME = 'application/vnd.google-apps.spreadsheet';
const DOC_MIME = 'application/vnd.google-apps.document';
const XLSX_MIME = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

// A ZIP archive of the given entries ([name, bytes, { store, encrypted, usize, crc }]): deflated unless store; encrypted sets
// the flag only (the archive is not readable then); usize overrides the size the central directory declares.
export function makeZip(entries) {
  const locals = [];
  const central = [];
  let off = 0;
  for (const [name, data, o = {}] of entries) {
    const raw = Buffer.from(data ?? '');
    const nm = Buffer.from(name, 'utf8');
    const body = o.store || name.endsWith('/') ? raw : deflateRawSync(raw);
    const method = o.store || name.endsWith('/') ? 0 : 8;
    const flags = o.encrypted ? 1 : 0;
    const usize = o.usize ?? raw.length;
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(flags, 6); lh.writeUInt16LE(method, 8);
    lh.writeUInt32LE(o.crc ?? crc32(raw), 14); lh.writeUInt32LE(body.length, 18); lh.writeUInt32LE(usize, 22);
    lh.writeUInt16LE(nm.length, 26);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(flags, 8);
    ch.writeUInt16LE(method, 10); ch.writeUInt32LE(o.crc ?? crc32(raw), 16); ch.writeUInt32LE(body.length, 20);
    ch.writeUInt32LE(usize, 24); ch.writeUInt16LE(nm.length, 28); ch.writeUInt32LE(off, 42);
    locals.push(lh, nm, body);
    central.push(ch, nm);
    off += 30 + nm.length + body.length;
  }
  const cd = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(off, 16);
  return Buffer.concat([...locals, cd, end]);
}

// the entries of a ZIP archive made by makeZip (or any plain one): [{ name, bytes }]; throws when it is not one
export function readZip(buf) {
  const b = Buffer.from(buf);
  let e = -1;
  for (let k = b.length - 22; k >= 0; k--) if (b.readUInt32LE(k) === 0x06054b50) { e = k; break; }
  if (e < 0) throw new Error('not a zip archive');
  const count = b.readUInt16LE(e + 10);
  let p = b.readUInt32LE(e + 16);
  const out = [];
  for (let i = 0; i < count; i++) {
    if (b.readUInt32LE(p) !== 0x02014b50) throw new Error('bad central directory');
    const flags = b.readUInt16LE(p + 8);
    const method = b.readUInt16LE(p + 10);
    const csize = b.readUInt32LE(p + 20);
    const nl = b.readUInt16LE(p + 28);
    const name = b.subarray(p + 46, p + 46 + nl).toString('utf8');
    const lo = b.readUInt32LE(p + 42);
    const start = lo + 30 + b.readUInt16LE(lo + 26) + b.readUInt16LE(lo + 28);
    if (flags & 1) throw new Error('encrypted entry');
    const body = b.subarray(start, start + csize);
    out.push({ name, bytes: method === 8 ? inflateRawSync(body) : Buffer.from(body) });
    p += 46 + nl + b.readUInt16LE(p + 30) + b.readUInt16LE(p + 32);
  }
  return out;
}
const NATIVE_PREFIX = 'application/vnd.google-apps.';
const FOLDERS_ONLY = ` and mimeType = '${FOLDER_MIME}'`;

// "a,b,files(c,d)" -> ['a', 'b', ['files', 'c,d']]
function fieldList(spec) {
  const out = [];
  let depth = 0;
  let cur = '';
  for (const ch of String(spec)) {
    if (ch === ',' && depth === 0) { out.push(cur); cur = ''; continue; }
    if (ch === '(') depth += 1;
    if (ch === ')') depth -= 1;
    cur += ch;
  }
  if (cur) out.push(cur);
  return out.map((f) => { const m = /^(\w+)\((.*)\)$/.exec(f.trim()); return m ? [m[1], m[2]] : f.trim(); });
}

function pick(obj, spec) {
  const out = {};
  for (const f of fieldList(spec)) {
    if (Array.isArray(f)) throw new Error(`nested field ${f[0]} on a single item`);
    if (obj[f] !== undefined) out[f] = obj[f];
  }
  return out;
}

// ------------------------------------------------------------------------------------------ Drive
export class FakeDrive {
  constructor() {
    this.items = new Map();
    this.seq = 0;
    this.trashLog = [];
    this.checksumPending = new Set();  // files whose Drive checksum is not computed yet
    this.trashFault = null;  // (id, name) => true makes Drive refuse to trash that folder (a simulated service error)
    this.onRead = null;      // (id) => called before a file's bytes are returned (a change during the read)
    this.onExport = null;    // (id, mime) => called before an export is answered
    this.unreadable = new Set();  // ids files.get refuses (forbidden, or removed meanwhile)
    this.copies = 0;
    this.conversions = 0;
    this.exports = [];
    this.moves = [];
    this.renames = [];
    this.permissions = [];   // the shares made: { id, folder, email, role, notify }
    this.account = 'agent@synthetic.example';
    this.docs = null;        // a FakeDocs: files.create then makes empty Google Docs in it
    this.root = this.#add({ kind: 'folder', name: 'My Drive', parent: null });
  }

  #add(o, id = null) {
    id = id ?? `fake-${++this.seq}`;
    if (this.items.has(id)) throw new Error(`duplicate id ${id}`);
    this.items.set(id, { id, trashed: false, version: 1, created: ++this.seq, modified: new Date(Date.now()).toISOString(),
                         rev: `r${this.seq}`, appProperties: undefined, driveId: undefined, ...o });
    return id;
  }

  trashedOrAncestor(id) {
    for (let it = this.items.get(id); it; it = this.items.get(it.parent)) if (it.trashed) return true;
    return false;
  }

  children(parentId, kind) {
    return [...this.items.values()].filter((i) => i.parent === parentId && i.kind === kind);
  }

  mkdir(parentId, name, { id = null, driveId = undefined } = {}) {
    return this.#add({ kind: 'folder', name, parent: parentId, mimeType: FOLDER_MIME, driveId }, id);
  }

  mkfile(parentId, name, buf, { id = null, mimeType = 'application/octet-stream', appProperties = undefined } = {}) {
    return this.#add({ kind: 'file', name, parent: parentId, bytes: Buffer.from(buf), mimeType, appProperties }, id);
  }

  // a Google Doc or Sheet: no bytes of its own; its exports are derived from its text and version
  mknative(parentId, name, mimeType, text, { id = null } = {}) {
    return this.#add({ kind: 'file', name, parent: parentId, native: true, text, mimeType }, id);
  }

  // a change by the Owner: new bytes (or text), a new head revision and version
  edit(id, content) {
    const x = this.items.get(id);
    if (x.native) x.text = String(content); else x.bytes = Buffer.from(content);
    x.version += 1;
    x.rev = `r${++this.seq}`;
    x.modified = new Date(Date.now() + this.seq).toISOString();
  }

  exportBytes(id, mime) {
    const x = this.items.get(id);
    if (x.sheets) {  // a converted workbook: XLSX with its sheets, or the CSV of its first sheet
      if (mime === 'text/csv') return Buffer.from(x.sheets[0], 'utf8');
      if (mime === XLSX_MIME) return makeZip(x.sheets.map((t, i) => [`xl/worksheets/sheet${i + 1}.xml`, t]));
      return null;
    }
    const tag = { 'application/pdf': '%PDF-1.7 synthetic', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'PK docx synthetic',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'PK xlsx synthetic' }[mime];
    const ok = (x.mimeType === 'application/vnd.google-apps.document' && mime !== 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
      || (x.mimeType === 'application/vnd.google-apps.spreadsheet' && mime === 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    if (!tag || !ok) return null;
    return Buffer.from(`${tag} ${x.name} v${x.version}: ${x.text}`, 'utf8');
  }

  meta(id) {
    const x = this.items.get(id);
    const m = { id, name: x.name, mimeType: x.mimeType ?? (x.kind === 'folder' ? FOLDER_MIME : 'application/octet-stream'),
                trashed: this.trashedOrAncestor(id), parents: x.parent ? [x.parent, ...(x.extraParents ?? [])] : [],
                version: String(x.version), modifiedTime: x.modified, createdTime: new Date(1700000000000 + x.created * 1000).toISOString() };
    if (x.driveId) m.driveId = x.driveId;
    if (x.appProperties) m.appProperties = { ...x.appProperties };
    if (x.kind === 'file' && !x.native) {
      m.size = String(x.bytes.length);
      m.headRevisionId = x.rev;
      m.md5Checksum = md5hex(x.bytes);
      if (!this.checksumPending.has(id)) m.sha256Checksum = sha256hex(x.bytes);
    }
    return m;
  }

  // files.list for the queries K4 sends: "'<id>' in parents and trashed = false" and appProperties clauses
  query(q) {
    q = q.replace(/^'root' in/, `'${this.root}' in`);  // Drive's alias of My Drive
    const folders = q.endsWith(FOLDERS_ONLY);  // the year folders of the Processed folder (OD-114)
    if (folders) q = q.slice(0, -FOLDERS_ONLY.length);
    const m = /^'([A-Za-z0-9_-]+)' in parents and trashed = false((?: and appProperties has \{ key='[a-z_]+' and value='[A-Za-z0-9_:.-]+' \})*)$/.exec(q);
    if (!m) throw new Error(`unexpected query ${q}`);
    const props = [...m[2].matchAll(/key='([a-z_]+)' and value='([A-Za-z0-9_:.-]+)'/g)].map((x) => [x[1], x[2]]);
    return [...this.items.values()]
      .filter((i) => (i.parent === m[1] || (i.extraParents ?? []).includes(m[1])) && !this.trashedOrAncestor(i.id))
      .filter((i) => props.every(([k, v]) => i.appProperties?.[k] === v) && (!folders || i.kind === 'folder'))
      .sort((a, b) => a.created - b.created);
  }

  folderWrap(id) {
    const d = this;
    const it = () => { const x = d.items.get(id); if (!x || x.kind !== 'folder') throw new Error('No item with the given ID could be found'); return x; };
    return {
      getId: () => id,
      getName: () => it().name,
      isTrashed: () => d.trashedOrAncestor(id),
      setTrashed: (b) => {
        if (d.trashFault?.(id, it().name)) throw new Error('Service error: Drive (simulated)');
        it().trashed = !!b;
        d.trashLog.push({ id, kind: 'folder', name: it().name, trashed: !!b });
      },
      createFolder: (name) => d.folderWrap(d.mkdir(id, String(name))),
      createFile: (blob) => {
        if (!blob || typeof blob.getBytes !== 'function') throw new TypeError('createFile(blob) expects a Blob');
        const fid = d.mkfile(id, blob.getName(), unsigned(blob.getBytes()));
        d.checksumPending.add(fid);
        return d.fileWrap(fid);
      },
      getFoldersByName: (name) => iterator(d.children(id, 'folder').filter((f) => f.name === name).map((f) => d.folderWrap(f.id))),
      getFiles: () => iterator(d.children(id, 'file').map((f) => d.fileWrap(f.id))),
    };
  }

  fileWrap(id) {
    const d = this;
    const it = () => { const x = d.items.get(id); if (!x || x.kind !== 'file') throw new Error('No item with the given ID could be found'); return x; };
    return {
      getId: () => id,
      getName: () => it().name,
      getSize: () => it().bytes.length,
      isTrashed: () => d.trashedOrAncestor(id),
      setTrashed: (b) => { it().trashed = !!b; d.trashLog.push({ id, kind: 'file', name: it().name, trashed: !!b }); },
      getBlob: () => {
        if (it().native) throw new Error('a Google Docs Editors file has no bytes of its own (K4 exports it)');
        d.onRead?.(id);
        return makeBlob(signed(it().bytes), 'application/octet-stream', it().name);
      },
    };
  }

  // test helpers
  path(...names) {
    let cur = this.root;
    for (const n of names) {
      const next = [...this.items.values()].find((i) => i.parent === cur && i.name === n && !i.trashed);
      if (!next) return null;
      cur = next.id;
    }
    return cur;
  }

  list(folderId, { trashed = false } = {}) {
    return [...this.items.values()].filter((i) => i.parent === folderId && (trashed || !this.trashedOrAncestor(i.id)))
      .map((i) => i.name).sort();
  }

  read(folderId, name) {
    const f = [...this.items.values()].find((i) => i.parent === folderId && i.name === name && !i.trashed);
    return f ? f.bytes : null;
  }

  replace(folderId, name, buf) {
    const f = [...this.items.values()].find((i) => i.parent === folderId && i.name === name && !i.trashed);
    f.bytes = Buffer.from(buf);
  }

  services() {
    const d = this;
    const DriveApp = {
      getRootFolder: () => d.folderWrap(d.root),
      getFolderById: (id) => d.folderWrap(id),
      getFileById: (id) => d.fileWrap(id),
    };
    const notFound = (id) => new Error(`GoogleJsonResponseException: API call to drive.files.get failed with error: File not found: ${id}.`);
    const Drive = {
      Files: {
        get: (id, opts) => {
          const x = d.items.get(id);
          if (!x || d.unreadable.has(id)) throw notFound(id);
          if (!opts || typeof opts.fields !== 'string') throw new Error(`unexpected fields ${JSON.stringify(opts)}`);
          if (opts.fields === 'sha256Checksum') {
            if (d.checksumPending.has(id)) { d.checksumPending.delete(id); return {}; }  // not computed yet, once
            return x.kind === 'file' ? { sha256Checksum: sha256hex(x.bytes) } : {};
          }
          return pick(d.meta(id), opts.fields);
        },
        list: (opts) => {
          const fl = fieldList(opts.fields);
          const sub = fl.find((f) => Array.isArray(f) && f[0] === 'files');
          if (!sub || opts.orderBy !== 'createdTime' || !(opts.pageSize >= 1 && opts.pageSize <= 1000)) {
            throw new Error(`unexpected list ${JSON.stringify(opts)}`);
          }
          const all = d.query(opts.q);
          const from = opts.pageToken ? Number(opts.pageToken) : 0;
          const page = all.slice(from, from + opts.pageSize).map((i) => pick(d.meta(i.id), sub[1]));
          const out = { files: page };
          if (from + opts.pageSize < all.length && fl.includes('nextPageToken')) out.nextPageToken = String(from + opts.pageSize);
          return out;
        },
        copy: (resource, fileId, opts) => {
          const x = d.items.get(fileId);
          if (!x || d.unreadable.has(fileId)) throw notFound(fileId);
          if (x.native) throw new Error('unexpected copy of a native file');
          if (resource?.mimeType === SHEET_MIME) {
            if (!resource.parents || resource.parents.length !== 1 || !d.items.has(resource.parents[0])) throw new Error('copy parents');
            let sheets;
            try {
              sheets = readZip(x.bytes).filter((m) => /^xl\/worksheets\/[^/]+\.xml$/.test(m.name))
                .sort((a, c) => (a.name < c.name ? -1 : 1)).map((m) => sheetCsv(m.bytes.toString('utf8')));
            } catch (err) {
              sheets = [];
            }
            if (!sheets.length) throw new Error('GoogleJsonResponseException: API call to drive.files.copy failed with error: Bad Request');
            d.conversions += 1;
            const id = d.mknative(resource.parents[0], resource.name ?? x.name, SHEET_MIME, sheets[0]);
            const it = d.items.get(id);
            it.sheets = sheets;
            it.appProperties = resource.appProperties ? { ...resource.appProperties } : undefined;
            return pick(d.meta(id), opts?.fields ?? 'id');
          }
          if (!resource?.parents || resource.parents.length !== 1 || !d.items.has(resource.parents[0])) throw new Error('copy parents');
          d.copies += 1;
          const id = d.mkfile(resource.parents[0], resource.name ?? x.name, x.bytes,
            { mimeType: x.mimeType, appProperties: resource.appProperties ? { ...resource.appProperties } : undefined });
          return pick(d.meta(id), opts?.fields ?? 'id');
        },
        create: (resource, blob, opts) => {
          if (!resource?.parents || resource.parents.length !== 1 || !d.items.has(resource.parents[0])) throw new Error('create parents');
          if (resource.mimeType === FOLDER_MIME && blob === null) {  // a folder has no media
            return pick(d.meta(d.mkdir(resource.parents[0], resource.name)), opts?.fields ?? 'id');
          }
          if (resource.mimeType === DOC_MIME && blob === null && d.docs) {  // an empty Google Doc
            const doc = d.mknative(resource.parents[0], resource.name, DOC_MIME, '');
            d.docs.create(doc);
            return pick(d.meta(doc), opts?.fields ?? 'id');
          }
          if (!blob || typeof blob.getBytes !== 'function') throw new Error('create without media');
          const id = d.mkfile(resource.parents[0], resource.name, unsigned(blob.getBytes()),
            { mimeType: resource.mimeType, appProperties: resource.appProperties ? { ...resource.appProperties } : undefined });
          return pick(d.meta(id), opts?.fields ?? 'id');
        },
        update: (resource, fileId, blob, opts) => {  // only a move between two folders, and a new name for a folder or a copy
          const x = d.items.get(fileId);
          if (!x) throw notFound(fileId);
          const keys = Object.keys(resource).join();
          if (blob !== null || (keys !== '' && keys !== 'name')) throw new Error('unexpected update');
          if (keys) {
            d.renames.push({ id: fileId, from: x.name, to: resource.name });
            x.name = resource.name;
          }
          if (keys && !opts?.addParents) return pick(d.meta(fileId), opts.fields ?? 'id');
          if (!opts?.addParents || !opts?.removeParents) throw new Error('unexpected update');
          if (x.parent !== opts.removeParents || d.items.get(opts.addParents)?.kind !== 'folder') throw new Error('update parents');
          x.parent = opts.addParents;
          d.moves.push({ id: fileId, from: opts.removeParents, to: opts.addParents });
          return pick(d.meta(fileId), opts.fields ?? 'id');
        },
      },
      // a share with one Google account; naming the same account again answers the share that is there
      Permissions: {
        create: (resource, fileId, opts) => {
          if (d.items.get(fileId)?.kind !== 'folder') throw notFound(fileId);
          if (resource.type !== 'user' || opts?.sendNotificationEmail !== false) throw new Error('unexpected share');
          let p = d.permissions.find((x) => x.folder === fileId && x.email === resource.emailAddress);
          if (!p) d.permissions.push(p = { id: `perm${++d.seq}`, folder: fileId, email: resource.emailAddress, role: resource.role });
          return { id: p.id };
        },
        list: (fileId) => ({ permissions: d.permissions.filter((p) => p.folder === fileId).map((p) => ({ id: p.id, type: 'user', role: p.role, emailAddress: p.email })) }),
        remove: (fileId, id) => {
          const n = d.permissions.findIndex((p) => p.folder === fileId && p.id === id);
          if (n < 0) throw new Error('Permission not found');
          d.permissions.splice(n, 1);
        },
      },
      About: { get: (opts) => { if (opts?.fields !== 'user(emailAddress)') throw new Error('unexpected fields'); return { user: { emailAddress: d.account } }; } },
    };
    return { DriveApp, Drive };
  }
}

// The Drive v3 export endpoint (GET /drive/v3/files/<id>/export?mimeType=...) for urlFetchApp's hooks.google.
FakeDrive.prototype.exportHandler = function exportHandler(token) {
  const d = this;
  return (url, opts) => {
    const u = new URL(url);
    const m = /^\/drive\/v3\/files\/([A-Za-z0-9_-]+)\/export$/.exec(u.pathname);
    if (u.origin !== 'https://www.googleapis.com' || !m || opts.method !== 'get'
        || opts.headers?.Authorization !== `Bearer ${token}`) {
      return { status: 401, bytes: Buffer.from('{"error":{"code":401}}') };
    }
    const id = m[1];
    const mime = u.searchParams.get('mimeType');
    const x = d.items.get(id);
    if (!x || d.unreadable.has(id)) return { status: 404, bytes: Buffer.from('{"error":{"code":404}}') };
    d.onExport?.(id, mime);
    const out = d.exportBytes(id, mime);
    if (!out) return { status: 400, bytes: Buffer.from('{"error":{"code":400}}') };
    if (out.length > (d.exportLimit ?? 10485760)) {
      return { status: 403, bytes: Buffer.from('{"error":{"errors":[{"reason":"exportSizeLimitExceeded"}]}}') };
    }
    d.exports.push({ id, mime });
    return { status: 200, bytes: out };
  };
};

function iterator(list) {
  let i = 0;
  return { hasNext: () => i < list.length, next: () => { if (i >= list.length) throw new Error('no more'); return list[i++]; } };
}

// ------------------------------------------------------------------------------------------ Gmail
// The four reading calls of the advanced Gmail service (v1) on one mailbox: labels, the messages of a label (newest first, ids
// only, without spam and trash), one message in the format "full", one attachment. ``bytes`` chooses how the service hands over a
// field of bytes: signed bytes, or the interface's own base64url text without padding. Every other call is missing on purpose.
export class FakeGmail {
  constructor() {
    this.labels = [{ id: 'INBOX', name: 'INBOX' }];
    this.messages = [];
    this.bytes = 'array';
    this.fault = null;   // (call, id) => may throw: a simulated service error
    this.page = 500;
    this.read = [];      // the ids opened
  }

  label(name) { const id = `Label_${this.labels.length}`; this.labels.push({ id, name }); return id; }

  // parts: [{ filename, mimeType, data, headers }] or { parts: [...] }; a part under 100 bytes without a file name holds its data itself
  message(id, { label, at, from, subject, parts }) {
    let n = 0;
    const files = {};
    const part = (p) => {
      if (p.parts) return { mimeType: p.mimeType ?? 'multipart/mixed', filename: '', headers: [], body: { size: 0 }, parts: p.parts.map(part) };
      const data = Buffer.from(p.data ?? '');
      const body = { size: p.size ?? data.length };
      if (p.filename && !p.inside) files[body.attachmentId = `att-${id}-${++n}`] = data; else body.data = data;
      return { mimeType: p.mimeType, filename: p.filename ?? '', headers: p.headers ?? [], body };
    };
    const payload = part({ parts });
    payload.headers = [{ name: 'From', value: from }, { name: 'Subject', value: subject }];
    this.messages.unshift({ id, labelIds: ['INBOX', label], internalDate: String(Date.parse(at)), payload, files });
  }

  service() {
    const g = this;
    const out = (d) => (d === undefined ? undefined : g.bytes === 'array' ? signed(d) : d.toString('base64url'));
    const wire = (p) => ({ ...p, body: { ...p.body, data: out(p.body.data) }, ...(p.parts ? { parts: p.parts.map(wire) } : {}) });
    const me = (u) => { if (u !== 'me') throw new Error('unexpected user'); };
    const find = (id) => { const m = g.messages.find((x) => x.id === id); if (!m) throw new Error('GoogleJsonResponseException: Requested entity was not found.'); return m; };
    return { Users: {
      Labels: { list: (u) => { me(u); g.fault?.('labels'); return { labels: g.labels.map((l) => ({ ...l })) }; } },
      Messages: {
        list: (u, o) => {
          me(u);
          if (o.labelIds?.length !== 1 || !(o.maxResults <= 500)) throw new Error('unexpected list');
          const all = g.messages.filter((m) => m.labelIds.includes(o.labelIds[0]) && !m.labelIds.some((l) => l === 'TRASH' || l === 'SPAM'));
          const from = Number(o.pageToken ?? 0);
          return { ...(all.length ? { messages: all.slice(from, from + g.page).map((m) => ({ id: m.id, threadId: m.id })) } : {}), ...(from + g.page < all.length ? { nextPageToken: String(from + g.page) } : {}) };
        },
        get: (u, id, o) => {
          me(u);
          if (o?.format !== 'full') throw new Error('unexpected format');
          g.read.push(id);
          g.fault?.('get', id);
          const m = find(id);
          return { id, labelIds: [...m.labelIds], internalDate: m.internalDate, payload: wire(m.payload) };
        },
        Attachments: { get: (u, id, a) => { me(u); g.fault?.('attachment', id); return { data: out(find(id).files[a]) }; } },
      },
    } };
  }
}

// ------------------------------------------------------------------------------------------ Docs
// DocumentApp for the Daily Log (WP-09a increment D3): one document per id, its body a list of paragraphs. As in Apps
// Script, Body.getText() joins the paragraphs with "\n", appendParagraph adds one at the end, and saveAndClose()
// applies the pending changes and closes the handle (a closed handle refuses further use). openById of an unknown id
// throws, as for a missing document or one the account cannot read.
export class FakeDocs {
  constructor() {
    this.docs = new Map();
    this.opened = 0;
  }

  create(id, paragraphs = ['']) {
    this.docs.set(id, [...paragraphs]);
  }

  paragraphs(id) {
    return [...(this.docs.get(id) ?? [])];
  }

  services() {
    const d = this;
    const DocumentApp = {
      openById: (id) => {
        if (!d.docs.has(id)) throw new Error('Document is missing (perhaps it was deleted, or you don\'t have read access?)');
        d.opened += 1;
        const pending = d.paragraphs(id);
        let closed = false;
        const live = () => { if (closed) throw new Error('Document is closed, its contents cannot be updated.'); };
        return {
          getBody: () => {
            live();
            return {
              getText: () => { live(); return pending.join('\n'); },
              appendParagraph: (text) => { live(); pending.push(String(text)); return {}; },
            };
          },
          saveAndClose: () => { live(); d.docs.set(id, [...pending]); closed = true; },
        };
      },
    };
    return { DocumentApp };
  }
}

// ------------------------------------------------------------------------------------------ Utilities
export const printed = [];

// A worksheet of a real XLSX (spreadsheetml) as Google's CSV export of the converted sheet writes it (seen on real Drive,
// WP-03 G2 QA run of 2026-12-19): one line per row ending CRLF, a numeric cell in its general display form (200.00 becomes 200), text as it is, quoted when it holds a comma, a
// quote or a line end; no line end after the last row. Any other entry text is taken as the sheet's CSV already.
export function sheetCsv(xml) {
  if (!/<sheetData[\s>]/.test(xml)) return xml;
  const unx = (v) => v.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
  const q = (v) => (/[",\r\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);
  const rows = [...xml.matchAll(/<row\b[^>]*>([\s\S]*?)<\/row>/g)].map(([, r]) => [...r.matchAll(/<c\b([^>]*)>([\s\S]*?)<\/c>/g)]
    .map(([, attrs, body]) => {
      const t = /<t[^>]*>([\s\S]*?)<\/t>/.exec(body);
      const v = /<v>([\s\S]*?)<\/v>/.exec(body);
      if (/t="(inlineStr|s|str)"/.test(attrs)) return q(unx(t ? t[1] : (v ? v[1] : '')));
      return v ? String(Number(v[1])) : '';
    }).join(','));
  return rows.join('\r\n');
}

function makeBlob(bytes, contentType, name) {
  let data = Array.isArray(bytes) ? unsigned(bytes) : Buffer.from(String(bytes ?? ''), 'utf8');
  let nm = name ?? null;
  const blob = {
    getBytes: () => signed(data),
    getDataAsString: (charset) => {
      if (charset === 'ISO-8859-1') return data.toString('latin1');
      if (charset !== undefined && charset !== 'UTF-8') throw new Error(`charset ${charset}`);
      return data.toString('utf8');
    },
    setDataFromString: (s, charset) => {
      if (charset !== 'UTF-8') throw new Error(`charset ${charset}`);
      data = Buffer.from(String(s), 'utf8');
      return blob;
    },
    getName: () => nm,
    setName: (n) => { nm = n; return blob; },
    getContentType: () => contentType ?? null,
    // Google's conversion of an HTML blob to PDF; the HTML it was given is kept for the tests (printed)
    getAs: (type) => {
      if (type !== 'application/pdf' || contentType !== 'text/html') throw new Error(`getAs ${contentType} -> ${type}`);
      printed.push(data.toString('utf8'));
      return makeBlob(signed(Buffer.from(`%PDF-1.4 synthetic print ${sha256hex(data)}`)), 'application/pdf', nm);
    },
  };
  return blob;
}

export const Utilities = {
  DigestAlgorithm: { SHA_256: 'SHA_256', MD5: 'MD5' },
  computeDigest: (alg, value) => {
    if (alg !== 'SHA_256' && alg !== 'MD5') throw new Error(`algorithm ${alg}`);
    return signed(createHash(alg === 'MD5' ? 'md5' : 'sha256').update(unsigned(value)).digest());
  },
  computeHmacSha256Signature: (value, key) => signed(createHmac('sha256', unsigned(key)).update(unsigned(value)).digest()),
  base64Decode: (s) => {
    if (!/^[A-Za-z0-9+/]*={0,2}$/.test(s) || s.length % 4) throw new Error('Invalid argument: base64 string');
    return signed(Buffer.from(s, 'base64'));
  },
  base64DecodeWebSafe: (s) => {
    if (!/^[A-Za-z0-9_-]*={0,2}$/.test(s) || s.length % 4) throw new Error('Invalid argument: base64 string');
    return signed(Buffer.from(s, 'base64url'));
  },
  newBlob: (data, contentType, name) => makeBlob(data, contentType, name),
  base64Encode: (bytes) => Buffer.from(unsigned(bytes)).toString('base64'),
  unzip: (blob) => {
    let entries;
    try {
      entries = readZip(unsigned(blob.getBytes()));
    } catch (e) {
      throw new Error('Could not unzip the file: invalid archive');
    }
    return entries.filter((m) => !m.name.endsWith('/')).map((m) => makeBlob(signed(m.bytes), null, m.name));
  },
  zip: (blobs, name) => makeBlob(signed(makeZip(blobs.map((b) => [b.getName(), unsigned(b.getBytes())]))), 'application/zip', name),
  getUuid: () => randomUUID(),
  formatDate: (date, zone, format) => {
    if (format !== 'yyyy-MM-dd') throw new Error(`format ${format}`);
    return new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(date);
  },
};

// ------------------------------------------------------------------------------------------ the rest
export function properties(init = {}) {
  const m = new Map(Object.entries(init));
  return {
    getProperty: (k) => (m.has(k) ? m.get(k) : null),
    setProperty: (k, v) => { m.set(k, String(v)); },
    deleteProperty: (k) => { m.delete(k); },
    all: () => Object.fromEntries(m),
  };
}

// ContentService for the web app's answer (doPost)
export const ContentService = {
  MimeType: { JSON: 'JSON' },
  createTextOutput: (text) => {
    const out = { text: String(text), mime: null };
    return { setMimeType: (m) => { out.mime = m; return { getContent: () => out.text, getMimeType: () => out.mime }; },
             getContent: () => out.text };
  },
};

export function scriptApp({ url = null, token = 'synthetic-oauth-token' } = {}) {
  const svc = { url };
  const triggers = [];
  let n = 0;
  const builder = (handler) => ({
    timeBased: () => ({
      everyDays: (days) => ({ atHour: (hour) => ({ create: () => add({ handler, kind: 'daily', days, hour }) }) }),
      after: (ms) => ({ create: () => add({ handler, kind: 'once', ms }) }),
    }),
  });
  const wrap = (t) => ({ getHandlerFunction: () => t.handler, getUniqueId: () => t.id });
  function add(t) { t.id = `trigger-${++n}`; triggers.push(t); return wrap(t); }
  return {
    triggers,
    ScriptApp: {
      newTrigger: (h) => builder(h),
      getProjectTriggers: () => triggers.map(wrap),
      deleteTrigger: (w) => { const i = triggers.findIndex((t) => t.id === w.getUniqueId()); if (i >= 0) triggers.splice(i, 1); },
      getService: () => ({ getUrl: () => svc.url }),
      getOAuthToken: () => token,
    },
    setUrl: (u) => { svc.url = u; },
  };
}

export function lockService() {
  const state = { held: false, external: false, user: false };
  return {
    state,
    LockService: {
      getScriptLock: () => ({
        tryLock: () => { if (state.held || state.external) return false; state.held = true; return true; },
        releaseLock: () => { state.held = false; },
      }),
      getUserLock: () => ({
        tryLock: () => { if (state.user) return false; state.user = true; return true; },
        releaseLock: () => { state.user = false; },
      }),
    },
  };
}

// ------------------------------------------------------------------------------------------ the K2 bridge
// K4 is synchronous (Apps Script); the Worker is asynchronous. The Worker and its database run in a worker thread;
// UrlFetchApp.fetch posts the request and waits on shared memory for the answer.
export class K2Bridge {
  constructor(workerData) {
    this.sab = new SharedArrayBuffer(8 + 32 * 1024 * 1024);
    this.ctl = new Int32Array(this.sab, 0, 2);
    this.thread = new Worker(new URL('./k4_k2_thread.mjs', import.meta.url), { workerData: { ...workerData, sab: this.sab } });
    this.thread.unref();
  }

  request(req) {
    Atomics.store(this.ctl, 0, 0);
    this.thread.postMessage(req);
    const r = Atomics.wait(this.ctl, 0, 0, 120000);
    if (r === 'timed-out') throw new Error('K2 bridge timed out');
    const len = Atomics.load(this.ctl, 1);
    const out = JSON.parse(Buffer.from(new Uint8Array(this.sab, 8, len)).toString('utf8'));
    if (out.error) throw new Error(`K2 bridge: ${out.error}`);
    return out;
  }

  // the mailbox at Microsoft (graph_fake.mjs), when the bridge was made with a store_key: its state from now on; returns what was asked of it before
  graph(state = {}) { return JSON.parse(this.request({ graph: state }).text); }

  async close() {
    await this.thread.terminate();
  }
}

// UrlFetchApp over the bridge. ``fault(tool, phase)`` may throw to lose a request ('before') or its answer ('after').
export function urlFetchApp(bridge, hooks = {}) {
  const calls = [];
  const UrlFetchApp = {
    fetch: (url, opts) => {
      if (hooks.google && String(url).startsWith('https://www.googleapis.com/')) {
        if (!opts || opts.muteHttpExceptions !== true || opts.followRedirects !== false) throw new Error('google fetch options');
        calls.push({ url, tool: 'google', headers: { ...opts.headers } });
        const g = hooks.google(url, opts);
        return { getResponseCode: () => g.status, getContent: () => signed(g.bytes),
                 getContentText: () => g.bytes.toString('utf8'), getHeaders: () => ({}) };
      }
      if (!opts || opts.method !== 'post' || opts.muteHttpExceptions !== true || opts.followRedirects !== false) {
        throw new Error(`unexpected fetch options ${JSON.stringify(opts)}`);
      }
      const body = unsigned(opts.payload);
      const tool = new URL(url).pathname.split('/').pop();
      calls.push({ url, tool, headers: { ...opts.headers }, body: body.toString('utf8') });
      hooks.onCall?.(tool);
      hooks.fault?.(tool, 'before');
      const res = bridge.request({ url, method: 'POST', headers: { ...opts.headers, 'content-type': opts.contentType },
        body: body.toString('base64') });
      hooks.fault?.(tool, 'after');
      return {
        getResponseCode: () => res.status,
        getContent: () => signed(Buffer.from(res.b64 ?? Buffer.from(res.text, 'utf8').toString('base64'), 'base64')),
        getContentText: () => res.text ?? Buffer.from(res.b64, 'base64').toString('latin1'),
        getHeaders: () => res.headers,
      };
    },
  };
  return { UrlFetchApp, calls };
}

// ------------------------------------------------------------------------------------------ the script
// The script's clock: the real time plus an offset that a test moves forward to make a run's time budget run out
// (K3 still checks every request's timestamp against its own clock, within five minutes).
export class FakeClock {
  constructor() { this.offset = 0; }

  now() { return Date.now() + this.offset; }

  dateClass() {
    const clock = this;
    return class FakeDate extends Date {
      constructor(...a) { super(...(a.length ? a : [clock.now()])); }

      static now() { return clock.now(); }
    };
  }
}

// One Apps Script project: its files share one global scope, loaded in order.
export function loadScript(paths, globals) {
  const ctx = vm.createContext({ ...globals });
  for (const path of [paths].flat()) vm.runInContext(readFileSync(path, 'utf8'), ctx, { filename: path.split('/').pop() });
  return ctx;
}

// An OLE compound file (MS-CFB version 3, 512-byte sectors) of the given tree ([{ name, data } | { name, children }]):
// streams under 4096 bytes in the mini stream, the rest in regular sectors; every storage's children chained through
// their right siblings. For the Word and workbook readers of the agent (R1A2-REV-006, REV-013). Synthetic only.
export function makeCfb(tree) {
  const SS = 512;
  const END = 0xfffffffe;
  const FREE = 0xffffffff;
  const dir = [{ name: 'Root Entry', type: 5, left: FREE, right: FREE, child: FREE, start: END, size: 0, data: null }];
  const add = (nodes) => {
    const ids = nodes.map((nd) => {
      const id = dir.length;
      dir.push({ name: nd.name, type: nd.children ? 1 : 2, left: FREE, right: FREE, child: FREE, start: END, size: 0,
                 data: nd.children ? null : Buffer.from(nd.data ?? '') });
      if (nd.children) dir[id].child = add(nd.children);
      return id;
    });
    ids.forEach((id, i) => { dir[id].right = ids[i + 1] ?? FREE; });
    return ids.length ? ids[0] : FREE;
  };
  dir[0].child = add(tree);
  const mini = [];
  const miniFat = [];
  const bigs = [];
  for (const d of dir.slice(1)) {
    if (d.type !== 2) continue;
    d.size = d.data.length;
    if (d.size === 0) continue;
    if (d.size < 4096) {
      const first = mini.length / 64;
      const n = Math.ceil(d.size / 64);
      for (let i = 0; i < n; i++) miniFat.push(i + 1 < n ? first + i + 1 : END);
      mini.push(...Buffer.concat([d.data, Buffer.alloc(n * 64 - d.size)]));
      d.start = first;
    } else {
      bigs.push(d);
    }
  }
  const dirSecs = Math.ceil(dir.length / 4);
  const mfSecs = Math.ceil((miniFat.length * 4) / SS);
  const miniSecs = Math.ceil(mini.length / SS);
  let next = 1;  // sector 0 is the FAT
  const fat = [0xfffffffd];
  const alloc = (count) => {
    const first = next;
    for (let i = 0; i < count; i++) fat.push(i + 1 < count ? next + i + 1 : END);
    next += count;
    return count ? first : END;
  };
  const dirStart = alloc(dirSecs);
  const mfStart = alloc(mfSecs);
  dir[0].start = alloc(miniSecs);
  dir[0].size = mini.length;
  for (const d of bigs) d.start = alloc(Math.ceil(d.size / SS));
  if (fat.length > SS / 4) throw new Error('makeCfb: more than one FAT sector');
  while (fat.length < SS / 4) fat.push(FREE);
  const header = Buffer.alloc(512);
  Buffer.from('d0cf11e0a1b11ae1', 'hex').copy(header, 0);
  header.writeUInt16LE(0x3e, 24); header.writeUInt16LE(3, 26); header.writeUInt16LE(0xfffe, 28);
  header.writeUInt16LE(9, 30); header.writeUInt16LE(6, 32); header.writeUInt32LE(1, 44);
  header.writeUInt32LE(dirStart, 48); header.writeUInt32LE(4096, 56);
  header.writeUInt32LE(mfSecs ? mfStart : END, 60); header.writeUInt32LE(mfSecs, 64);
  header.writeUInt32LE(END, 68); header.writeUInt32LE(0, 72);
  for (let i = 0; i < 109; i++) header.writeUInt32LE(i === 0 ? 0 : FREE, 76 + i * 4);
  const fatSec = Buffer.alloc(SS);
  fat.forEach((v, i) => fatSec.writeUInt32LE(v, i * 4));
  const dirBuf = Buffer.alloc(dirSecs * SS);
  dir.forEach((d, i) => {
    const o = i * 128;
    const nm = Buffer.from(d.name, 'utf16le');
    nm.copy(dirBuf, o);
    dirBuf.writeUInt16LE(nm.length + 2, o + 64);
    dirBuf[o + 66] = d.type;
    dirBuf[o + 67] = 1;
    dirBuf.writeUInt32LE(d.left, o + 68); dirBuf.writeUInt32LE(d.right, o + 72); dirBuf.writeUInt32LE(d.child, o + 76);
    dirBuf.writeUInt32LE(d.start, o + 116); dirBuf.writeUInt32LE(d.size, o + 120);
  });
  for (let i = dir.length; i < dirSecs * 4; i++) {
    const o = i * 128;
    dirBuf.writeUInt32LE(FREE, o + 68); dirBuf.writeUInt32LE(FREE, o + 72); dirBuf.writeUInt32LE(FREE, o + 76);
  }
  const mfBuf = Buffer.alloc(mfSecs * SS, 0xff);
  miniFat.forEach((v, i) => mfBuf.writeUInt32LE(v, i * 4));
  const miniBuf = Buffer.concat([Buffer.from(mini), Buffer.alloc(miniSecs * SS - mini.length)]);
  const bigBufs = bigs.map((d) => Buffer.concat([d.data, Buffer.alloc(Math.ceil(d.size / SS) * SS - d.size)]));
  return Buffer.concat([header, fatSec, dirBuf, mfBuf, miniBuf, ...bigBufs]);
}
