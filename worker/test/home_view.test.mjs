// FU-80, FU-81, UL-031, OD-082, OD-110: the Home page of one company and its question bar, from the tools' answers.
// Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { accountsHtml, documentsHtml, factsHtml, greeting, heroHtml, homeHtml, matters, nextFields, yearHtml } from '../src/home_view.js';
import { CHIPS, answer, monthOf, ruleOf } from '../src/ask.js';
import { acceptanceHtml, confirmListHtml, confirmRecordHtml } from '../src/review_view.js';
import { untranslated } from './chinese.mjs';

const YEAR = { start: '2025-06-10', end: '2026-05-31', status: 'FINALIZED', rows: [{ name: 'Chequing <A>', data: true, months: [
  { month: '2025-06', state: 'RECEIVED' }, { month: '2025-07', state: 'MISSING' }, { month: '2026-05', state: 'NOT_DUE' }] }] };
const C = { company_id: '00000000-0000-4000-8000-00000000000a', legal_name: 'Synthetic <Co> Inc.' };
const D = { st: { ok: true, accepted: { version_no: 2, unresolved: [], content: {} } }, intake: { ok: true, binding: {} },
  n: { confirm: 1, exceptions: 0, decisions: 0 }, docs: { received: 3, unread: 2, latest: [{ name: '<i>x</i>.pdf', kind: 'BANK_STATEMENT',
    state: 'NOT_READ', received_at: '2026-12-23T03:00:00Z' }] }, years: [YEAR], proposals: [],
  accounts: [{ name: 'Chequing', currency: 'CAD', last_statement: '2025-06-30', closing_minor: 123456 }] };
const QUIET = { ...D, n: {}, docs: { received: 0, unread: 0, latest: [] }, years: [] };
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
    invoices: [{ side: 'EXPENSE', fiscal_year: 2026, problems: 3 }, { side: 'INCOME', fiscal_year: 2026, problems: 1 }] };
  assert.deepEqual(matters(d).map((m) => m.key), ['unread', 'readings', 'payroll', 'invoices', 'due', 'missing']);
  assert.deepEqual(matters({ ...d, deadlines: [due(20), due(7)] }).map((m) => m.key).slice(0, 2), ['due', 'unread'], 'within a week: before the documents');
  assert.equal(matters({ ...d, deadlines: [due(-1), due(3)] })[0].title, '1 deadline is late');
  assert.equal(matters(d)[3].title, '4 questions about invoices are open');
  const html = page({ ...d, deadlines: [due(5), { rule: 'REMITTANCE', from: '2026-11-01', to: '2026-11-30', due: '2026-12-15', days: -9 }] }, 'due');
  assert.ok(html.includes('T2 return') && html.includes('Payroll remittance to the CRA') && html.includes('9 days late') && html.includes(`/app/c/${C.company_id}/calendar`));
  assert.ok(page(d, 'payroll').includes('E1 &lt;b&gt;') && page(d, 'payroll').includes(`/app/c/${C.company_id}/payroll/p`));
  assert.match(page(d, 'invoices'), /invoices\?side=EXPENSE&amp;year=2026#problems/);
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
  assert.ok(no.includes('I have no rule for that question.') && no.includes('&lt;script&gt;x') && !no.includes('<script>x'), no);
  const html = page(D, 'unread', {}, { chips: CHIPS, asked: '<b>q</b>', free: true, answer: no });
  assert.ok(html.includes('<p class="me" translate="no">&lt;b&gt;q&lt;/b&gt;</p>'));
  // Enter in the box sends the question, not the first prepared one: the box has a form of its own
  assert.match(html, /<form method="post" action="\/app\/ask#answer" class="bar">[^]*name="q"[^]*name="ask" value="free"/);
  assert.ok(!html.match(/class="bar">[^]*?<\/form>/)[0].includes('value="waiting"'));
});

test('every matter and every answer has its Chinese', () => {
  const full = { ...D, night_backup: { completed_at: '2026-12-23T08:00:00Z' }, st: { ok: true, pending: { version_no: 3, unresolved: ['company/F-011', 'fiscal/F-051'], content: {}, impact: {} } },
    intake: { ok: true }, n: { confirm: 1, exceptions: 1, decisions: 1 }, deadlines: [{ rule: 'T4', from: '2026-01-01', to: '2026-12-31', due: '2027-02-28', days: 9 },
      { rule: 'REMITTANCE', from: '2026-11-01', to: '2026-11-30', due: '2026-12-15', days: -9 }], invoices: [{ side: 'EXPENSE', fiscal_year: 2026, problems: 1 }, { side: 'INCOME', fiscal_year: 2026, problems: 2 }],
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
