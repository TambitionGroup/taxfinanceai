// Step 6 (OD-168): the platform's own Google Drive, seen from the Worker. The permission is "only the files this program made"
// (drive.file): other files of that Google account cannot be read, listed or changed with it. Nothing in it is ever shared; a person sees a file only
// through the Worker (store.js). Every request goes through the egress allowlist (fetchImpl). Addresses, tokens and names are in no log.
import { b64url, randomToken, sha256Hex } from './util.js';
import { GOOGLE_AUTH, GOOGLE_TOKEN } from './google.js';

export const DRIVE_ORIGIN = 'https://www.googleapis.com';
export const DRIVE_SCOPE = 'https://www.googleapis.com/auth/drive.file';
const API = `${DRIVE_ORIGIN}/drive/v3/files`;
const UPLOAD = `${DRIVE_ORIGIN}/upload/drive/v3/files`;
const FOLDER = 'application/vnd.google-apps.folder';
const DOC = 'application/vnd.google-apps.document';
const META = 'id,name,mimeType,size,sha256Checksum,md5Checksum,headRevisionId,parents,trashed';
const ID = /^[A-Za-z0-9_-]{1,200}$/;
export const DRIVE_TIMEOUT_MS = 60_000;
const WAITS = [500, 2_000];  // a busy service is asked again twice
export const ROOT_NAME = { FILES: 'TaxFinanceAI Platform', BACKUP: 'TaxFinanceAI Platform Backup' };

export const driveError = (code) => Object.assign(new Error(code), { code });
const sleep = (ms) => new Promise((done) => { setTimeout(done, ms); });

