// WP-17 (FU-51 to FU-54): the page Office and vehicle (costs_view.js, web.js). The Worker runs unchanged in Node against an isolated
// synthetic instance set up by tests/test_wp17_costs_web.py; the user has a web session, every page and form goes through
// tfai_web_call, and K3 decides. Synthetic companies and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { costRefusal } from '../src/costs_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP17_FIXTURE ?? '{}');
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
const page = async (query = '', status = 200, name = 'costs') => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/${name}${query}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of the page as the browser sends it; `change` works on its list of [name, value]
async function send(text, action, change = (f) => f, status = 200, name = 'costs') {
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

test('a refusal is said in words, with the line of a table', () => {
  assert.equal(costRefusal({ code: 'E-INPUT-NUMBER', field: 'areas', row: 2 }), 'this number is not right: areas of the home (line 2)');
  assert.match(costRefusal(undefined), /E-UNAVAILABLE/);
});

test('before anything is set the page asks for the home and the vehicle; the menu leads to it', async () => {
  let t = await page();
  assert.ok(t.includes(`href="/app/c/${FX.a}/costs" aria-current="page"`) && t.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>') && t.includes('were not checked yet'));
  assert.ok(t.includes('No confirmed areas yet.') && t.includes('Nothing is said about the vehicle yet.') && t.includes('$0.73') && t.includes('kilometres or miles is not said'));
  t = await send(t, 'check');
  assert.match(said(t), /^Checked: 8 invoices, \d+ open problems\.$/);
  t = await page('?side=EXPENSE&year=2026', 200, 'invoices');
  assert.ok(t.includes('Costs of a home, but nothing is said about the home') && t.includes('A mileage report, but nothing is said about the vehicle') && t.includes(`href="/app/c/${FX.a}/costs">Answer it on the page Office and vehicle`));
  assert.ok((await page('?year=2031')).includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>'), 'a year the company does not have: the present one');
});

test('the home is set with its areas, its rent and the kinds of cost', async () => {
  let t = await page();
  t = await send(t, 'area', put({ business_area: 'wide', total_area: '1,000' }), 409);
  assert.equal(said(t), 'Not done: this number is not right: area of the office.');
  t = await send(await page(), 'area', put({ business_area: '275', total_area: '1,000' }));
  assert.equal(said(t), 'The areas are saved. The business share is 27.5%.');
  t = await send(t, 'office', put({ landlord: 'Birchgrove Properties', amount: '2,000.00', day: '1', 'in:WATER': 'yes', 'kind:INTERNET': '50', 'account:RENT': '5600', 'account:ELECTRICITY': '5610', 'account:INTERNET': '5620', names: 'Sam Example', effective_from: '2026-01-01', reason: 'As the lease says' }));
  assert.equal(said(t), 'The home is saved: 27.5% is business. Check the costs again.');
  assert.ok(t.includes('<dd>27.5%</dd>') && t.includes('value="Rest of the home"') && t.includes('value="2000.00"') && t.includes('2,000.00'));
});

test('the form of a home that is set sends the same again', async () => {
  const t = await send(await page(), 'office', put({ reason: 'Nothing changed' }));
  assert.equal(said(t), 'The home is saved: 27.5% is business. Check the costs again.');
});

test('the vehicle is set, and the report is read with the unit the user gives', async () => {
  let t = await send(await page(), 'vehicle', put({ description: 'Own car', names: 'Sam Example', 'account:ALLOWANCE': '5700', 'account:TOLL': '5710', 'account:PARKING': '5710', effective_from: '2026-01-01', reason: 'The car is in the own name' }));
  assert.equal(said(t), 'The vehicle is saved. Check the costs again.');
  t = await send(t, 'mileage', put({ reason: 'Nothing given' }), 409);
  assert.match(said(t), /the report cannot be read; check the unit/);
  t = await send(t, 'mileage', put({ unit: 'KM', reason: 'The app is set to kilometres' }));
  assert.equal(said(t), 'The report is read: 9 trips. Check the costs again.');
  // 1,200 km at 73 cents in January; the step at 5,000 km lies in April; June waits for its trip
  assert.ok(t.includes('876.00') && t.includes('Trips to be answered') && !t.includes('Help to read a report'));
});

test('a question about trips is answered on the page Invoices', async () => {
  const want = { TRIPS_UNRESOLVED: 'TRIP|BUSINESS', INCLUDED_IN_RENT: 'COST|PERSONAL', IN_ALLOWANCE: 'COST|PERSONAL' };
  let t = await send(await page(), 'check');
  t = await page('?side=EXPENSE&year=2026', 200, 'invoices');
  assert.ok(t.includes('Were these trips for the business? (1)') && t.includes('This cost is included in the rent (1)') && t.includes('A vehicle cost that the allowance already covers (1)') && t.includes('>Vehicle allowance<'));
  t = await send(t, 'answer', (f) => { let code = ''; return f.map(([k, v]) => { if (k === 'code') code = v; return [k, k === 'answer' && want[code] ? want[code] : k === 'reason' ? 'A visit to a customer' : v]; }); }, 200, 'invoices');
  assert.match(said(t), /^3 answers are saved; \d+ open problems are left\.$/);
  assert.ok(!t.includes('Were these trips for the business?'));
});

test('one entry for each month is drafted and listed for the ledger', async () => {
  let t = await page();
  assert.ok(t.includes('One entry holds a whole month.') && !t.includes('Trips to be answered'));
  t = await send(t, 'entry', put({ month: '' }));
  assert.match(said(t), /^\d+ entries are drafted\. Enter them in the ledger; they are listed below\.$/);
  assert.ok(t.includes('Enter these in the ledger') && t.includes('5600 Office rent') && t.includes('2400 Due to shareholder') && t.includes('Correction waits for the ledger'));
  assert.equal((await worker.fetch(new Request(`${ORIGIN}/app/costs/post`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx)).status, 404);
  if (FX.out) writeFileSync(FX.out, last);
});

test('OD-115: Home shows the same sums as this page for one fiscal year, and each of its buttons works for that year', async () => {
  const home = async (query = '') => answer(await worker.fetch(new Request(`${ORIGIN}/app/?company=${FX.a}${query}`, { headers: { cookie } }), env, ctx), 200);
  const costs = await page('?year=2026');
  const rows = costs.slice(costs.indexOf('id="documents"')).match(/<tr><td[^>]*>[^]*?<\/tr>/g).map((r) => [...r.matchAll(/<td[^>]*>([^]*?)<\/td>/g)].map((m) => m[1]));
  const cents = (x) => Number(x.replaceAll(',', '').replace('.', ''));
  const sum = (names) => rows.filter((r) => names.includes(r[1]) && r[6]).reduce((n, r) => n + cents(r[6]), 0);
  const area = (t, name) => t.match(new RegExp(`<article class="card" id="area-${name}">[^]*?</article>`))[0];
  let t = await home('&year=2026');
  assert.ok(t.includes('<strong><span>Fiscal year</span> <span translate="no">2026</span></strong>'), 'the fixture has this fiscal year');
  const shown = (name) => cents(area(t, name).match(/<dt>Company part<\/dt><dd translate="no">([0-9.,]+) CAD/)[1]);
  assert.equal(shown('office'), sum(['Rent', 'Electricity', 'Gas or heating', 'Water', 'Internet', 'Home insurance', 'Another cost of the home']));
  assert.equal(shown('vehicle'), sum(['Vehicle allowance', 'Tolls', 'Parking', 'Fuel, repair or insurance']));
  assert.ok(shown('office') > 0 && shown('vehicle') > 0);
  // every button of the six areas, as the browser sends it
  const texts = {};
  for (const [name, action] of [['costs', 'check'], ['check', 'invoices'], ['cpa', 'package'], ['papers', 'generate']]) texts[name] = said(await send(await home('&year=2026'), action, undefined, name === 'papers' ? 409 : 200, name));
  assert.match(texts.costs, /^Checked: \d+ invoices/);
  assert.match(texts.check, /^Check completed\. Records compared: \d+\. Differences: \d+\.$/);
  assert.equal(texts.cpa, 'The CPA package is ordered. Every paper is written again where something changed.');
  assert.equal(texts.papers, 'No automation agent is bound to this company, so nothing can be written to Google Drive.');
  t = await home('&year=2026');
  assert.ok(!t.includes('action="/app/cpa/package"') && /reports? (is|are) being written|No report of this fiscal year yet/.test(area(t, 'reports')));
  // an address with something else shows the present year
  assert.ok((await home('&year=x')).includes('<strong><span>Fiscal year</span> <span translate="no">2026</span></strong>'));
});

test('a cost that is not among the invoices is entered with its receipt, reviewed, and only then counts', async () => {
  const press = (values, ...more) => (f) => [...put(values)(f), ...more];
  const gas = { use: 'GAS', party: 'Example Gas', date: '2026-04-02', from_date: '2026-03-01', to_date: '2026-03-31', total: '339.00', tax: '39.00', payer: 'OWNER', paid_by: 'Sam Example', source_id: FX.receipt };
  let t = await page('?year=2026');
  assert.ok(t.includes('Costs that are not among the invoices') && t.includes('<summary>Enter a cost</summary>'));
  assert.match(said(await send(t, 'item', put({ ...gas, paid_by: '' }), 409)), /^Not done: .*: who paid\.$/);
  t = await send(await page('?year=2026'), 'item', put(gas));
  assert.equal(said(t), 'The cost is entered. It counts after its review.');
  const row = () => t.slice(t.indexOf('id="items"')).match(/<tr><td>Gas or heating<\/td>.*?<\/tr>/s)[0].replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim();
  assert.equal(row(), 'Gas or heating 1 339.00 0 0.00');
  assert.ok(!t.slice(t.indexOf('id="documents"')).includes('Example Gas'), 'not in the documents before the review');
  // R-043: the receipt opens on this page and Back leads to the list
  const paper = await page(`?original=${FX.receipt}`);
  assert.ok(paper.includes('<section class="panel" id="original">') && paper.includes('title="The original"') && paper.includes(`/app/c/${FX.a}/costs#items">`));
  assert.equal(said(await send(t, 'review', press({}, ['decision', 'REJECT']), 409)).startsWith('Not done: '), true);
  t = await send(await page('?year=2026'), 'review', press({}, ['decision', 'ACCEPT']));
  assert.equal(said(t), 'The cost is accepted and counts in the reports.');
  assert.equal(row(), 'Gas or heating 0 0.00 1 339.00');
  t = await send(t, 'check');
  assert.ok(t.slice(t.indexOf('id="documents"')).includes('Example Gas'));
});
