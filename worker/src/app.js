// W-02: one Worker that is the OAuth 2.1 authorization server (consent, then Google) and the MCP resource.
import { AuthorizationError, OAuthProvider } from '@cloudflare/workers-oauth-provider';
import { SECRET, handleAgent, neonBackupQuery, withoutBackupSecret } from './backup.js';
import { bindingOf, database, neonQuery } from './db.js';
import { egressFetch, guardedFetch } from './egress.js';
import { googleIdentity, googleRedirect } from './google.js';
import { sendWake } from './intake.js';
import { localize } from './lang.js';
import { PUSH_SECRET, pushKey, sendPush } from './push.js';
import { frame, icon } from './look.js';
import { handleMcp } from './mcp.js';
import { sealer } from './sin.js';
import { TODOIST_SECRET, calendarJob } from './todoist.js';
import { fetchRates } from './rates.js';
import { platformStore, sealPermission } from './store.js';
import { AI_SECRET, systemAi } from './system_ai.js';
import { sealText } from './seal.js';
import { outlookConsent, outlookEnds, outlookGrant, outlookMail, outlookReady } from './outlook.js';
import { handleWeb, pageLang } from './web.js';
import { escapeHtml } from './util.js';

const SCOPES = ['mcp'];

// REV-034 (deployment finding D2-01): a browser applies form-action to every redirect after a form submission, so the
// consent page must name the destinations its Allow and Deny redirect to: Google's sign-in (Allow) and the client's
// validated redirect URI (Deny). Every other page keeps form-action 'self'.
export const GOOGLE_FORM_TARGET = 'https://accounts.google.com';

export function consentFormAction(redirectUri) {
  const targets = ["'self'", GOOGLE_FORM_TARGET];
  try {
    const u = new URL(redirectUri);
    if ((u.protocol === 'https:' || u.protocol === 'http:') && u.origin !== 'null') targets.push(u.origin);
  } catch { /* unparsable: Deny then renders locally */ }
  return [...new Set(targets)].join(' ');
}

function pageIn(lang, title, body, headers = new Headers(), status = 200, formAction = "'self'") {
  headers.set('content-type', 'text/html; charset=utf-8');
  headers.set('cache-control', 'no-store');
  headers.set('x-frame-options', 'DENY');
  headers.set('content-security-policy', "default-src 'none'; style-src 'self'; font-src 'self'; "
    + `img-src 'self'; manifest-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action ${formAction}`);
  // OD-078: the look of every page; OD-110: its language (no buttons here: a press would leave the sign-in)
  return new Response(localize(frame(title, body, { lang }), lang), { status, headers });
}

function redirect(location, headers = new Headers()) {
  headers.set('location', location);
  headers.set('cache-control', 'no-store');
  return new Response(null, { status: 302, headers });
}

