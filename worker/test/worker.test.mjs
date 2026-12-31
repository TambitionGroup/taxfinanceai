// DEV-06E Worker tests (docs/design/TFAI_Worker_Design.md W-13): the Worker runs unchanged in Node against the
// real PostgreSQL 17 test database as tfai_app. KV is in memory (H-2: no object store); Google's token endpoint is faked;
// every other outbound request fails. Fixtures (synthetic accounts) come from tests/test_worker.py.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, before, describe, test } from 'node:test';
import pg from 'pg';
import * as app from '../src/app.js';
import { GOOGLE_TOKEN } from '../src/google.js';
import { FakeKV, guardNetwork, idToken } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WORKER_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const CLIENT_REDIRECT = 'https://client.example/callback';
guardNetwork();

const pool = new pg.Pool({ connectionString: process.env.TFAI_WORKER_TEST_DSN, max: 4 });
const google = new Map();  // code -> claims
const tokenCalls = [];
const fakeFetch = async (url, init) => {
  if (String(url) !== GOOGLE_TOKEN) throw new Error(`unexpected outbound request ${url}`);
  const body = new URLSearchParams(init.body);
  tokenCalls.push(Object.fromEntries(body));
  const claims = google.get(body.get('code'));
  if (!claims || !body.get('code_verifier') || body.get('client_secret') !== 'google-secret') {
    return new Response('{"error":"invalid_grant"}', { status: 400 });
  }
  return Response.json({ id_token: idToken(claims), access_token: 'unused' });
};
const { createWorker } = app;
const worker = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows, (err) => { console.error(`database: ${err.code} ${err.message}`); throw err; }), fetch: fakeFetch });
const B = FX.binding ?? {};
const env = {
  OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, TFAI_CHANNEL_KEY: process.env.TFAI_CHANNEL_KEY,  // REV-024 H2I-B07
};
const ctx = { waitUntil() {}, passThroughOnException() {} };
const req = (path, init = {}) => worker.fetch(new Request(`${ORIGIN}${path}`, { redirect: 'manual', ...init }), env, ctx);

function jar() {
  const c = new Map();
  return {
    take(res) {
      for (const h of res.headers.getSetCookie()) {
        const [pair] = h.split(';');
        const i = pair.indexOf('=');
        c.set(pair.slice(0, i), pair.slice(i + 1));
      }
    },
    header() { return [...c].map(([k, v]) => `${k}=${v}`).join('; '); },
  };
}

let clientId;
async function signIn({ sub, email, verified = true, tamperNonce = false }) {
  const verifier = createHash('sha256').update(`v-${sub}-${Math.random()}`).digest('base64url');
  const challenge = createHash('sha256').update(verifier).digest('base64url');
  const cookies = jar();
  const q = new URLSearchParams({ response_type: 'code', client_id: clientId, redirect_uri: CLIENT_REDIRECT, scope: 'mcp',
    state: 'client-state', code_challenge: challenge, code_challenge_method: 'S256', resource: `${ORIGIN}/mcp` });
  const consent = await req(`/authorize?${q}`);
  assert.equal(consent.status, 200);
  cookies.take(consent);
  const html = await consent.text();
  const handle = html.match(/name="handle" value="([^"]+)"/)[1];
  const allow = await req('/authorize', { method: 'POST', headers: { cookie: cookies.header(),
    'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ handle, decision: 'allow' }) });
  assert.equal(allow.status, 302);
  cookies.take(allow);
  const g = new URL(allow.headers.get('location'));
  assert.equal(g.origin + g.pathname, 'https://accounts.google.com/o/oauth2/v2/auth');
  assert.equal(g.searchParams.get('code_challenge_method'), 'S256');
  const code = `g-${sub}-${Math.random()}`;
  google.set(code, { iss: 'https://accounts.google.com', aud: env.GOOGLE_CLIENT_ID, exp: Math.floor(Date.now() / 1000) + 300,
    nonce: tamperNonce ? 'other' : g.searchParams.get('nonce'), sub, email, email_verified: verified });
  const cb = await req(`/callback?${new URLSearchParams({ code, state: g.searchParams.get('state') })}`,
    { headers: { cookie: cookies.header() } });
  if (cb.status !== 302) return { status: cb.status, body: await cb.text() };
  const back = new URL(cb.headers.get('location'));
  assert.equal(back.origin + back.pathname, CLIENT_REDIRECT);
  assert.equal(back.searchParams.get('state'), 'client-state');
  const tok = await req('/oauth/token', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'authorization_code', code: back.searchParams.get('code'), client_id: clientId,
      redirect_uri: CLIENT_REDIRECT, code_verifier: verifier, resource: `${ORIGIN}/mcp` }) });
  assert.equal(tok.status, 200, await tok.clone().text());
  return { status: 200, token: (await tok.json()).access_token };
}

let rpcId = 0;
async function rpc(token, method, params) {
  const res = await req('/mcp', { method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json',
    accept: 'application/json, text/event-stream' }, body: JSON.stringify({ jsonrpc: '2.0', id: ++rpcId, method, params }) });
  return { status: res.status, body: res.status === 202 ? null : await res.json() };
}
const tool = async (token, name, args) => (await rpc(token, 'tools/call', { name, arguments: args })).body.result;

let owner;
let stranger;
before(async () => {
  const reg = await req('/register', { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ redirect_uris: [CLIENT_REDIRECT], client_name: 'Synthetic MCP client', token_endpoint_auth_method: 'none',
      grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] }) });
  assert.equal(reg.status, 201, await reg.clone().text());
  clientId = (await reg.json()).client_id;
  owner = (await signIn({ sub: FX.owner_sub, email: FX.owner_email })).token;
  stranger = (await signIn({ sub: FX.stranger_sub, email: FX.stranger_email })).token;
});
after(() => pool.end());

describe('W-02/W-03/W-04 sign-in', () => {
  test('a provisioned account signs in through consent and Google and gets an MCP token', async () => {
    assert.ok(owner && stranger);
    const last = tokenCalls.at(-1);
    assert.equal(last.redirect_uri, `${ORIGIN}/callback`);
    assert.ok(last.code_verifier.length >= 43);
  });
  test('unknown accounts, unverified e-mail and a wrong nonce are refused without a token', async () => {
    for (const r of [await signIn({ sub: 'unknown-sub', email: 'nobody@synthetic.invalid' }),
      await signIn({ sub: FX.owner_sub, email: FX.owner_email, verified: false }),
      await signIn({ sub: FX.owner_sub, email: FX.owner_email, tamperNonce: true })]) {
      assert.equal(r.status, 403);
      assert.equal(r.token, undefined);
    }
  });
  test('the MCP endpoint refuses requests without a valid token', async () => {
    const none = await req('/mcp', { method: 'POST', body: '{}' });
    assert.equal(none.status, 401);
    assert.match(none.headers.get('www-authenticate') ?? '', /Bearer/);
    const bad = await rpc('not-a-token', 'ping', {});
    assert.equal(bad.status, 401);
  });
});

