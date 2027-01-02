// FU-80, FU-81, UL-031, OD-082, OD-110: the Home page of one company and its question bar, from the tools' answers.
// Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { accountsHtml, documentsHtml, factsHtml, greeting, groupHtml, heroHtml, homeHtml, matters, nextFields, yearHtml } from '../src/home_view.js';
import { CHIPS, answer, monthOf, ruleOf } from '../src/ask.js';
import { acceptanceHtml, chooseInput, confirmListHtml, confirmRecordHtml } from '../src/review_view.js';
import { areasHtml } from '../src/areas_view.js';
import { untranslated } from './chinese.mjs';

const YEAR = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31', status: 'FINALIZED', rows: [{ name: 'Chequing <A>', data: true, months: [
  { month: '2025-06', state: 'RECEIVED' }, { month: '2025-07', state: 'MISSING' }, { month: '2026-05', state: 'NOT_DUE' }] }] };
const C = { company_id: '00000000-0000-4000-8000-00000000000a', legal_name: 'Synthetic <Co> Inc.' };
const D = { st: { ok: true, accepted: { version_no: 2, unresolved: [], content: {} } }, intake: { ok: true, binding: {} },
  n: { confirm: 1, exceptions: 0, decisions: 0 }, docs: { received: 3, unread: 2, latest: [{ name: '<i>x</i>.pdf', kind: 'BANK_STATEMENT',
    state: 'NOT_READ', received_at: '2026-12-23T03:00:00Z' }] }, years: [YEAR], year: YEAR, all: false, proposals: [],
  accounts: [{ name: 'Chequing', currency: 'CAD', last_statement: '2025-06-30', closing_minor: 123456 }] };
const QUIET = { ...D, n: {}, docs: { received: 0, unread: 0, latest: [] }, years: [], year: undefined };
const page = (d, on, x = {}, q = { chips: CHIPS }) => {
  const list = matters(d);
  return homeHtml({ c: C, d, list, current: list.find((m) => m.key === on) ?? list[0], x, csrf: 'k', q, foot: '' });
};

test('the year has one column for each month and one mark for each document', () => {
  const html = yearHtml(YEAR);
  assert.equal((html.match(/<th class="m">/g) ?? []).length, 12);
  assert.ok(html.includes('title="2025-07 missing"') && html.includes('title="2026-05 not due yet"'));
  assert.ok(html.includes('1 of 3') && html.includes('Chequing &lt;A&gt;') && !html.includes('<A>'));
});

test('what waits is in the order of the work, each with its window, and nothing waits when nothing does', () => {
  assert.deepEqual(matters(D).map((m) => [m.key, m.group]), [['unread', 'documents'], ['readings', 'figures'], ['missing', 'documents']]);
  const all = matters({ ...D, st: { ok: true, pending: { version_no: 3, unresolved: ['company/F-011'], content: {} } }, intake: { ok: true },
    n: { confirm: 1, exceptions: 2, decisions: 1 }, proposals: [{}] });
  assert.deepEqual(all.map((m) => m.key), ['fields', 'settings', 'agent', 'unread', 'readings', 'problems', 'decisions', 'proposals', 'missing']);
  assert.equal(all[0].title, '1 field of the settings is empty');
  // a field left empty in accepted settings blocks nothing: last
  assert.deepEqual(matters({ ...D, st: { ok: true, accepted: { version_no: 3, unresolved: ['company/F-011'], content: {} } } }).map((m) => m.key), ['unread', 'readings', 'missing', 'fields']);
  assert.equal(all[5].title, '2 problems are open');
  assert.deepEqual(matters(QUIET), []);
  const { title, html } = heroHtml(C, QUIET, [], undefined, new Date('2026-12-24T15:00:00Z'));
  assert.ok(title.includes('Good morning.') && title.includes('Nothing waits for you.'));
  assert.equal(html.match(/class="win lit"/g).length, 4);
  assert.equal(heroHtml(C, D, matters(D), matters(D)[0]).html.match(/class="win lit"/g).length, 2);
  assert.match(page(QUIET), /Everything that arrived is read/);
});

