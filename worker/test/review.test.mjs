// WP-03 increment F: the Confirmation, Worklist and exceptions, and Trace views (worker/src/review_view.js, web.js;
// FSD 1.0 FU-11 item 0, FU-3 item 2, FU-21, FU-32 item 5). The Worker runs unchanged in Node against an isolated
// PostgreSQL 17 test database as tfai_app, set up by tests/test_wp03_web.py: two synthetic companies, synthetic AI-host
// readings of verified synthetic PDF sources, an open balance exception, a dispositioned document-total exception and a
// workpaper line citing a confirmed value; the Owner of company A has a web session (the cookie token and its CSRF
// token). Every page and POST goes through tfai_web_call. No outbound request is made. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { confirmInput, driveLink, regionOf, regionSvg } from '../src/review_view.js';
import { valid } from '../src/field_check.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP03_WEB_FIXTURE ?? '{}');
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
const P = FX.pending ?? { values: {} };
const decide = (key, decision, extra = {}) => post('/app/extraction/confirm', { company_id: A, record_id: P.record_id,
  value_id: P.values[key].value_id, value_sha256: P.values[key].value_sha256, decision, ...extra });
const APP_CSP = "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'";

test('the home page links each company to the three views', async () => {
  const res = await get('/app/');
  assert.equal(res.status, 200);
  const html = await res.text();
  for (const v of ['confirm', 'cpa']) assert.ok(html.includes(`href="/app/c/${A}/${v}"`), v);
});

test('Confirmation: the readings of the company that wait, and nothing of another company', async () => {
  const res = await get(`/app/c/${A}/confirm`);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('content-security-policy'), APP_CSP);
  const html = await res.text();
  const links = [...html.matchAll(/href="\/app\/c\/[^/]+\/confirm\/([0-9a-f-]{36})"/g)].map((m) => m[1]);
  assert.deepEqual(links, [P.record_id]);
  assert.ok(!html.includes(FX.b_record));
  // another company's record, a company that is not the user's, and a malformed id: not found
  assert.equal((await get(`/app/c/${A}/confirm/${FX.b_record}`)).status, 404);
  assert.equal((await get(`/app/c/${FX.b}/confirm/${FX.b_record}`)).status, 404);
  assert.equal((await get(`/app/c/${A}/confirm/not-a-uuid`)).status, 404);
});

test('Confirmation of one record: each value next to its image region; Drive preview framed on this page only', async () => {
  const res = await get(`/app/c/${A}/confirm/${P.record_id}`);
  assert.equal(res.status, 200);
  const csp = res.headers.get('content-security-policy');
  assert.equal(csp, "default-src 'self'; frame-src 'self' https://drive.google.com; frame-ancestors 'none'; form-action 'self'; "
    + "base-uri 'none'");
  assert.equal(res.headers.get('x-frame-options'), 'DENY');
  const html = await res.text();
  assert.ok(html.includes(`<iframe src="https://drive.google.com/file/d/${P.copy_file_id}/preview"`));
  assert.ok(html.includes('sandbox="allow-scripts allow-same-origin allow-popups"'));
  // the region of closing_balance (x 0.55, y 0.62, w 0.30, h 0.04 of an A4 outline 100 x 141)
  assert.ok(html.includes('<rect x="55.0" y="87.4" width="30.0" height="5.6"'), html);
  assert.ok(html.includes('page 1, line 30'));
  // untrusted text is shown as text
  assert.ok(html.includes('&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; Synthetic deposit'));
  assert.ok(!html.includes('<script>alert'));
  // one form per value that waits: the F-077 box, Confirm and Does not match; the page loads the rule check
  const forms = html.match(/<form method="post" action="\/app\/extraction\/confirm"/g) ?? [];
  assert.equal(forms.length, Object.keys(P.values).length);
  assert.ok(html.includes('data-rule="F-077"') && html.includes('<script type="module" src="/app/assets/confirm.js">'));
  const inputs = [...html.matchAll(/<input ([^>]*)>/g)].map((x) => x[1]).filter((i) => !i.includes('data-find'));  // the search of areas stands on every page
  assert.ok(inputs.every((i) => /^type="(hidden|checkbox)" /.test(i)), inputs.join('\n'));
  const js = await (await worker.fetch(new Request(`${ORIGIN}/app/assets/confirm.js`), env, ctx)).text();
  assert.ok(js.includes('"F-077"') && js.includes('Tick to confirm this value matches the document.'));
});

