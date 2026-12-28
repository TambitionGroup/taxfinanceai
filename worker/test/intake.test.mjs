// WP-02 increment B: the Worker's part of on-demand intake (worker/src/intake.js, backup.js, web.js, inbox_view.js,
// tools.js; FSD 1.0 FU-1 step 3, FU-2 step 1 and "Status"). The Worker runs unchanged in Node. The agent channel and
// the wake-up use an isolated PostgreSQL 17 test database reached as the tfai_backup login, set up by
// tests/test_wp02_worker.py: one registered automation agent bound to two synthetic companies A and B, each with an open
// intake request. Agent requests are signed here with node:crypto exactly as K4 signs them (FU-1), and the wake-up body
// is verified here as K4 verifies it. The web application's own database is a fake (the Inbox page is the subject);
// Google is a recording fake behind the Worker's egress allowlist. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { untranslated } from './chinese.mjs';
import { inboxPage } from '../src/files_view.js';
import { INTAKE_TOOLS, deskWakeOf, WEBAPP_RE, sendWake, wakeRequestOf } from '../src/intake.js';
import { callTool } from '../src/tools.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP02_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const SENTINEL = 'postgresql://tfai_backup:synthetic-backup-secret@backup.invalid/tfai';
const URL_A = FX.webapp_url;  // a synthetic Apps Script web-app URL
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.backup_dsn, max: 2 });
after(() => pool.end());
async function backupQuery(text, params) {
  return (await pool.query(text, params)).rows;
}

// the recording Google fake (behind guardedFetch): the next answer's status is set per test
const sent = [];
let answer = 302;
async function google(input, init = {}) {
  sent.push({ url: String(typeof input === 'string' || input instanceof URL ? input : input.url), init });
  return new Response(null, { status: answer, headers: answer === 302 ? { location: 'https://script.example.test/r' } : {} });
}

// the web application's database: a fake session and the tool answers of each test
const TOKEN = randomBytes(32).toString('base64url');
const hexOf = (s) => createHash('sha256').update(s, 'utf8').digest('hex');
const CSRF = hexOf(`csrf:${TOKEN}`);
const appCalls = [];
let toolAnswer = () => ({ ok: false, code: 'E-UNKNOWN-TOOL' });
function answerOf(tool, input) {
  appCalls.push({ tool, input });
  if (tool === 'company_list') {
    return { ok: true, companies: [{ company_id: FX.a.cid, role: 'OWNER', legal_name: 'CO-A <Synthetic>' },
      { company_id: FX.b.cid, role: 'OWNER', legal_name: 'CO-B Synthetic' }] };
  }
  // the menu's counts, on every page of a company
  const quiet = { extraction_get: { ok: true, records: [] }, exception_list: { ok: true, exceptions: [] },
    decision_list: { ok: true, decisions: [] }, todo_list: { ok: true, todos: [] } }[tool];
  return tool === 'inbox_list' ? LIST : quiet ?? toolAnswer(tool, input);
}
let requests = 0;  // to the web application's database
async function appQuery(text, params) {
  requests += 1;
  if (text.includes('tfai_web_session_get')) return [{ r: { ok: true, csrf_sha256: hexOf(CSRF) } }];
  if (text.includes('tfai_web_call')) return [{ r: answerOf(params[2], JSON.parse(params[3])) }];
  if (text.includes('tfai_web_page')) {
    // one request for one page: the companies, then the reads of the page for the company that is the user's
    const p = JSON.parse(params[2]);
    const { companies } = answerOf('company_list', {});
    const company = companies.find((c) => c.company_id === p.company);
    return [{ r: { ok: true, companies, ...(company ? { company } : {}), client: false, years: [], all: false,
      results: company ? p.reads.map(({ name, tool, input }) => ({ name, tool, input: { ...input, company_id: company.company_id },
        result: answerOf(tool, { ...input, company_id: company.company_id }) })) : [] } }];
  }
  throw new Error(`unexpected application statement: ${text.slice(0, 60)}`);
}

const worker = createWorker({ query: () => appQuery, backupQuery: (e) => (e.BACKUP_DATABASE_URL ? backupQuery : null),
  fetch: google });
