// The part of Microsoft that the mailbox of the owner uses (worker/src/outlook.js): the token endpoint and the reading calls of Graph for one invented mailbox. It
// answers as the documentation of Graph v1.0 says, takes GET only, and knows no call that would change anything. Its state is plain data, so that a test can send
// it to the thread of the Worker (k4_k2_thread.mjs). Nothing leaves this process; synthetic values only.
import { idToken } from './fakes.mjs';

export const MS = { MS_CLIENT_ID: '11111111-2222-4333-8444-555555555555', MS_CLIENT_SECRET: 'ms-secret', MS_SECRET_ENDS: '2028-06-30' };
export const TENANT = '99999999-8888-4777-8666-555555555555';
const json = (body, status = 200, headers = {}) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const no = (status, headers) => json({ error: { code: 'x', message: 'synthetic' } }, status, headers);
const person = (x) => { const [, name, address] = /^(?:(.*?) )?<?([^<> ]+@[^<> ]+)>?$/.exec(x); return { emailAddress: { name: name ?? address, address } }; };

export class FakeGraph {
  // folders: { id, name, parent: 'inbox' | undefined }; messages: { id, folder, at, from, to, cc, subject, html | text, draft, files: [{ id, name, type, kind, inline, size, data }] }
  constructor(state = {}) {
    this.state = { folders: [], messages: [], refresh: 'refresh-1', secret: MS.MS_CLIENT_SECRET, page: 2, busy: 0, refuse: null, ...state };
    this.log = [];
    this.fetch = (u, init) => this.answer(new URL(String(u)), init ?? {});
  }

  is(u) { return ['https://login.microsoftonline.com', 'https://graph.microsoft.com'].includes(u.origin); }

  // what Microsoft sends back with the browser after this account has agreed on the page of this address
  agree(consent, sub, more = {}) {
    const u = new URL(consent);
    const code = Buffer.from(JSON.stringify({ sub, nonce: u.searchParams.get('nonce'), to: u.searchParams.get('redirect_uri'), challenge: u.searchParams.get('code_challenge'), scope: 'https://graph.microsoft.com/Mail.Read', ...more })).toString('base64url');
    return `${new URL(u.searchParams.get('redirect_uri')).pathname}?${new URLSearchParams({ state: u.searchParams.get('state'), code })}`;
  }

  async answer(u, init) {
    const method = init.method ?? 'GET';
    const s = this.state;
    this.log.push(`${method} ${u.origin === 'https://graph.microsoft.com' ? decodeURIComponent(u.pathname.replace('/v1.0/me', '')) : u.pathname}`);
    if (u.href === 'https://login.microsoftonline.com/common/oauth2/v2.0/token') return this.token(new URLSearchParams(init.body));
    if (u.origin !== 'https://graph.microsoft.com' || method !== 'GET') throw new Error(`unexpected request ${method} ${u.href}`);
    if (new Headers(init.headers).get('authorization') !== `Bearer access-${s.refresh}` || new Headers(init.headers).get('prefer') !== 'IdType="ImmutableId"') return no(401);
    if (s.busy > 0) { s.busy -= 1; return no(429, { 'retry-after': '1' }); }
    const at = decodeURIComponent(u.pathname.replace('/v1.0/me/', '')).split('/');
    if (s.refuse && u.pathname.includes(s.refuse.part)) return no(s.refuse.status);
    // a list comes in pages; the address of the next one is given
    const list = (all) => {
      const from = Number(u.searchParams.get('$skiptoken') ?? 0);
      const next = new URL(u);
      next.searchParams.set('$skiptoken', String(from + s.page));
      return json({ value: all.slice(from, from + s.page), ...(from + s.page < all.length ? { '@odata.nextLink': s.next ?? next.href } : {}) });
    };
    if (at[0] === 'mailFolders') {
      if (at.length === 1) return list(s.folders.filter((f) => !f.parent).map((f) => ({ id: f.id, displayName: f.name })));
      if (at[1] === 'inbox' && at[2] === 'childFolders') return list(s.folders.filter((f) => f.parent === 'inbox').map((f) => ({ id: f.id, displayName: f.name })));
      if (at[2] === 'messages') return list(s.messages.filter((m) => m.folder === at[1]).sort((a, b) => b.at.localeCompare(a.at)).map((m) => this.message(m)));
    }
    const m = at[0] === 'messages' && s.messages.find((x) => x.id === at[1]);
    if (!m) return no(404);
    if (at.length === 2) return json(this.message(m, true));
    if (at.length === 3) return list((m.files ?? []).map((f) => ({ '@odata.type': `#microsoft.graph.${f.kind ?? 'file'}Attachment`, id: f.id, name: f.name, contentType: f.type ?? 'application/pdf', size: f.size ?? f.data.length, isInline: !!f.inline })));
    const f = (m.files ?? []).find((x) => x.id === at[3]);
    return f && at[4] === '$value' ? new Response(f.data, { status: 200, headers: { 'content-type': f.type ?? 'application/pdf' } }) : no(404);
  }

  message(m, whole) {
    return { id: m.id, receivedDateTime: m.at, subject: m.subject, from: person(m.from), sender: person(m.from), isDraft: !!m.draft,
      ...(whole ? { parentFolderId: m.folder, toRecipients: (m.to ?? ['owner@outlook.example']).map(person), ccRecipients: (m.cc ?? []).map(person),
        body: { contentType: m.html ? 'html' : 'text', content: m.html ?? m.text ?? '' } } : {}) };
  }

  token(p) {
    const s = this.state;
    if (p.get('client_id') !== MS.MS_CLIENT_ID || p.get('client_secret') !== s.secret) return json({ error: 'invalid_client' }, 401);
    if (p.get('grant_type') === 'refresh_token') {
      if (p.get('refresh_token') !== s.refresh && p.get('refresh_token') !== s.before) return json({ error: 'invalid_grant' }, 400);
      if (s.rotate) { s.before = s.refresh; s.refresh = `refresh-${Number(s.refresh.split('-')[1]) + 1}`; }
      return json({ access_token: `access-${s.refresh}`, refresh_token: s.refresh, expires_in: 3600, scope: s.scope ?? p.get('scope') });
    }
    const c = JSON.parse(Buffer.from(p.get('code'), 'base64url').toString());
    if (c.to !== p.get('redirect_uri') || !p.get('code_verifier')) return json({ error: 'invalid_grant' }, 400);
    return json({ access_token: `access-${s.refresh}`, refresh_token: s.refresh, expires_in: 3600, scope: c.scope,
      id_token: idToken({ iss: `https://login.microsoftonline.com/${TENANT}/v2.0`, tid: TENANT, aud: MS.MS_CLIENT_ID, sub: c.sub, nonce: c.nonce, email: c.email ?? 'synthetic.owner@outlook.example', exp: Math.floor(Date.now() / 1000) + 600 }) });
  }
}