test('Confirmation POST: refused without the F-077 box, with a changed hash or cross-site; then confirmed once', async () => {
  let res = await decide('closing_balance', 'CONFIRM');
  assert.equal(res.status, 400);
  assert.ok((await res.text()).includes('F-077: Tick to confirm this value matches the document.'));
  res = await decide('closing_balance', 'CONFIRM', { confirm: 'true', value_sha256: 'a'.repeat(64) });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value changed after the page was shown; open the record again'));
  res = await decide('closing_balance', 'CONFIRM', { confirm: 'true' },);
  const cross = await post('/app/extraction/confirm', { company_id: A, record_id: P.record_id,
    value_id: P.values.opening_balance.value_id, value_sha256: P.values.opening_balance.value_sha256, decision: 'CONFIRM',
    confirm: 'true' }, { origin: 'https://evil.example', 'sec-fetch-site': 'cross-site' });
  assert.equal(cross.status, 403);
  assert.equal(res.status, 200);
  assert.ok((await res.text()).includes('The value is confirmed and may be used.'));
  res = await decide('closing_balance', 'CONFIRM', { confirm: 'true' });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value was already confirmed or rejected'));
  // a form without the session's CSRF token is refused before any tool
  res = await post('/app/extraction/confirm', { csrf: 'x', company_id: A });
  assert.equal(res.status, 403);
});

test('Confirmation POST: a rejection needs no box and records the fixed reason; malformed input is refused', async () => {
  const res = await decide('opening_balance', 'REJECT');
  assert.equal(res.status, 200);
  assert.ok((await res.text()).includes('The value is rejected'));
  assert.equal((await decide('period_end', 'APPROVE', { confirm: 'true' })).status, 400);
  assert.equal((await post('/app/extraction/confirm', { company_id: A, record_id: P.record_id, value_id: 'x',
    value_sha256: P.values.period_end.value_sha256, decision: 'CONFIRM', confirm: 'true' })).status, 400);
  // the confirmed and rejected values no longer offer a form
  const html = await (await get(`/app/c/${A}/confirm/${P.record_id}`)).text();
  assert.equal((html.match(/action="\/app\/extraction\/confirm"/g) ?? []).length, Object.keys(P.values).length - 2);
  assert.ok(html.includes('This value is on page 2.'));
  assert.ok(html.includes('<strong>Confirmed</strong>, usable') && html.includes('<strong>Rejected</strong>'));
});

test('the choice between two readings goes to the database and nowhere else; nothing chosen is said on the page (R-242)', async () => {
  let res = await post('/app/extraction/choose', { company_id: A, record_id: P.record_id, key_0: 'line.300' });
  assert.equal(res.status, 400);
  assert.ok((await res.text()).includes('Choose the right reading of at least one value.'));
  res = await post('/app/extraction/choose', { company_id: A, record_id: P.record_id, key_0: 'line.300', take_0: 'SECOND' });
  const t = await res.text();
  assert.ok(res.status >= 400 && t.includes('The choice was not recorded:'), t);  // this record has no second reading
  res = await post('/app/extraction/choose', { csrf: 'x', company_id: A, record_id: P.record_id, key_0: 'line.300', take_0: 'SECOND' });
  assert.equal(res.status, 403);
});

test('Confirmation of a value on page two: the outline is a locator only; confirmed only with the page box (R1A2-REV-010)',
  async () => {
    let html = await (await get(`/app/c/${A}/confirm/${P.record_id}`)).text();
    assert.ok(html.includes('<title>Locator only, not the document: the marked area of page 2</title>'), html);
    assert.ok(html.includes('<small>Locator only, not the document</small>'));
    assert.ok(html.includes('<th>Where on the page</th>') && !html.includes('Image region'));
    const form = html.match(new RegExp(`<form [^>]*id="v-${P.values['line.2.amount'].value_id}">([\\s\\S]*?)</form>`));
    assert.ok(form, html);
    assert.ok(form[1].includes('<strong>This value is on page 2.</strong> The document frame opens at page 1'));
    assert.ok(form[1].includes(`<a href="https://drive.google.com/file/d/${P.copy_file_id}/view"`));
    assert.ok(form[1].includes('name="page_seen" value="2"'));
    // a page-one value has no page box
    const one = html.match(new RegExp(`<form [^>]*id="v-${P.values.period_end.value_id}">([\\s\\S]*?)</form>`));
    assert.ok(one && !one[1].includes('page_seen'));
    const js = await (await worker.fetch(new Request(`${ORIGIN}/app/assets/confirm.js`), env, ctx)).text();
    assert.ok(js.includes('page_seen') && js.includes('compare the value there first'));
    // without the page box, or naming another page, K3 refuses; a malformed page is refused by the Worker
    let res = await decide('line.2.amount', 'CONFIRM', { confirm: 'true' });
    assert.equal(res.status, 409);
    assert.ok((await res.text()).includes('the value is on a later page of the document'));
    res = await decide('line.2.amount', 'CONFIRM', { confirm: 'true', page_seen: '1' });
    assert.equal(res.status, 409);
    res = await decide('line.2.amount', 'CONFIRM', { confirm: 'true', page_seen: 'two' });
    assert.equal(res.status, 400);
    res = await decide('line.2.amount', 'CONFIRM', { confirm: 'true', page_seen: '2' });
    assert.equal(res.status, 200, await res.clone().text());
    html = await (await get(`/app/c/${A}/confirm/${P.record_id}`)).text();
    assert.ok(!html.includes(`id="v-${P.values['line.2.amount'].value_id}"`));
  });

