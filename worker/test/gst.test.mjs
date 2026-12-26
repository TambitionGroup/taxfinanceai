// WP-18 (FU-55 to FU-59): the GST/HST page (gst_view.js, web.js). The Worker runs unchanged in Node against an isolated
// synthetic instance set up by tests/test_wp18_gst_web.py; the user has a web session, every page and form goes through
// tfai_web_call, and K3 decides. Synthetic companies and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { gstRefusal } from '../src/gst_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP18_FIXTURE ?? '{}');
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
const page = async (query = '', status = 200, name = 'gst') => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/${name}${query}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of the page as the browser sends it; `change` works on its list of [name, value]
async function send(text, action, change = (f) => f, status = 200, name = 'gst') {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === `/app/${name}/${action}`);
  assert.ok(f, `no form ${action}`);
  const list = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
    if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected>/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
    else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  const body = new URLSearchParams(change(list) ?? list);
  return answer(await worker.fetch(new Request(`${ORIGIN}/app/${name}/${action}`, { method: 'POST', body: body.toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
}
const put = (values) => (f) => f.map(([k, v]) => [k, k in values ? values[k] : v]);
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');

const Q1 = '2026-03-31';
// the n-th form of one action, when the page has several
const only = (t, id) => t.slice(t.indexOf(`<section class="card" id="p${id}"`), t.indexOf('</section>', t.indexOf(`<section class="card" id="p${id}"`)));

test('a refusal is said in words with its code', () => {
  assert.equal(gstRefusal({ code: 'E-GST-LINE-USED', field: 'line_id', row: 2 }), 'this bank line is recorded already: bank line (line 2)');
  assert.match(gstRefusal(undefined), /E-UNAVAILABLE/);
});

test('the page names the overdue returns and the waiting bank lines; the menu leads to it', async () => {
  const t = await page();
  assert.ok(t.includes(`href="/app/c/${FX.a}/gst" aria-current="page"`) && t.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'));
  assert.ok(t.includes('The return is overdue') && t.includes('period to 2026-03-31') && t.includes('Bank lines with the CRA wait to be recorded') && t.includes('RECEIVER GENERAL GST34 NETFILE') && !t.includes('RECEIVER GENERAL PAYROLL'));
  assert.ok(only(t, Q1).includes('Prepare it') && t.includes('Quarterly') && t.includes('Nothing is recorded yet.'));
  assert.ok((await page('?year=2031')).includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'), 'a year the company does not have: the present one');
});

test('a return is drafted with its figures, the other method and the documents held back', async () => {
  const t = await send(await page(), 'prepare');
  assert.equal(said(t), 'The draft to 2026-03-31 is ready: net tax 1,284.40.');
  const q = only(t, Q1);
  for (const x of ['1,300.00', '15.60', '1,284.40', '881.40', 'Agrees with the ledger', 'Granite Legal LLP INV-77', 'The name of the company is missing', '65.00', 'Prepare it again']) assert.ok(q.includes(x), x);
});

test('the return is recorded as handed in with the net tax of the draft', async () => {
  let t = await send(await page(), 'record', put({ day: '2026-12-31' }), 409);
  assert.match(said(t), /^Not done: .*: day/);
  t = await send(await page(), 'record', put({ day: '2026-04-29' }));
  assert.equal(said(t), 'Recorded: 1.');
  assert.ok(only(t, Q1).includes('<dd>2026-04-29</dd>') && only(t, Q1).includes('To be paid') && t.includes('The net tax is not paid'));
});

test('the bank line settles the account', async () => {
  let t = await send(await page(), 'bank', (f) => f.map(([k, v]) => [k, k === 'line_kind' ? '' : v]), 409);
  assert.match(said(t), /choose at least one line/);
  let n = -1;
  t = await send(await page(), 'bank', (f) => f.map(([k, v]) => { if (k === 'line_id') n += 1; return [k, k === 'line_kind' ? (n === 0 ? 'PAID' : '') : k === 'line_period' && n === 0 ? Q1 : v]; }));
  assert.equal(said(t), 'Recorded: 1.');
  assert.ok(only(t, Q1).includes('Settled') && !t.includes('The net tax is not paid'));
});

test('a record is taken back with a reason', async () => {
  let t = await send(await page(), 'record', put({ kind: 'BALANCE', day: '2026-08-19', amount: '12.00', reason: 'The wrong account' }));
  assert.ok(t.includes('The CRA states another balance'));
  t = await send(t, 'void', put({ reason: 'Read from another account' }));
  assert.equal(said(t), 'The record is taken back.');
  assert.ok(!t.includes('The CRA states another balance'));
});

test('the Quick Method needs its answer and starts with a period; the letter is asked for', async () => {
  const quick = { method: 'QUICK', effective_from: '2026-07-01', category: 'SERVICES', reason: 'The CRA confirmed it by letter' };
  let t = await send(await page(), 'method', put(quick), 409);
  assert.match(said(t), /say that the business is none of the kinds the CRA excludes/);
  t = await send(await page(), 'method', put({ ...quick, not_excluded: 'yes' }));
  assert.equal(said(t), 'The method is saved. Prepare the returns again.');
  assert.ok(t.includes('from 2026-07-01') && t.includes('Quick Method, but no letter of the CRA'));
  assert.equal((await worker.fetch(new Request(`${ORIGIN}/app/gst/file`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx)).status, 404);
  if (FX.out) writeFileSync(FX.out, last);
});