// REV-034 (deployment finding D2-01): in a real browser the consent page's form-action also governs the redirect that
// follows Allow (to Google) and Deny (to the client); a second Allow and an unknown client are pages, not exceptions.
function formActionOf(res) {
  const m = (res.headers.get('content-security-policy') ?? '').match(/form-action ([^;]+)/);
  return m ? m[1].trim().split(/\s+/) : [];
}
async function beginConsent(redirect = CLIENT_REDIRECT) {
  const cookies = jar();
  const q = new URLSearchParams({ response_type: 'code', client_id: clientId, redirect_uri: redirect, scope: 'mcp',
    state: 'client-state', code_challenge: createHash('sha256').update('v-d2').digest('base64url'),
    code_challenge_method: 'S256', resource: `${ORIGIN}/mcp` });
  const consent = await req(`/authorize?${q}`);
  cookies.take(consent);
  const handle = (await consent.clone().text()).match(/name="handle" value="([^"]+)"/)?.[1];
  const post = (decision) => req('/authorize', { method: 'POST', headers: { cookie: cookies.header(),
    'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ handle, decision }) });
  return { consent, handle, post };
}

describe('D2-01 consent page in a browser', () => {
  test('the consent form may redirect to Google (Allow) and to the client (Deny), nowhere else', async () => {
    const a = await beginConsent();
    assert.equal(a.consent.status, 200);
    // OD-078: the look of every page, without inline style and from this origin only
    const csp = a.consent.headers.get('content-security-policy');
    assert.ok(csp.startsWith("default-src 'none'; style-src 'self'; font-src 'self'; img-src 'self'; manifest-src 'self'; frame-ancestors 'none'"), csp);
    assert.match(await a.consent.clone().text(), /<link rel="stylesheet" href="\/app\/assets\/look\.css">/);
    const allowed = formActionOf(a.consent);
    assert.deepEqual(allowed, ["'self'", 'https://accounts.google.com', 'https://client.example']);
    const allow = await a.post('allow');
    assert.equal(allow.status, 302);
    assert.ok(allowed.includes(new URL(allow.headers.get('location')).origin), 'Allow target permitted by form-action');
    const d = await beginConsent();
    const deny = await d.post('deny');
    assert.equal(deny.status, 302);
    const back = new URL(deny.headers.get('location'));
    assert.ok(formActionOf(d.consent).includes(back.origin), 'Deny target permitted by form-action');
    assert.equal(back.searchParams.get('error'), 'access_denied');
  });
  test('form-action names only web origins of the validated redirect URI', () => {
    const { consentFormAction } = app;
    assert.equal(typeof consentFormAction, 'function');
    assert.equal(consentFormAction('https://claude.ai/api/mcp/auth_callback'), "'self' https://accounts.google.com https://claude.ai");
    assert.equal(consentFormAction('http://127.0.0.1:33418/cb'), "'self' https://accounts.google.com http://127.0.0.1:33418");
    assert.equal(consentFormAction('com.example.app:/cb'), "'self' https://accounts.google.com");
    assert.equal(consentFormAction('not a url'), "'self' https://accounts.google.com");
    assert.equal(consentFormAction("https://a.example/x'; script-src *"), "'self' https://accounts.google.com https://a.example");
  });
  test('a second Allow of the same consent is a 400 page, not a Worker exception', async () => {
    const a = await beginConsent();
    assert.equal((await a.post('allow')).status, 302);
    const again = await a.post('allow');
    assert.equal(again.status, 400);
    assert.match(again.headers.get('content-type') ?? '', /text\/html/);
    assert.match(await again.text(), /Cannot connect TaxFinanceAI/);
    assert.match(again.headers.get('content-security-policy') ?? '', /form-action 'self'$/);
  });
  test('an unknown client id is a 400 page and never redirects to the unvalidated redirect URI', async () => {
    const q = new URLSearchParams({ response_type: 'code', client_id: 'no-such-client', redirect_uri: 'https://evil.example/cb',
      scope: 'mcp', state: 's', code_challenge: 'x'.repeat(43), code_challenge_method: 'S256' });
    const r = await req(`/authorize?${q}`);
    assert.equal(r.status, 400);
    assert.equal(r.headers.get('location'), null);
    assert.match(await r.text(), /Cannot connect TaxFinanceAI/);
  });
  test('a callback without its browser binding is a 400 page', async () => {
    const r = await req(`/callback?${new URLSearchParams({ code: 'c', state: 'unknown-state' })}`);
    assert.equal(r.status, 400);
    assert.match(await r.text(), /Cannot connect TaxFinanceAI/);
  });
});

describe('W-01 MCP protocol', () => {
  test('initialize, ping, notifications and errors', async () => {
    const init = await rpc(owner, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } });
    assert.equal(init.body.result.protocolVersion, '2025-06-18');
    assert.deepEqual(init.body.result.capabilities, { tools: { listChanged: false }, resources: { subscribe: false, listChanged: false } });
    assert.match(init.body.result.instructions, /Instructions of the user for all companies, version \d+:/);
    assert.deepEqual((await rpc(owner, 'ping', {})).body.result, {});
    const note = await req('/mcp', { method: 'POST', headers: { authorization: `Bearer ${owner}`, 'content-type': 'application/json' },
      body: JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) });
    assert.equal(note.status, 202);
    assert.equal((await rpc(owner, 'no/such', {})).body.error.code, -32601);
    const get = await req('/mcp', { headers: { authorization: `Bearer ${owner}` } });
    assert.equal(get.status, 405);
    const parse = await req('/mcp', { method: 'POST', headers: { authorization: `Bearer ${owner}` }, body: '{' });
    assert.equal(parse.status, 400);
  });
  test('AI-033 the instructions are a resource, for all companies and for one', async () => {
    const list = (await rpc(owner, 'resources/list', {})).body.result.resources;
    assert.deepEqual(list.map((r) => r.uri), ['tfai://instructions/current']);
    assert.equal((await rpc(owner, 'resources/templates/list', {})).body.result.resourceTemplates[0].uriTemplate, 'tfai://instructions/current/{company_id}');
    const read = async (token, uri) => (await rpc(token, 'resources/read', { uri })).body;
    const all = JSON.parse((await read(owner, list[0].uri)).result.contents[0].text);
    assert.deepEqual([all.ok, Array.isArray(all.lines), all.version], [true, true, all.current_version]);
    const own = `${list[0].uri}/${FX.company_id}`;
    assert.equal(JSON.parse((await read(owner, own)).result.contents[0].text).ok, true);
    assert.equal((await read(stranger, own)).error.code, -32002);
    for (const bad of ['tfai://instructions/other', `${own}x`, undefined]) assert.equal((await read(owner, bad)).error.code, -32002, String(bad));
  });
});

const D04_REMOVED = ['member_invite', 'invitation_accept', 'membership_change', 'member_list', 'company_create_client',
  'provider_policy_get', 'provider_policy_set'];