test('Worklist and exceptions: open and dispositioned exceptions with their state labels', async () => {
  const res = await get(`/app/c/${A}/exceptions`);
  assert.equal(res.status, 200);
  const html = await res.text();
  const [open, disp] = html.split('<h2>Recorded as a defect of the document</h2>');
  assert.ok(open.includes('The balances do not add up') && open.includes('it is cleared only by a statement that agrees'));
  assert.ok(open.includes('<td class="rose">High</td>'), open);
  assert.ok(!open.includes('The total of the document does not add up'));
  assert.ok(disp.includes('The total of the document does not add up') && disp.includes('Recorded as a defect of the document. It stays open.')
    && disp.includes('Source document defective: Synthetic: the supplier&#39;s total is wrong'));
  assert.ok(html.includes(`<li><a href="/app/c/${A}/confirm">1 reading waits for your confirmation</a></li>`), html);
});

test('Trace: from the workpaper list to a figure, its trace and the source page in three steps', async () => {
  const list = await (await get(`/app/c/${A}/workpapers`)).text();
  assert.ok(list.includes(`href="/app/c/${A}/wp/${FX.workpaper}" translate="no">Synthetic &lt;i&gt;trace&lt;/i&gt;</a>`));
  const wp = await (await get(`/app/c/${A}/wp/${FX.workpaper}`)).text();
  assert.ok(wp.includes(`<a href="/app/c/${A}/trace/${FX.line}">1,150.00 CAD</a>`), wp);
  const res = await get(`/app/c/${A}/trace/${FX.line}`);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('content-security-policy'), APP_CSP);
  const html = await res.text();
  assert.ok(html.includes('Figure amount_minor = 115000 CAD (minor units), computed COPY@1'));
  assert.ok(html.includes('rule or rate: none.'));
  assert.ok(html.includes('<strong>Extracted value</strong>') && html.includes('value Closing balance = 1150.00'));
  assert.ok(html.includes(`SHA-256 <code>${FX.source_sha256}</code>`));
  assert.ok(html.includes(`<a href="https://drive.google.com/file/d/${FX.copy_file_id}/view" rel="noopener noreferrer" `
    + 'target="_blank">open the source at page 1, line 1</a>'), html);
  // a line of another company, or no line: not found
  assert.equal((await get(`/app/c/${A}/trace/${FX.b_record}`)).status, 404);
  assert.equal((await get(`/app/c/${FX.b}/workpapers`)).status, 404);
});

