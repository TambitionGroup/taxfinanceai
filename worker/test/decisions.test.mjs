// R1B-REV-012: the web view Decisions (worker/src/decision_view.js, web.js). The Worker runs unchanged in Node against
// this session's PostgreSQL 17 test database as tfai_app, set up by tests/test_wp04_decisions_web.py: one synthetic
// company with three decisions an AI host proposed over MCP (two NOT_APPLICABLE marks, and one whose subject changed
// since); the Owner has a web session (the cookie token and its CSRF token). Every page and POST goes through
// tfai_web_call, and K3 decides. No outbound request is made. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { decisionInput, decisionRefusal, decisionsHtml } from '../src/decision_view.js';
import { untranslated } from './chinese.mjs';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP04_DECISIONS_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
after(() => pool.end());
const noFetch = async (input) => { throw new Error(`unexpected outbound request ${String(input)}`); };
const worker = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows),
  fetch: noFetch });
const B = FX.binding ?? {};
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, TFAI_CHANNEL_KEY: process.env.TFAI_CHANNEL_KEY };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const CSRF = createHash('sha256').update(`csrf:${FX.token}`, 'utf8').digest('hex');

const get = (path) => worker.fetch(new Request(`${ORIGIN}${path}`, { headers: { cookie: `__Host-tfai_s=${FX.token}` } }),
  env, ctx);
