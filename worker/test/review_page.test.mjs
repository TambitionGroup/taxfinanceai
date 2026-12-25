// REL-R1-USE-005: the Confirmation view confirms the values of one document page together (worker/src/review_view.js,
// web.js). Run by tests/test_wp03_web.py with its synthetic world and a reading of two pages; the Worker runs unchanged in
// Node against the isolated PostgreSQL 17 test database as tfai_app. No outbound request is made. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { valid } from '../src/field_check.js';
import { confirmPageInput } from '../src/review_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP03_WEB_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
after(() => pool.end());
const worker = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows),
  fetch: async (input) => { throw new Error(`unexpected outbound request ${String(input)}`); } });
const B = FX.binding ?? {};
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, TFAI_CHANNEL_KEY: process.env.TFAI_CHANNEL_KEY };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const CSRF = createHash('sha256').update(`csrf:${FX.token}`, 'utf8').digest('hex');
const P = FX.pages ?? { 1: [], 2: [] };
const page = async () => (await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/confirm/${P.record_id}`,
  { headers: { cookie: `__Host-tfai_s=${FX.token}` } }), env, ctx)).text();
const post = (path, fields) => worker.fetch(new Request(`${ORIGIN}${path}`, { method: 'POST',
  headers: { cookie: `__Host-tfai_s=${FX.token}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin',
    'content-type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams({ csrf: CSRF, company_id: FX.a, record_id: P.record_id, ...fields }).toString() }), env, ctx);
const form = (html, n) => html.match(new RegExp(`<form [^>]*class="confirm-page" id="page-${n}">([\\s\\S]*?)</form>`))?.[1];
const shown = (f) => f.match(/name="values" value="([^"]*)"/)[1];
const whole = '/app/extraction/confirm-page';

test('each page of the document has one form that carries exactly the values it showed', async () => {
  const html = await page();
  assert.ok(html.includes('Page 1: 6 values, 6 to confirm') && html.includes('Page 2: 2 values, 2 to confirm'), html);
  for (const n of [1, 2]) {
    assert.deepEqual(shown(form(html, n)).split(' ').sort(), P[n].map((v) => `${v.value_id}:${v.value_sha256}`).sort());
    assert.ok(form(html, n).includes(`Confirm all ${P[n].length} values on page ${n}</button>`));
    assert.ok(form(html, n).includes('data-rule="F-077"'));
  }
  assert.ok(!form(html, 1).includes('page_seen') && form(html, 2).includes('name="page_seen" value="2"'));
  const js = await (await worker.fetch(new Request(`${ORIGIN}/app/assets/confirm.js`), env, ctx)).text();
  assert.ok(js.includes('form.confirm-page'));
});

test('refused as a whole: no box, a changed value, a value decided after the page was shown', async () => {
  const values = shown(form(await page(), 1));
  let res = await post(whole, { values });
  assert.equal(res.status, 400);
  assert.ok((await res.text()).includes('F-077'));
  const first = values.split(' ')[0];
  res = await post(whole, { values: values.replace(first, `${first.split(':')[0]}:${'a'.repeat(64)}`), confirm: 'true' });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value changed after the page was shown; open the record again'));
  // one value does not match: it is rejected alone, and the form shown before is refused for all its values
  const bad = P[1].find((v) => v.key === 'opening_balance');
  res = await post('/app/extraction/confirm', { value_id: bad.value_id, value_sha256: bad.value_sha256, decision: 'REJECT' });
  assert.equal(res.status, 200);
  res = await post(whole, { values, confirm: 'true' });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value was already confirmed or rejected'));
  assert.ok((await page()).includes('Page 1: 6 values, 5 to confirm'));
});

test('a page is confirmed at once; page two only with its page box', async () => {
  let html = await page();
  let res = await post(whole, { values: shown(form(html, 1)), confirm: 'true' });
  assert.equal(res.status, 200, await res.clone().text());
  assert.ok((await res.text()).includes('5 values are confirmed and may be used.'));
  html = await page();
  assert.equal(form(html, 1), undefined);
  const values = shown(form(html, 2));
  res = await post(whole, { values, confirm: 'true' });
  assert.equal(res.status, 409);
  assert.ok((await res.text()).includes('the value is on a later page of the document'));
  res = await post(whole, { values, confirm: 'true', page_seen: '2' });
  assert.equal(res.status, 200, await res.clone().text());
  assert.ok((await page()).includes('Page 2: 2 values, 0 to confirm'));
});

test('a malformed page form is refused in the Worker', () => {
  const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  const one = `${id(1)}:${'b'.repeat(64)}`;
  const base = { record_id: id(9), values: one, confirm: 'true' };
  const check = (o) => confirmPageInput(new URLSearchParams({ ...base, ...o }), valid);
  assert.deepEqual(check({}).input.decisions, [{ value_id: id(1), decision: 'CONFIRM', value_sha256: 'b'.repeat(64) }]);
  assert.equal(check({ page_seen: '3' }).input.decisions[0].page_seen, 3);
  assert.equal(check({ confirm: 'on' }).refused, 'F-077');
  const many = Array.from({ length: 2001 }, (_, n) => `${id(n)}:${'b'.repeat(64)}`).join(' ');
  for (const bad of [{ values: '' }, { values: `${one} ${one}` }, { values: `${one}:x` }, { values: many },
    { values: one.toUpperCase() }, { record_id: 'x' }, { page_seen: '0' }, { page_seen: '' }]) {
    assert.equal(check(bad).refused, 'Malformed request.', JSON.stringify(bad).slice(0, 80));
  }
});