const B = FX.binding ?? {};
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, BACKUP_DATABASE_URL: SENTINEL };
const binding = { instance_uid: String(B.instance_uid), contract_digest: String(B.contract_digest),
  schema_head_min: Number(B.schema_head), schema_head_max: Number(B.schema_head), deploy_epoch: Number(B.deploy_epoch),
  data_class: String(B.data_class) };
const pending = [];
const ctx = { waitUntil(p) { pending.push(p); }, passThroughOnException() {} };
async function settled() {
  const out = await Promise.all(pending.splice(0));
  return out.filter((x) => x !== 'NOTHING');  // the exchange rates (R-187): none is missing here; they have their own tests
}

const m = /^TFAI-AGENT-1\.([0-9a-f-]{36})\.([A-Za-z0-9_-]{43})$/.exec(FX.code ?? '');
const AGENT = { id: m?.[1], key: Buffer.from(m?.[2] ?? '', 'base64url') };

// FU-1: string_to_sign = "TFAI-AGENT-1\n" + method + "\n" + agent_id + "\n" + company + "\n" + ts + "\n" + nonce +
// "\n" + hex(SHA-256(body bytes)); sig = hex(HMAC-SHA256(key, UTF-8(string_to_sign)))
async function agent(tool, body, o = {}) {
  const bytes = Buffer.from(JSON.stringify(body), 'utf8');
  const ts = String(Math.floor(Date.now() / 1000));
  const nonce = randomBytes(16).toString('hex');
  const company = o.company ?? '-';
  const sts = ['TFAI-AGENT-1', tool, AGENT.id, company, ts, nonce, createHash('sha256').update(bytes).digest('hex')]
    .join('\n');
  const headers = { 'content-type': 'application/json', 'x-tfai-agent-id': AGENT.id, 'x-tfai-company': o.header ?? company,
    'x-tfai-timestamp': ts, 'x-tfai-nonce': nonce,
    'x-tfai-signature': createHmac('sha256', AGENT.key).update(sts, 'utf8').digest('hex') };
  const res = await worker.fetch(new Request(`${ORIGIN}/agent/v1/${o.path ?? tool}`, { method: o.method ?? 'POST',
    headers, body: (o.method ?? 'POST') === 'GET' ? undefined : bytes }), env, ctx);
  return { status: res.status, body: await res.json() };
}

// the files of the Inbox as K3 lists them (inbox_list): none here, the page of the files is tested in clients.test.mjs
const LIST = { ok: true, files: [], total: 0, years: [], folders: [], folder_id: null, counts: { WAITING: 0, ACCEPTED: 0, REJECTED: 0, TO_COPY: 0 } };
const inboxHtml = (s, csrf, cid) => inboxPage(s, LIST, csrf, cid, {});

const page = (path) => worker.fetch(new Request(`${ORIGIN}${path}`, { headers: { cookie: `__Host-tfai_s=${TOKEN}` } }),
  env, ctx);
