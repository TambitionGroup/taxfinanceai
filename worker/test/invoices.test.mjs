// WP-13 (FU-47 to FU-50): the Invoices page (invoice_view.js, web.js). The Worker runs unchanged in Node against an isolated
// synthetic instance set up by tests/test_wp13_invoices_web.py; the user has a web session, every page and form goes through
// tfai_web_call, and K3 decides. Synthetic companies and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { invoiceRefusal, minor } from '../src/invoice_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP13_FIXTURE ?? '{}');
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
const page = async (query = '', status = 200) => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/invoices${query}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of the page as the browser sends it; `change` works on its list of [name, value]
async function send(text, action, change = (f) => f, status = 200) {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === `/app/${action.includes('/') ? action : `invoices/${action}`}`);
  assert.ok(f, `no form ${action}`);
  const list = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
    if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected>/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
    else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  const body = new URLSearchParams(change(list) ?? list);
  return answer(await worker.fetch(new Request(`${ORIGIN}/app/${action.includes('/') ? action : `invoices/${action}`}`, { method: 'POST', body: body.toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
}
const put = (values) => (f) => f.map(([k, v]) => [k, k in values ? values[k] : v]);
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');
const option = (t, form, has) => { const f = t.slice(t.indexOf(`action="/app/invoices/${form}"`)); return [...f.matchAll(/<option [^>]*value="([^"]*)"[^>]*>([^<]*)/g)].find((m) => m[2].includes(has))[1]; };

test('amounts are written in the currency of their document, and a refusal is said in words', () => {
  assert.deepEqual([minor(123456789), minor(-5, 'CAD'), minor(1250, 'JPY'), minor(1250, 'KRW'), minor(1250, 'CNY'), minor(null), minor(0)], ['1,234,567.89', '-0.05', '1,250', '1,250', '12.50', '', '0.00']);
  assert.equal(invoiceRefusal({ code: 'E-INVOICE-ACCOUNT', field: 'account' }), 'choose the ledger account: cost or income account');
  assert.match(invoiceRefusal(undefined), /E-UNAVAILABLE/);
});

test('before the first check the page says so; the menu leads to it; one button checks the year', async () => {
  let t = await page();
  assert.ok(t.includes(`href="/app/c/${FX.a}/invoices?side=EXPENSE" aria-current="page"`) && t.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>') && t.includes('were not checked yet'));
  assert.ok(!t.includes('id="problems"'));
  t = await send(t, 'check/invoices');  // both sides of the year at once
  assert.match(said(t), /^Check completed\. Records compared: \d+\. Differences: \d+\.$/);
  for (const x of ['The result below is up to date.', '1 readings wait', '2,066.10', 'Not in the ledger (2)', 'Asset or expense? (1)', 'Is this number in the GST/HST registry of the CRA? (1)', 'another amount', '100.00 USD', 'With an invoice, but different']) assert.ok(t.includes(x), x);
  t = await page('?side=INCOME&year=2026');
  assert.ok(t.includes('A number is missing in the series (1)') && t.includes('2003') && t.includes('3,300.00') && !t.includes('A private cost'));
  assert.ok((await page('?year=2031')).includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'), 'a year the company does not have: the present one');
});

test('the whole list is answered with one button, one by one or for all of a kind', async () => {
  let t = await page('?side=EXPENSE&year=2026');
  t = await send(t, 'answer', put({ reason: 'Nothing chosen' }), 409);
  assert.equal(said(t), 'Not done: choose at least one answer.');
  const want = { ASSET_OR_EXPENSE: 'KIND|ASSET', LEDGER_ONLY: 'NO_INVOICE|YES', CHECK_REGISTRY: 'REGISTRY|REGISTERED' };
  const fill = (reason) => (f) => { let code = ''; return f.map(([k, v]) => { if (k === 'code') code = v; return [k, k === 'answer' && want[code] ? want[code] : k === 'all:PAID_NO_LINE' ? 'FINDING|ACCEPT|PAID_NO_LINE' : k === 'reason' ? reason : v]; }); };
  t = await send(t, 'answer', fill('x'), 409);
  assert.equal(said(t), 'Not done: write the reason in a few words: reason.');
  t = await send(t, 'answer', fill('Checked with the documents'));
  assert.equal(said(t), '5 answers are saved; 8 open problems are left.');
  assert.ok(t.includes('No invoice, answered by you') && t.includes('the wrong kind of account') && !t.includes('Is this number in the GST/HST registry'));
});

test('something is said about one invoice: a cost that is partly business', async () => {
  let t = await page('?side=EXPENSE&year=2026');
  const doc = option(t, 'one', 'S-1');
  t = await send(t, 'one', put({ document_id: doc, answer: 'COST|MIXED', percent: '140', reason: 'Part of it is private' }), 409);
  assert.match(said(t), /above 0 and below 100: percent/);
  t = await send(t, 'one', put({ document_id: doc, answer: 'COST|MIXED', percent: '40', reason: 'Part of it is private' }));
  assert.match(said(t), /^The answer is saved; \d+ open problems are left\.$/);
  assert.match(t, /S-1<\/td><td class="num">56\.50<\/td><td class="num">2\.60<\/td>/);
});

test('a correction is drafted with its accounts and waits for the ledger', async () => {
  let t = await page('?side=EXPENSE&year=2026');
  const doc = option(t, 'correct', 'H-5');
  t = await send(t, 'correct', put({ document_id: doc }), 409);
  assert.equal(said(t), 'Not done: choose the ledger account: cost or income account.');
  t = await send(t, 'correct', put({ document_id: doc, account: '5200' }));
  const token = said(t).match(/^The entry is drafted with the word (TFAI-[A-Z]{8})\./)[1];
  assert.ok(t.includes(`<dd translate="no">${token}</dd>`) && t.includes('5200 Office supplies') && t.includes('Correction waits for the ledger') && t.includes('Not in the ledger (1)'));
  assert.equal((await worker.fetch(new Request(`${ORIGIN}/app/invoices/post`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx)).status, 404);
});

test('the kind of a ledger account is set by the user; the page asks for a new check', async () => {
  let t = await page('?side=EXPENSE&year=2026');
  assert.ok(t.includes('By its name: Cost without an invoice'));
  let account = '';
  t = await send(t, 'settings', (f) => f.map(([k, v]) => { if (k === 'account') account = v; return [k, k === 'kind' && account === '5900' ? 'COST' : k === 'names' ? 'Synthetic Trading; Synthetic Two' : k === 'reason' ? 'The fees come with an invoice' : v]; }));
  assert.equal(said(t), 'The kinds of the accounts are saved. Check the invoices again.');
  assert.ok(t.includes('Something changed since the last check') && t.includes('value="Synthetic Trading; Synthetic Two"'));
  if (FX.out) writeFileSync(FX.out, last);
});
