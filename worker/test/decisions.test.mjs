// R1B-REV-012: the web view Decisions (worker/src/decision_view.js, web.js). The Worker runs unchanged in Node against
// this session's PostgreSQL 17 test database as tfai_app, set up by tests/test_wp04_decisions_web.py: one synthetic
// company with three decisions an AI host proposed over MCP (two NOT_APPLICABLE marks, and one whose subject changed
// since); the Owner has a web session (the cookie token and its CSRF token). Every page and POST goes through
// tfai_web_call, and K3 decides. No outbound request is made. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { cardName, decisionInput, decisionLabels, decisionRefusal, decisionsHtml } from '../src/decision_view.js';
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
  const staleSection = html.split('<section class="card decision">').find((s) => s.includes(FX.stale.id));
  assert.ok(staleSection.includes('Its subject changed since') && /<button disabled>(<svg[^]*?<\/svg>)?Confirm/.test(staleSection));
  const freshSection = html.split('<section class="card decision">').find((s) => s.includes(FX.confirm.id));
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

test('the user of a CPA reads what waits and since when, and no value, amount or control of it (R-246, 5.35)', () => {
  const show = (decisions) => decisionsHtml({ ok: true, held: true, decisions }, A, 'csrf');
  const { status, body } = show([{ tool: 'cpa_adjustment_record', proposed_at: '2026-12-26T15:00:00Z', state: 'PENDING' }, { tool: 'register_set', proposed_at: '2026-12-25T15:00:00Z', state: 'PENDING' }]);
  assert.equal(status, 200);
  assert.equal((body.match(/Waits for your CPA/g) ?? []).length, 2);
  assert.ok(body.includes('2026-12-26') && body.includes('Your CPA decides these.') && !/<form|<input|<button|undefined/.test(body), body);
  assert.ok(!/[0-9]+[.,][0-9]{2}\b/.test(body), 'no amount');
  assert.ok(show([]).body.includes('No decision waits for your CPA.'));
  assert.deepEqual([body, show([]).body].flatMap(untranslated), []);
});

test('every field of a decision has its name, and a field that several tools share has the right one (review of step 2, N4)', () => {
  const tools = ('calendar_mark calendar_set register_set gst_method_set gst_record invoice_settings_set invoice_answer invoice_correct office_set vehicle_set vehicle_rate_set mileage_record cost_entry '
    + 'payroll_settings_set employee_set employee_sin_set payroll_rates_confirm timesheet_record payroll_amount_set payroll_opening_set classification_rule_set client_set coa_gifi_set cpa_adjustment_record '
    + 'expected_document_mark inbox_decide invoice_mark ledger_change_request ledger_mark line_classify line_fx_record match_resolve office_area_decide reconciliation_rules_set supplier_document_classify '
    + 'todo_add todo_close year_files year_lock_set year_status_transition chart_account_set line_correct line_answer adjustment_place_set year_review_set').split(' ');
  const internal = ['company_id', 'idempotency_key', 'object_version', 'task_id', 'task_version', 'run_id', 'fence', 'dry_run', 'expected_version', 'operation_id'];
  for (const tool of tools) {
    const { properties } = JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
    for (const k of Object.keys(properties).filter((x) => !internal.includes(x))) assert.ok(cardName(tool, k), `${tool}.${k}`);
  }
  for (const [tool, k, name, kind] of [['employee_set', 'rate', 'Pay rate'], ['reconciliation_rules_set', 'rate', 'Exchange rate'], ['register_set', 'rate', 'Rate, percent', 'INVESTMENT'],
    ['gst_method_set', 'method', 'Method'], ['register_set', 'method', 'Depreciation in the books', 'ASSET'], ['register_set', 'class', 'CCA class', 'CCA_CLASS'],
    ['client_set', 'code', 'Company code'], ['invoice_answer', 'code', 'Question code'], ['invoice_answer', 'percent', 'Business share, percent'], ['timesheet_record', 'rows', 'Days'],
    ['mileage_record', 'rows', 'Trips'], ['timesheet_record', 'vacation', 'Vacation hours'], ['payroll_opening_set', 'vacation', 'Vacation pay'], ['mileage_record', 'from', 'From'], ['mileage_record', 'to', 'To'],
    ['calendar_mark', 'day', 'Day'], ['vehicle_set', 'payer', 'Tolls and parking paid by'], ['office_set', 'payer', 'Paid by']]) assert.equal(cardName(tool, k, kind), name, `${tool}.${k}`);
  // on the card itself: the kind of a register entry reaches its values
  const { body } = decisionsHtml({ ok: true, decisions: [{ decision_id: FX.confirm.id, decision_sha256: 'ab', tool: 'register_set', preview: {}, subject: {}, subject_current: 'UNCHANGED', proposed_at: '2026-12-26T00:00:00Z', proposed_via: 'MCP',
    input: { entries: [{ kind: 'CCA_CLASS', values: { class: '50', claim: '10.00' } }] } }] }, A, 'csrf');
  assert.ok(body.includes('<dt>CCA class</dt>'), 'the register word of this kind');
  assert.deepEqual(untranslated(decisionLabels().map((x) => `<p>${x}</p>`).join('')), []);
});