// the sign-in of the administrator with the Google account of the platform's Drive: this permission and nothing else
export async function driveConsent(env, origin, state) {
  const verifier = randomToken(32);
  const nonce = randomToken(16);
  const u = new URL(GOOGLE_AUTH);
  u.search = new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, redirect_uri: `${origin}/app/drive/callback`, response_type: 'code', scope: `openid ${DRIVE_SCOPE}`, state,
    code_challenge: b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))), code_challenge_method: 'S256', nonce,
    access_type: 'offline', prompt: 'consent select_account' }).toString();
  return { url: u.toString(), verifier, nonce };
}
// the answer of Google -> { refresh, access, account } or { error }
export async function driveGrant(env, origin, code, { verifier, nonce }, fetchImpl) {
  if (!code) return { error: 'E-STORE-DENIED' };
  const res = await fetchImpl(GOOGLE_TOKEN, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ code, client_id: env.GOOGLE_CLIENT_ID, client_secret: env.GOOGLE_CLIENT_SECRET, redirect_uri: `${origin}/app/drive/callback`, grant_type: 'authorization_code', code_verifier: verifier }).toString() });
  if (!res.ok) return { error: 'E-STORE-DENIED' };
  const t = await res.json();
  let claims;
  try {
    claims = JSON.parse(atob(String(t.id_token).split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
  } catch {
    return { error: 'E-STORE-DENIED' };
  }
  if (claims.nonce !== nonce || claims.aud !== env.GOOGLE_CLIENT_ID || typeof claims.sub !== 'string' || !claims.sub) return { error: 'E-STORE-DENIED' };
  // on the page of Google a person can leave the permission out
  if (!String(t.scope ?? '').split(' ').includes(DRIVE_SCOPE) || !t.refresh_token) return { error: 'E-STORE-SCOPE' };
  return { refresh: t.refresh_token, access: t.access_token, account: await sha256Hex(claims.sub) };
}

const metaOf = (x) => ({ drive_id: x.id, size: String(x.size ?? ''), sha256: x.sha256Checksum ?? '', md5: x.md5Checksum ?? '', revision: x.headRevisionId ?? '', parent: x.parents?.[0] ?? '', trashed: x.trashed === true });

// A Drive with its key: token() gives the access token (again: a new one). Each call answers its value or throws { code }:
// E-STORE-NOT-THERE, E-STORE-BUSY (later again), E-STORE-DRIVE, and what token() throws.
export function driveClient({ token, fetchImpl, wait = sleep }) {
  const ask = async (url, init = {}, { okay = [], timeout = DRIVE_TIMEOUT_MS } = {}) => {
    let renewed = false;
    for (let n = 0; ; n += 1) {
      const ctl = new AbortController();
      const timer = setTimeout(() => ctl.abort(), timeout);
      let res;
      try {
        res = await fetchImpl(url, { ...init, redirect: 'manual', signal: ctl.signal, headers: { ...(init.headers ?? {}), authorization: `Bearer ${await token(renewed && n > 0)}` } });
      } catch (x) {
        if (x?.code && x.code !== 'E-EGRESS-REFUSED') throw x;
        if (n >= WAITS.length) throw driveError('E-STORE-BUSY');
        await wait(WAITS[n]);
        continue;
      } finally {
        clearTimeout(timer);
      }
      if (res.ok || okay.includes(res.status)) return res;
      if (res.status === 404) throw driveError('E-STORE-NOT-THERE');
      if (res.status === 401 && !renewed) {
        renewed = true;
        continue;
      }
      const busy = res.status === 429 || res.status >= 500 || (res.status === 403 && /rateLimitExceeded|userRateLimitExceeded/i.test(await res.text().catch(() => '')));
      if (!busy) throw driveError(res.status === 403 ? 'E-STORE-REFUSED' : 'E-STORE-DRIVE');
      if (n >= WAITS.length) throw driveError('E-STORE-BUSY');
      await wait(WAITS[n]);
    }
  };
  const json = async (...a) => (await ask(...a)).json();
  const post = (body) => ({ method: 'POST', headers: { 'content-type': 'application/json; charset=utf-8' }, body: JSON.stringify(body) });
  const at = (id, q = '') => {
    if (!ID.test(id ?? '')) throw driveError('E-STORE-NOT-THERE');
    return `${API}/${id}${q}`;
  };
  // the address for the bytes of one new file, or of a new version of a file that is there
  const session = async (meta, { type, size, origin, exists = false }) => {
    const res = await ask(exists ? `${UPLOAD}/${meta.id}?uploadType=resumable` : `${UPLOAD}?uploadType=resumable`, {
      method: exists ? 'PATCH' : 'POST', headers: { 'content-type': 'application/json; charset=utf-8', 'x-upload-content-type': type, 'x-upload-content-length': String(size), ...(origin ? { origin } : {}) },
      body: JSON.stringify(exists ? {} : meta) }, { okay: [409] });
    if (res.status === 409) return null;  // this number is used already: the file is there
    const u = res.headers.get('location') ?? '';
    if (!u.startsWith(`${UPLOAD}?`) && !u.startsWith(`${UPLOAD}/`)) throw driveError('E-STORE-DRIVE');
    return u;
  };
  const api = {
    async ids(n) { return (await json(`${API}/generateIds?count=${n}&space=drive&type=files&fields=ids`)).ids; },
    // null: not there
    async meta(id) {
      try {
        return metaOf(await json(at(id, `?fields=${META}`)));
      } catch (x) {
        if (x.code === 'E-STORE-NOT-THERE') return null;
        throw x;
      }
    },
    async root(purpose) {
      const q = encodeURIComponent(`appProperties has { key='tfai_root' and value='${purpose}' } and trashed = false and mimeType = '${FOLDER}'`);
      const found = (await json(`${API}?q=${q}&spaces=drive&fields=files(id)&orderBy=createdTime`)).files ?? [];
      return found[0]?.id ?? (await json(`${API}?fields=id`, post({ name: ROOT_NAME[purpose], mimeType: FOLDER, appProperties: { tfai_root: purpose } }))).id;
    },
    // a folder with the number that was fixed for it; one that is there already is the same folder
    async folder(id, name, parent) { await ask(`${API}?fields=id`, post({ id, name, mimeType: FOLDER, parents: [parent] }), { okay: [409] }); },
    async copy(from, { id, name, parent }) { await ask(at(from, '/copy?fields=id'), post({ id, name, parents: [parent] }), { okay: [409] }); },
    session,
    async put(url, bytes, type) {
      if (!String(url).startsWith(`${UPLOAD}`)) throw driveError('E-STORE-DRIVE');
      await ask(url, { method: 'PUT', headers: { 'content-type': type }, body: bytes });
    },
    // bytes the Worker made itself. A file of an earlier try gets the present bytes
    async write({ id, name, parent, type, bytes }) {
      const meta = { id, name, mimeType: type, parents: [parent] };
      const how = { type, size: bytes.length };
      const url = await session(meta, how) ?? await session(meta, { ...how, exists: true });
      await api.put(url, bytes, type);
    },
    async read(id) { return new Uint8Array(await (await ask(at(id, '?alt=media'))).arrayBuffer()); },
    async stream(id) { return ask(at(id, '?alt=media')); },
    async trash(id) {
      try {
        await ask(at(id, '?fields=id'), { method: 'PATCH', headers: { 'content-type': 'application/json' }, body: '{"trashed":true}' });
      } catch (x) {
        if (x.code !== 'E-STORE-NOT-THERE') throw x;
      }
    },
    // a page as a PDF: Google makes a document of it, prints it, and the document goes again
    async print(html, parent) {
      const line = `tfai-${randomToken(12)}`;
      const part = (type, body) => `--${line}\r\ncontent-type: ${type}\r\n\r\n${body}\r\n`;
      const made = await json(`${UPLOAD}?uploadType=multipart&fields=id`, { method: 'POST', headers: { 'content-type': `multipart/related; boundary=${line}` },
        body: `${part('application/json; charset=utf-8', JSON.stringify({ name: 'Page to print', mimeType: DOC, parents: [parent] }))}${part('text/html; charset=utf-8', html)}--${line}--` });
      try {
        return new Uint8Array(await (await ask(at(made.id, '/export?mimeType=application%2Fpdf'))).arrayBuffer());
      } finally {
        await ask(at(made.id), { method: 'DELETE' }).catch(() => {});
      }
    },
  };
  return api;
}