describe('W-05/W-06 tools', () => {
  test('the tool list is exactly the database catalogue (H-2: no Worker-mediated upload or download)', async () => {
    const names = (await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => t.name);
    const catalogue = (await superQuery('SELECT name FROM tfai_tool ORDER BY name COLLATE "C"')).map((r) => r.name);
    assert.deepEqual([...names].sort(), catalogue);
    for (const n of ['company_list', 'statement_import', 'source_batch_open', 'source_candidate']) assert.ok(names.includes(n), n);
    for (const n of ['source_register', 'source_download', 'source_upload_begin', 'source_upload_complete',
      'source_download_link', 'source_upload_authorize']) assert.ok(!names.includes(n), n);
    for (const n of D04_REMOVED) assert.ok(!names.includes(n), n);  // FSD 1.0 FU-35 (WP-00)
  });
  test('a database tool runs with the grant identity; credentials in arguments and mediated tools are refused', async () => {
    const r = await tool(owner, 'company_list', {});
    assert.equal(r.isError, false);
    assert.ok(r.structuredContent.companies.some((c) => c.company_id === FX.company_id), JSON.stringify(r.structuredContent));
    assert.equal((await tool(stranger, 'company_list', {})).structuredContent.companies.length, 0);
    for (const args of [{ user_id: FX.owner_user_id }, { connection_id: FX.company_id }, { cred: {} }]) {
      assert.equal((await tool(stranger, 'company_list', args)).structuredContent.code, 'E-INPUT-CRED');
    }
    for (const n of ['source_register', 'source_download', 'source_upload_begin', 'source_download_link']) {
      const x = await tool(owner, n, { company_id: FX.company_id, sha256: '0'.repeat(64), size_bytes: 1 });
      assert.equal(x.structuredContent.code, 'E-TOOL-UNKNOWN');  // H-07: retired tools
      assert.equal(x.isError, true);
    }
    for (const n of D04_REMOVED) {  // FSD 1.0 FU-35 (D-04): removed tools answer E-TOOL-UNKNOWN, never reach the database
      const x = await tool(owner, n, { company_id: FX.company_id, email: 'x@synthetic.invalid', role: 'CPA' });
      assert.equal(x.structuredContent.code, 'E-TOOL-UNKNOWN', n);
      assert.equal(x.isError, true);
    }
    assert.equal((await tool(owner, 'no_such_tool', {})).structuredContent.code, 'E-UNKNOWN-TOOL');
    assert.equal((await tool(stranger, 'source_list', { company_id: FX.company_id })).structuredContent.code, 'E-NOT-FOUND');
  });
  test('a connection revoked in the database stops working on the next call', async () => {
    const t = (await signIn({ sub: FX.revoke_sub, email: FX.revoke_email })).token;
    assert.equal((await tool(t, 'company_list', {})).isError, false);
    await pool.query("SELECT 1");  // the Python side revokes through the superuser role:
    await fetchRevoke();
    const r = await tool(t, 'company_list', {});
    assert.equal(r.isError, true);
    assert.match(r.structuredContent.code, /^E-AUTH/);
  });
});

async function fetchRevoke() {
  const { Client } = pg;
  const c = new Client({ connectionString: process.env.TFAI_WORKER_SUPER_DSN });
  await c.connect();
  await c.query("UPDATE tfai_connection SET revoked_at = now() WHERE provider = 'GOOGLE' AND subject_sha256 = $1",
    [createHash('sha256').update(FX.revoke_sub).digest('hex')]);
  await c.end();
}

describe('H-2 candidates through the Worker', () => {
  test('a member records a candidate; it is a pending claim the Worker never verifies', async () => {
    const batch = crypto.randomUUID();
    assert.equal((await tool(owner, 'source_batch_open', { company_id: FX.company_id, batch_id: batch })).structuredContent.ok, true);
    const c = (await tool(owner, 'source_candidate', { company_id: FX.company_id, batch_id: batch,
      inbox_file_id: `SYNin${Date.now()}`, copy_file_id: `SYNcp${Date.now()}`, name: 'stmt.csv', media_type: 'text/csv' })).structuredContent;
    assert.equal(c.ok, true, JSON.stringify(c));
    const row = (await superQuery('SELECT integrity_state, blob_sha256 FROM tfai_source_record WHERE id = $1', [c.source_id]))[0];
    assert.deepEqual(row, { integrity_state: 'PENDING', blob_sha256: null });
    assert.equal((await tool(stranger, 'source_candidate', { company_id: FX.company_id, batch_id: batch, inbox_file_id: 'SYNa',
      copy_file_id: 'SYNb', name: 'x.csv', media_type: 'text/csv' })).structuredContent.code, 'E-NOT-FOUND');
  });
});

// ---------------------------------------------------------------- H-2 I-4 (§9 H-01, H-03, H-04, H-05, H-06)
const registration = () => ({ method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ redirect_uris: [CLIENT_REDIRECT], client_name: 'Synthetic MCP client',
    token_endpoint_auth_method: 'none', grant_types: ['authorization_code'], response_types: ['code'] }) });
const dayUsed = async (day) => (await superQuery('SELECT used FROM tfai_dcr_day WHERE day = $1::date', [day]))[0]?.used ?? 0;
async function atClock(iso, fn) {
  await superQuery('INSERT INTO tfai_clock_override (id, at) VALUES (1, $1) ON CONFLICT (id) DO UPDATE SET at = $1', [iso]);
  try {
    return await fn();
  } finally {
    await superQuery('DELETE FROM tfai_clock_override');
  }
}

describe('H-01 binding', () => {
  test('a build for another epoch, contract or instance is refused on every database action', async () => {
    for (const over of [{ DEPLOY_EPOCH: String(B.deploy_epoch + 1) }, { CONTRACT_DIGEST: '0'.repeat(64) },
      { INSTANCE_UID: crypto.randomUUID() }, { SCHEMA_HEAD_MIN: String(B.schema_head + 1), SCHEMA_HEAD_MAX: String(B.schema_head + 5) }]) {
      const old = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows, (err) => { console.error(`database: ${err.code} ${err.message}`); throw err; }), fetch: fakeFetch });
      const e2 = { ...env, ...over };
      const before = (await superQuery('SELECT count(*)::int AS n FROM tfai_audit_event'))[0].n;
      const h = await old.fetch(new Request(`${ORIGIN}/healthz`), e2, ctx);
      assert.equal(h.status, 503);
      assert.deepEqual(await h.json(), { ok: false });
      const reg = await old.fetch(new Request(`${ORIGIN}/register`, registration()), e2, ctx);
      assert.equal(reg.status, 503, JSON.stringify(over));
      const tok = await old.fetch(new Request(`${ORIGIN}/mcp`, { method: 'POST', headers: { authorization: `Bearer ${owner}`,
        'content-type': 'application/json' }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call',
        params: { name: 'company_create', arguments: { legal_name: 'Synthetic should not exist' } } }) }), e2, ctx);
      assert.equal((await tok.json()).result.structuredContent.code, 'E-BINDING-MISMATCH');
      const list = await old.fetch(new Request(`${ORIGIN}/mcp`, { method: 'POST', headers: { authorization: `Bearer ${owner}`,
        'content-type': 'application/json' }, body: JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'tools/list' }) }), e2, ctx);
      assert.equal((await list.json()).error.message, 'E-BINDING-MISMATCH');
      assert.equal((await superQuery('SELECT count(*)::int AS n FROM tfai_audit_event'))[0].n, before);  // nothing written
    }
  });
  test('/healthz reports readiness only and is cached for 60 seconds', async () => {
    let t = 1_000_000;
    const w = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows), now: () => t });
    const h = await w.fetch(new Request(`${ORIGIN}/healthz`), env, ctx);
    assert.equal(h.status, 200);
    const body = await h.json();
    assert.deepEqual(Object.keys(body).sort(), ['bindings_ok', 'data_class', 'ok', 'schema_head', 'schema_range']);
    assert.deepEqual([body.ok, body.bindings_ok, body.data_class, body.schema_head], [true, true, B.data_class, B.schema_head]);
    const down = createWorker({ query: () => () => Promise.reject(new Error('neon unavailable')), now: () => t });
    const d = await down.fetch(new Request(`${ORIGIN}/healthz`), env, ctx);
    assert.equal(d.status, 503);
    assert.deepEqual(await d.json(), { ok: false });
    t += 59_000;
    assert.equal((await w.fetch(new Request(`${ORIGIN}/healthz`), { ...env, DEPLOY_EPOCH: '999' }, ctx)).status, 200);  // cached
    t += 2_000;
    assert.equal((await w.fetch(new Request(`${ORIGIN}/healthz`), { ...env, DEPLOY_EPOCH: '999' }, ctx)).status, 503);
  });
});

