// The part of Google that the storage of the platform uses (drive.js, google.js): the token endpoint and Drive, for several invented accounts. It answers as
// the documentation of the Drive API v3 says: a file made with a number that exists is refused with 409, a parent that is not there with 404,
// and an address for the bytes takes them once, without a sign-in. Nothing leaves this process.
import { createHash } from 'node:crypto';
import { idToken } from './fakes.mjs';

const SCOPE = 'https://www.googleapis.com/auth/drive.file';
const FOLDER = 'application/vnd.google-apps.folder';
const json = (body, status = 200, headers = {}) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const no = (status, reason = 'x') => json({ error: { code: status, errors: [{ reason }] } }, status);
const hash = (a, b) => createHash(a).update(b).digest('hex');

export class FakeGoogle {
  constructor(clientId) {
    this.clientId = clientId;
    this.accounts = new Map();   // sub -> Map of files
    this.revoked = new Set();
    this.sessions = new Map();
    this.log = [];
    this.n = 0;
    this.fetch = (u, init) => this.answer(new URL(String(u)), init ?? {});
  }

  drive(sub) {
    if (!this.accounts.has(sub)) this.accounts.set(sub, new Map());
    return this.accounts.get(sub);
  }

  // what Google sends back with the browser after this account has agreed on the page of this address
  agree(consent, sub, more = {}) {
    const u = new URL(consent);
    const code = Buffer.from(JSON.stringify({ sub, nonce: u.searchParams.get('nonce'), to: u.searchParams.get('redirect_uri'), scope: `openid ${SCOPE}`, ...more })).toString('base64url');
    return `${new URL(u.searchParams.get('redirect_uri')).pathname}?${new URLSearchParams({ state: u.searchParams.get('state'), code, scope: 'openid' })}`;
  }

  async answer(u, init) {
    const method = init.method ?? 'GET';
    this.log.push({ method, url: u.href, origin: new Headers(init.headers).get('origin') });
    if (u.href === 'https://oauth2.googleapis.com/token') return this.token(new URLSearchParams(init.body));
    if (u.origin !== 'https://www.googleapis.com') throw new Error(`unexpected request ${u.origin}`);
    const session = u.searchParams.get('upload_id');
    if (method === 'PUT' && session) return this.bytes(session, init.body);
    const sub = new Headers(init.headers).get('authorization')?.match(/^Bearer access-(.+)$/)?.[1];
    if (!sub || this.revoked.has(sub)) return no(401);
    return this.files(sub, u, method, init);
  }

  token(p) {
    if (p.get('client_id') !== this.clientId || p.get('client_secret') !== 'google-secret') return json({ error: 'invalid_client' }, 401);
    if (p.get('grant_type') === 'refresh_token') {
      const sub = p.get('refresh_token').replace(/^refresh-/, '');
      return this.revoked.has(sub) ? json({ error: 'invalid_grant' }, 400) : json({ access_token: `access-${sub}`, expires_in: 1 });  // asked for anew each time
    }
    const c = JSON.parse(Buffer.from(p.get('code'), 'base64url').toString());
    if (c.to !== p.get('redirect_uri')) return json({ error: 'invalid_grant' }, 400);
    this.revoked.delete(c.sub);
    return json({ access_token: `access-${c.sub}`, refresh_token: `refresh-${c.sub}`, expires_in: 3600, scope: c.scope,
      id_token: idToken({ iss: 'https://accounts.google.com', aud: this.clientId, sub: c.sub, nonce: c.nonce, email: c.email ?? `${c.sub}@gmail.com`, email_verified: true, exp: Math.floor(Date.now() / 1000) + 600 }) });
  }

  put(drive, f) {
    this.n += 1;
    const file = { trashed: false, ...f, revision: `r${this.n}` };
    drive.set(f.id, file);
    return file;
  }

  async bytes(session, body) {
    const s = this.sessions.get(session);
    if (!s) return no(404);
    this.sessions.delete(session);
    const bytes = new Uint8Array(await new Response(body).arrayBuffer());
    if (!s.exists && s.drive.has(s.meta.id)) return no(409);
    const f = this.put(s.drive, { ...(s.drive.get(s.meta.id) ?? {}), ...s.meta, bytes });
    return json({ id: f.id });
  }

  async files(sub, u, method, init) {
    const drive = this.drive(sub);
    const upload = u.pathname.startsWith('/upload/');
    const [, id = '', act = ''] = u.pathname.match(/^(?:\/upload)?\/drive\/v3\/files(?:\/([^/]+))?(?:\/([a-z]+))?$/) ?? [];
    const body = () => JSON.parse(init.body || '{}');
    const parentThere = (m) => m.parents.every((p) => p === 'root' || (drive.has(p) && !drive.get(p).trashed));
    if (id === 'generateIds') return json({ ids: Array.from({ length: Number(u.searchParams.get('count')) }, () => { this.n += 1; return `synthetic-drive-${String(this.n).padStart(6, '0')}`; }) });
    if (upload && u.searchParams.get('uploadType') === 'multipart') {  // a page to print
      this.n += 1;
      const made = `synthetic-doc-${this.n}`;
      this.put(drive, { id: made, name: 'Page to print', mimeType: 'application/vnd.google-apps.document', parents: ['root'], bytes: new Uint8Array() });
      return json({ id: made });
    }
    if (upload) {
      const exists = method === 'PATCH';
      const meta = exists ? { id } : body();
      if (exists ? !drive.has(id) : !parentThere(meta)) return no(404);
      if (!exists && drive.has(meta.id)) return no(409);
      this.n += 1;
      const key = `s${this.n}`;
      this.sessions.set(key, { drive, meta: { ...meta }, exists });
      return json({}, 200, { location: `https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=${key}` });
    }
    if (!id && method === 'GET') {
      const want = u.searchParams.get('q').match(/value='([A-Z]+)'/)[1];
      return json({ files: [...drive.values()].filter((f) => f.appProperties?.tfai_root === want && !f.trashed).map((f) => ({ id: f.id })) });
    }
    if (!id && method === 'POST') {
      this.n += 1;
      const m = { parents: ['root'], id: `synthetic-root-${this.n}`, ...body() };
      if (drive.has(m.id)) return no(409);
      if (!parentThere(m)) return no(404);
      return json({ id: this.put(drive, m).id });
    }
    const f = drive.get(id);
    if (!f) return no(404);
    if (act === 'copy') {
      const m = body();
      if (drive.has(m.id)) return no(409);
      if (!parentThere(m)) return no(404);
      return json({ id: this.put(drive, { ...f, appProperties: {}, ...m, trashed: false }).id });
    }
    if (act === 'export') return new Response(new TextEncoder().encode('%PDF-1.4 synthetic print'), { status: 200 });
    if (method === 'DELETE') { drive.delete(id); return new Response(null, { status: 204 }); }
    if (method === 'PATCH') { Object.assign(f, body()); return json({ id }); }
    if (u.searchParams.get('alt') === 'media') return new Response(f.bytes, { status: 200 });
    return json({ id, name: f.name, mimeType: f.mimeType, parents: f.parents, trashed: f.trashed, headRevisionId: f.revision,
      ...(f.mimeType === FOLDER ? {} : { size: String(f.bytes.length), sha256Checksum: hash('sha256', f.bytes), md5Checksum: hash('md5', f.bytes) }) });
  }
}
