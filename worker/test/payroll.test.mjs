// WP-14 (FU-40 to FU-46): the employees' numbers (worker/src/sin.js) and the Payroll pages (payroll_view.js, web.js). The Worker
// runs unchanged in Node against an isolated synthetic instance set up by tests/test_wp14_payroll_web.py; the user has a web
// session, every page and form goes through tfai_web_call, and K3 decides. Synthetic people and amounts only; the one number is
// a fictitious one (numbers that start with 0 are never issued).
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { handleAgent, withoutBackupSecret } from '../src/backup.js';
import { payrollRefusal } from '../src/payroll_view.js';
import { openSins, sealer, sinDigits } from '../src/sin.js';
import { untranslated } from './chinese.mjs';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP14_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const SIN = '046 454 286';
const KEY = 'ab'.repeat(32);
const [C1, C2, E1, E2] = ['c1', 'c2', 'e1', 'e2'].map((x) => `${x}000000-0000-4000-8000-000000000001`);
guardNetwork();

test('a number needs nine digits and the right check digit', () => {
  for (const good of [SIN, '046454286', '046-454-286', ' 046 454 286 ']) assert.equal(sinDigits(good), '046454286');
  for (const bad of ['046 454 287', '064 454 286', '46 454 286', '046 454 2860', '000 000 000', '046.454.286', 'abc', '', null]) assert.equal(sinDigits(bad), null, String(bad));
});

test('encrypted for one employee of one company, opened with the right key and record only', async () => {
  const seal = sealer({ SIN_KEY: KEY });
  const a = await seal(C1, E1, SIN);
  const b = await seal(C1, E1, SIN);
  assert.match(a.cipher, /^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{34}$/);
  assert.match(a.key, /^[0-9a-f]{16}$/);
  assert.equal(a.last3, '286');
  assert.notEqual(a.cipher, b.cipher);  // a new nonce each time
  assert.equal(a.key, createHash('sha256').update(`tfai-sin-key:${KEY}`).digest('hex').slice(0, 16));
  const x = { employee_id: E1, ...a };
  const env = { SIN_KEY: KEY };
  assert.deepEqual(await openSins(env, C1, [x]), { [E1]: SIN });
  assert.deepEqual(await openSins({ SIN_KEY: KEY.toUpperCase() }, C1, [x]), { [E1]: SIN });
  assert.deepEqual(await openSins(env, C2, [x]), {}, 'another company');
  assert.deepEqual(await openSins(env, C1, [{ ...x, employee_id: E2 }]), {}, 'another employee');
  assert.deepEqual(await openSins({ SIN_KEY: 'cd'.repeat(32) }, C1, [x]), {}, 'another key');
  assert.deepEqual(await openSins({}, C1, [x]), {}, 'no key');
  assert.deepEqual(await openSins(env, C1, [{ ...x, cipher: a.cipher.replace(/\.(.)(?=[^.]*$)/, (m, c) => (c === 'A' ? '.B' : '.A')) }, null, {}]), {}, 'a changed ciphertext');
  assert.deepEqual(await openSins(env, C1, undefined), {});
  assert.deepEqual(await seal(C1, E1, '046 454 287'), { refused: 'SIN' });
  assert.deepEqual(await seal(C1, 'x', SIN), { refused: 'SIN' });
  for (const k of [undefined, '', 'ab', `${KEY}00`]) assert.deepEqual(await sealer({ SIN_KEY: k })(C1, E1, SIN), { refused: 'KEY' });
});

