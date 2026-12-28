// WP-15 (FU-64 to FU-72): the Registers page (register_view.js, web.js). The Worker runs unchanged in Node against an isolated
// synthetic instance set up by tests/test_wp15_registers_web.py; the user has a web session, every page and form goes through
// tfai_web_call, and K3 decides. Synthetic companies and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { registerFields, registerRefusal, registerWords } from '../src/register_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP15_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
after(() => pool.end());
const B = FX.binding ?? {};
const worker = createWorker({ query: () => async (text, params) => (await pool.query(text, params)).rows, fetch: async (u) => { throw new Error(`unexpected outbound request ${String(u)}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret',
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const CSRF = createHash('sha256').update(`csrf:${FX.token}`, 'utf8').digest('hex');
const cookie = `__Host-tfai_s=${FX.token}`;
let last = '';
async function answer(res, status) {
  last = await res.text();
  assert.equal(res.status, status, last.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? last.slice(0, 600));
  return last;
}
const page = async (query = '', status = 200) => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/registers?year=2026${query}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of the page as the browser sends it; `change` works on its list of [name, value]
async function send(text, action, change = (f) => f, status = 200) {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === `/app/registers/${action}`);
  assert.ok(f, `no form ${action}`);
  const list = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
    if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected>/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
    else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  const names = new Set(list.map(([k]) => k));
  const out = change(list) ?? list;
  for (const [k] of out) assert.ok(names.has(k), `the form has no field ${k}`);
  return answer(await worker.fetch(new Request(`${ORIGIN}/app/registers/${action}`, { method: 'POST', body: new URLSearchParams(out).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
}
const put = (values) => (f) => { for (const k of Object.keys(values)) assert.ok(f.some(([n]) => n === k), `the form has no field ${k}`); return f.map(([k, v]) => [k, k in values ? values[k] : v]); };
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');
const value = (t, name) => unescape(t.match(new RegExp(`name="${name}" value="([^"]*)"`))?.[1] ?? '');
const chosen = (t, name) => unescape(t.match(new RegExp(`name="${name}"[^>]*>(.*?)</select>`, 's'))?.[1].match(/value="([^"]*)" selected/)?.[1] ?? '');

test('a refusal is said in words with its code', () => {
  assert.equal(registerRefusal({ code: 'E-REGISTER-RULE', rule: 'METHOD_NEEDS', field: 'life_months', row: 1 }), 'the depreciation method needs this value: Months of use');
  assert.equal(registerRefusal({ code: 'E-INPUT', field: 'boxes', box: '99', row: 2 }), 'this entry is not right: Boxes (box 99) (line 2)');
  assert.match(registerRefusal(undefined), /E-UNAVAILABLE/);
});

test('every value that K3 allows in a list has its words, and every field its label', () => {
  assert.ok(FX.fields.length > 80);
  for (const [field, spec] of FX.fields) {
    assert.ok(registerFields()[field], field);
    if (spec.startsWith('ENUM:')) for (const v of spec.slice(5).split(',')) assert.ok(registerWords()[v], v);
  }
});

test('the page asks the open questions first and shows what is worked out; the menu leads to it', async () => {
  const t = await page();
  assert.ok(t.includes(`href="/app/c/${FX.a}/registers" aria-current="page"`) && t.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'));
  assert.ok(t.indexOf('Open questions') < t.indexOf('id="shareholder"'));
  for (const x of ['Owed to the company; to be repaid by the day shown', 'to be repaid by 2027-12-31', 'Dividend without a resolution', 'T3 unread.pdf', 'Letter unread.pdf', 'An asset on an invoice that is not in the register', 'Pat Example', '-1,000.00', 'computer invoice.pdf'])
    assert.ok(t.includes(x), x);
  assert.ok(!t.includes('undefined') && !t.includes('[object') && !t.includes('NaN'));
  await answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/registers?year=2031`, { headers: { cookie } }), env, ctx), 200);
  assert.ok(last.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'), 'a year the company does not have: the present one');
});

test('a slip received is entered with its file; a wrong entry keeps what was typed', async () => {
  let t = await page(`&new=SLIP&type=T3&file=${FX.slip}`);
  assert.equal(chosen(t, 'source_id'), FX.slip);
  assert.ok(t.includes('Box 21: Capital gains'));
  t = await send(t, 'save', put({ v_issuer: 'Summit Fund', v_tax_year: '2027', b_21: '12.50', b_42: '-3.00' }), 409);
  assert.match(said(t), /^Not done: this calendar year has not begun yet: Calendar year/);
  assert.deepEqual([value(t, 'v_issuer'), value(t, 'v_tax_year'), value(t, 'b_21'), value(t, 'b_42'), chosen(t, 'source_id')], ['Summit Fund', '2027', '12.50', '-3.00', FX.slip]);
  t = await send(t, 'save', put({ v_tax_year: '2025' }));
  assert.equal(said(t), 'Saved: 1.');
  assert.ok(t.includes('21: 12.50; 42: -3.00') && !t.includes('A tax form was received, but there is no entry for it'));
});

test('an asset on an invoice is proposed with its supplier, day, cost and document', async () => {
  const link = unescape(await page()).match(/href="\/app\/c\/[^"?]*\/registers\?(new=ASSET&file=[^"#]*)#form"/);
  let t = await page(`&${link[1]}`);
  assert.deepEqual([value(t, 'v_supplier'), value(t, 'v_acquired'), value(t, 'v_cost'), chosen(t, 'source_id'), chosen(t, 'v_how')], ['Maple Computers', '2026-05-02', '1000.00', FX.bill, 'PURCHASE']);
  t = await send(t, 'save', put({ v_name: 'Maple laptop', v_category: 'COMPUTER', v_method: 'STRAIGHT_LINE' }), 409);
  assert.match(said(t), /Months of use/);
  t = await send(t, 'save', put({ v_life_months: '36' }));
  assert.ok(said(t) === 'Saved: 1.' && t.includes('Maple laptop') && !t.includes('An asset on an invoice that is not in the register'));
});

test('an entry is changed with a reason and taken out with a reason', async () => {
  let t = await page(`&item=${FX.desk}`);
  assert.deepEqual([value(t, 'v_name'), value(t, 'v_cost'), value(t, 'v_rate')], ['Desk', '1000.00', '20']);
  assert.match(said(await send(t, 'save', put({ v_location: 'Office' }), 409)), /this text is missing or too long: Reason/);
  t = await send(t, 'save', put({ v_location: 'Office', v_cost: '1,100.00', reason: 'The invoice says so' }));
  assert.ok(said(t) === 'Saved: 1.' && t.includes('1,100.00'));
  t = await send(await page(`&item=${FX.desk}`), 'withdraw', put({ reason: 'Entered twice' }));
  assert.ok(said(t) === 'Saved: 1.' && !t.includes('>Desk<'));
  assert.ok((await page(`&item=${FX.desk}`)).includes('This entry is not there any more.'));
});

test('the postings on a shareholder account are answered in one go', async () => {
  let t = await send(await page(), 'movements', (f) => f.map(([k, v]) => [k, k === 'class' ? '' : v]), 409);
  assert.match(said(t), /choose at least one answer/);
  t = await page();
  const hints = [...t.slice(t.indexOf('id="movements"')).matchAll(/<select name="class"[^>]*>(.*?)<\/select>/gs)].map((m) => m[1].match(/value="([^"]*)" selected/)?.[1] ?? '');
  assert.ok(hints.includes('LOAN_ADVANCE') && hints.includes('SALARY'));
  t = await send(t, 'movements', (f) => f.map(([k, v]) => [k, k === 'class' && !v ? 'EXPENSE_PAID_BY_OWNER' : v]));
  assert.match(said(t), /^Saved: \d+\.$/);
  assert.ok(t.includes('Every posting of the year has its answer.') && t.includes('Loan to the person') && !t.includes('Postings on the shareholder account without an answer'));
});

test('the suppliers are answered for the T4A', async () => {
  const t = await page();
  assert.ok(t.includes('id="payees"') && t.includes('500.01'));
  const after1 = await send(t, 'payees', (f) => { let n = 0; return f.map(([k, v]) => [k, k === 't4a' && (n += 1) === 1 ? 'YES' : v]); });
  assert.equal(said(after1), 'Saved: 1.');
});

test('the reports of the year are ordered at once, and again only when something changed', async () => {
  let t = await send(await page(), 'report');
  assert.match(said(t), /^Reports being written to Google Drive: 1[34]\./);
  t = await send(await page(), 'report');
  assert.equal(said(t), 'Nothing changed since the last reports.');
  assert.equal((await worker.fetch(new Request(`${ORIGIN}/app/registers/post`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx)).status, 404);
});

test('every form of a new entry has its fields', async () => {
  for (const kind of ['SHAREHOLDER', 'DIVIDEND', 'LOAN', 'ASSET', 'DEFERRAL', 'INVESTMENT', 'CRA', 'PAYEE', 'SLIP&type=T5', 'SLIP&type=T5008', 'SLIP&type=OTHER',
    'TAX_YEAR', 'TAX_BALANCE', 'CCA_CLASS', 'ASSOCIATE', 'TAX_LINE', 'RETURN', 'RETURN&type=T2&of=2026']) {
    const t = await page(`&new=${kind}`);
    assert.ok(t.includes('Save the entry') && !t.includes('undefined'), kind);
  }
  await page();
  if (FX.out) writeFileSync(FX.out, last);
});
