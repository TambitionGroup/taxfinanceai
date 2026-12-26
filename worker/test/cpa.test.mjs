// WP-16 (FU-73 to FU-79): the CPA page (cpa_view.js, web.js) and the six tax kinds of the Registers page. The Worker runs unchanged
// in Node against an isolated synthetic instance set up by tests/test_wp16_cpa_web.py; the user has a web session, every page and
// form goes through tfai_web_call, and K3 decides. Synthetic companies and amounts only.
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { cpaHtml, cpaRefusal } from '../src/cpa_view.js';
import { makeTranslator } from '../src/lang.js';
import { registerRefusal } from '../src/register_view.js';
import { ZH } from '../src/zh.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP16_FIXTURE ?? '{}');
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
const cookie = `__Host-tfai_s=${FX.token}`;
async function answer(res, status) {
  const t = await res.text();
  assert.equal(res.status, status, t.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? t.slice(0, 600));
  assert.ok(!t.includes('undefined') && !t.includes('[object') && !t.includes('NaN') && !t.includes('>null<') && !t.includes('"null"'), 'a value that is not there is shown');
  return t;
}
const open = async (path, status = 200) => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/${path}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of a page as the browser sends it, with the values of `put` typed in
async function send(text, action, put = {}, status = 200) {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === action);
  assert.ok(f, `no form ${action}`);
  const list = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
    if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected>/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
    else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  for (const k of Object.keys(put)) assert.ok(list.some(([n]) => n === k), `the form has no field ${k}`);
  return answer(await worker.fetch(new Request(`${ORIGIN}${action}`, { method: 'POST', body: new URLSearchParams(list.map(([k, v]) => [k, put[k] ?? v])).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
}
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');
const chosen = (t, name) => unescape(t.match(new RegExp(`name="${name}"[^>]*>(.*?)</select>`, 's'))?.[1].match(/value="([^"]*)" selected/)?.[1] ?? '');
const value = (t, name) => unescape(t.match(new RegExp(`name="${name}" value="([^"]*)"`))?.[1] ?? '');
const SAVE = '/app/registers/save';

test('a refusal is said in words with its code', () => {
  assert.equal(cpaRefusal({ code: 'E-PACKAGE-YEAR' }), 'only a closed year goes to the archive');
  assert.match(cpaRefusal(undefined), /E-UNAVAILABLE/);
  assert.match(registerRefusal({ code: 'E-REGISTER-RULE', rule: 'ABOVE_LIMIT', field: 'limit', kind: 'ASSOCIATE' }), /^the business limit is at most 500,000: Business limit allocated to it/);
});

test('every sentence that the working papers can say on the page has its Chinese', () => {
  const t = makeTranslator(ZH);
  const built = ['1 shareholder(s) with 10% or more.', 'Pay was recorded for 2 employee(s).', '2 supplier(s) answered yes, 1 not answered.', '2 supplier(s) answered yes.', '3 supplier(s) not answered.', '500,000, times 200 days over 365', 'Given for the year, times 200 days over 365',
    '10 2/3% of 4,000.00', '8.3% of 500,000.00', '8.55% of 500,000.00, the rate weighted by days before and after 2026-07-01', 'Could not be written: E-OUTPUT-PDF', 'Class 10', 'Class 10.1, Car', 'Class 14.1, Goodwill and other eligible capital', 'Tax year to 2026-12-31', '2021-01-01 to 2021-12-31', 'Line 335',
    'Donations', 'Grip'];
  assert.ok(FX.says.length > 150);
  assert.deepEqual([...FX.says, ...built].filter((x) => t(x) === null), []);
});

test('the page names what is missing first, and shows no tax before the answers are there; the menu leads to it', async () => {
  const t = await open('cpa?year=2026');
  assert.ok(t.includes(`href="/app/c/${FX.a}/cpa" aria-current="page"`) && t.includes('<b translate="no">2026 (1 January 2026 to 31 December 2026)</b>') && t.includes(`/app/c/${FX.a}/cpa?year=2025`));
  assert.ok(t.indexOf('What is missing') < t.indexOf('id="package"') && t.indexOf('id="package"') < t.indexOf('id="figures"'));
  for (const x of ['Answers are missing. The tax is worked out once they are there.', 'Was the company a Canadian-controlled private corporation all year?', `registers?new=TAX_YEAR#form`, 'The account has no GIFI code.', '5900 Sundry', 'Debits and credits agree',
    'The tax is not worked out yet.', '1,000.00', 'Capital cost allowance: Schedule 8', 'Every corporation, also without tax.', 'Not certain yet', 'No line of a filed or assessed return is entered.', 'Draft for the CPA. Nothing is filed.'])
    assert.ok(unescape(t).includes(x), x);
  assert.ok(!t.includes('action="/app/cpa/archive"'), 'an open year has no archive');
  // without a choice, and for a year that the company does not have: the present year, today being 2027-03-10
  for (const p of ['cpa', 'cpa?year=2035']) assert.ok((await open(p)).includes('<b translate="no">2027 (1 January 2027 to 31 December 2027)</b>'), p);
  for (const y of ['2021', '2023', '2024', '2028']) assert.ok((await open(`cpa?year=${y}`)).includes(`<b translate="no">${y} (`), y);
});

test('the answers of the year are given on the page Registers, and the same entry opens again', async () => {
  let t = await open('registers?year=2026&new=TAX_YEAR');
  assert.equal(value(t, 'v_year_end'), '2026-12-31');
  t = await send(t, SAVE, { v_ccpc: 'YES', v_associated: 'NO', v_psb: 'NO', v_establishments: 'ONTARIO', v_aaii: '70,000.00', v_loss_applied: '5,000.00' });
  assert.equal(said(t), 'Saved: 1.');
  assert.ok(t.includes('Personal services business') && t.includes('70,000.00'));
  t = await open('registers?year=2026&new=TAX_YEAR');
  assert.ok(t.includes('Save the change') && value(t, 'v_aaii') === '70000.00' && chosen(t, 'v_ccpc') === 'YES');
  t = await open('cpa?year=2026');
  for (const x of ['Every answer is there. The draft is worked out.', 'Taxable income and tax', '19% of the least of active income, taxable income and the reduced limit', 'Total tax payable']) assert.ok(t.includes(x), x);
  assert.ok(!t.includes('NEED_') && !t.includes('Was the company a Canadian-controlled'));
});

test('the other five kinds are entered: a line of the return, the outcome of a return, a balance, a class and a corporation', async () => {
  let t = await open('registers?year=2026&new=TAX_LINE');
  t = await send(t, SAVE, { v_basis: 'FILED', v_form: 'T2', v_code: '30', v_amount: '800,000.00' }, 409);
  assert.match(said(t), /a line has three digits, a GIFI code four|this entry is not right/);
  t = await send(t, SAVE, { v_code: '300' });
  assert.equal(said(t), 'Saved: 1.');
  t = await open('cpa?year=2026');
  assert.ok(t.slice(t.indexOf('id="compared"')).includes('800,000.00') && t.includes('Different'));
  const link = unescape(t).match(/registers(\?new=RETURN&type=T4A&of=2026)#form/);
  t = await open(`registers${link[1]}&year=2026`);
  assert.deepEqual([chosen(t, 'v_type'), value(t, 'v_year')], ['T4A', '2026']);
  t = await send(t, SAVE, { v_state: 'PREPARED' });
  assert.equal(said(t), 'Saved: 1.');
  t = await open('registers?year=2026&new=RETURN');  // without a type nothing is chosen
  assert.deepEqual([chosen(t, 'v_type'), value(t, 'v_year')], ['', '']);
  t = await open('registers?year=2026&new=ASSOCIATE');
  assert.match(said(await send(t, SAVE, { v_name: 'Holding Example Inc', v_relation: 'RELATED', v_number: '123456782' }, 409)), /Business number/);
  t = await send(t, SAVE, { v_name: 'Holding Example Inc', v_relation: 'RELATED', v_number: '123456782 RC0001' });
  assert.ok(said(t) === 'Saved: 1.' && t.includes('Related only'));
  t = await send(await open('registers?year=2026&new=TAX_BALANCE'), SAVE, { v_type: 'CDA', v_day: '2025-12-31', v_amount: '10.00', v_status: 'CONFIRMED_BY_CPA' });
  assert.equal(said(t), 'Saved: 1.');
  t = await send(await open('registers?year=2026&new=CCA_CLASS'), SAVE, { v_class: '8', v_opening: '1,274.80', v_basis: 'ESTIMATE' });
  assert.equal(said(t), 'Saved: 1.');
});

test('a written package shows its files, what it lacks, and a finished year can be archived', async () => {
  const t = await open('cpa?year=2025');
  const part = t.slice(t.indexOf('id="package"'), t.indexOf('id="figures"'));
  assert.ok(part.includes('Finished') && part.includes('Not complete. Missing:') && part.includes('Left out') && part.includes('action="/app/cpa/archive"'));
  const links = [...part.matchAll(/href="(https:\/\/drive\.google\.com\/file\/d\/[A-Za-z0-9_-]+\/view)" target="_blank" rel="noopener noreferrer">([^<]*)</g)].map((m) => m[2]);
  assert.ok(links.some((x) => x.endsWith('.zip')) && links.some((x) => x.startsWith('00') && x.endsWith('.pdf')) && links.length > 10, links.join('; '));
  assert.ok(part.includes('No trial balance of the last day of the fiscal year') || part.includes('No data of this kind for the year'));
  if (FX.out) writeFileSync(`${FX.out}/2025.html`, t);
});

test('the package is ordered once and shows that it is being written; an open year cannot be archived', async () => {
  let t = await open('cpa?year=2026');
  t = await send(t, '/app/cpa/package');
  assert.match(said(t), /^The CPA package is ordered\./);
  assert.ok(t.includes('The papers are being written') && !t.includes('action="/app/cpa/package"'));
  if (FX.out) writeFileSync(`${FX.out}/2026.html`, t);
  const csrf = value(t, 'csrf');
  const post = (path, body) => worker.fetch(new Request(`${ORIGIN}/app/cpa/${path}`, { method: 'POST', body: new URLSearchParams({ csrf, company_id: FX.a, ...body }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx);
  assert.equal(said(await answer(await post('package', { fiscal_year: '2026', period_end: '2026-12-31' }), 200)), 'It is being written already.');
  assert.match(said(await answer(await post('archive', { fiscal_year: '2026', period_end: '2026-12-31' }), 409)), /only a closed year goes to the archive/);
  assert.match(said(await answer(await post('archive', { fiscal_year: '2026', period_end: 'x' }), 409)), /no such fiscal year/);
  assert.equal((await post('send', { fiscal_year: '2026', period_end: '2026-12-31' })).status, 404);
});

test('names, files and addresses of others cannot become part of the page', () => {
  const x = '"><script>1</script>';
  const st = { ok: true, years: [{ period_end: '2026-12-31' }], fiscal_year: 2026, period_end: '2026-12-31', year_state: x, state: x, questions: [{ code: x, says: x, name: x, day: x }], missing: [], trial_balance: { state: x, day: x }, applies: [{ schedule: x, title: x, state: x, why: x }], returns: [{ type: x, period: x, applies: x, why: x, year: x }],
    compared: [{ basis: 'FILED', form: x, code: x, label: x, state: x }], cca: { lines: [{ class: x, title: x, vehicle: x }] }, tax: [{ form: 'T2', code: x, label: x, amount: 1, rule: x }], blocked: x,
    packages: [{ type: x, stage: 'FAILED', code: x, missing: [{ title: x }], papers: [{ part: x, title: x, state: x, why: x, files: [{ file_id: x, name: x }, { file_id: 'abc', name: x }] }], files: [{ files: [{ file_id: `a/../${x}`, name: x }] }] }] };
  const { top, figures } = cpaHtml(st, x, x, { name: x, year: 2026, start: '2026-01-01', end: '2026-12-31' });
  const body = top + figures;
  assert.ok(!body.includes('<script') && !body.includes('/a/..') && body.includes('/file/d/abc/view'));
});