test('only the agent gets a number, and only with the order that needs it; no other handler holds the key', async () => {
  const sealed = await sealer({ SIN_KEY: KEY })(C1, E1, SIN);
  const secrets = [{ employee_id: E1, cipher: sealed.cipher, key: sealed.key }];
  const ask = async (tool, r, env = { SIN_KEY: KEY }) => (await handleAgent(new Request(`${ORIGIN}/agent/v1/${tool}`, { method: 'POST', body: '{}' }), env,
    { query: async () => [{ r: structuredClone(r) }] })).json();
  const next = { ok: true, result: { folders: [], output: { company_id: C1, output_id: 'o', secrets } } };
  assert.deepEqual((await ask('agent_desk_next', next)).result.output, { company_id: C1, output_id: 'o', secrets: { [E1]: SIN } });
  assert.deepEqual((await ask('agent_desk_next', next, {})).result.output.secrets, {});
  assert.deepEqual((await ask('agent_desk_ack', next)).result.output.secrets, secrets, 'another tool: unchanged');
  assert.equal('secrets' in (await ask('agent_desk_next', { ok: true, result: { output: { company_id: C1 } } })).result.output, false);
  assert.equal((await ask('agent_desk_next', { ok: true, result: { output: null } })).result.output, null);
  assert.deepEqual(withoutBackupSecret({ SIN_KEY: KEY, BACKUP_DATABASE_URL: 'x', DATA_CLASS: 'SYNTHETIC' }), { DATA_CLASS: 'SYNTHETIC' });
});

test('a refusal is said in words with its code and what it is about', () => {
  assert.equal(payrollRefusal({ code: 'E-INPUT-NUMBER', field: 'week_hours', min: 1, max: 60 }), 'a number is not in its range: week hours, 1 to 60');
  assert.match(payrollRefusal({ code: 'E-TIMESHEET', field: 'rows', findings: [{ code: 'MISSING_DAY', date: '2027-01-04' }] }), /a day is missing 2027-01-04$/);
  assert.match(payrollRefusal({ code: 'E-TIMESHEET', field: 'rows', findings: ['2027-01-04', '2027-01-05', '2027-01-04'].map((date) => ({ code: 'BAD_HOURS', date })) }),
    /: hours that are not a number or are above 24 in a day 2027-01-04, 2027-01-05$/);
  assert.match(payrollRefusal(undefined), /E-UNAVAILABLE/);
});

