// W-02: one Worker that is the OAuth 2.1 authorization server (consent, then Google) and the MCP resource.
import { OAuthProvider } from '@cloudflare/workers-oauth-provider';
import { database, neonQuery } from './db.js';
import { googleIdentity, googleRedirect } from './google.js';
import { handleMcp } from './mcp.js';
import { escapeHtml } from './util.js';

const SCOPES = ['mcp'];

function page(title, body, headers = new Headers(), status = 200) {
  headers.set('content-type', 'text/html; charset=utf-8');
  headers.set('cache-control', 'no-store');
  headers.set('x-frame-options', 'DENY');
  headers.set('content-security-policy', "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'");
  return new Response(`<!doctype html><html><head><meta charset="utf-8"><title>${escapeHtml(title)}</title></head>`
    + `<body style="font-family:sans-serif;max-width:36rem;margin:3rem auto">${body}</body></html>`, { status, headers });
}

function redirect(location, headers = new Headers()) {
  headers.set('location', location);
  headers.set('cache-control', 'no-store');
  return new Response(null, { status: 302, headers });
}

// deps: { query(env) -> (text, params) => rows, fetch } (tests inject a local PostgreSQL and a fake Google)
export function createWorker(deps = {}) {
  const makeQuery = deps.query ?? neonQuery;
  const fetchImpl = deps.fetch ?? ((...a) => fetch(...a));
  let provider;

  const apiHandler = {
    async fetch(request, env, ctx) {
      const p = ctx.props ?? {};
      const cred = { user_id: String(p.user_id ?? ''), connection_id: String(p.connection_id ?? '') };
      return handleMcp(request, { db: database(makeQuery(env)), env, cred });
    },
  };

  const defaultHandler = {
    async fetch(request, env) {
      const url = new URL(request.url);
      const oauth = env.OAUTH_PROVIDER;
      if (url.pathname === '/healthz') return new Response('ok', { headers: { 'cache-control': 'no-store' } });
      if (url.pathname === '/authorize' && request.method === 'GET') {
        const authReq = await oauth.parseAuthRequest(request);
        const d = await oauth.describeConsent(authReq);
        const t = await oauth.beginConsent(authReq);
        return page('Connect TaxFinanceAI', `<h1>Connect TaxFinanceAI</h1>`
          + `<p><b>${escapeHtml(d.clientName)}</b> asks to use TaxFinanceAI tools for your companies.</p>`
          + `<p>Tokens will be sent to <b>${escapeHtml(d.redirectHost ?? new URL(authReq.redirectUri).host)}</b>.</p>`
          + `<p>You sign in with Google next. Only a provisioned account can sign in.</p>`
          + `<form method="post" action="/authorize"><input type="hidden" name="handle" value="${escapeHtml(t.handle)}">`
          + `<button name="decision" value="allow">Allow</button> <button name="decision" value="deny">Deny</button></form>`,
        t.headers);
      }
      if (url.pathname === '/authorize' && request.method === 'POST') {
        const form = await request.formData();
        const handle = String(form.get('handle') ?? '');
        if (form.get('decision') !== 'allow') {
          const denied = await oauth.denyConsent(request, handle);
          return redirect(denied.redirectTo, denied.headers);
        }
        const approved = await oauth.approveConsent(request, handle, { scope: SCOPES });
        const g = await googleRedirect(env, url.origin, 'pending');
        const up = await oauth.beginUpstream(approved.request,
          { data: { verifier: g.verifier, nonce: g.nonce }, headers: approved.headers });
        const target = new URL(g.url);
        target.searchParams.set('state', up.state);
        return redirect(target.toString(), up.headers);
      }
      if (url.pathname === '/callback' && request.method === 'GET') {
        const resumed = await oauth.finishUpstream(request);
        const id = await googleIdentity(env, url.origin, url.searchParams.get('code'), resumed.data, fetchImpl);
        if (id.error) return page('Sign-in refused', '<p>Google sign-in could not be verified.</p>', resumed.headers, 403);
        const s = await database(makeQuery(env)).signin(id.subjectSha256, id.email);
        if (!s.ok) {
          return page('Sign-in refused', `<p>This Google account is not linked to a TaxFinanceAI account (${escapeHtml(s.code)}).</p>`,
            resumed.headers, 403);
        }
        const done = await oauth.completeAuthorization({ request: resumed.request, userId: String(s.user_id),
          metadata: { provider: 'GOOGLE' }, scope: SCOPES, props: { user_id: String(s.user_id), connection_id: s.connection_id } });
        return redirect(done.redirectTo, resumed.headers);
      }
      return new Response('Not found', { status: 404 });
    },
  };

  function build(origin) {
    return new OAuthProvider({
      apiRoute: '/mcp',
      apiHandler,
      defaultHandler,
      authorizeEndpoint: '/authorize',
      tokenEndpoint: '/oauth/token',
      clientRegistrationEndpoint: '/register',
      scopesSupported: SCOPES,
      requiredScopes: SCOPES,
      accessTokenTTL: 3600,
      clientIdMetadataDocumentEnabled: false,  // W-11: no fetch of client-supplied metadata URLs; DCR only
      resourceMetadata: { resource: `${origin}/mcp`, authorization_servers: [origin],
        resource_name: 'TaxFinanceAI' },
    });
  }

  return {
    async fetch(request, env, ctx) {
      const origin = env.PUBLIC_ORIGIN || new URL(request.url).origin;
      provider ??= build(origin);
      return provider.fetch(request, env, ctx);
    },
  };
}
