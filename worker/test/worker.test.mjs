// DEV-06E Worker tests (docs/design/TFAI_Worker_Design.md W-13): the Worker runs unchanged in Node against the
// real PostgreSQL 17 test database as tfai_app. KV and R2 are in memory; Google's token endpoint is faked;
// every other outbound request fails. Fixtures (synthetic accounts) come from tests/test_worker.py.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, before, describe, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { GOOGLE_TOKEN } from '../src/google.js';
import { issueTicket, verifyTicket } from '../src/ticket.js';
import { FakeKV, FakeR2, guardNetwork, idToken } from './fakes.mjs';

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
  OAUTH_KV: new FakeKV(), BLOBS: new FakeR2(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', TICKET_SECRET: 'synthetic-ticket-secret-0123456789abcdef',
  R2_ACCESS_KEY_ID: 'AKIASYNTHETIC', R2_SECRET_ACCESS_KEY: 'synthetic-r2-secret', R2_ACCOUNT_ID: 'acct0', R2_BUCKET: 'tfai-blobs',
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
  test('the tool list is the database catalogue without the mediated tools, plus the Worker tools', async () => {
    const names = (await rpc(owner, 'tools/list', {})).body.result.tools.map((t) => t.name);
    for (const n of ['company_list', 'statement_import', 'source_upload_begin', 'source_upload_complete', 'source_download_link']) {
      assert.ok(names.includes(n), n);
    }
    assert.ok(!names.includes('source_register') && !names.includes('source_download'));
  });
  test('a database tool runs with the grant identity; credentials in arguments and mediated tools are refused', async () => {
    const r = await tool(owner, 'company_list', {});
    assert.equal(r.isError, false);
    assert.ok(r.structuredContent.companies.some((c) => c.company_id === FX.company_id), JSON.stringify(r.structuredContent));
    assert.equal((await tool(stranger, 'company_list', {})).structuredContent.companies.length, 0);
    for (const args of [{ user_id: FX.owner_user_id }, { connection_id: FX.company_id }, { cred: {} }]) {
      assert.equal((await tool(stranger, 'company_list', args)).structuredContent.code, 'E-INPUT-CRED');
    }
    for (const n of ['source_register', 'source_download']) {
      const x = await tool(owner, n, { company_id: FX.company_id, sha256: '0'.repeat(64), size_bytes: 1 });
      assert.equal(x.structuredContent.code, 'E-TOOL-UNKNOWN');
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

function stagingKeyOf(uploadUrl) {
  const u = new URL(uploadUrl);
  assert.equal(u.host, `${env.R2_ACCOUNT_ID}.r2.cloudflarestorage.com`);
  assert.ok(u.searchParams.get('X-Amz-Signature'));
  return decodeURIComponent(u.pathname.replace(`/${env.R2_BUCKET}/`, ''));
}

async function upload(token, bytes, { filename = 'stmt.csv', media = 'text/csv', kind, text, company = FX.company_id } = {}) {
  const begin = (await tool(token, 'source_upload_begin', { company_id: company, filename, media_type: media, kind })).structuredContent;
  if (!begin.ok) return { begin };
  const key = stagingKeyOf(begin.upload_url);
  if (bytes) env.BLOBS.clientPut(key, bytes);
  const done = (await tool(token, 'source_upload_complete', { company_id: company, ticket: begin.ticket, text })).structuredContent;
  return { begin, key, done };
}

describe('W-07…W-10 uploads and downloads', () => {
  const csv = Buffer.from(`﻿date,description,amount,ref\r\n2026-05-02,Synthetic coffee ${Date.now()},-4.50,\r\n`);
  let registered;
  test('the Worker hashes the stored bytes, stores them content-addressed and registers them', async () => {
    const { begin, key, done } = await upload(owner, csv);
    assert.equal(begin.method, 'PUT');
    assert.ok(key.startsWith(`staging/${FX.company_id}/`));
    assert.equal(new URL(begin.upload_url).searchParams.get('X-Amz-Expires'), '900');
    assert.equal(done.ok, true, JSON.stringify(done));
    const sha = createHash('sha256').update(csv).digest('hex');
    const row = (await superQuery('SELECT blob_sha256, kind, processing_state, extracted_text_sha256 FROM tfai_source_record WHERE id = $1',
      [done.source_id]))[0];
    assert.deepEqual(row, { blob_sha256: sha, kind: 'STATEMENT_CSV', processing_state: 'EXTRACTED', extracted_text_sha256: sha });
    assert.ok(env.BLOBS.m.has(`${FX.company_id}/${sha.slice(0, 2)}/${sha}`));
    assert.ok(!env.BLOBS.m.has(key));  // staging removed
    registered = { id: done.source_id, sha };
  });
  test('a ticket works once, for its own user and company only, and cannot be altered', async () => {
    const b = (await tool(owner, 'source_upload_begin', { company_id: FX.company_id, filename: 'a.csv', media_type: 'text/csv' })).structuredContent;
    env.BLOBS.clientPut(stagingKeyOf(b.upload_url), Buffer.from('date,description,amount,ref\n'));
    const [p, s] = b.ticket.split('.');
    const forged = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(p, 'base64url')), c: FX.other_company_id })).toString('base64url');
    for (const [who, company, ticket] of [[stranger, FX.company_id, b.ticket], [owner, FX.other_company_id, b.ticket],
      [owner, FX.company_id, `${forged}.${s}`], [owner, FX.company_id, 'x.y'], [owner, 'not-a-uuid', b.ticket]]) {
      const r = (await tool(who, 'source_upload_complete', { company_id: company, ticket })).structuredContent;
      assert.equal(r.code, 'E-TICKET');
    }
    assert.equal((await tool(owner, 'source_upload_complete', { company_id: FX.company_id, ticket: b.ticket })).structuredContent.ok, true);
    assert.equal((await tool(owner, 'source_upload_complete', { company_id: FX.company_id, ticket: b.ticket })).structuredContent.code,
      'E-UPLOAD-MISSING');  // replay: the staging object is gone
    const old = await issueTicket(env.TICKET_SECRET, { c: FX.company_id, u: FX.owner_user_id, k: 'k' }, Date.now() - 16 * 60 * 1000);
    assert.equal(await verifyTicket(env.TICKET_SECRET, old.ticket, { userId: FX.owner_user_id, companyId: FX.company_id }), null);
  });
  test('a non-member cannot begin an upload, and the refusal is the database one', async () => {
    assert.equal((await upload(stranger, csv)).begin.code, 'E-NOT-FOUND');
  });
  test('missing, empty and oversized objects, client text for CSV and invalid UTF-8 are refused', async () => {
    assert.equal((await upload(owner, null)).done.code, 'E-UPLOAD-MISSING');
    assert.equal((await upload(owner, Buffer.alloc(0))).done.code, 'E-FMT-SIZE');
    assert.equal((await upload(owner, Buffer.alloc(20 * 1024 * 1024 + 1, 0x41))).done.code, 'E-FMT-SIZE');
    assert.equal((await upload(owner, csv, { text: 'date,amount\n2026-05-02,-0.45\n' })).done.code, 'E-INPUT-TEXT');
    assert.equal((await upload(owner, Buffer.from([0x66, 0xff, 0xfe, 0x0a]), { media: 'text/plain' })).done.code, 'E-TEXT-ENCODING');
  });
  test('an existing object under the content key with other bytes is never overwritten', async () => {
    const bytes = Buffer.from(`Synthetic note ${Date.now()}\n`);
    const sha = createHash('sha256').update(bytes).digest('hex');
    const finalKey = `${FX.company_id}/${sha.slice(0, 2)}/${sha}`;
    env.BLOBS.clientPut(finalKey, Buffer.from('short'));
    assert.equal((await upload(owner, bytes, { filename: 'n.txt', media: 'text/plain' })).done.code, 'E-BLOB-INTEGRITY');
    assert.equal(Buffer.from(env.BLOBS.m.get(finalKey)).toString(), 'short');
  });
  test('a PDF carries client text as evidence only; the hash is still the Worker\'s', async () => {
    const pdf = Buffer.from(`%PDF-1.4 synthetic ${Date.now()}`);
    const { done } = await upload(owner, pdf, { filename: 'r.pdf', media: 'application/pdf', text: 'Receipt 120.00 CAD' });
    assert.equal(done.ok, true, JSON.stringify(done));
    const row = (await superQuery('SELECT blob_sha256, kind FROM tfai_source_record WHERE id = $1', [done.source_id]))[0];
    assert.deepEqual(row, { blob_sha256: createHash('sha256').update(pdf).digest('hex'), kind: 'DOCUMENT' });
  });
  test('a download link is short-lived, object-specific and only for members', async () => {
    const r = (await tool(owner, 'source_download_link', { company_id: FX.company_id, source_id: registered.id })).structuredContent;
    assert.equal(r.ok, true);
    const u = new URL(r.url);
    assert.equal(u.searchParams.get('X-Amz-Expires'), '300');
    assert.ok(u.pathname.endsWith(`/${registered.sha}`));
    assert.match(u.searchParams.get('response-content-disposition'), /^attachment;/);
    assert.equal((await tool(stranger, 'source_download_link', { company_id: FX.company_id, source_id: registered.id })).structuredContent.code,
      'E-NOT-FOUND');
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