// ------------------------------------------------------------------------------------------ the pages
const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
after(() => pool.end());
const B = FX.binding ?? {};
const seen = [];
const worker = createWorker({ query: () => async (text, params) => {
  seen.push(JSON.stringify(params));
  return (await pool.query(text, params)).rows;
}, fetch: async (u) => { throw new Error(`unexpected outbound request ${String(u)}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret',
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class, SIN_KEY: KEY };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const CSRF = createHash('sha256').update(`csrf:${FX.token}`, 'utf8').digest('hex');
const html = [];
async function answer(res, status) {
  const t = await res.text();
  html.push(t);
  assert.equal(res.status, status, t.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? t.slice(0, 600));
  return t;
}
const page = async (view, status = 200) => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/${view}`, { headers: { cookie: `__Host-tfai_s=${FX.token}` } }), env, ctx), status);
// one form of the page as the browser sends it: the values it shows, then the user's
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
function fields(text, action, has = '') {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === `/app/payroll/${action}` && m[2].includes(has));
  assert.ok(f, `no form ${action} ${has}`);
  const out = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)">(.*?)<\/select>/gs)) {
    if (m[2]) out.push([m[2], unescape((m[3].match(/<option value="([^"]*)" selected>/) ?? m[3].match(/<option value="([^"]*)"/))[1])]);
    else out.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  return out;
}
async function send(text, action, values = {}, { has = '', status = 200, environment = env, press } = {}) {
  const f = fields(text, action, has);
  const names = new Set(f.map(([k]) => k));
  for (const k of Object.keys(values)) assert.ok(names.has(k), `the form ${action} has no field ${k}`);
  const body = new URLSearchParams(f.map(([k, v]) => [k, k in values && !Array.isArray(values[k]) ? values[k] : v]));
  for (const [k, list] of Object.entries(values)) {
    if (!Array.isArray(list)) continue;
    body.delete(k);
    for (const v of list) body.append(k, v);
  }
  if (press) body.append(...press);
  return answer(await worker.fetch(new Request(`${ORIGIN}/app/payroll/${action}`, { method: 'POST', body: body.toString(),
    headers: { cookie: `__Host-tfai_s=${FX.token}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), environment, ctx), status);
}
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');
let period;

test('an empty Payroll page offers the first employee; the menu leads to it', async () => {
  const t = await page('payroll');
  assert.ok(t.includes(`href="/app/c/${FX.a}/payroll" aria-current="page"`));
  assert.ok(t.includes('No employee yet.') && t.includes('Nothing waits for you.') && t.includes('CRA, T4127'));
  // Owner, 2026-12-24: by fiscal year (here June to May); only the T4 goes by calendar year, the one whose last day the year holds
  // R-033, R-162: the year is chosen in the head of the page, is named by the year in which it starts and stands there with its dates
  assert.ok(t.includes('<b translate="no">2026 (1 June 2026 to 31 May 2027)</b>') && t.includes(`href="/app/c/${FX.a}/payroll?year=all"`));
  const forms = [...t.matchAll(/action="\/app\/payroll\/report">.*?<\/form>/gs)].map((m) => [m[0].match(/name="report" value="(\w+)"/)[1], m[0].match(/name="year" value="(\d+)"/)?.[1]]);
  assert.deepEqual(forms, [['PAYROLL_REGISTER', '2026'], ['PAYROLL_REMITTANCES', '2026'], ['T4_DRAFTS', '2026'], ['EMPLOYEE_LIST', undefined]]);
  // a year that the company does not have changes nothing: the page shows the present one and says so in its head
  const none = await page('payroll?year=2031');
  assert.ok(none.includes('<b translate="no">2026 (1 June 2026 to 31 May 2027)</b>') && none.includes('value="PAYROLL_REGISTER"') && !/2031 \(|June 2031|value="2031"/.test(none));
  // "All": this page can show one fiscal year only and names it
  const all = await page('payroll?year=all');
  assert.ok(all.includes('<b>All</b>') && all.includes('The figures and buttons on this page are for one fiscal year:'));
  await page('payroll/00000000-0000-4000-8000-000000000000', 404);
});

test('an employee and the number: stored encrypted, shown as three digits, a wrong one refused without an echo', async () => {
  let t = await page('payroll');
  const who = { name: 'Synthetic <Worker>', address: '1 Example Road, Toronto ON', start_date: '2027-01-04', effective_from: '2027-01-04', rate: '25.00', frequency: 'BIWEEKLY', vacation_method: 'EACH_PERIOD', dental_code: '1' };
  t = await send(t, 'employee', { ...who, week_hours: '99' }, { status: 409 });
  assert.match(said(t), /^Not done: a number is not in its range: week hours, 1 to 60/);
  t = await send(t, 'employee', who);
  assert.equal(said(t), 'E001 is saved, version 1.');
  assert.ok(t.includes('E001 Synthetic &lt;Worker&gt;') && !t.includes('<Worker>') && t.includes('Enter the social insurance number'));
  t = await send(t, 'sin', { sin: '046 454 287' }, { status: 409 });
  assert.match(said(t), /check digit/);
  t = await send(t, 'sin', { sin: SIN }, { status: 409, environment: { ...env, SIN_KEY: '' } });
  assert.match(said(t), /Worker secret SIN_KEY/);
  t = await send(t, 'sin', { sin: SIN });
  assert.equal(said(t), 'The number of E001 is stored, encrypted.');
  assert.ok(t.includes('*** *** 286'));
  t = await send(t, 'employee', { effective_from: '2027-01-04', rate: '26.00' }, { has: 'name="employee_id"' });
  assert.equal(said(t), 'E001 is saved, version 2.');
});

test('from the pay period over the hours to the calculated pay slip', async () => {
  let t = await page('payroll');
  t = await send(t, 'period', { start_date: '2027-01-03', end_date: '2027-01-16', pay_date: '2027-01-22' });
  assert.match(said(t), /1 timesheets are being written/);
  period = t.match(new RegExp(`/app/c/${FX.a}/payroll/([0-9a-f-]{36})"`))[1];
  t = await page(`payroll/${period}`);
  assert.ok(t.includes('Waits for the filled in file'));
  t = await send(t, 'calculate', {}, { status: 409 });
  assert.match(said(t), /confirm the CRA rates first|a timesheet is not accepted yet/);
  const hours = (n) => Array.from({ length: 14 }, (_, i) => ([0, 6, 7, 13].includes(i) ? '' : n));
  t = await send(t, 'timesheet', { regular: hours('25'), reason: 'Synthetic paper timesheet' }, { status: 409 });
  assert.match(said(t), /above 24 in a day 2027-01-04, 2027-01-05/);
  t = await send(t, 'timesheet', { regular: hours('8'), reason: 'Synthetic paper timesheet' });
  assert.equal(said(t), 'The hours are recorded: 80.');
  assert.ok(t.includes('Entered and confirmed') && t.includes(`name="period_id" value="${period}"`), 'the same period page comes back');
  await send(await page('payroll'), 'rates', { pack: 'T4127-124' }, { has: 'T4127-124' });
  t = await send(await page(`payroll/${period}`), 'amount', { kind: 'BONUS', amount: '100.00', reason: 'Synthetic bonus' });
  assert.equal(said(t), 'The amount is saved.');
  t = await send(t, 'calculate');
  assert.match(said(t), /^The pay is calculated/);
  assert.match(t, /<td class="num">2,267\.20<\/td>/);  // (80 h x 26.00 + 100.00) x 1.04
  assert.ok(t.includes('CPP') && t.includes('How it was calculated') && t.includes('Payroll deductions owed to the CRA'));
});

test('the figures of the pay slip that was paid: a difference is shown, the right ones make it final, and it can be opened again', async () => {
  let t = await page(`payroll/${period}`);
  assert.ok(t.includes('>signed scan.pdf</option>'));
  const cell = [...t.match(/<th class="num">Gross pay<\/th>.*?<\/table>/s)[0].matchAll(/<td class="num">([0-9.,]*)<\/td>/g)].slice(0, 7).map((m) => m[1].replace(/,/g, ''));
  const figures = Object.fromEntries(['gross', 'vacation', 'cpp', 'cpp2', 'ei', 'tax', 'net'].map((k, i) => [k, cell[i]]));
  t = await send(t, 'returned', { ...figures, net: '1.00' });
  assert.match(said(t), /differ from the calculation/);
  assert.match(t, /<ul><li>Net pay: calculated [0-9,]+\.[0-9]{2}, on the pay slip 1\.00<\/li><\/ul>/);
  t = await send(t, 'returned', figures);
  assert.match(said(t), /agree with the calculation/);
  assert.ok(t.includes('<dt>State</dt><dd>Final</dd>') && !t.includes('action="/app/payroll/calculate"'));
  t = await send(t, 'reopen', { reason: 'Synthetic correction' });
  assert.equal(said(t), 'The pay period is open again.');
  t = await send(t, 'calculate');
  assert.ok(t.includes('Calculated, waits for the approval') && t.includes('No payment is started.'));
});

test('a person approves the pay run: the pay slips and the payment notice follow, and a changed run is refused', async () => {
  let t = await page(`payroll/${period}`);
  t = await send(t, 'approve', { content_sha256: '0'.repeat(64) }, { status: 409 });
  assert.equal(said(t), 'Not done: the figures changed after this page was opened; look at them again.');
  t = await send(t, 'approve');
  assert.equal(said(t), 'The pay run is approved. 1 pay slips and the payment notice are being written to Google Drive.');
  assert.ok(t.includes('<dt>State</dt><dd>Final</dd>') && !t.includes('action="/app/payroll/calculate"'));
  // R-131: the net pay of each person and the amount for the CRA, each with its due date
  const notice = t.slice(t.indexOf('id="notice"'), t.indexOf('id="files"'));
  assert.match(notice, /E001 Synthetic &lt;Worker&gt;<\/span><\/td><td class="num">[0-9,]+\.[0-9]{2}<\/td><td class="nb">2027-01-22<\/td>/);
  assert.match(notice, /Canada Revenue Agency<\/td><td class="num">[0-9,]+\.[0-9]{2}<\/td><td class="nb">2027-02-15<\/td>/);
  assert.ok(notice.includes('This notice starts no payment.') && t.slice(t.indexOf('id="files"')).includes('Being written'));
  assert.deepEqual(untranslated(t), []);
});

test('a timesheet of another form: entered as it stands, confirmed with a reason, and the days that differ from the approved run are named', async () => {
  let t = await page('payroll');
  const row = (list, n = 14) => Array.from({ length: n }, (_, i) => list[i] ?? '');
  const five = ['2027-01-04', '2027-01-05', '2027-01-06', '2027-01-07', '2027-01-08'];
  t = await send(t, 'paper', { date: row(five), regular: row(['8', '8', '8', '8', '30']), printed_total: '37.5' }, { status: 409 });
  assert.equal(said(t), 'Not done: a day has more than 24 hours: day 5.');
  t = await send(t, 'paper', { date: row(five), regular: row(['8', '8', '8', '8', '7']), printed_total: '37.5', approval: 'NOT_APPROVED' });
  assert.equal(said(t), 'The timesheet is recorded. Confirm its hours below.');
  assert.match(t, /The days do not add up to the total on the timesheet<\/span>: <span>days 39(\.00?)?, total 37\.50?<\/span>/);
  assert.ok(t.includes('The timesheet says that it is not approved') && t.includes('A timesheet waits for your confirmation'));
  assert.deepEqual(untranslated(t), []);
  t = await send(t, 'decide', {}, { status: 409, press: ['decision', 'CONFIRM'] });
  assert.match(said(t), /^Not done: a text is missing or too long: reason/);
  t = await send(t, 'decide', { reason: 'Synthetic reason' }, { press: ['decision', 'CONFIRM'] });
  assert.equal(said(t), 'The hours are confirmed. An approved pay run is not changed; the differences are listed on this page.');
  assert.match(t.slice(t.indexOf('id="differences"')), /2027-01-08<\/td><td>Regular<\/td><td class="num">8(\.00)?<\/td><td class="num">7(\.00)?<\/td>/);
  assert.deepEqual(untranslated(t), []);
});

test('remittance type, opening figures and reports', async () => {
  let t = await page('payroll');
  assert.ok(/2027-01-01 to 2027-01-31<\/td><td class="nb">2027-02-15/.test(t), 'the remittance of January is due on February 15');
  t = await send(t, 'settings', { remitter: 'QUARTERLY', effective_from: '2027-04-01' });
  assert.equal(said(t), 'The remitter type is saved.');
  t = await send(t, 'opening', { until: '2026-12-31', gross: '1.00' }, { status: 409 });
  assert.match(said(t), /an amount is not right; write it as 1250\.00/);
  for (const report of ['PAYROLL_REGISTER', 'PAYROLL_REMITTANCES', 'EMPLOYEE_LIST']) {
    t = await send(t, 'report', {}, { has: `value="${report}"` });
    assert.match(said(t), /being written to Google Drive/);
  }
  // OD-115: the button of the area Payroll on Home orders the register of the fiscal year shown there
  const home = await answer(await worker.fetch(new Request(`${ORIGIN}/app/?company=${FX.a}&year=2026`, { headers: { cookie: `__Host-tfai_s=${FX.token}` } }), env, ctx), 200);
  assert.ok(home.includes('<strong><span>Fiscal year</span> <span translate="no">2026</span></strong>'));
  assert.deepEqual(fields(home, 'report', 'value="PAYROLL_REGISTER"').filter(([k]) => k !== 'csrf'), [['page_year', '2026'], ['company_id', FX.a], ['report', 'PAYROLL_REGISTER'], ['year', '2026'], ['period_end', '2027-05-31']]);
  t = await send(home, 'report', {}, { has: 'value="PAYROLL_REGISTER"' });
  assert.match(said(t), /being written to Google Drive/);
});

test('an unknown form does nothing; the number and the key are in no page and in no database call', async () => {
  const res = await worker.fetch(new Request(`${ORIGIN}/app/payroll/pay`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(),
    headers: { cookie: `__Host-tfai_s=${FX.token}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx);
  assert.equal(res.status, 404);
  const all = [...html, ...seen].join('\n');
  assert.ok(seen.length > 20 && !/046.?454.?28[67]/.test(all) && !all.includes(KEY));
  if (FX.out) writeFileSync(FX.out, html.at(-1));
});