const jsonResponse = (body, status = 200, extra = {}) => new Response(JSON.stringify(body), {
  status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store', ...extra } });
// after these steps of the agent there may be new files of an Inbox
const DAILY_HOUR = 10;  // UTC, one of the hours of the timer in wrangler.toml
export const AI_TIMER = '*/10 * * * *';  // the second timer there: the work of the AI that the server calls (OD-171)
const STORE_DUE = 'tfai:files-due';  // more jobs for the platform's Drive wait than one run does
const NEWS_OF_AGENT = new Set(['agent_intake_progress']);
const HEALTH_TTL_MS = 60_000;  // H-03: readiness only may be cached
const STORE_EVERY_MS = 60_000;  // a page of a company in the platform's Drive starts its waiting jobs, at most once a minute

// deps: { query(env) -> (text, params) => rows, backupQuery(env) -> (text, params, opts) => rows | null, fetch, now }
// (tests inject a local PostgreSQL and a fake Google).
// WP00-REV-002: an injected fetch goes through the same egress allowlist as the platform fetch.
export function createWorker(deps = {}) {
  const makeQuery = deps.query ?? neonQuery;
  const makeBackupQuery = deps.backupQuery
    ?? ((env) => (env[SECRET] ? neonBackupQuery(env[SECRET], env.DATABASE_URL) : null));
  const fetchImpl = deps.fetch ? guardedFetch(deps.fetch) : egressFetch;
  const now = deps.now ?? (() => Date.now());
  const db = (env) => database(makeQuery(env), bindingOf(env), env.TFAI_CHANNEL_KEY);  // REV-024 H2I-B07
  // WP-02 (FU-2 step 1): the wake-up of an intake request, on the backup module's login (tfai_bk.intake_wake), after
  // the response (ctx.waitUntil). The handlers receive only this function, never the login's connection string; it is
  // kept per request, keyed by the handlers' environment object.
  const wakers = new WeakMap();
  const stores = new WeakMap();  // kept the same way: the files of the platform's Drive, for document_open over MCP
  // Owner order of 2026-12-25: the notifications on the users' devices, after the response; the key goes to push.js only
  const notify = (ownEnv, ctx, origin) => {
    if (!ownEnv?.[PUSH_SECRET] || !origin) return undefined;
    const done = sendPush({ query: makeBackupQuery(ownEnv), binding: bindingOf(ownEnv), key: ownEnv[PUSH_SECRET], subject: origin, fetchImpl, now });
    if (typeof ctx?.waitUntil === 'function') ctx.waitUntil(done);
    return done;
  };
  // R-187: the exchange rates that a new statement or invoice needs, after the response; K3 says at once when none is missing
  const rates = (ownEnv, ctx) => {
    const done = fetchRates({ query: makeBackupQuery(ownEnv), binding: bindingOf(ownEnv), fetchImpl });
    if (typeof ctx?.waitUntil === 'function') ctx.waitUntil(done);
    return done;
  };
  // Step 6 (OD-168): the files in the Drive of the platform, on the backup module's login. The key of the store, the key of the employees'
  // numbers (for a pay slip) and the permission of the Drive stay with store.js; the pages receive only these functions
  let storeAt = 0;
  const storeOf = (ownEnv, ctx) => {
    const store = platformStore({ query: makeBackupQuery(ownEnv), binding: bindingOf(ownEnv), env: ownEnv, fetchImpl, wait: deps.wait });
    const later = (run) => { const p = run.then((r) => r ?? 'NOTHING'); if (typeof ctx?.waitUntil === 'function') ctx.waitUntil(p); return p; };
    const run = (o) => store.run({ ...o, left: () => ownEnv?.OAUTH_KV?.put(STORE_DUE, '1', { expirationTtl: 86_400 }) });
    return { ...store, run, soon: () => later(run()), wanted: () => {
      if (now() - storeAt < STORE_EVERY_MS) return undefined;
      storeAt = now();
      return later(run());
    } };
  };
  // Step 6 (OD-171 to OD-173): the AI that the server calls. It works on the timer; after a change in the web app only the time of its next look is kept
  const aiOf = (ownEnv, ctx) => systemAi({ query: makeBackupQuery(ownEnv), binding: bindingOf(ownEnv), db: db(ownEnv), store: storeOf(ownEnv, ctx), env: ownEnv, kv: ownEnv?.OAUTH_KV, fetchImpl, now, wait: deps.wait });
  const aiDue = (ownEnv, ctx, company) => {
    const done = aiOf(ownEnv, ctx).due(company).then(() => 'NOTHING', () => 'NOTHING');
    if (typeof ctx?.waitUntil === 'function') ctx.waitUntil(done);
    return done;
  };
  function waker(ownEnv, ctx, origin) {
    let query;
    let woken = false;
    const wake = (requestId) => {
      woken = true;
      query ??= makeBackupQuery(ownEnv);
      if (!query) return undefined;  // no backup login: the agent's own run picks the request up
      const done = sendWake(query, bindingOf(ownEnv), requestId, fetchImpl);
      if (typeof ctx?.waitUntil === 'function') ctx.waitUntil(done);
      return done;
    };
    // after a change: the agent's desk (WP-12: log lines, requirements, reports, shares, reminders), one wake-up is enough, and
    // the notifications
    wake.desk = () => {
      notify(ownEnv, ctx, origin);
      rates(ownEnv, ctx);
      storeOf(ownEnv, ctx).soon();
      return woken ? undefined : wake(null);
    };
    return wake;
  }
  const providers = new Map();  // one for each address: a connection stays with the address at which it was made
  let health = null;
  // WP-11 (FU-61, FU-63): the daily run and the sync, on the backup module's login; the token goes to todoist.js only
  const calendar = (ownEnv) => calendarJob({ query: makeBackupQuery(ownEnv), binding: bindingOf(ownEnv), token: String(ownEnv?.[TODOIST_SECRET] ?? '').trim(), fetchImpl, now });

  // H-03: {ok, schema_head, schema_range, bindings_ok, data_class} or a generic 503
  async function healthz(env) {
    if (health && now() - health.at < HEALTH_TTL_MS) return jsonResponse(health.body, health.body.ok ? 200 : 503);
    let body;
    try {
      const h = await db(env).health();
      body = h && h.ok ? { ok: true, schema_head: h.schema_head, schema_range: h.schema_range,
        bindings_ok: h.bindings_ok, data_class: h.data_class } : { ok: false };
    } catch {
      body = { ok: false };
    }
    health = { at: now(), body };
    return jsonResponse(body, body.ok ? 200 : 503);
  }

  // H-04: one reservation of the UTC day (at most 20) before the provider registers a client; behind H-01
  async function register(request, env, ctx, provider) {
    let r;
    try {
      r = await db(env).reserveRegistration();
    } catch {
      return jsonResponse({ error: 'temporarily_unavailable' }, 503);
    }
    if (!r || !r.ok) {
      return r && r.code === 'E-DCR-LIMIT'
        ? jsonResponse({ error: 'too_many_registrations' }, 429, { 'retry-after': '3600' })
        : jsonResponse({ error: 'temporarily_unavailable' }, 503);
    }
    try {
      return await provider.fetch(request, env, ctx);
    } catch {
      return jsonResponse({ error: 'temporarily_unavailable' }, 503);  // the reservation stays counted
    }
  }

  const apiHandler = {
    async fetch(request, env, ctx) {
      const p = ctx.props ?? {};
      // §13: the channel and the OAuth client of every call are recorded with each write
      const cred = { user_id: String(p.user_id ?? ''), connection_id: String(p.connection_id ?? ''), channel: 'MCP',
        client_id: String(p.client_id ?? '') };
      return handleMcp(request, { db: db(env), env, cred, wake: wakers.get(env), store: stores.get(env) });
    },
  };

  // REV-034 (D2-01): an expected authorization failure (unknown client, an Allow sent twice, an expired or
  // foreign-browser transaction) is shown as a page, or sent to the client's validated redirect URI when the library
  // gives one; it never surfaces as an uncaught Worker exception.
  const defaultHandler = {
    async fetch(request, env) {
      try {
        return await route(request, env);
      } catch (e) {
        if (!(e instanceof AuthorizationError)) throw e;
        if (e.redirectTo) return redirect(e.redirectTo);
        return pageIn(pageLang(request), 'Cannot connect TaxFinanceAI', `<p${/; start again$/.test(e.description ?? '') ? '' : ' translate="no"'}>${escapeHtml(e.description ?? e.code)}</p>`
          + '<p>Close this window and start the connection again from your AI assistant (Claude or ChatGPT).</p>', new Headers(), 400);
      }
    },
  };

  async function route(request, env) {
    {
      const page = (...a) => pageIn(pageLang(request), ...a);
      const url = new URL(request.url);
      const oauth = env.OAUTH_PROVIDER;
      if (url.pathname === '/healthz') return healthz(env);
      if (url.pathname === '/authorize' && request.method === 'GET') {
        const authReq = await oauth.parseAuthRequest(request);
        const d = await oauth.describeConsent(authReq);
        const t = await oauth.beginConsent(authReq);
        return page('Connect TaxFinanceAI', `<p><b translate="no">${escapeHtml(d.clientName)}</b> asks to use TaxFinanceAI tools for your companies.</p>`
          + `<p>Tokens will be sent to <b translate="no">${escapeHtml(d.redirectHost ?? new URL(authReq.redirectUri).host)}</b>.</p>`
          + `<p>You sign in with Google next. Only a provisioned account can sign in.</p>`
          + `<form method="post" action="/authorize" class="row"><input type="hidden" name="handle" value="${escapeHtml(t.handle)}">`
          + `<button name="decision" value="allow">${icon('yes')}Allow</button> <button class="quiet" name="decision" value="deny">${icon('no')}Deny</button></form>`,
        t.headers, 200, consentFormAction(authReq.redirectUri));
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
        const s = await db(env).signin(id.subjectSha256, id.email);
        if (!s.ok && s.code === 'E-SIGNIN-UNBOUND') {
          // H-05: the person sees their own Google subject; the Owner binds it with tfai_identity_bind
          return page('Not linked yet', '<p>This Google account is not linked to a TaxFinanceAI account yet.</p>'
            + '<p>Send this number and your e-mail address to your CPA. Sign in again when your access is confirmed.</p>'
            + `<p><code>${escapeHtml(id.subject)}</code></p>`, resumed.headers, 403);
        }
        if (!s.ok && (s.code === 'E-BINDING-MISMATCH' || s.code === 'E-MAINTENANCE')) {
          return page('Unavailable', '<p>TaxFinanceAI is being updated. Try again later.</p>', resumed.headers, 503);
        }
        if (!s.ok) {
          return page('Sign-in refused', s.code === 'E-CLIENT-NO-AI' ? '<p>AI assistants can be connected by the CPA only. Please use the web app.</p>' : '<p>This Google account has no access to TaxFinanceAI.</p>',
            resumed.headers, 403);
        }
        const done = await oauth.completeAuthorization({ request: resumed.request, userId: String(s.user_id),
          metadata: { provider: 'GOOGLE' }, scope: SCOPES, props: { user_id: String(s.user_id), connection_id: s.connection_id,
            client_id: String(resumed.request?.clientId ?? '') } });
        return redirect(done.redirectTo, resumed.headers);
      }
      return new Response('Not found', { status: 404 });
    }
  }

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
    async fetch(request, workerEnv, ctx) {
      const url = new URL(request.url);
      const path = url.pathname;
      const here = url.origin;
      // WP-09a (BDR §2): the backup module alone receives the backup login's connection string
      const origin = workerEnv.PUBLIC_ORIGIN || here;
      if (path.startsWith('/agent/v1/')) {
        const query = makeBackupQuery(workerEnv);
        const res = await handleAgent(request, workerEnv, { query, origin, outlook: query && outlookMail({ query, binding: bindingOf(workerEnv), env: workerEnv, fetchImpl, wait: deps.wait }) });
        if (res.status === 200 && NEWS_OF_AGENT.has(path.slice('/agent/v1/'.length))) {
          notify(workerEnv, ctx, origin);
          rates(workerEnv, ctx);
        }
        return res;
      }
      // R-239: the address without a path is the entry. After a change of the address the pages of the former one lead to the same page of the new one;
      // a sign-in that began there starts again, and no code of Google is passed on. The AI assistants, the agent and the health check go on at the
      // former address until their connections are moved
      const moved = !!workerEnv.FORMER_ORIGIN && here === workerEnv.FORMER_ORIGIN && here !== origin;
      if (path === '/' && ['GET', 'HEAD'].includes(request.method)) return redirect(`${origin}/app/`);
      if (moved && (path === '/app' || path.startsWith('/app/')) && !path.startsWith('/app/assets/')) {  // the consent page there needs its own look
        const begun = path.endsWith('/callback') || path === '/app/signin' || !['GET', 'HEAD'].includes(request.method);
        return new Response(null, { status: 303, headers: { location: `${origin}${begun ? '/app/' : `${path}${url.search}`}`, 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });
      }
      const env = withoutBackupSecret(workerEnv);
      wakers.set(env, waker(workerEnv, ctx, origin));
      stores.set(env, storeOf(workerEnv, ctx));
      const at = moved ? here : origin;
      if (!providers.has(at)) providers.set(at, build(at));
      const provider = providers.get(at);
      if (path === '/app' || path.startsWith('/app/')) {
        try {
          const own = db(env);
          let company;  // the company of the first step of this request: the AI of the platform looks at it again
          const webCall = (session, tool, input) => { company ??= input?.company_id; return own.webCall(session, tool, input); };
          const res = await handleWeb(request, { db: { ...own, webCall }, env, fetchImpl, origin, wake: wakers.get(env),
            seal: sealer(workerEnv),  // WP-14: the page can encrypt an employee's number, not open one
            sync: () => calendar(workerEnv).sync('USER'),  // WP-11: "Sync now"
            sealKey: (user, key) => sealText(workerEnv, `ai-key:${user}`, key), aiReady: Boolean(String(workerEnv[AI_SECRET] ?? '').trim()),
            store: storeOf(workerEnv, ctx), permit: (purpose, account, refresh) => sealPermission(workerEnv, purpose, account, refresh),
            // step 7 (OD-206): the pages get the sign-in at Microsoft and the encrypted permission, not the secret of the registration
            outlook: { ready: outlookReady(workerEnv), ends: outlookEnds(workerEnv), consent: (state) => outlookConsent(workerEnv, origin, state), grant: (code, login) => outlookGrant(workerEnv, origin, code, login, fetchImpl, now()) },
            notifyKey: pushKey(workerEnv[PUSH_SECRET])?.publicKey ?? null });
          if (request.method === 'POST' && res.status < 400 && path !== '/app/sales/paper' && !/^\/app\/payments\/[a-z]+\/check$/.test(path)) {  // the paper and the figures beside a form are readings
            wakers.get(env).desk();
            aiDue(workerEnv, ctx, company);
          }
          return res;
        } catch {
          return new Response('TaxFinanceAI is unavailable. Try again later.', { status: 503,
            headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' } });
        }
      }
      if (path === '/register' && request.method === 'POST') return register(request, env, ctx, provider);
      return provider.fetch(request, env, ctx);
    },
    // R-187: the timer (wrangler.toml) runs four times a day for the exchange rates. WP-11 (FU-61): its run at 10:00 UTC is the daily one: the
    // deadlines and reminders of every company, then the Todoist sync. The log lines go to the Owner's Drive as after any other change.
    // Step 6: the second timer does the work of the AI that the server calls; while nothing is due it does not wake the database.
    async scheduled(event, workerEnv, ctx) {
      if (event.cron === AI_TIMER) {
        if (await workerEnv.OAUTH_KV?.get(STORE_DUE)) {  // a run stopped at its limit, as after a restore, when every file is asked for
          await workerEnv.OAUTH_KV.delete(STORE_DUE);
          await storeOf(workerEnv, ctx).run({ jobs: 40, ms: 120_000 });
        }
        await aiOf(workerEnv, ctx).run();
        return;
      }
      await rates(workerEnv, ctx);
      const daily = new Date(event.scheduledTime ?? now()).getUTCHours() === DAILY_HOUR;
      // the jobs that wait for the platform's Drive; once a day the copies, and the originals whose monthly check is due
      await storeOf(workerEnv, ctx).run({ check: daily });
      if (!daily) return;
      const job = calendar(workerEnv);
      await job.tick();
      await job.sync('DAILY');
      await waker(workerEnv, ctx, workerEnv.PUBLIC_ORIGIN).desk();
    },
  };
}