const post = (path, fields, headers = {}) => worker.fetch(new Request(`${ORIGIN}${path}`, { method: 'POST',
  headers: { cookie: `__Host-tfai_s=${FX.token}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin',
    'content-type': 'application/x-www-form-urlencoded', ...headers },
  body: new URLSearchParams({ csrf: CSRF, ...fields }).toString() }), env, ctx);
const A = FX.a;
const APP_CSP = "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'";
const confirm = (d, extra = {}) => post('/app/decision/confirm', { company_id: A, decision_id: d.id,
  decision_sha256: d.sha, ...extra });

test('the home page links the company to Decisions', async () => {
  const res = await get('/app/');
  assert.equal(res.status, 200);
  assert.ok((await res.text()).includes(`href="/app/c/${A}/decisions"`));
});

test('Decisions: each pending decision with its request, subject, dry run and hash; untrusted text as text', async () => {
  const res = await get(`/app/c/${A}/decisions`);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('content-security-policy'), APP_CSP);
  const html = await res.text();
  for (const d of [FX.confirm, FX.decline, FX.stale]) {
    assert.ok(html.includes(`<input type="hidden" name="decision_id" value="${d.id}">`), d.id);
    assert.ok(html.includes(`<code>${d.sha}</code>`), d.sha);
  }
  assert.equal([...html.matchAll(/<h2>Expected document mark<\/h2>/g)].length, 3);
  assert.ok(html.includes('Account closed &lt;b&gt;\\&quot;June\\&quot;&lt;/b&gt; &amp; moved'), html);
  assert.ok(!html.includes('<b>"June"</b>'));
  // the stale decision can only be declined: its Confirm button is disabled
  const staleSection = html.split('<section class="card">').find((s) => s.includes(FX.stale.id));
  assert.ok(staleSection.includes('Its subject changed since') && /<button disabled>(<svg[^]*?<\/svg>)?Confirm/.test(staleSection));
  const freshSection = html.split('<section class="card">').find((s) => s.includes(FX.confirm.id));
  assert.ok(!freshSection.includes('disabled'));
});

test('another company, or a company that is not the user\'s, shows none of these decisions', async () => {
  const res = await get(`/app/c/${FX.b}/decisions`);
  const html = await res.text();
  for (const d of [FX.confirm, FX.decline, FX.stale]) assert.ok(!html.includes(d.id));
  const r2 = await confirm(FX.confirm, { company_id: FX.b });
  assert.notEqual(r2.status, 200);
});

test('a form without the CSRF token or from another site is refused before K3', async () => {
  const noCsrf = await worker.fetch(new Request(`${ORIGIN}/app/decision/confirm`, { method: 'POST',
    headers: { cookie: `__Host-tfai_s=${FX.token}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin',
      'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ company_id: A, decision_id: FX.confirm.id, decision_sha256: FX.confirm.sha }).toString() }),
  env, ctx);
  assert.equal(noCsrf.status, 403);
  const cross = await post('/app/decision/confirm', { company_id: A, decision_id: FX.confirm.id,
    decision_sha256: FX.confirm.sha }, { origin: 'https://evil.test', 'sec-fetch-site': 'cross-site' });
  assert.equal(cross.status, 403);
});

test('Confirm: a changed hash is refused; the hash shown runs the decision once', async () => {
  const bad = await confirm({ ...FX.confirm, sha: '0'.repeat(64) });
  assert.equal(bad.status, 409);
  assert.ok((await bad.text()).includes('the decision shown is not the one recorded; open Decisions again'));
  const okRes = await confirm(FX.confirm);
  assert.equal(okRes.status, 200, await okRes.clone().text());
  assert.ok((await okRes.text()).includes('The decision is confirmed and done.'));
  const again = await confirm(FX.confirm);
  assert.equal(again.status, 409);
  assert.ok((await again.text()).includes('the decision was already confirmed or declined'));
  const html = await (await get(`/app/c/${A}/decisions`)).text();
  assert.ok(!html.includes(FX.confirm.id));  // no longer pending
});

test('a stale decision is refused; Decline does nothing but record the reason', async () => {
  const stale = await confirm(FX.stale);
  assert.equal(stale.status, 409);
  assert.ok((await stale.text()).includes('changed after it was proposed; ask your AI assistant to propose it again'));
  const d = await post('/app/decision/decline', { company_id: A, decision_id: FX.decline.id,
    reason: '  Synthetic: still open  ' });
  assert.equal(d.status, 200);
  assert.ok((await d.text()).includes('nothing was done'));
  const bad = await post('/app/decision/decline', { company_id: A, decision_id: 'not-a-uuid' });
  assert.equal(bad.status, 400);
});

test('form reading and refusal texts', () => {
  const f = new URLSearchParams({ decision_id: FX.confirm.id, decision_sha256: 'ab', reason: ' x ' });
  assert.deepEqual(decisionInput(f), { id: FX.confirm.id, sha: 'ab', reason: 'x' });
  assert.deepEqual(decisionInput(new URLSearchParams({ decision_id: '1' })), { refused: 'E-INPUT' });
  assert.ok(decisionRefusal({ code: 'E-DECISION-STALE' }).includes('changed after it was proposed'));
  assert.equal(decisionRefusal({ code: 'E-OTHER' }), 'the system could not complete this step (reference E-OTHER)');
});

test('the values a decision records stand on its card, outside the technical details (review of step 2, B1)', () => {
  const one = (tool, input, preview) => ({ decision_id: FX.confirm.id, decision_sha256: 'ab', tool, input, preview, subject: {}, subject_current: 'UNCHANGED', proposed_at: '2026-12-26T00:00:00Z', proposed_via: 'MCP' });
  const { body } = decisionsHtml({ ok: true, decisions: [
    one('payroll_opening_set', { employee_code: 'E01', until: '2026-06-30', gross: '41234.56', cpp: '2222.22', ei: '666.66', tax: '7777.77', net: '30567.91' }, { employee_code: 'E01' }),
    one('register_set', { entries: [{ kind: 'LOAN', values: { name: 'Synthetic loan', principal: '98765.43' } }] }, { entries: [] }),
    one('mileage_record', { from_date: '2026-01-01', to_date: '2026-01-31', unit: 'KM', rows: [{ date: '2026-01-05', distance: '123.4', purpose: 'Synthetic visit' }] }, { trips: 1 }),
  ] }, A, 'csrf');
  const shown = body.replace(/<details>[\s\S]*?<\/details>/g, '');
  for (const v of ['41234.56', '2222.22', '666.66', '7777.77', '30567.91', '98765.43', '123.4', 'Gross pay', 'CPP', 'Net pay', 'Trips', 'Distance']) assert.ok(shown.includes(v), v);
  assert.deepEqual(untranslated(shown).filter((x) => !/^(E01|LOAN|KM)$/.test(x)), []);
});