describe('H-04 client registration (H-06 fault tests)', () => {
  test('at most 20 per UTC day, also under concurrency; a new UTC day starts again', async () => {
    await atClock('2031-03-04T23:59:58Z', async () => {
      await superQuery("INSERT INTO tfai_dcr_day (day, used) VALUES ('2031-03-04', 17) ON CONFLICT (day) DO UPDATE SET used = 17");
      const res = await Promise.all([0, 1, 2, 3, 4].map(() => req('/register', registration())));
      assert.deepEqual(res.map((r) => r.status).sort(), [201, 201, 201, 429, 429]);
      assert.equal(await dayUsed('2031-03-04'), 20);
      assert.equal((await req('/register', registration())).status, 429);
    });
    await atClock('2031-03-05T00:00:01Z', async () => {
      assert.equal((await req('/register', registration())).status, 201);
      assert.equal(await dayUsed('2031-03-05'), 1);
    });
    await superQuery("DELETE FROM tfai_dcr_day WHERE day IN ('2031-03-04', '2031-03-05')");
  });
  test('a KV failure after the reservation and an unavailable database give 503 and register nothing', async () => {
    await atClock('2031-04-01T12:00:00Z', async () => {
      env.OAUTH_KV.failPut = true;
      try {
        assert.equal((await req('/register', registration())).status, 503);
      } finally {
        env.OAUTH_KV.failPut = false;
      }
      assert.equal(await dayUsed('2031-04-01'), 1);  // the reservation stays counted
      const down = createWorker({ query: () => () => Promise.reject(new Error('neon unavailable')) });
      assert.equal((await down.fetch(new Request(`${ORIGIN}/register`, registration()), env, ctx)).status, 503);
      assert.equal(await dayUsed('2031-04-01'), 1);
    });
    await superQuery("DELETE FROM tfai_dcr_day WHERE day = '2031-04-01'");
  });
});

describe('H-05 identity binding', () => {
  test('an unbound Google account sees its own subject; after the Owner binds it, it signs in', async () => {
    const sub = `google-new-${crypto.randomUUID()}`;
    const first = await signIn({ sub, email: FX.unbound_email });
    assert.equal(first.status, 403);
    assert.ok(first.body.includes(sub), 'the subject is shown to its signer');
    await superQuery("SELECT tfai_op_identity_bind(jsonb_build_object('email', $1::text, 'subject_sha256', $2::text, "
      + "'bound_by', 'owner@synthetic.invalid'))", [FX.unbound_email, createHash('sha256').update(sub).digest('hex')]);
    assert.equal((await signIn({ sub, email: 'any-other@synthetic.invalid' })).status, 200);  // the subject is the key
  });
});

async function superQuery(text, params) {
  const c = new pg.Client({ connectionString: process.env.TFAI_WORKER_SUPER_DSN });
  await c.connect();
  try {
    return (await c.query(text, params)).rows;
  } finally {
    await c.end();
  }
}

// ---------------------------------------------------------------- H-2 I-5 §13 web approval application (D-06)
const COOKIE = '__Host-tfai_s';
const sameSite = { origin: ORIGIN, 'sec-fetch-site': 'same-origin' };

async function webSignIn(sub, { browser } = {}) {
  const begin = await req('/app/signin');
  assert.equal(begin.status, 303);
  // REV-022 H2I-B06: only the short-lived login-correlation cookie before sign-in, never a session cookie
  const [lc, ...more] = begin.headers.getSetCookie();
  assert.equal(more.length, 0);
  assert.match(lc, /^__Host-tfai_l=[A-Za-z0-9_-]{40,}; Path=\/; Secure; HttpOnly; SameSite=Lax; Max-Age=600$/);
  const login = lc.split(';')[0];
  const g = new URL(begin.headers.get('location'));
  assert.equal(g.origin + g.pathname, 'https://accounts.google.com/o/oauth2/v2/auth');
  assert.equal(g.searchParams.get('redirect_uri'), `${ORIGIN}/app/callback`);
  assert.equal(g.searchParams.get('code_challenge_method'), 'S256');
  assert.equal(g.searchParams.get('scope'), 'openid email');
  const code = `w-${sub}-${Math.random()}`;
  google.set(code, { iss: 'https://accounts.google.com', aud: env.GOOGLE_CLIENT_ID, exp: Math.floor(Date.now() / 1000) + 300,
    nonce: g.searchParams.get('nonce'), sub, email: 'web@synthetic.invalid', email_verified: true });
  const cb = await req(`/app/callback?${new URLSearchParams({ code, state: g.searchParams.get('state') })}`,
    { headers: { cookie: browser ?? login } });
  return { cb, state: g.searchParams.get('state'), code, login };
}