test('deadlines, payroll steps and invoice questions wait on Home too (WP-11, FU-62)', () => {
  const due = (days, more = {}) => ({ rule: 'T2-RETURN', from: '2026-01-01', to: '2026-12-31', due: '2027-06-30', days, ...more });
  const d = { ...D, deadlines: [due(20)], payroll: [{ code: 'TIMESHEET_WAITING', period_id: 'p', pay_date: '2026-12-31', employees: ['E1 <b>'] }],
    invoices: [{ side: 'EXPENSE', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 3 }, { side: 'INCOME', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 1 }] };
  assert.deepEqual(matters(d).map((m) => m.key), ['unread', 'readings', 'payroll', 'invoices', 'due', 'missing']);
  assert.deepEqual(matters({ ...d, deadlines: [due(20), due(7)] }).map((m) => m.key).slice(0, 2), ['due', 'unread'], 'within a week: before the documents');
  assert.equal(matters({ ...d, deadlines: [due(-1), due(3)] })[0].title, '1 deadline is late');
  assert.equal(matters(d)[3].title, '4 questions about invoices are open');
  const html = page({ ...d, deadlines: [due(5), { rule: 'REMITTANCE', from: '2026-11-01', to: '2026-11-30', due: '2026-12-15', days: -9 }] }, 'due');
  assert.ok(html.includes('T2 return') && html.includes('Payroll remittance to the CRA') && html.includes('9 days late') && html.includes(`/app/c/${C.company_id}/calendar`));
  // R-133 (18.3): an instalment of the HST has its amount and what it rests on; without a record of the year before there is no amount, and the page says so
  const hst = (more) => page({ ...d, deadlines: [{ rule: 'GST-INSTALMENT', from: '2026-01-01', to: '2026-03-31', state: 'OPEN', due: '2026-04-30', days: 20, ...more }] }, 'due');
  const said = hst({ amount: 100003, paid: 50000, basis: 'FILED', basis_to: '2025-12-31' });
  assert.ok(said.includes('<strong>1,000.03</strong>') && said.includes('(500.00 paid)') && said.includes('due 2026-04-30') && said.includes('net tax of the reporting period to 2025-12-31, as filed.'));
  assert.ok(hst({ no_amount: 'FIRST_YEAR' }).includes('The records give no amount.') && !hst({ no_amount: 'FIRST_YEAR' }).includes('<strong>0'));
  for (const basis of ['FILED', 'ASSESSED', 'DRAFT']) assert.deepEqual(untranslated(hst({ amount: 100003, paid: 1, basis, basis_to: '2025-12-31' })), untranslated(hst({})), basis);
  assert.ok(page(d, 'payroll').includes('E1 &lt;b&gt;') && page(d, 'payroll').includes(`/app/c/${C.company_id}/payroll/p`));
  assert.match(page(d, 'invoices'), /invoices\?side=EXPENSE&amp;year=2025#problems/);
});

test('the greeting follows the hour in Ontario', () => {
  assert.deepEqual(['2026-12-24T09:59:00Z', '2026-12-24T10:00:00Z', '2026-12-24T17:00:00Z', '2026-12-24T23:00:00Z'].map((t) => greeting(new Date(t))),
    ['Good evening.', 'Good morning.', 'Good afternoon.', 'Good evening.']);
});

test('every step of a matter comes back to it, and the next matter is one press away', () => {
  const html = page({ ...D, docs: { ...D.docs, unread: 0 }, n: {} }, 'missing');
  assert.match(html, /<form method="post" action="\/app\/intake\/request"><input type="hidden" name="from" value="missing">/);
  assert.ok(html.includes('2025-07') && html.includes('Synthetic') === false, 'the missing month is named');
  assert.match(page(D, 'unread'), /on=readings">[^]*Leave it for now/);
  assert.ok(!page(QUIET).includes('Leave it for now'));
  assert.ok(!page({ ...D, intake: { ok: true, binding: {}, request: { state: 'RUNNING' } } }, 'missing').includes('/app/intake/request'), 'no second request');
});

test('the settings are asked for a few at a time, a fiscal period as one group', () => {
  assert.equal(nextFields({}).length <= 5 && nextFields({}).length > 0, true);
  const st = (unresolved) => ({ accepted: { unresolved, content: {} } });
  assert.deepEqual(nextFields(st(['fiscal/F-055', 'fiscal/periods'])), ['F-052', 'F-053', 'F-054', 'F-056'].map((id) => `fiscal/periods/new/${id}`));
  assert.deepEqual(nextFields(st(['company/F-011', 'fiscal/periods'])), ['company/F-011']);
  assert.equal(nextFields(st(['a', 'b', 'c', 'd', 'e', 'f'].map((x) => `company/${x}`))).length, 5);
});

test('names, amounts and local days are shown escaped and marked as data', () => {
  assert.ok(accountsHtml(D.accounts).includes('1,234.56 CAD'));
  const docs = documentsHtml(D.docs);
  assert.ok(docs.includes('2026-12-22') && docs.includes('<span translate="no">&lt;i&gt;x&lt;/i&gt;.pdf</span>'), docs);
  assert.match(factsHtml('/a', D), /3 documents, 2 not read/);
  const html = page(D, 'unread');
  assert.ok(html.includes('Synthetic &lt;Co&gt; Inc.') && !html.includes('<Co>'));
});

test('a question is answered by a fixed rule, in both languages; without a rule it is handed over (OD-110)', () => {
  const rules = { 'what is missing?': 'missing', '还缺什么文件': 'missing', 'How much is in the bank': 'balances', '银行余额多少': 'balances', 'did the July statement arrive': 'month',
    '7月的对账单到了吗': 'month', '有备份吗': 'backup', 'Do you pay anything?': 'safe', 'what waits for me': 'waiting', '有什么问题': 'problems',
    'How much tax do I owe?': null, '我要交多少税': null, 'how much did I spend in June': null, '这个月花了多少钱': null, 'xyz': null };
  for (const [q, k] of Object.entries(rules)) assert.equal(ruleOf(q), k, q);
  assert.deepEqual([monthOf('十二月的对账单'), monthOf('13月的对账单'), monthOf('I may ask later')], [12, null, null]);
  const ctx = { c: C, d: D, list: matters(D), x: {} };
  assert.match(answer('free', 'July statement?', ctx), /The documents of 2025-07:[^]*missing/);
  const no = answer('free', '<script>x</script> how much tax?', ctx);
  assert.ok(no.includes('This question cannot be answered from the records shown here.') && no.includes('&lt;script&gt;x') && !no.includes('<script>x'), no);
  const html = page(D, 'unread', {}, { chips: CHIPS, asked: '<b>q</b>', free: true, answer: no });
  assert.ok(html.includes('<p class="me" translate="no">&lt;b&gt;q&lt;/b&gt;</p>'));
  // Enter in the box sends the question, not the first prepared one: the box has a form of its own
  assert.match(html, /<form method="post" action="\/app\/ask#answer" class="bar">[^]*name="q"[^]*name="ask" value="free"/);
  assert.ok(!html.match(/class="bar">[^]*?<\/form>/)[0].includes('value="waiting"'));
});

test('every matter and every answer has its Chinese', () => {
  const full = { ...D, night_backup: { completed_at: '2026-12-23T08:00:00Z' }, st: { ok: true, pending: { version_no: 3, unresolved: ['company/F-011', 'fiscal/F-051'], content: {}, impact: {} } },
    intake: { ok: true }, n: { confirm: 1, exceptions: 1, decisions: 1 }, deadlines: [{ rule: 'T4', from: '2026-01-01', to: '2026-12-31', due: '2027-02-28', days: 9 },
      { rule: 'REMITTANCE', from: '2026-11-01', to: '2026-11-30', due: '2026-12-15', days: -9 }], invoices: [{ side: 'EXPENSE', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 1 }, { side: 'INCOME', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 2 }],
    payroll: [{ code: 'CALCULATE', period_id: 'p', pay_date: '2026-12-31', employees: ['E1'] }] };
  const x = { exceptions: { exceptions: [{ code: 'BALANCE_MISMATCH', risk: 'HIGH', subject_type: 'STATEMENT' }] } };
  const list = matters(full);
  const some = (n, late) => ({ ...full, deadlines: Array(n).fill({ ...full.deadlines[0], days: late ? -1 : 9 }), payroll: Array(n).fill(full.payroll[0]), invoices: [{ ...full.invoices[0], problems: n }] });
  const more = [some(1, true), some(1, false), some(2, true), some(2, false)].flatMap((d) => matters(d).filter((m) => ['due', 'payroll', 'invoices'].includes(m.key)).map((m) => page(d, m.key, x)));
  const pages = [...more, ...list.map((m) => page(full, m.key, x)), page({ ...QUIET, st: { ok: true } }, 'start'), page(QUIET), heroHtml(C, full, list, list[0]).html,
    ...[full, QUIET].flatMap((d) => [...CHIPS.map(([k]) => k), 'month', 'fields', 'company'].map((k) => answer(k, 'July statement', { c: C, d, list, x }))), answer('free', 'x', { c: C, d: D, list, x })];
  assert.deepEqual([...new Set(pages.flatMap(untranslated))], []);
});

test('a value with a long number says why it differs from the document (UL-046)', () => {
  const v = (key, value) => ({ value_id: key, key, value, present: true, state: 'PROPOSED', locator: {} });
  const { body } = confirmRecordHtml({ ok: true, records: [{ record_id: 'r', values: [v('line.1.description', 'TELCO ****6789'), v('line.2.description', 'RENT')] }] }, 'c', 'i');
  assert.equal(body.match(/stands for the digits before the last four/g).length, 1);
});

test('a statement says why it is used without a confirmation, or why it waits, in both languages (OD-109)', () => {
  const v = { value_id: 'v1', key: 'opening_balance', value: '10.00', value_sha256: 'h', present: true, state: 'VALIDATED', usable: true, locator: {} };
  const rec = (q, values = [v]) => confirmRecordHtml({ ok: true, records: [{ record_id: 'r', state: 'ACTIVE', values, second_reading: q }] }, 'c', 'i').body;
  const used = rec({ holds: true, accepted_at: 'x', reasons: [], differences: [] });
  assert.ok(used.includes('Used without your confirmation') && used.includes('value="REJECT"') && !used.includes('value="CONFIRM"'));
  const waits = rec({ holds: false, accepted_at: null, reasons: ['READINGS_DIFFER'], differences: [{ key: 'line.2.amount', difference: 'DIFFERENT' }] }, [{ ...v, usable: false }]);
  assert.ok(waits.includes('Two readings of this statement differ.') && waits.includes('Line 2: amount') && waits.includes('value="CONFIRM"'));
  assert.ok(!rec(null).includes('without your confirmation') && !rec(null).includes('value="REJECT"'));
  const sql = readFileSync(new URL('../../banking/sql/statement_accept.sql', import.meta.url), 'utf8');
  const check = sql.slice(sql.indexOf('FUNCTION public.tfai_second_reading_check'), sql.indexOf('FUNCTION public.tfai_second_reading_accept'));
  const codes = [...new Set(check.match(/'[A-Z]+(_[A-Z]+)+'(?=::text| ELSE|\s+ELSE| END)/g))].map((x) => x.slice(1, -1))
    .filter((x) => !['PREVIOUS_STATEMENT', 'NEXT_STATEMENT', 'SETTINGS_OPENING_BALANCE'].includes(x));
  assert.ok(codes.length >= 14, codes.join());
  const all = acceptanceHtml({ holds: false, reasons: codes, differences: [] });
  assert.equal((all.match(/<li>[^<]*\.<\/li>/g) ?? []).length, codes.length, 'every reason of the database is a sentence');
  const pages = [used, waits, all, acceptanceHtml({ holds: false, accepted_at: 'x' }), confirmListHtml({ ok: true, records: [] }, 'i').body];
  assert.deepEqual([...new Set(pages.flatMap(untranslated))], []);
});

test('the user of a CPA is told that the decisions wait for the CPA (R-246, 5.35)', () => {
  const titles = (client) => matters({ ...QUIET, n: { decisions: 1 }, proposals: [{}, {}], client }).filter((m) => ['decisions', 'proposals'].includes(m.key)).map((m) => m.title);
  assert.deepEqual(titles(true), ['1 decision waits for your CPA', '2 proposals wait for the approval of your CPA']);
  assert.deepEqual(titles(false), ['1 decision waits for you', '2 proposals wait for your approval']);
  for (const x of titles(true)) assert.deepEqual(untranslated(`<p>${x}</p>`), []);
});

// R-242 (7.23 to 7.25): a paper with figures is read twice; what differs stands beside the document and a person chooses
test('a notice, a return, statements of a CPA and an investment statement: read once, agreed, or two readings side by side', () => {
  const v = (key, value, more = {}) => ({ value_id: key, key, value, value_sha256: 'h', present: true, state: 'VALIDATED', usable: false, locator: {}, ...more });
  const one = '11111111-1111-4111-8111-111111111111';
  const rec = (q, more = {}) => confirmRecordHtml({ ok: true, records: [{ record_id: one, kind: 'TAX_RETURN', state: 'ACTIVE', currency: 'CAD', values: [v('line.300', '1200.00'), v('line.360', '900.00')], second_reading: q, ...more }] }, 'c', 'i').body;
  const once = rec(null), used = rec({ holds: true, accepted_at: 'x', reasons: [], differences: [] });
  assert.ok(once.includes('Read once. Your AI assistant reads it a second time') && used.includes('Used without your confirmation: two readings agree.') && !used.includes('the balances add up'));
  const differ = { holds: false, accepted_at: null, reasons: ['READINGS_DIFFER'], differences: [{ key: 'line.300', difference: 'DIFFERENT', second: '1,300.00' }, { key: 'currency', difference: 'DIFFERENT', second: 'USD' }, { key: 'line.<b>', difference: 'ONLY_IN_SECOND', second: '<i>7</i>' }] };
  const both = rec(differ), f = both.match(/<section class="panel" id="choose">[^]*?<\/section>/)[0];
  assert.ok(both.includes('Two readings of this document differ.') && !both.includes('The two readings differ at:'));
  assert.deepEqual([...f.matchAll(/name="key_(\d)" value="([^"]*)"/g)].map((m) => m[2]), ['line.300', 'currency', 'line.&lt;b&gt;']);
  assert.ok(f.includes('action="/app/extraction/choose"') && f.includes('1200.00') && f.includes('1,300.00') && f.includes('USD') && f.includes('not present') && !f.includes('<i>7') && f.includes('&lt;i&gt;7'));
  assert.equal((f.match(/type="radio"/g) ?? []).length, 6);
  assert.equal((f.match(/name="page_2"/g) ?? []).length, 1, 'a value that only the second reading has asks for its page');
  const later = rec(differ, { values: [v('line.300', '1200.00', { locator: { page: 4 } })] }).match(/<section class="panel" id="choose">[^]*?<\/section>/)[0];
  assert.ok(/type="checkbox" name="seen_0" value="4"/.test(later) && !/name="seen_1"/.test(later) && !/name="seen_/.test(f), 'a value on a later page asks whether the person went there');
  assert.ok(!/type="radio"[^>]*checked/.test(f), 'nobody is chosen beforehand');
  for (const t of [rec({ ...differ, accepted_at: 'x' }), rec(differ, { state: 'SUPERSEDED' }), rec({ ...differ, differences: [] }), rec(differ, { kind: 'BANK_STATEMENT' })]) assert.ok(!t.includes('id="choose"'));
  const checks = rec({ holds: false, accepted_at: null, reasons: ['CHECK_FAILED'], differences: [] });
  assert.ok(checks.includes('The figures or dates of the document do not agree.'));
  assert.deepEqual([...new Set([once, used, both.replace('Line.&lt;b&gt;', ''), checks].flatMap(untranslated))].filter((x) => !/&lt;/.test(x)), []);
  const form = (o) => new URLSearchParams({ record_id: one, key_0: 'line.300', key_1: 'currency', ...o });
  assert.deepEqual(chooseInput(form({ take_0: 'SECOND', take_1: 'FIRST' })), { input: { record_id: one, choices: [{ key: 'line.300', take: 'SECOND' }, { key: 'currency', take: 'FIRST' }] } });
  assert.deepEqual(chooseInput(form({ take_1: 'SECOND' })).input.choices, [{ key: 'currency', take: 'SECOND' }]);
  assert.deepEqual(chooseInput(form({ take_0: 'SECOND', page_0: '3', take_1: 'FIRST', seen_1: '4' })).input.choices, [{ key: 'line.300', take: 'SECOND', page: 3 }, { key: 'currency', take: 'FIRST', page_seen: 4 }]);
  assert.deepEqual(chooseInput(form({ take_0: 'SECOND', page_0: '' })), { refused: 'PAGE', field: 'page_0' });
  assert.deepEqual([chooseInput(form({ take_0: 'BOTH' })).refused, chooseInput(form({ record_id: 'x', take_0: 'FIRST' })).refused], ['NONE', 'Malformed request.']);
});

// OD-115, small part: six areas on Home, all of one fiscal year (Owner 2026-12-24: every one-click generation works by fiscal year)
const doc = (use, value, share, more = {}) => ({ use, value, share, kind: 'BILL', ...more });
const COSTS = { ok: true, fiscal_year: 2025, period_end: '2026-05-31', checked_at: '2026-06-02T15:00:00Z', office: [{ share: '20' }], vehicle: [{ owner: 'OWNER' }],
  months: [{ month: '2025-07', km: '120.5', state: 'READY' }, { month: '2025-08', km: '0', state: 'MISSING' }, { month: '2026-05', km: '0', state: 'NOT_ENDED' }],
  documents: [doc('RENT', 200000, '20'), doc('INTERNET', 10001, '50'), doc('GAS', 5000, null), doc('ALLOWANCE', 8500, '100'), doc('TOLL', 1500, '100')],
  waiting: [{ use: 'RENT', documents: 2, held: 0 }, { use: 'TOLL', documents: 1, held: 0 }] };
const TAX = { ok: true, state: 'CPA_CONFIRMATION_REQUIRED', missing: [{ code: 'A' }], unsupported: [], questions: [{ code: 'B' }, { code: 'C' }], packages: [], blocked: null };
const OUT = { ok: true, blocked: null, versions: [{ report: 'DIVIDENDS', version: 2, state: 'WRITTEN', closed_at: '2026-06-03T15:00:00Z' }, { report: 'DIVIDENDS', version: 1, state: 'SUPERSEDED' },
  { report: 'LOANS', version: 1, state: 'REQUESTED' }, { report: 'PARTIES', version: 1, state: 'FAILED' }, { report: 'CPA_LEAD_SHEET', version: 1, state: 'WRITTEN' }] };
const YEAR2 = { ...YEAR, name: '2026', year: 2026, start: '2026-06-01', end: '2027-05-31', status: 'OPEN' };
const areas = (more = {}) => areasHtml({ c: C, d: { ...D, years: [YEAR, YEAR2], invoices: [{ side: 'EXPENSE', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 3 }, { side: 'INCOME', fiscal_year: 2026, period_end: '2027-05-31', year_name: '2026', problems: 9 }], payroll: [{ code: 'CALCULATE' }] },
  year: YEAR, costs: COSTS, tax: TAX, outputs: OUT, pay: { ok: true, employees: [{}] }, csrf: 'k', ...more });
const cardOf = (html, name) => html.match(new RegExp(`<article class="card" id="area-${name}">[^]*?</article>`))[0];
const plain = (html) => html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ');

test('Home has six areas, and every figure and button is of the fiscal year shown (OD-115)', () => {
  const html = areas();
  assert.deepEqual([...html.matchAll(/<article class="card" id="area-([a-z]+)">/g)].map((m) => m[1]), ['office', 'vehicle', 'reconcile', 'payroll', 'cpa', 'reports']);
  // the year is named by the year in which it starts; the switch in the head of the page chooses another one
  assert.ok(html.includes('<strong><span>Fiscal year</span> <span translate="no">2025</span></strong>') && !html.includes('2027-05-31'));
  // the same sums as the columns of the page Office and vehicle: 200000 x 20% + 10001 x 50%, and the vehicle 8500 + 1500
  assert.match(plain(cardOf(html, 'office')), /450\.01 CAD.*1 document has an open question.*2 documents wait for an entry in the ledger/);
  assert.match(plain(cardOf(html, 'vehicle')), /120\.5 km.*100\.00 CAD.*1 month is not calculated yet.*1 document waits for an entry/);
  const rec = cardOf(html, 'reconcile');
  assert.match(plain(rec), /3 questions about invoices are open/);
  assert.ok(!rec.includes('9') || !plain(rec).includes('9 questions'), 'the questions of another fiscal year are not counted');
  assert.match(plain(cardOf(html, 'cpa')), /Answers are missing\..*3 open points.*No CPA package yet/);
  assert.match(plain(cardOf(html, 'reports')), /1 report is written.*2026-06-03.*1 report is being written.*1 report failed/);
  const forms = [...html.matchAll(/<form method="post" action="([^"]+)">([^]*?)<\/form>/g)];
  assert.deepEqual(forms.map((m) => m[1]), ['/app/costs/check', '/app/costs/check', '/app/check/invoices', '/app/payroll/report', '/app/cpa/package', '/app/papers/generate']);
  for (const [, action, body] of forms) {
    assert.ok(body.includes('name="csrf" value="k"') && body.includes(`name="company_id" value="${C.company_id}"`), action);
    // the number of the year and its last day, which only one year has
    assert.ok(body.includes(`name="${action === '/app/payroll/report' ? 'year' : 'fiscal_year'}" value="2025"`) && body.includes('name="period_end" value="2026-05-31"'), action);
  }
  assert.ok(forms[3][2].includes('name="report" value="PAYROLL_REGISTER"') && forms[5][2].includes('name="part" value="REPORTS"'));
  for (const to of ['costs#home', 'costs#vehicle', 'invoices?side=EXPENSE#problems', 'cpa', 'payroll']) assert.ok(html.includes(`/app/c/${C.company_id}/${to}"`), to);
  // the slips stay by calendar year
  assert.ok(/T4, T4A and T5 slips follow the calendar year/.test(html));
});

test('an area without data says what is missing and shows no zero', () => {
  const none = areas({ costs: { ...COSTS, office: [], vehicle: [], documents: [], months: [], waiting: [] }, outputs: { ...OUT, versions: [] }, pay: { ok: true, employees: [] }, d: { ...D, years: [YEAR] } });
  assert.match(plain(cardOf(none, 'office')), /The rented home is not set yet/);
  assert.match(plain(cardOf(none, 'vehicle')), /Nothing is said about the vehicle yet/);
  assert.ok(/No employee yet/.test(plain(cardOf(none, 'payroll'))) && !cardOf(none, 'payroll').includes('<form'), 'no payroll register without an employee');
  assert.match(plain(cardOf(none, 'reports')), /No report of this fiscal year yet/);
  assert.ok(!/0\.00| 0 /.test(plain(none)), plain(none));
  const early = areas({ costs: { ...COSTS, checked_at: null, documents: [], waiting: [] } });
  assert.match(plain(cardOf(early, 'office')), /The costs of this year were not checked yet/);
  assert.ok(!/0\.00/.test(plain(early)));
  const refused = areas({ costs: { ok: false, code: 'E-OUTPUT-YEAR' }, tax: { ok: false, code: 'E-X' }, outputs: { ok: false, code: 'E-X' }, pay: { ok: false } });
  assert.equal(refused.match(/This cannot be shown now\./g).length, 5);
  const start = areasHtml({ c: C, d: QUIET, year: undefined, csrf: 'k' });
  assert.ok(start.includes('The settings have no fiscal year yet.') && !start.includes('<form'));
});

test('a package that is being written gets no second order, and an agent that is not connected is named', () => {
  const run = areas({ tax: { ...TAX, packages: [{ type: 'PACKAGE', stage: 'ZIP', requested_at: '2026-06-03T15:00:00Z' }] } });
  assert.ok(!run.includes('/app/cpa/package') && /The ZIP files are being written/.test(run));
  const done = areas({ tax: { ...TAX, packages: [{ type: 'PACKAGE', stage: 'DONE', requested_at: '2026-06-03T15:00:00Z' }] } });
  assert.ok(done.includes('/app/cpa/package'), 'it can be prepared again');
  assert.equal(areas({ tax: { ...TAX, blocked: 'E-OUTPUT-NO-AGENT' }, outputs: { ...OUT, blocked: 'E-OUTPUT-NO-AGENT' } }).match(/No automation agent is bound/g).length, 1);
});

test('the words for an AI host name the company and the dates of the fiscal year, each with its own copy button', () => {
  const html = areas();
  const ids = [...html.matchAll(/<blockquote id="([^"]+)"/g)].map((m) => m[1]);
  assert.equal(ids.length, 3);
  assert.equal(new Set([...ids, 'hand']).size, 4);
  for (const id of ids) assert.ok(html.includes(`data-copy="${id}"`), id);
  for (const id of ['hand-reconcile', 'hand-reports']) assert.match(html, new RegExp(`id="${id}"[^>]*>[^<]*Synthetic &lt;Co&gt; Inc\\.[^<]*2025-06-10 to 2026-05-31`));
  assert.ok(page(D, 'unread', { areas: html }).includes('id="areas"'));
});

test('the six areas have their Chinese in every state', () => {
  const pages = [areas(), areas({ year: YEAR2 }), areas({ costs: { ...COSTS, office: [], vehicle: [], documents: [], months: [], waiting: [] }, outputs: { ...OUT, versions: [] }, pay: { ok: true, employees: [] } }),
    areas({ costs: { ...COSTS, vehicle: [{ owner: 'NONE' }], documents: [], waiting: [{ use: 'RENT', documents: 1, held: 0 }] }, tax: { ...TAX, missing: [], questions: [{}] }, d: { ...D, invoices: [{ side: 'INCOME', fiscal_year: 2025, period_end: '2026-05-31', year_name: '2025', problems: 1 }], payroll: [] } }),
    areas({ costs: { ...COSTS, checked_at: null } }), areas({ costs: { ok: false }, tax: { ok: false }, outputs: { ok: false }, pay: { ok: false } }),
    areas({ costs: { ...COSTS, documents: [doc('GAS', 5000, null), doc('GAS', 5000, null), doc('TOLL', null, null)], waiting: [{ use: 'TOLL', documents: 4, held: 1 }], months: [{ km: '5', state: 'HELD' }, { km: '5', state: 'NO_RATE' }] },
      outputs: { ...OUT, versions: ['LOANS', 'PARTIES', 'DIVIDENDS', 'INVESTMENTS', 'FIXED_ASSETS', 'CASH_FORECAST'].map((report, i) => ({ report, state: ['WRITTEN', 'REQUESTED', 'FAILED'][i % 3], closed_at: '2026-06-03T15:00:00Z' })) } }),
    areas({ tax: { ...TAX, questions: [], missing: [], state: 'CALCULATED', packages: [{ type: 'PACKAGE', stage: 'DONE', requested_at: '2026-06-03T15:00:00Z' }] } }),
    areas({ tax: { ...TAX, state: 'UNSUPPORTED', packages: [{ type: 'PACKAGE', stage: 'FAILED', requested_at: '2026-06-03T15:00:00Z' }] } }),
    ...['E-OUTPUT-NO-AGENT', 'E-OUTPUT-NO-FOLDERS', 'E-OUTPUT-LAYOUT'].map((blocked) => areas({ tax: { ...TAX, blocked } })), areasHtml({ c: C, d: QUIET, csrf: 'k' }), areas({ c: { ...C, legal_name: 'Nord 12 Inc.' } })];
  assert.deepEqual([...new Set(pages.flatMap(untranslated))], []);
});

test('R-038: each of the four buttons leads off Home to exactly the items its number counts', () => {
  const list = matters(D);
  const { html } = heroHtml(C, D, list, list[0]);
  // two matters of documents: the page that lists these two; one of figures: its own page
  assert.ok(html.includes(`href="/app/?company=${C.company_id}&amp;window=documents"`) && html.includes(`href="/app/c/${C.company_id}/confirm"`), html);
  const page = groupHtml(C.company_id, list, 'documents');
  assert.equal(page.match(/<li>/g).length, 2);
  assert.ok(page.includes(`href="/app/c/${C.company_id}/inbox"`) && !page.includes('reading waits'), page);
  assert.deepEqual(untranslated(`<!doctype html><html lang="en"><body>${page}</body></html>`), []);
});