const post = (path, fields, headers = {}) => worker.fetch(new Request(`${ORIGIN}${path}`, { method: 'POST',
  headers: { cookie: `__Host-tfai_s=${TOKEN}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin',
    'content-type': 'application/x-www-form-urlencoded', ...headers },
  body: new URLSearchParams({ csrf: CSRF, ...fields }).toString() }), env, ctx);

function status(cid, request, over = {}) {
  return { ok: true, binding: { agent_id: AGENT.id, bound_at: '2026-12-18T15:00:00Z', webapp_registered: true },
    roots: { INBOX: { folder_id: 'synthInboxFolder01', version: 1 } }, root_requests: [],
    request: { request_id: request, scope: 'INBOX', state: 'REQUESTED', requested_at: '2026-12-18T15:00:00Z',
      run_count: 0, files_seen: 1, files_done: 0, files_failed: 0, process_now: false,
      items: [{ file_id: 'synthFile0001', name: '<img src=x onerror=alert(1)>.pdf', kind: 'FILE', step: 'LISTED',
        state: 'PENDING' }],
      capabilities: { registration: 'DELIVERED', extraction: 'INCOMPLETE_CAPABILITY_NOT_DELIVERED',
        proposal: 'INCOMPLETE_CAPABILITY_NOT_DELIVERED' } },
    reports: [], wake_due: true, ...over };
}

test('the agent channel: the intake tools reach K3 on the backup login; others are refused before it', async () => {
  assert.deepEqual(INTAKE_TOOLS, ['agent_roots', 'agent_run_requests', 'agent_intake_progress', 'agent_source_register',
    'agent_native_export_record', 'agent_native_source_register', 'agent_report_exception', 'agent_parse_source',
    'agent_derived_register', 'agent_container_close', 'agent_setup', 'agent_desk_next', 'agent_desk_ack', 'agent_mail']);
  for (const path of ['agent_intake', 'tfai_bk.agent_intake', 'agent_roots/x', 'intake_request']) {
    assert.deepEqual((await agent('agent_roots', {}, { path })).body, { ok: false, code: 'E-AGENT-TOOL' }, path);
  }
  assert.equal((await agent('agent_run_requests', {}, { method: 'GET' })).status, 405);
  // before the web app is registered, a wake-up is not due: K3 asks for Process now, and nothing is sent
  assert.equal(await sendWake(backupQuery, binding, FX.a.req, google), 'NOT_DUE');
  assert.deepEqual(sent, []);
  // the agent registers its web app (installation scope); a URL that is not an Apps Script web app is refused in K3
  const bad = await agent('agent_roots', { webapp_url: 'https://example.invalid/macros/s/AKfycbSynthetic000/exec' });
  assert.deepEqual([bad.status, bad.body.code], [409, 'E-AGENT-WEBAPP-URL']);
  const good = await agent('agent_roots', { webapp_url: URL_A });
  assert.equal(good.status, 200, JSON.stringify(good.body));
  assert.ok(good.body.ok && good.body.result.webapp_url_registered === true, JSON.stringify(good.body));
  assert.deepEqual(new Set(good.body.result.companies.map((c) => c.company_id)), new Set([FX.a.cid, FX.b.cid]));
});

test('the Inbox view: status from intake_status, untrusted names escaped, buttons and hidden fields only', async () => {
  toolAnswer = (tool, input) => {
    assert.deepEqual([tool, input], ['intake_status', { company_id: FX.a.cid }]);
    return status(FX.a.cid, FX.a.req);
  };
  answer = 302;
  requests = 0;
  const res = await page(`/app/c/${FX.a.cid}/inbox`);
  assert.equal(requests, 1, 'everything the page shows comes with one request (R-030)');
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  const html = await res.text();
  assert.ok(html.includes('CO-A &lt;Synthetic&gt;') && html.includes('&lt;img src=x onerror=alert(1)&gt;.pdf'));
  assert.ok(!html.includes('<img src=x'));
  assert.ok(html.includes('Not connected yet') && html.includes('action="/app/inbox/folder"'));
  const inputs = [...html.slice(html.indexOf('<div class="body">')).matchAll(/<input ([^>]*)>/g)].map((x) => x[1]);
  assert.ok(inputs.length > 0 && inputs.filter((i) => !/^type="hidden" /.test(i)).join() === inputs.find((i) => i.includes('id="inbox-link"')), inputs.join('\n'));
  assert.ok(html.includes('action="/app/intake/cancel"') && !html.includes('action="/app/intake/request"'));
  assert.ok(!html.includes('/app/intake/bind'));  // already bound
  // another company's page or a page of a company the user does not own: not found, no intake call
  const before = appCalls.length;
  assert.equal((await page('/app/c/00000000-0000-4000-8000-000000000000/inbox')).status, 404);
  assert.ok(appCalls.slice(before).every((c) => c.tool === 'company_list'));
});

test('FU-2 step 1: the view that finds the request due wakes the agent with a body signed by the agent key', async () => {
  const [outcome] = await settled();
  assert.equal(outcome, 'SENT');
  assert.equal(sent.length, 1);
  const { url, init } = sent[0];
  assert.equal(url, URL_A);
  assert.ok(WEBAPP_RE.test(url));
  assert.deepEqual([init.method, init.redirect, init.headers['content-type']], ['POST', 'manual', 'application/json']);
  const body = JSON.parse(init.body);
  assert.deepEqual(Object.keys(body).sort(), ['agent_id', 'nonce', 'sig', 'ts']);  // no file data, no instruction
  assert.equal(body.agent_id, AGENT.id);
  assert.ok(Math.abs(Number(body.ts) - Date.now() / 1000) < 120 && /^[0-9a-f]{32}$/.test(body.nonce));
  // K4's check: hex(HMAC-SHA256(agent key, "TFAI-WAKE-1\n" + agent_id + "\n" + ts + "\n" + nonce))
  const expect = createHmac('sha256', AGENT.key).update(['TFAI-WAKE-1', body.agent_id, body.ts, body.nonce].join('\n'),
    'utf8').digest('hex');
  assert.equal(body.sig, expect);
  const forged = createHmac('sha256', Buffer.alloc(32, 7)).update(['TFAI-WAKE-1', body.agent_id, body.ts, body.nonce]
    .join('\n'), 'utf8').digest('hex');
  assert.notEqual(body.sig, forged);
  // within five minutes the same view sends nothing (K3 decides)
  await page(`/app/c/${FX.a.cid}/inbox`);
  assert.deepEqual(await settled(), ['NOT_DUE']);
  assert.equal(sent.length, 1);
});

test('Process Inbox: intake_request with entry PROCESS_INBOX, then a wake-up whose failure is recorded', async () => {
  toolAnswer = (tool, input) => {
    if (tool === 'intake_status') return status(FX.b.cid, FX.b.req, { wake_due: false });  // the page after the button
    assert.deepEqual([tool, input], ['intake_request', { company_id: FX.b.cid, entry: 'PROCESS_INBOX' }]);
    return { ok: true, request_id: FX.b.req, state: 'REQUESTED', scope: 'INBOX', coalesced: false, wake_due: true };
  };
  answer = 500;
  // a cross-site form and a form without the session's token are refused before any tool call
  const before = appCalls.length;
  assert.equal((await post('/app/intake/request', { company_id: FX.b.cid }, { origin: 'https://evil.example' })).status,
    403);
  assert.equal((await post('/app/intake/request', { company_id: FX.b.cid, csrf: 'x' })).status, 403);
  assert.equal(appCalls.length, before);
  const res = await post('/app/intake/request', { company_id: FX.b.cid });
  assert.equal(res.status, 200);
  assert.ok((await res.text()).includes('The Inbox is being processed.'));
  assert.deepEqual(await settled(), ['FAILED']);
  assert.equal(sent.length, 2);
  assert.equal(sent[1].url, URL_A);
  // a refused request wakes nothing
  toolAnswer = (tool) => (tool === 'intake_status' ? status(FX.b.cid, FX.b.req, { wake_due: false })
    : { ok: false, code: 'E-INTAKE-NO-AGENT' });
  const refused = await post('/app/intake/request', { company_id: FX.b.cid });
  assert.equal(refused.status, 409);
  assert.ok((await refused.text()).includes('no automation agent is connected to this company yet'));
  assert.deepEqual(await settled(), []);
});

test('Cancel and Bind are the web tools intake_cancel and agent_bind (no agent id), nothing else', async () => {
  const seen = [];
  toolAnswer = (tool, input) => {
    if (tool === 'intake_status') return status(input.company_id, FX.a.req, { wake_due: false });
    seen.push([tool, input]);
    return tool === 'intake_cancel' ? { ok: true, request_id: input.request_id, state: 'CANCELLED' }
      : { ok: true, binding_id: 1, agent_id: AGENT.id, state: 'BOUND' };
  };
  assert.equal((await post('/app/intake/cancel', { company_id: FX.a.cid, request_id: FX.a.req })).status, 200);
  assert.equal((await post('/app/intake/bind', { company_id: FX.a.cid, agent_id: 'ignored' })).status, 200);
  assert.deepEqual(seen, [['intake_cancel', { company_id: FX.a.cid, request_id: FX.a.req }],
    ['agent_bind', { company_id: FX.a.cid }]]);
  assert.deepEqual(await settled(), ['FAILED', 'NOT_DUE']);  // no intake wake-up; one for the log lines in ten minutes (WP-12)
});

test('Set up this company is one web tool with the user\'s choice; it wakes the agent only when a set-up is open', async () => {
  const seen = [];
  let answer = { ok: true, request_id: FX.a.req, state: 'REQUESTED', coalesced: false };
  toolAnswer = (tool, input) => {
    if (tool === 'intake_status') return status(input.company_id, FX.a.req, { wake_due: false });
    seen.push([tool, input]);
    return answer;
  };
  const at = { company_id: FX.a.cid };
  assert.equal((await post('/app/intake/setup', { ...at, other: 'ignored' })).status, 200);
  assert.equal((await settled()).length, 1);  // one signed wake-up
  answer = { ok: true, state: 'READY', coalesced: false };
  await post('/app/intake/setup', { ...at, folder_id: 'synthFolder0001' });
  await post('/app/intake/setup', { ...at, new_folders: 'true' });
  assert.deepEqual(await settled(), ['NOT_DUE', 'NOT_DUE']);  // no intake wake-up; the log was asked for already
  assert.deepEqual(seen, [['company_setup_request', at], ['company_setup_request', { ...at, folder_id: 'synthFolder0001' }],
    ['company_setup_request', { ...at, new_folders: true }]]);
});

test('a run: a company-scope intake tool needs the company header equal to the body; progress is recorded in K3', async () => {
  const body = { company_id: FX.a.cid, request_id: FX.a.req, run_state: 'RUNNING',
    items: [{ file_id: 'synthFile0001', revision: 'r1', name: 'Synthetic statement.pdf', step: 'LISTED' }] };
  const wrong = await agent('agent_intake_progress', body, { company: FX.b.cid });
  assert.equal(wrong.body.ok, false);
  assert.ok(String(wrong.body.code).startsWith('E-AGENT-'), JSON.stringify(wrong.body));
  // the agent's run takes both open requests (installation scope), then reports its listing for A
  const runs = await agent('agent_run_requests', {});
  assert.equal(runs.status, 200, JSON.stringify(runs.body));
  assert.deepEqual(new Set(runs.body.result.requests.map((r) => r.request_id)), new Set([FX.a.req, FX.b.req]));
  const res = await agent('agent_intake_progress', body, { company: FX.a.cid });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.deepEqual(res.body.result.items, [{ file_id: 'synthFile0001', revision: 'r1', state: 'HELD' }]);
});

test('the Worker fetches only an Apps Script web-app URL, follows no redirect and never throws', async () => {
  const calls = [];
  const fake = (due) => async (text, params) => {
    calls.push(params);
    return [{ r: params[2] === null ? { ok: true, result: due } : { ok: true } }];
  };
  const recorded = [];
  const f = async (u) => {
    recorded.push(u);
    return new Response(null, { status: 200 });
  };
  for (const url of ['https://example.invalid/macros/s/AKfycbSynthetic000/exec', 'http://script.google.com/macros/s/x/exec',
    'https://script.google.com.example.test/macros/s/AKfycbSynthetic000/exec',
    'https://script.google.com/macros/s/AKfycbSynthetic000/exec?x=1']) {
    calls.length = 0;
    assert.equal(await sendWake(fake({ due: true, url, body: {} }), binding, FX.a.req, f), 'FAILED', url);
    assert.equal(calls[1][2], 'FAILED');
  }
  assert.deepEqual(recorded, []);
  assert.equal(await sendWake(fake({ due: false }), binding, FX.a.req, f), 'NOT_DUE');
  assert.equal(await sendWake(async () => { throw new Error('down'); }, binding, FX.a.req, f), 'UNAVAILABLE');
  const thrower = async () => { throw new Error('unreachable'); };
  assert.equal(await sendWake(fake({ due: true, url: URL_A, body: {} }), binding, FX.a.req, thrower), 'FAILED');
});

test('WP-12: a tool that writes asks for the desk wake-up once, a reading or refused one does not', async () => {
  for (const t of ['log_add', 'requirement_add', 'output_request', 'statement_import', 'settings_submit', 'year_status_transition']) {
    assert.equal(deskWakeOf(t, { ok: true }), true, t);
    assert.equal(deskWakeOf(t, { ok: false }), false, t);
  }
  for (const t of ['log_list', 'output_list', 'requirement_list', 'source_get', 'intake_status', 'figure_trace', 'worklist', 'checklist_ontario']) {
    assert.equal(deskWakeOf(t, { ok: true }), false, t);
  }
  const asked = [];
  const query = async (text, params) => { asked.push([/desk_wake|intake_wake/.exec(text)[0], params.length]); return [{ r: { ok: true, result: { due: false } } }]; };
  assert.equal(await sendWake(query, binding, null, google), 'NOT_DUE');
  assert.equal(await sendWake(query, binding, FX.a.req, google), 'NOT_DUE');
  assert.deepEqual(asked, [['desk_wake', 2], ['intake_wake', 3]]);
});

test('the MCP tools: intake_request, or intake_status when due, wakes after the answer; nothing else does', async () => {
  const id = FX.a.req;
  assert.equal(wakeRequestOf('intake_request', { ok: true, request_id: id }), id);
  assert.equal(wakeRequestOf('intake_status', { ok: true, wake_due: true, request: { request_id: id } }), id);
  assert.equal(wakeRequestOf('intake_status', { ok: true, wake_due: false, request: { request_id: id } }), null);
  assert.equal(wakeRequestOf('intake_request', { ok: false, code: 'E-INTAKE-NO-AGENT' }), null);
  assert.equal(wakeRequestOf('intake_cancel', { ok: true, request_id: id }), null);
  assert.equal(wakeRequestOf('intake_request', { ok: true, request_id: 'not-a-uuid' }), null);
  const woken = [];
  const db = { call: async (tool) => (tool === 'intake_request' ? { ok: true, request_id: id }
    : { ok: true, request_id: id, state: 'CANCELLED' }) };
  for (const tool of ['intake_request', 'intake_cancel']) {
    await callTool(tool, { company_id: FX.a.cid }, { db, cred: {}, wake: (x) => woken.push([tool, x]) });
  }
  assert.deepEqual(woken, [['intake_request', id]]);
  // without a wake function (a Worker without the backup login) the tool answers as before
  assert.deepEqual(await callTool('intake_request', {}, { db, cred: {} }), { ok: true, request_id: id });
});

test('the Inbox view of an unbound company offers the set-up only; of a refusal, its code', () => {
  const unbound = inboxHtml({ ok: true, binding: null, roots: {}, root_requests: [], request: null, reports: [],
    wake_due: false }, CSRF, FX.a.cid, 'CO-A');
  assert.equal(unbound.status, 200);
  // the set-up asks: a button per folder, its name escaped, and one for new folders; an open set-up has no button
  const setup = (x) => inboxHtml({ ok: true, binding: { webapp_registered: true }, roots: {}, root_requests: [], request: null, reports: [],
    wake_due: false, setup: { request_id: FX.a.req, state: 'DONE', process_now: false, ...x } }, CSRF, FX.a.cid).body;
  const ask = setup({ result: { state: 'CHOOSE', folders: [], choices: [{ folder_id: 'synthFolder0001', name: 'Old <Books>' }] } });
  assert.ok(ask.includes('Use Old &lt;Books&gt;') && ask.includes('value="synthFolder0001"') && ask.includes('name="new_folders" value="true"'));
  assert.ok(setup({ result: { state: 'REFUSED', code: 'E-ROOT-OVERLAP', folders: [] } }).includes('The folders were found, but not accepted.'));
  assert.ok(setup({ result: { state: 'CHOOSE', folders: [], choices: [] } }).includes('>Create new folders<'));
  assert.ok(setup({ result: {} }).includes('its script is out of date'));
  assert.ok(!setup({ state: 'RUNNING', result: {} }).includes('/app/intake/setup'));
  assert.ok(unbound.body.includes('/app/intake/setup') && !unbound.body.includes('/app/intake/request'));
  const refused = inboxHtml({ ok: false, code: 'E-COMPANY-FROZEN' }, CSRF, FX.a.cid, 'CO-A');
  assert.equal(refused.status, 409);
  assert.ok(refused.body.includes('a reset, archive or deletion request holds the company'));
  const done = inboxHtml(status(FX.a.cid, FX.a.req, { request: { ...status(FX.a.cid, FX.a.req).request,
    state: 'DONE' } }), CSRF, FX.a.cid, 'CO-A');
  assert.ok(done.body.includes('/app/intake/request') && !done.body.includes('/app/intake/cancel'));
});

test('OD-113: the documents of an intake stand under their year and folder, each once, and a folder with a problem is open', () => {
  const it = (name, folder, over = {}) => ({ file_id: `synth-${name}`, name, folder, kind: 'FILE', step: 'REGISTERED', state: 'DONE', outcome: 'REGISTERED', ...over });
  const items = [it('top.pdf', ''), it('may.pdf', '2026/25-Banking'), it('june.pdf', '2026/25-Banking'), it('old.pdf', '2025/25-Banking'),
    it('bill.pdf', '2026/28 <Costs>', { state: 'FAILED', outcome: null, error_code: 'E-K4-DRIVE' }), it('letter.pdf', 'Misc'),
    { file_id: 'synthDeep0001', name: 'level 7', folder: 'Misc/a/b/c/d/e', revision: 'folder', step: 'LISTED', state: 'FAILED', error_code: 'E-INTAKE-FOLDER-DEPTH' }];
  const f = (folder, year, kind, files, registered, refused = 0, failed = 0) => ({ folder, year, kind, files, registered, refused, failed });
  const folders = [f('', null, null, 1, 1), f('2025/25-Banking', 2025, 'BANKING', 1, 1), f('2026/25-Banking', 2026, 'BANKING', 2, 2), f('2026/28 <Costs>', 2026, null, 1, 0, 0, 1),
    f('Misc', null, null, 1, 1), f('Misc/a/b/c/d/e', null, null, 1, 0, 0, 1)];
  const base = status(FX.a.cid, FX.a.req).request;
  const view = (request) => inboxHtml(status(FX.a.cid, FX.a.req, { request: { ...base, state: 'DONE', ...request } }), CSRF, FX.a.cid).body;
  const html = view({ items, folders });
  const groups = [...html.matchAll(/<details class="group"( open)?>([^]*?)<\/details>/g)].map((m) => ({ open: !!m[1], html: m[2] }));
  assert.equal(groups.length, 6);
  // the newest year first, then the folders without a year in the name, the Inbox itself at the front of those
  const run = html.slice(html.indexOf('<details class="run"'));
  assert.deepEqual([...run.matchAll(/<h3[^>]*>([^<]*)<\/h3>|<b[^>]*>([^<]*)<\/b><span/g)].map((m) => m[1] ?? m[2]),
    ['2026', '25-Banking', '28 &lt;Costs&gt;', '2025', '25-Banking', 'No year in the folder name', 'Directly in the Inbox', 'Misc', 'Misc/a/b/c/d/e', 'Folders in Google Drive']);
  for (const i of items) assert.equal(groups.filter((g) => g.html.includes(`>${i.name}<`)).length, 1, i.name);
  assert.ok(groups[0].html.includes('may.pdf') && groups[0].html.includes('june.pdf') && !groups[0].html.includes('old.pdf') && groups[2].html.includes('old.pdf'));
  assert.ok(groups[0].html.includes('Bank and card statements') && groups[0].html.includes('2 files, 2 registered, 0 refused or failed'));
  assert.deepEqual(groups.map((g) => g.open), [false, true, false, false, false, true]);
  assert.ok(!html.includes('<Costs>') && html.includes('translate="no">28 &lt;Costs&gt;'));
  assert.deepEqual(untranslated(html).filter((t) => !/^(level 7)$/.test(t)), []);
  // an answer without the folder list (a database before OD-079) loses no document
  const bare = view({ items: items.slice(0, 2), folders: undefined });
  assert.ok(bare.includes('>top.pdf<') && bare.includes('>may.pdf<') && bare.includes('1 file, 1 registered'));
  // one folder only: open, there is nothing to choose
  assert.ok(view({ items: items.slice(0, 1), folders: folders.slice(0, 1) }).includes('<details class="group" open>'));
  // a folder an earlier version left alone has no counts
  const left = view({ items: [{ file_id: 'synthPay0001', name: '26-Payroll', folder: '', revision: 'folder', state: 'DONE', error_code: 'E-INTAKE-FOLDER-PAYROLL' }],
    folders: [{ ...f('26-Payroll', null, 'TIMESHEET_PAYROLL', 0, 0), not_read: true }] });
  assert.ok(left.includes('Not read') && left.includes('Left alone'));
});