test('Trace: an entered figure is attested by the user in the view, with a reason (R1A2-REV-007)', async () => {
  const path = `/app/c/${A}/trace/${FX.entered}`;
  let html = await (await get(path)).text();
  assert.ok(html.includes('computed ENTERED@1'), html);
  assert.ok(html.includes('The figure was entered, not copied from a record: no record recomputes it.'));
  const form = html.match(/<form method="post" action="\/app\/trace\/attest" class="attest-figure">([\s\S]*?)<\/form>/);
  assert.ok(form, html);
  const field = (n) => form[1].match(new RegExp(`name="${n}" value="([^"]*)"`))[1];
  const base = { company_id: A, line_id: field('line_id'), trace_id: field('trace_id'), value_minor: field('value_minor'),
                 currency: field('currency') };
  assert.deepEqual([base.line_id, base.value_minor, base.currency], [FX.entered, '1250', 'CAD']);
  assert.ok(form[1].includes('data-rule="F-157"'));
  const js = await (await get('/app/assets/attest.js')).text();
  assert.ok(js.includes('F-157') && js.includes('attest-figure'));
  // F-157 in the Worker: no reason, or a control character; a changed value is refused by K3
  let res = await post('/app/trace/attest', { ...base, reason: '' });
  assert.equal(res.status, 400);
  res = await post('/app/trace/attest', { ...base, reason: 'Synthetic\u0007' });
  assert.equal(res.status, 400);
  res = await post('/app/trace/attest', { ...base, value_minor: '1251', reason: 'Synthetic: changed value' });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value changed after the page was shown; open the record again'));
  res = await post('/app/trace/attest', { ...base, csrf: 'x'.repeat(64), reason: 'Synthetic: forged' });
  assert.equal(res.status, 403);
  res = await post('/app/trace/attest', { ...base, reason: 'Synthetic: the fee schedule of the bank' });
  assert.equal(res.status, 200, await res.clone().text());
  html = await (await get(path)).text();
  assert.ok(html.includes('you attested it on') && html.includes('Synthetic: the fee schedule of the bank'), html);
  assert.ok(!html.includes('class="attest-figure"'));
  res = await post('/app/trace/attest', { ...base, reason: 'Synthetic: again' });
  assert.equal(res.status, 409);
  // a copied figure shows no form
  assert.ok(!(await (await get(`/app/c/${A}/trace/${FX.line}`)).text()).includes('attest-figure'));
});

test('regions, Drive links and the confirmation input are checked again in the Worker', () => {
  assert.deepEqual(regionOf({ page: 1, region: FX.region }), FX.region);
  for (const region of [{ x: 0.9, y: 0, w: 0.2, h: 0.1 }, { x: 0, y: 0, w: 0, h: 0.1 }, { x: '0', y: 0, w: 0.1, h: 0.1 },
    { x: -0.1, y: 0, w: 0.1, h: 0.1 }, { x: 0, y: 0, w: 0.1, h: Number.NaN }, null]) {
    assert.equal(regionOf({ page: 1, region }), null, JSON.stringify(region));
    assert.equal(regionSvg({ page: 1, region }), '');
  }
  assert.equal(driveLink('abc_DEF-123'), 'https://drive.google.com/file/d/abc_DEF-123/view');
  for (const bad of ['', 'a/b', 'a"><script>', '../x', 'x'.repeat(201)]) assert.equal(driveLink(bad), null, bad);
  assert.equal(driveLink('abc', 'edit'), null);
  const form = (o) => new URLSearchParams(o);
  const base = { record_id: P.record_id, value_id: P.values.period_end.value_id, value_sha256: 'b'.repeat(64) };
  assert.deepEqual(confirmInput(form({ ...base, decision: 'CONFIRM' }), valid), { refused: 'F-077' });
  assert.equal(confirmInput(form({ ...base, decision: 'CONFIRM', confirm: 'on' }), valid).refused, 'F-077');
  assert.deepEqual(confirmInput(form({ ...base, decision: 'CONFIRM', confirm: 'true' }), valid).input.decisions,
    [{ value_id: base.value_id, decision: 'CONFIRM', value_sha256: base.value_sha256 }]);
  assert.equal(confirmInput(form({ ...base, decision: 'CONFIRM', confirm: 'true', value_sha256: 'B'.repeat(64) }), valid)
    .refused, 'Malformed request.');
  // R1A2-REV-010: the page box passes the page as a number on a confirmation only
  assert.deepEqual(confirmInput(form({ ...base, decision: 'CONFIRM', confirm: 'true', page_seen: '2' }), valid)
    .input.decisions[0].page_seen, 2);
  assert.equal(confirmInput(form({ ...base, decision: 'REJECT', page_seen: '2' }), valid).input.decisions[0].page_seen,
    undefined);
  for (const bad of ['0', '-1', '2.5', '1e3', '', '1234567']) {
    assert.equal(confirmInput(form({ ...base, decision: 'CONFIRM', confirm: 'true', page_seen: bad }), valid).refused,
      'Malformed request.', bad);
  }
});

test('signed out, the views show the sign-in page and a POST is refused', async () => {
  const res = await worker.fetch(new Request(`${ORIGIN}/app/c/${A}/confirm/${P.record_id}`), env, ctx);
  assert.equal(res.status, 200);
  assert.ok((await res.text()).includes('Sign in with Google'));
  const p = await worker.fetch(new Request(`${ORIGIN}/app/extraction/confirm`, { method: 'POST' }), env, ctx);
  assert.equal(p.status, 403);
});