test('a card names what the decision acts on, links its original paper, and leads to the page of its subject (R-043; notes N1, N5 on step 2)', () => {
  const src = '00000000-0000-4000-8000-000000000002';
  const one = (tool, input, about = [], preview = {}) => ({ decision_id: FX.confirm.id, decision_sha256: 'ab', tool, input, preview, about, originals: { [src]: { file_id: 'synthOriginal01', name: 'x' } },
    subject: {}, subject_current: 'UNCHANGED', proposed_at: '2026-12-26T00:00:00Z', proposed_via: 'MCP' });
  const card = (...x) => decisionsHtml({ ok: true, decisions: [one(...x)] }, A, 'csrf', [{ year: 2025, name: '2025-2', end: '2026-05-31' }]).body.replace(/<details>[\s\S]*?<\/details>/g, '');
  // the files by name and folder, not by the identifier of Google Drive
  const files = card('inbox_decide', { decision: 'ACCEPT', files: [{ file_id: 'synthFile0001', revision: 'r1' }] }, [{ file: 'Synthetic <b>lease</b>.pdf', folder: '2025/30-Expense-Invoice' }], { decision: 'ACCEPT', files: 1 });
  assert.ok(files.includes('What it acts on') && files.includes('Synthetic &lt;b&gt;lease&lt;/b&gt;.pdf') && files.includes('2025/30-Expense-Invoice') && !files.includes('synthFile0001'), files);
  // the paper opens from the card; an identifier that is no Drive file opens nothing
  const paper = card('invoice_answer', { fiscal_year: 2025, period_end: '2026-05-31', side: 'EXPENSE' }, [{ document: 'Synthetic invoice.pdf', source_id: src }]);
  assert.ok(paper.includes('<a href="https://drive.google.com/open?id=synthOriginal01" target="_blank" rel="noopener noreferrer">Original</a>') && !paper.includes(src));
  // a value that is taken away is said, not left out
  assert.ok(card('register_set', { entries: [{ kind: 'LOAN', item_id: '7', values: { name: '' } }] }).includes('Left empty: a value recorded before is removed'));
  // the shares of the employer that the system works out stand on the card
  const opening = card('payroll_opening_set', { employee_code: 'E01', cpp: '10.00' }, [], { employer_cpp_minor: 1000, employer_ei_minor: 1400 });
  assert.ok(opening.includes('10.00') && opening.includes('14.00'), opening);
  // each kind leads to its own page, of the fiscal year it is about
  for (const [tool, input, to] of [['invoice_answer', { side: 'INCOME', fiscal_year: 2025, period_end: '2026-05-31' }, 'invoices?side=INCOME&amp;year=2025-2'], ['inbox_decide', {}, 'inbox'], ['register_set', { entries: [] }, 'registers'],
    ['gst_record', { entries: [] }, 'gst'], ['timesheet_record', {}, 'payroll'], ['mileage_record', {}, 'costs'], ['office_area_decide', {}, 'costs'], ['calendar_set', {}, 'calendar'], ['line_classify', {}, 'ledger'], ['line_answer', { line_ids: [src] }, 'bookkeeping'], ['cpa_adjustment_record', {}, 'cpa']])
    assert.ok(card(tool, input).includes(`href="/app/c/${A}/${to}`), `${tool}: ${card(tool, input).match(/<a href="[^"]*">Open the page[^<]*/)?.[0]}`);
  assert.deepEqual([files, paper, opening].flatMap(untranslated).filter((x) => !/^(E01|LOAN|KM)$/.test(x)), []);
});
