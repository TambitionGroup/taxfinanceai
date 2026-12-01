// DEV-06E Worker tests (docs/design/TFAI_Worker_Design.md W-13): the Worker runs unchanged in Node against the
// real PostgreSQL 17 test database as tfai_app. KV is in memory (H-2: no object store); Google's token endpoint is faked;
// every other outbound request fails. Fixtures (synthetic accounts) come from tests/test_worker.py.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, before, describe, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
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
const worker = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows), fetch: fakeFetch });
const env = {
  OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret',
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

describe('W-01 MCP protocol', () => {
  test('initialize, ping, notifications and errors', async () => {
    const init = await rpc(owner, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } });
    assert.equal(init.body.result.protocolVersion, '2025-06-18');
    assert.deepEqual(init.body.result.capabilities, { tools: { listChanged: false } });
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
});

describe('W-05/W-06 tools', () => {
  test('the tool list is exactly the database catalogue (H-2: no Worker-mediated upload or download)', async () => {
    const names = (await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => t.name);
    const catalogue = (await superQuery('SELECT name FROM tfai_tool ORDER BY name')).map((r) => r.name);
    assert.deepEqual([...names].sort(), catalogue);
    for (const n of ['company_list', 'statement_import', 'source_batch_open', 'source_candidate']) assert.ok(names.includes(n), n);
    for (const n of ['source_register', 'source_download', 'source_upload_begin', 'source_upload_complete',
      'source_download_link', 'source_upload_authorize']) assert.ok(!names.includes(n), n);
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

async function superQuery(text, params) {
  const c = new pg.Client({ connectionString: process.env.TFAI_WORKER_SUPER_DSN });
  await c.connect();
  try {
    return (await c.query(text, params)).rows;
  } finally {
    await c.end();
  }
}