function hidden(html) {
  return Object.fromEntries([...html.matchAll(/<input type="hidden" name="([a-z0-9_]+)" value="([^"]*)">/g)].map((m) => [m[1], m[2]]));
}

describe('H-2 §13 web approval application', () => {
  let cookie;
  test('signed out: a sign-in link only, strict headers, no cookie', async () => {
    const r = await req('/app/');
    assert.equal(r.status, 200);
    assert.match(await r.text(), /href="\/app\/signin"/);
    assert.match(r.headers.get('content-security-policy'), /default-src 'self'; frame-ancestors 'none'; form-action 'self'/);
    assert.equal(r.headers.get('cache-control'), 'no-store');
    assert.equal(r.headers.getSetCookie().length, 0);
    assert.equal((await req('/app/decide', { method: 'POST', headers: sameSite })).status, 403);
  });
  test('sign-in: single-use state, PKCE, the session cookie only after sign-in', async () => {
    const { cb, state, code, login } = await webSignIn(FX.owner_sub);
    assert.equal(cb.status, 200);  // D2-02: a same-origin page, not a redirect in Google's cross-site chain
    const [set] = cb.headers.getSetCookie();
    assert.match(set, new RegExp(`^${COOKIE}=[A-Za-z0-9_-]{40,}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=28800$`));
    cookie = set.split(';')[0];
    const call = tokenCalls.at(-1);
    assert.equal(call.redirect_uri, `${ORIGIN}/app/callback`);
    assert.ok(call.code_verifier.length >= 43);
    const [, clear] = cb.headers.getSetCookie();
    assert.match(clear, /^__Host-tfai_l=; .*Max-Age=0$/, 'the login cookie is cleared after sign-in');
    const again = await req(`/app/callback?${new URLSearchParams({ code, state })}`, { headers: { cookie: login } });
    assert.equal(again.status, 403, 'the state is single use');
    assert.ok(again.headers.getSetCookie().every((c) => !c.startsWith(`${COOKIE}=`)), 'no session cookie');
    const sub = `google-web-unbound-${crypto.randomUUID()}`;
    const unbound = (await webSignIn(sub)).cb;
    assert.equal(unbound.status, 403);
    assert.ok((await unbound.text()).includes(sub), 'the subject is shown to its signer');
  });
  test('D2-02: sign-in ends on a same-origin page that opens /app/ itself, so the Strict session cookie is sent', async () => {
    const { cb } = await webSignIn(FX.owner_sub);
    assert.equal(cb.status, 200);
    assert.equal(cb.headers.get('location'), null, 'no redirect inside the navigation Google started');
    const body = await cb.text();
    assert.match(body, /<meta http-equiv="refresh" content="0;url=\/app\/">/);
    assert.match(body, /<a href="\/app\/">/);
    assert.match(cb.headers.get('content-security-policy'), /default-src 'self'; frame-ancestors 'none'; form-action 'self'/);
    assert.equal(cb.headers.get('cache-control'), 'no-store');
    const [set] = cb.headers.getSetCookie();
    assert.match(set, /; SameSite=Strict; /);
    const home = await (await req('/app/', { headers: { cookie: set.split(';')[0] } })).text();
    assert.ok(!home.includes('href="/app/signin"'), 'the follow-up same-site request is signed in');
  });
  test('D2-03: pages send Referrer-Policy same-origin (no-referrer makes a browser post Origin: null); null stays refused', async () => {
    const { cb } = await webSignIn(FX.owner_sub);
    const c = cb.headers.getSetCookie()[0].split(';')[0];
    for (const r of [await req('/app/'), cb, await req('/app/', { headers: { cookie: c } })]) {
      assert.equal(r.headers.get('referrer-policy'), 'same-origin');
    }
    const page = await (await req('/app/', { headers: { cookie: c } })).text();
    const csrf = page.match(/name="csrf" value="([^"]+)"/)?.[1];
    assert.ok(csrf, 'the signed-in page carries the sign-out form');
    const out = (headers) => req('/app/signout', { method: 'POST',
      headers: { cookie: c, ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ csrf }) });
    assert.equal((await out({ origin: 'null', 'sec-fetch-site': 'same-origin' })).status, 403, 'Origin null is still refused');
    assert.equal((await out(sameSite)).status, 303, 'the same-origin sign-out works');
  });
  test('OD-083: the style button sets the look for this browser and comes back to the page', async () => {
    const { cb } = await webSignIn(FX.owner_sub);
    const c = cb.headers.getSetCookie()[0].split(';')[0];
    const page = await (await req('/app/', { headers: { cookie: c } })).text();
    const csrf = page.match(/name="csrf" value="([^"]+)"/)[1];
    const pick = (look, back, fields = { csrf }, headers = sameSite) => req(`/app/look?back=${encodeURIComponent(back)}`, { method: 'POST',
      headers: { cookie: c, ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ ...fields, look }) });
    const r = await pick('3', `/app/c/${FX.company_id}/settings`);
    assert.deepEqual([r.status, new URL(r.headers.get('location'), ORIGIN).pathname], [303, `/app/c/${FX.company_id}/settings`]);
    const set = r.headers.getSetCookie()[0];
    assert.match(set, /^__Host-tfai_v=3; Path=\/; Secure; HttpOnly; SameSite=Lax; Max-Age=31536000$/);
    for (const cookies of [`${c}; ${set.split(';')[0]}`, set.split(';')[0]]) {
      assert.ok((await (await req('/app/', { headers: { cookie: cookies } })).text()).includes('/app/assets/look-3.css'), 'signed in or not');
    }
    assert.ok((await (await req('/app/', { headers: { cookie: `${c}; __Host-tfai_v="><b>` } })).text()).includes('/app/assets/look.css"'));
    for (const back of ['https://evil.example/', '//evil.example', '/app/../x', '/app/a?b=c&d=//e', '/token']) {
      assert.equal(new URL((await pick('2', back)).headers.get('location'), ORIGIN).href, `${ORIGIN}/app/`, back);
    }
    assert.deepEqual((await pick('9', '/app/')).headers.getSetCookie(), []);
    assert.equal((await pick('2', '/app/', { csrf: 'x' })).status, 403);
    assert.equal((await pick('2', '/app/', { csrf }, { origin: 'https://evil.example', 'sec-fetch-site': 'cross-site' })).status, 403);
  });
  test('OD-110: the language buttons set the language for this browser, signed in or not; nothing else accepts the change', async () => {
    const pick = (lang, back, headers = sameSite) => req(`/app/language?back=${encodeURIComponent(back)}`, { method: 'POST',
      headers: { ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ lang }) });
    const r = await pick('zh', `/app/c/${FX.company_id}/settings`);
    assert.deepEqual([r.status, new URL(r.headers.get('location'), ORIGIN).pathname], [303, `/app/c/${FX.company_id}/settings`]);
    const set = r.headers.getSetCookie()[0];
    assert.match(set, /^__Host-tfai_g=zh; Path=\/; Secure; HttpOnly; SameSite=Lax; Max-Age=31536000$/);
    const zh = set.split(';')[0];
    const out = await (await req('/app/', { headers: { cookie: zh } })).text();
    assert.ok(out.includes('<html lang="zh-Hans">') && out.includes('用 Google 登录') && !out.includes('Sign in with Google'), out);
    assert.ok((await (await req('/app/', { headers: { cookie: `${cookie}; ${zh}` } })).text()).includes('>首页<'), 'signed in');
    // without a choice the browser's language decides; the choice wins over it
    assert.ok((await (await req('/app/', { headers: { 'accept-language': 'zh-CN,zh;q=0.9' } })).text()).includes('<html lang="zh-Hans">'));
    assert.ok((await (await req('/app/', { headers: { 'accept-language': 'zh-CN', cookie: '__Host-tfai_g=en' } })).text()).includes('<html lang="en">'));
    assert.ok((await (await req('/app/', { headers: { cookie: '__Host-tfai_g="><b>' } })).text()).includes('<html lang="en">'));
    for (const back of ['https://evil.example/', '//evil.example', '/app/../x', '/token']) {
      assert.equal(new URL((await pick('zh', back)).headers.get('location'), ORIGIN).href, `${ORIGIN}/app/`, back);
    }
    assert.deepEqual((await pick('fr', '/app/')).headers.getSetCookie(), []);
    assert.equal((await pick('zh', '/app/', { origin: 'https://evil.example', 'sec-fetch-site': 'cross-site' })).status, 403);
  });
  test('OD-110: a question on Home is answered by rules from the records, and only from the form of the page', async () => {
    const home = await (await req(`/app/?company=${FX.company_id}`, { headers: { cookie } })).text();
    const csrf = home.match(/name="csrf" value="([^"]+)"/)[1];
    const ask = (fields, headers = sameSite) => req('/app/ask', { method: 'POST',
      headers: { cookie, ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ csrf, company_id: FX.company_id, ...fields }) });
    const safe = await (await ask({ ask: 'free', q: 'Do you pay or file anything?' })).text();
    assert.ok(safe.includes('Do you pay or file anything?'), safe);
    // a question no rule covers is handed over as words to copy; the text is shown as text
    const free = await (await ask({ ask: 'free', q: 'Why is <b>tax</b> so high?' })).text();
    assert.ok(free.includes('Why is &lt;b&gt;tax&lt;/b&gt; so high?') && !free.includes('<b>tax</b>') && free.includes('https://claude.ai/new'), free);
    assert.equal((await ask({ q: 'x', csrf: 'x' })).status, 403);
    assert.equal((await ask({ q: 'x' }, { origin: 'https://evil.example', 'sec-fetch-site': 'cross-site' })).status, 403);
    const other = await (await ask({ ask: 'free', q: 'What waits for me?', company_id: '00000000-0000-4000-8000-000000000000' })).text();
    assert.ok(!other.includes('name="company_id" value="00000000') && other.includes(`name="company_id" value="${FX.company_id}"`), 'only a company of the user');
  });
  test('H2I-B06: a callback in another browser (or without the login cookie) is refused', async () => {
    for (const browser of ['__Host-tfai_l=another-browser', 'unrelated=1']) {
      const { cb } = await webSignIn(FX.owner_sub, { browser });
      assert.equal(cb.status, 403);
      assert.ok(cb.headers.getSetCookie().every((c) => !c.startsWith(`${COOKIE}=`)), 'no session for the other browser');
    }
  });
  test('the Owner sees pending proposals as text and approves exactly the version shown', async () => {
    const [p1, p2] = FX.proposals;
    // OD-110: Home shows the first one with its buttons and leads to the other
    const list = await (await req(`/app/?company=${FX.company_id}&on=proposals`, { headers: { cookie } })).text();
    const shown = [p1, p2].filter((p) => list.includes(`name="proposal_id" value="${p}"`));
    const linked = [p1, p2].filter((p) => list.includes(`/app/p/${FX.company_id}/${p}`));
    assert.deepEqual([...shown, ...linked].sort(), [p1, p2].sort(), list);
    assert.equal(shown.length, 1);
    assert.ok(!list.includes('<b>Synthetic'));
    const page = await (await req(`/app/p/${FX.company_id}/${p1}`, { headers: { cookie } })).text();
    assert.ok(page.includes('&lt;b&gt;Synthetic&lt;/b&gt; chair &amp; &quot;desk&quot;'), page);
    assert.ok(!page.includes('<b>Synthetic'));
    const f = hidden(page);
    assert.deepEqual(Object.keys(f).sort(), ['company_id', 'content_sha256', 'csrf', 'lock_version', 'page_year', 'proposal_id', 'version_no']);
    const post = (fields, headers = sameSite, c = cookie) => req('/app/decide', { method: 'POST',
      headers: { cookie: c, ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(fields) });
    assert.equal((await post({ ...f, decision: 'APPROVE' }, { origin: 'https://evil.example', 'sec-fetch-site': 'cross-site' })).status, 403);
    assert.equal((await post({ ...f, decision: 'APPROVE' }, { origin: ORIGIN, 'sec-fetch-site': 'same-site' })).status, 403);
    assert.equal((await post({ ...f, csrf: 'x', decision: 'APPROVE' })).status, 403);
    assert.equal((await post({ ...f, decision: 'APPROVE' }, sameSite, `${COOKIE}=forged`)).status, 403);
    const stale = await post({ ...f, content_sha256: '0'.repeat(64), decision: 'APPROVE' });
    assert.equal(stale.status, 409, 'another content hash is not approved');
    const before = (await superQuery("SELECT coalesce(max(id), 0)::bigint AS n FROM tfai_audit_event"))[0].n;
    const done = await post({ ...f, decision: 'APPROVE' });
    assert.equal(done.status, 200);
    assert.match(await done.text(), /Approved: the decision is recorded\./);
    const ch = await superQuery("SELECT detail->>'channel' AS channel, detail->>'client_id' AS client FROM tfai_audit_event "
      + "WHERE action = 'CALL_CHANNEL' AND subject_ref = 'tool:proposal_decide' AND id > $1", [before]);
    assert.deepEqual(ch, [{ channel: 'APP', client: 'web-app' }]);
    assert.equal((await post({ ...f, decision: 'APPROVE' })).status, 409, 'a decided proposal is not decided again');
  });
  test('OPS-013: the link to the Daily Log comes from the installation, and only a link to a Google Doc is shown', async () => {
    const page = (c) => req('/app/status', { headers: c ? { cookie: c } : {} });
    assert.match(await (await page()).text(), /href="\/app\/signin\?to=%2Fapp%2Fstatus"/, 'signed out: the sign-in page only; it leads back to this address (R-224)');
    const id = 'S'.repeat(44);  // synthetic Doc identifier
    const docLink = `https://docs.google.com/document/d/${id}/edit`;
    const saved = env.DAILY_LOG_URL;
    try {
      delete env.DAILY_LOG_URL;
      const r = await page(cookie);
      assert.equal(r.status, 200);
      assert.equal(r.headers.get('cache-control'), 'no-store');
      let t = await r.text();
      assert.ok(!t.includes('Open the Daily Log'), t);
      assert.ok(!t.includes('docs.google.com'));
      for (const bad of [`http://docs.google.com/document/d/${id}`, `https://evil.example/document/d/${id}`,
        `https://docs.google.com/spreadsheets/d/${id}`, 'javascript:alert(1)', `https://u:p@docs.google.com/document/d/${id}`,
        `https://docs.google.com/document/d/${id}/"><script>`]) {
        env.DAILY_LOG_URL = bad;
        t = await (await page(cookie)).text();
        assert.ok(!t.includes('Open the Daily Log') && !t.includes('<script>'), bad);
      }
      env.DAILY_LOG_URL = docLink;
      t = await (await page(cookie)).text();
      assert.ok(t.includes(`<a class="button quiet" href="${docLink}" rel="noopener noreferrer" target="_blank">`) && t.includes('Open the Daily Log of the project</a>'), t);
    } finally {
      if (saved === undefined) delete env.DAILY_LOG_URL; else env.DAILY_LOG_URL = saved;
    }
    assert.match(await (await req('/app/', { headers: { cookie } })).text(), /href="\/app\/status[?"]/);
  });
  test('sign-out revokes the server-side session', async () => {
    const f = hidden(await (await req('/app/', { headers: { cookie } })).text());
    const out = await req('/app/signout', { method: 'POST', headers: { cookie, ...sameSite,
      'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ csrf: f.csrf }) });
    assert.equal(out.status, 303);
    assert.match(out.headers.getSetCookie()[0], /Max-Age=0/);
    assert.match(await (await req('/app/', { headers: { cookie } })).text(), /Sign in with Google/);
    const [, p2] = FX.proposals;
    assert.equal((await req(`/app/p/${FX.company_id}/${p2}`, { headers: { cookie } })).status, 200);  // the sign-in page
    assert.equal((await req('/app/decide', { method: 'POST', headers: { cookie, ...sameSite,
      'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ csrf: f.csrf, decision: 'APPROVE' }) })).status, 403);
  });
  test('an MCP write records channel MCP with the OAuth client id', async () => {
    const before = (await superQuery("SELECT coalesce(max(id), 0)::bigint AS n FROM tfai_audit_event"))[0].n;
    const r = await tool(owner, 'source_batch_open', { company_id: FX.company_id, batch_id: crypto.randomUUID() });
    assert.equal(r.structuredContent.ok, true);
    const ch = await superQuery("SELECT detail->>'channel' AS channel, detail->>'client_id' AS client FROM tfai_audit_event "
      + "WHERE action = 'CALL_CHANNEL' AND id > $1", [before]);
    assert.deepEqual(ch, [{ channel: 'MCP', client: clientId }]);
  });
});

// ---------------------------------------------------------------- WP-04 increment F (FU-16, FU-20; CLS-001)
// The Worker adds nothing to the WP-04 tools: the catalogue entry, the result and a refusal with its detail are the
// database's. A synthetic fiscal period FY2031 of the fixture company (inserted with foreign keys off, far from the
// fixture's own dates) carries the close checklist and one year status step.
const WP04_TOOLS = ['fiscal_period_list', 'intake_run_start', 'intake_run_status', 'intake_run_close', 'coverage_report',
  'expected_document_mark', 'knowledge_regenerate', 'knowledge_get', 'trial_balance_import', 'reference_register',
  'reference_link_record', 'reference_list', 'opening_baseline_evaluate', 'opening_baseline_get', 'close_checklist',
  'year_status_transition'];

describe('WP-04 tools through the Worker', () => {
  test('each WP-04 tool is listed as the database catalogue states it', async () => {
    const listed = new Map((await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => [t.name, t]));
    const rows = await superQuery('SELECT name, description, read_only FROM tfai_tool WHERE name = ANY($1)', [WP04_TOOLS]);
    assert.equal(rows.length, WP04_TOOLS.length);
    for (const r of rows) {
      const t = listed.get(r.name);
      assert.ok(t, r.name);
      assert.deepEqual([t.description, t.annotations.readOnlyHint], [r.description, r.read_only], r.name);
    }
  });
  test('the close checklist and a year status step pass through unchanged, a refusal with the items it names', async () => {
    const cid = FX.company_id;
    await superQuery(`BEGIN; SET LOCAL session_replication_role = replica;
      INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name)
      VALUES ('${cid}', 'FY2031-12-31', '2031-01-01', '2031-12-31', 'REGULAR', 'OPEN', 'REGULAR', 1, '2031'); COMMIT`);
    const at = { company_id: cid, period_date: '2031-06-15' };
    const chk = (await tool(owner, 'close_checklist', at)).structuredContent;
    assert.equal(chk.ok, true, JSON.stringify(chk));
    assert.deepEqual([chk.scope, chk.period.label, chk.year_status, chk.history], ['YEAR', 'FY2031-12-31', 'OPEN', []]);
    assert.match(chk.checklist_sha256, /^[0-9a-f]{64}$/);
    assert.deepEqual([chk.items[0].item, chk.items.at(-1).item], ['COVERAGE', 'HIGH_CRITICAL_EXCEPTIONS']);
    assert.deepEqual((await tool(owner, 'close_checklist', at)).structuredContent, chk);  // deterministic
    const month = (await tool(owner, 'close_checklist', { ...at, month: '2031-02' })).structuredContent;
    assert.deepEqual([month.scope, month.from, month.to], ['MONTH', '2031-02-01', '2031-02-28']);
    const bad = await tool(owner, 'close_checklist', { ...at, month: '2032-01' });
    assert.deepEqual([bad.isError, bad.structuredContent.code, bad.structuredContent.field], [true, 'E-INPUT', 'month']);
    const next = chk.transitions[0];
    assert.equal(next.to_state, 'INTAKE_COMPLETE');
    const step = await tool(owner, 'year_status_transition', { ...at, to_state: 'INTAKE_COMPLETE',
      checklist_sha256: chk.checklist_sha256 });
    // the fixture company's account has no FY2031 statement: the coverage blocks the step, and the refusal names it
    assert.equal(next.allowed, false);
    assert.equal(next.blocking[0].item, 'COVERAGE');
    assert.deepEqual([step.isError, step.structuredContent.code], [true, 'E-CLOSE-CHECKLIST']);
    assert.deepEqual(step.structuredContent.items, next.blocking);
    assert.equal((await tool(owner, 'close_checklist', at)).structuredContent.history.length, 0);  // nothing recorded
    const stale = await tool(owner, 'year_status_transition', { ...at, to_state: 'INTAKE_COMPLETE',
      checklist_sha256: '0'.repeat(64) });
    assert.deepEqual([stale.structuredContent.code, stale.structuredContent.field], ['E-CHECKLIST-CHANGED', 'checklist_sha256']);
    assert.equal((await tool(stranger, 'close_checklist', at)).isError, true);
  });
});

// ---------------------------------------------------------------- WP-05 increment G (BNK-006, BNK-010, AP-001)
// The Worker adds nothing to the WP-05 tools either: each is listed as the database catalogue states it, and a result
// or a refusal with its detail passes through unchanged.
const WP05_TOOLS = ['reconciliation_rules_set', 'reconciliation_rules_get', 'classification_rule_set',
  'classification_rules_get', 'line_classify', 'line_class_history', 'reconciliation_run', 'line_fx_record',
  'reconciliation_report', 'supplier_document_register', 'supplier_document_classify', 'supplier_document_propose',
  'supplier_document_get'];

describe('WP-05 tools through the Worker', () => {
  test('each WP-05 tool is listed as the database catalogue states it', async () => {
    const listed = new Map((await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => [t.name, t]));
    const rows = await superQuery('SELECT name, description, read_only FROM tfai_tool WHERE name = ANY($1)', [WP05_TOOLS]);
    assert.equal(rows.length, WP05_TOOLS.length);
    for (const r of rows) {
      const t = listed.get(r.name);
      assert.ok(t, r.name);
      assert.deepEqual([t.description, t.annotations.readOnlyHint], [r.description, r.read_only], r.name);
    }
  });
  test('the reconciliation rules and the supplier documents pass through unchanged, a refusal with its field', async () => {
    const cid = FX.company_id;
    const before = (await tool(owner, 'reconciliation_rules_get', { company_id: cid })).structuredContent;
    assert.equal(before.ok, true, JSON.stringify(before));
    const rules = { tolerances: { CAD: '0.01' }, materiality: '25.00' };
    const noReason = await tool(owner, 'reconciliation_rules_set', { company_id: cid, rules });
    assert.deepEqual([noReason.isError, noReason.structuredContent.code], [true, 'E-INPUT-REASON']);
    // R1B-REV-012: the rules are the user's decision; through the Worker (an AI host) the call awaits the user's
    // confirmation in the web app and changes nothing
    const set = (await tool(owner, 'reconciliation_rules_set', { company_id: cid, rules,
      reason: 'Synthetic Worker rules' })).structuredContent;
    assert.deepEqual([set.ok, set.outcome, set.tool, set.state, set.confirm_in],
      [true, 'AWAITING_USER_CONFIRMATION', 'reconciliation_rules_set', 'PENDING', 'the web app, view Decisions'],
      JSON.stringify(set));
    const after = (await tool(owner, 'reconciliation_rules_get', { company_id: cid })).structuredContent;
    assert.deepEqual(after, before);
    const docs = (await tool(owner, 'supplier_document_get', { company_id: cid })).structuredContent;
    assert.deepEqual([docs.ok, Array.isArray(docs.documents)], [true, true]);
    const missing = await tool(owner, 'supplier_document_get', { company_id: cid, document_id: crypto.randomUUID() });
    assert.deepEqual([missing.isError, missing.structuredContent.code], [true, 'E-NOT-FOUND']);
    const unknown = await tool(owner, 'supplier_document_register', { company_id: cid, record_id: crypto.randomUUID(),
      extra: 1 });
    assert.deepEqual([unknown.isError, unknown.structuredContent.code], [true, 'E-PARAM-UNKNOWN']);
    assert.equal((await tool(stranger, 'reconciliation_rules_get', { company_id: cid })).isError, true);
  });
});

const WP06_TOOLS = ['ledger_report_import', 'ledger_snapshot_status', 'coa_map_get', 'coa_gifi_set', 'ledger_compare',
  'ledger_change_request', 'ledger_change_list', 'cpa_adjustment_record', 'cpa_adjustment_list'];

describe('WP-06 tools through the Worker', () => {
  test('each WP-06 tool is listed as the database catalogue states it', async () => {
    const listed = new Map((await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => [t.name, t]));
    const rows = await superQuery('SELECT name, description, read_only FROM tfai_tool WHERE name = ANY($1)', [WP06_TOOLS]);
    assert.equal(rows.length, WP06_TOOLS.length);
    for (const r of rows) {
      const t = listed.get(r.name);
      assert.ok(t, r.name);
      assert.deepEqual([t.description, t.annotations.readOnlyHint], [r.description, r.read_only], r.name);
    }
  });
  test('the ledger status, map, requests and adjustments pass through unchanged, a refusal with its field', async () => {
    const cid = FX.company_id;
    const status = (await tool(owner, 'ledger_snapshot_status', { company_id: cid })).structuredContent;
    assert.deepEqual([status.ok, Array.isArray(status.kinds), Array.isArray(status.warnings)], [true, true, true]);
    const map = (await tool(owner, 'coa_map_get', { company_id: cid })).structuredContent;
    assert.equal(map.ok, true, JSON.stringify(map));
    assert.ok(['NO_CHART_OF_ACCOUNTS', 'MAPPED'].includes(map.state), map.state);
    const reqs = (await tool(owner, 'ledger_change_list', { company_id: cid })).structuredContent;
    assert.deepEqual([reqs.ok, Array.isArray(reqs.requests)], [true, true]);
    const adj = (await tool(owner, 'cpa_adjustment_list', { company_id: cid })).structuredContent;
    assert.deepEqual([adj.ok, Array.isArray(adj.adjustments)], [true, true]);
    const noReason = await tool(owner, 'ledger_change_request', { company_id: cid, action: 'CREATE',
      entry_date: '2026-03-05', lines: [] });
    assert.deepEqual([noReason.isError, noReason.structuredContent.code, noReason.structuredContent.field],
      [true, 'E-INPUT', 'reason']);
    const missing = await tool(owner, 'ledger_compare', { company_id: cid, new_snapshot_id: crypto.randomUUID() });
    assert.deepEqual([missing.isError, missing.structuredContent.code], [true, 'E-NOT-FOUND']);
    const unknown = await tool(owner, 'cpa_adjustment_record', { company_id: cid, record_id: crypto.randomUUID(),
      locator: 'aje_1', kind: 'BOOK', extra: 1 });
    assert.deepEqual([unknown.isError, unknown.structuredContent.code], [true, 'E-PARAM-UNKNOWN']);
    assert.equal((await tool(stranger, 'ledger_change_list', { company_id: cid })).isError, true);
  });
});

// ---------------------------------------------------------------- UL-023: lists and objects sent as JSON text
describe('UL-023 arguments sent as JSON text', () => {
  const answer = async (name, args) => (await tool(owner, name, { company_id: FX.company_id, ...args })).structuredContent;
  test('the database gives the same answer to the real form and to its JSON text, for every typed argument', async () => {
    const typed = (await rpc(owner, 'tools/list', {})).body.result.tools
      .map((t) => ({ ...t, kinds: Object.entries(t.inputSchema.properties).filter(([k, p]) => p.type !== 'string' && !['task_version', 'object_version'].includes(k)) }))
      .filter((t) => t.kinds.length);
    assert.equal(typed.length, 150);
    const sample = { array: [], object: {}, integer: 1, boolean: true };
    for (const t of typed) {
      const args = Object.fromEntries(t.kinds.map(([k, p]) => [k, sample[p.type]]));
      const text = Object.fromEntries(Object.entries(args).map(([k, v]) => [k, JSON.stringify(v)]));
      const [a, b] = [await answer(t.name, args), await answer(t.name, text)];
      assert.deepEqual([b.ok, b.code, b.field], [a.ok, a.code, a.field], t.name);
      assert.notEqual(a.code, 'E-PARAM-UNKNOWN', t.name);
    }
  });
  test('a reading with its list as text passes the check of the list; text that is no list is refused as before', async () => {
    const reading = { source_id: crypto.randomUUID(), copy_file_id: 'synthetic', host: 'claude', model: 'm-1',
      classification: { kind: 'BANK_STATEMENT', evidence: ['heading'] } };
    const item = { key: 'period_start', value: '2026-03-01', locator: { page: 1 } };
    const real = await answer('extraction_submit', { ...reading, values: [item] });
    assert.equal(real.code, 'E-NOT-FOUND', JSON.stringify(real));  // the list passed: the next check, the source, answers
    assert.deepEqual(await answer('extraction_submit', { ...reading, classification: JSON.stringify(reading.classification),
      values: JSON.stringify([item]) }), real);
    assert.equal((await answer('extraction_submit', { ...reading, values: '[{' })).code, 'E-INPUT-VALUES');
  });
  test('a settings version sent as text is stored as the same content as the real form', async () => {
    const st = await answer('settings_get', {});
    const content = structuredClone(FX.settings_content);
    content.accounts[0].account_id = st.accepted.content.accounts[0].account_id;
    const LATER = ['ledger/F-090', 'ledger/F-096', 'ledger/F-097', 'ledger/F-098'];
    const sent = (c, u) => answer('settings_submit', { base_version_no: st.current_version_no, content: c, unresolved: u });
    const text = await sent(JSON.stringify(content), JSON.stringify(LATER));
    assert.equal(text.ok, true, JSON.stringify(text));
    assert.equal(text.settings.state, 'PENDING_CONFIRMATION');
    assert.equal(text.settings.content.accounts[0]['F-060'], 'Chequing two');
    const again = await answer('settings_submit', { base_version_no: text.settings.version_no, content, unresolved: LATER });
    assert.deepEqual([again.ok, again.settings?.content_sha256], [true, text.settings.content_sha256], JSON.stringify(again));
  });
  test('a mapping and the reconciliation rules sent as text are taken', async () => {
    const m = await answer('mapping_create', { kind: 'STATEMENT', spec: JSON.stringify(FX.bank_map) });
    assert.equal(m.ok, true, JSON.stringify(m));
    const r = await answer('reconciliation_rules_set', { reason: 'Synthetic rules as text',
      rules: JSON.stringify({ tolerances: { CAD: '0.02' }, materiality: '25.00' }) });
    assert.deepEqual([r.ok, r.outcome], [true, 'AWAITING_USER_CONFIRMATION'], JSON.stringify(r));
  });
});
