// Next version, step 7, block 7.5: the year-end entries on the page Reconcile and the press for what has no entry yet (yearend_view.js), what the bank pays of a pay run, of its
// deductions and of a GST/HST return (bookkeeping_view.js, entry_view.js), and the pages of payroll, GST/HST and the CPA in a company that keeps its books here (R-265, R-266,
// R-275; criteria 14.14, 14.17, 14.18 and 15.36 as far as a page has a part in them). What each page shows, what each button sends, and what is said after a refusal. The rules
// and the figures of the database have their tests in tests/test_year_end.py and tests/test_owed_entries.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { restHtml, yearEndHtml, yearEndLabels, yearEndPost, yearEndRefusal } from '../src/yearend_view.js';
import { compareHtml } from '../src/compare_view.js';
import { bookkeepingHtml, linesPost } from '../src/bookkeeping_view.js';
import { entryHtml, entryPost } from '../src/entry_view.js';
import { codesHtml, entriesHtml, pointHtml, setPost } from '../src/cpa_papers_view.js';
import { periodHtml } from '../src/payroll_view.js';
import { gstHtml } from '../src/gst_view.js';
import { billSaysLabels } from '../src/bill_codes.js';
import { YEAR_END_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { LINE, WAITING, listAnswer as entryList, shownAnswer } from './entry_world.mjs';
import { ACCOUNT } from './accounts_world.mjs';
import { BOOKED, CARRIED, CHART, ENTRIES, GONE, ITEM, OWED_OFFERS, PERIOD, PRESSED, ROWS, SHA, STOPS, gstAnswer, payAnswer, planOf, yearAnswer } from './yearend_world.mjs';

const BASE = `/app/c/${CID}`;
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/${action}"[^>]*>[^]*?</form>`))?.[0];
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/yearend\/([a-z]+)"/g)].map((m) => m[1]);
// what a browser sends of a form: texts and marked boxes
function sent(html) {
  const f = new FormData();
  for (const [, attrs] of html.matchAll(/<input\b([^>]*)>/g)) {
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (at('name') && !/\bdisabled\b/.test(attrs) && (!/type="(checkbox|radio)"/.test(attrs) || /\bchecked\b/.test(attrs))) f.append(at('name'), back(at('value') ?? ''));
  }
  return f;
}
const withValues = (form, o) => { for (const [k, v] of Object.entries(o)) form.set(k, v); return form; };
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const knows = (tool, p) => assert.ok(Object.keys(p).every((k) => k in contract(tool).properties), `${tool} ${Object.keys(p)}`);
const page = (year_end, over = {}, stage = 'OPEN', opts = {}) => compareHtml(yearAnswer(year_end, over, stage), CID, { csrf: 't', ...opts }).body;
const part = (html) => html.slice(html.indexOf('<section class="part" id="year-end">'));
const rowsOf = (html) => part(html).match(/<table class="wide">[^]*?<\/table>/)[0].match(/<tr><td>[^]*?<\/tr>/g);
const press = async (html, step, values, ...answers) => { const k = recorder(...answers); const r = await yearEndPost(step, withValues(sent(formOf(html, `yearend/${step}`)), values), CID, k); return { ...r, calls: k.calls }; };
const YEAR = { company_id: CID, fiscal_year: 2026, period_end: '2026-12-31' };
const WHY = 'Enter the reason, at least 3 characters.';

// ------------------------------------------------------------------------------------------------------ the year-end entries
test('the set is shown before it is booked: what for, how each amount was worked out, both accounts and the state (15.36)', () => {
  const html = page(planOf());
  const rows = rowsOf(html);
  assert.equal(rows.length, 4);
  has(plain(rows[0]), 'Prepaid cost Synthetic Granite <b>', '1,200.00 2026-03-01 to 2027-02-28', 'Up to the year-end: 1,000.00', 'Prepaid expenses Insurance 200.00 Not booked yet Is taken back as soon as the next year is kept here');
  has(plain(rows[1]), 'Open invoices in a foreign currency USD USD 1,000.00 × 1.38 2026-12-31 In the books: 1,360.00 Value at the year-end: 1,380.00 Customers owe us Exchange differences 20.00 Not booked yet Is taken back on the first day of the next year');
  // a debt is shown as an amount that is owed, not as a minus
  has(plain(rows[2]), 'Open bills in a foreign currency USD USD 500.00 × 1.38 2026-12-31 In the books: 680.00 Value at the year-end: 690.00 Exchange differences We owe suppliers 10.00');
  has(plain(rows[3]), 'Account in a foreign currency', 'USD 5,000.00 × 1.38 2026-12-31 In the books: 6,800.00 Value at the year-end: 6,900.00', 'Exchange differences 100.00 Not booked yet');
  assert.ok(!plain(rows[3]).includes('taken back'), 'a bank account keeps its value');
  has(plain(part(html)), 'One press books prepaid costs and other amounts that belong to more than one year, and values what is held or open in a foreign currency at the rate of the last day. Depreciation and income tax come from the entries of the CPA.');
  assert.deepEqual(actions(part(html)), ['book'], 'nothing is there that could be taken out');
  // the accounts have their names in the language of the page
  has(plain(page(planOf(), {}, 'OPEN', { lang: 'zh' })), '预付费用', '保险费', '汇兑差额');
  const none = plain(part(page(planOf([]))));
  has(none, 'Nothing has to be booked at the end of this year.');
  assert.deepEqual(actions(part(page(planOf([])))), []);
});

test('the press sends the set that the page shows; afterwards each amount leads to its entry (15.36)', async () => {
  const html = page(planOf());
  const done = await press(html, 'book', {}, { ok: true, outcome: 'BOOKED', year_end: {} });
  assert.deepEqual([done.calls, done.ok, done.text, done.view], [[['book_entries_do', { ...YEAR, action: 'YEAR_END', seen: SHA }]], true, 'The year-end entries are booked.', '#year-end']);
  knows('book_entries_do', { ...done.calls[0][1], reason: '' });
  assert.equal((await press(html, 'book', {}, { ok: true, outcome: 'UNCHANGED' })).text, 'Nothing was changed.');
  const after = page(planOf(BOOKED, PRESSED));
  has(plain(part(after)), 'The year-end entries are in the books.', 'In the books Transaction', 'Taken back on the first day of the next year Transaction', 'Last booked on', 'By Synthetic Owner');
  assert.deepEqual([actions(part(after)), links(rowsOf(after)[0])], [['undo'], [`${BASE}/transactions?id=51`, `${BASE}/transactions?id=52`]]);
});

test('a second press after a change: what changed and what is no longer needed stands there, and the new set replaces the old one (15.36)', async () => {
  const [first, ...others] = BOOKED;
  const html = page(planOf([{ ...first, state: 'CHANGED', amount_minor: 25000 }, ...others, GONE], PRESSED));
  has(plain(part(html)), 'Something changed since the entries were booked. Book them again; the new set replaces the old one.');
  has(plain(rowsOf(html)[0]), '250.00', 'Changed since it was booked');
  has(plain(rowsOf(html)[4]), 'Prepaid cost: Synthetic Gone, 2026-07-01 to 2027-06-30', 'No longer needed');
  assert.deepEqual(actions(part(html)), ['book', 'undo']);
  // somebody changed an amount while the page was open: nothing is booked unseen
  const late = await press(html, 'book', {}, { ok: false, code: 'E-VALUE-CHANGED', field: 'seen' });
  assert.deepEqual([late.ok, late.text], [false, 'Nothing was done: the amounts changed in the meantime. Look at them and press again.']);
});

test('a reviewed or filed year asks for the reason, and keeps what was typed (F-507)', async () => {
  assert.ok(!formOf(page(planOf()), 'yearend/book').includes('name="reason"'));
  has(plain(part(page(planOf(), {}, 'FILED'))), 'The return of this year is filed. Enter the reason for the change.');
  const html = page(planOf(), {}, 'REVIEWED');
  has(plain(part(html)), 'This year is marked as reviewed. Enter the reason for the change; the review is done again afterwards.');
  const text = 'The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters.';
  const short = await press(html, 'book', { reason: 'x' }, { ok: false, code: 'E-FIELDS', faults: [{ field: 'reason', says: text }] });
  assert.deepEqual(short.calls[0][1], { ...YEAR, action: 'YEAR_END', seen: SHA, reason: 'x' });
  const again = formOf(page(planOf(), {}, 'REVIEWED', { typed: short.typed }), 'yearend/book');
  assert.ok(again.includes(text) && again.includes('aria-invalid="true"') && sent(again).get('reason') === 'x');
  // the mark was set while the page was open: the field appears with the refusal
  assert.ok(formOf(page(planOf(), {}, 'OPEN', { typed: short.typed }), 'yearend/book').includes('name="reason"'));
  // nothing open: no reason is asked for
  assert.ok(!plain(part(page(planOf(BOOKED), {}, 'REVIEWED'))).includes('Enter the reason for the change; the review'));
});

test('taking the set out needs a reason; the page says what leaves the books', async () => {
  const html = page(planOf(BOOKED, PRESSED));
  has(plain(part(html)), 'Take the year-end entries out', 'The whole set leaves the books, also what was taken back on the first day of the next year. It can be booked again.');
  const gone = await press(html, 'undo', { reason: 'Synthetic reason' }, { ok: true, outcome: 'TAKEN_OUT' });
  assert.deepEqual([gone.calls[0][1], gone.text], [{ ...YEAR, action: 'UNDO', reason: 'Synthetic reason' }, 'The year-end entries are taken out of the books.']);
  const no = await press(html, 'undo', {}, { ok: false, code: 'E-FIELDS', faults: [{ field: 'reason', says: WHY }] });
  const again = page(planOf(BOOKED, PRESSED), {}, 'OPEN', { typed: no.typed });
  assert.match(again, /<details class="part" open><summary>Take the year-end entries out/);
  assert.ok(formOf(again, 'yearend/undo').includes(WHY));
});

test('what is missing stands first, each with its way, and the button waits (15.36)', () => {
  const html = page(planOf([ROWS.BANK], { stops: STOPS, carried: CARRIED }));
  const items = part(html).match(/<li>[^]*?<\/li>/g);
  has(plain(part(html)), 'This is missing before the entries can be booked:');
  assert.deepEqual(items.map(plain).map((t) => t.trim()), ['The account of this amount is not in the books: Synthetic Granite <b> · Synthetic old account Change the entry of the register', 'The account of this amount is not in the books: Synthetic Auditor Change the entry of the register', 'There is no exchange rate for this day: EUR · 2026-12-31 Exchange rates',
    'The exchange rate of this day is being fetched: USD · 2026-12-31 Exchange rates', `The books do not know what this account held at the beginning in Canadian dollars: ${ROWS.BANK.label} Enter it as a journal entry`]);
  assert.deepEqual(items.map((x) => links(x)[0]), [`${BASE}/registers?item=${ITEM}#form`, `${BASE}/registers?item=${id(311)}#form`, `${BASE}/rates`, `${BASE}/rates`, `${BASE}/transactions?new=journal`]);
  assert.match(formOf(html, 'yearend/book'), /<button disabled>/);
  // what began before the first own year is named and left alone
  has(plain(part(html)), 'One amount that began before the books were kept here', 'The year-end entries leave them out. Check that the opening balances hold them; if not, enter them as a journal entry.', 'Synthetic Begun <b>', '2025-07-01 to 2026-06-30', '1,200.00');
  has(plain(part(page(planOf([], { carried: [...CARRIED, ...CARRIED] })))), '2 amounts that began before the books were kept here');
  assert.equal(yearEndRefusal({ code: 'E-YEAR-END', reason: 'STOPS' }), 'the points that are named come first');
});

test('a running and a closed year, a year on Wave, and a refused press without a page', async () => {
  const runs = part(page({ state: 'RUNNING', until: '2026-12-31' }));
  has(plain(runs), 'The fiscal year runs until 2026-12-31. The entries can be booked from the day after.');
  const closed = part(page({ ...planOf(BOOKED.map((x) => { const shut = { ...x }; delete shut.back; return shut; })), state: 'CLOSED', ...PRESSED }, {}, 'CLOSED'));
  has(plain(closed), 'This fiscal year is closed. Its year-end entries stay as they are.', 'In the books Transaction', 'By Synthetic Owner');
  has(plain(part(page({ ...planOf([]), state: 'CLOSED' }, {}, 'CLOSED'))), 'It has no year-end entry.');
  for (const html of [runs, closed]) assert.ok(!/<form|<button/.test(html));
  const wave = compareHtml(yearAnswer(undefined, { rest: undefined, own_books: false, year: { fiscal_year: 2025, from: '2025-01-01', to: '2025-12-31', own: false } }), CID, { csrf: 't' }).body;
  assert.ok(!wave.includes('id="year-end"') && !wave.includes('id="rest"') && yearEndHtml({}, {}, undefined) === '');
  assert.equal(await yearEndPost('constructor', new FormData(), CID, never), null);
  const k = recorder({ ok: false, code: 'E-YEAR-END', reason: 'RUNNING' });
  const empty = await yearEndPost('book', new FormData(), CID, k);
  assert.deepEqual([empty.ok, empty.text], [false, 'Nothing was done: the fiscal year is not over yet.']);
});

// ------------------------------------------------------------------------------------------------------ what has no entry yet
test('what was confirmed or approved and has no entry is booked with one press; what stays has its reason at its account (14.14)', async () => {
  const html = page(planOf([]), { rest: { lines: 3, pay_runs: 1 } });
  const box = html.match(/<section class="notice warn same" id="rest">[^]*?<\/section>/)[0];
  has(plain(box), '3 confirmed bank lines are not in the books yet. One approved pay run is not in the books yet.', 'Book now');
  has(plain(restHtml({}, { stage: 'CLOSED' }, { lines: 1, pay_runs: 2 })), 'One confirmed bank line is not in the books yet. 2 approved pay runs are not in the books yet.');
  assert.ok(!restHtml({}, { stage: 'CLOSED' }, { lines: 1 }).includes('<form'), 'a closed year takes nothing');
  const all = await press(html, 'rest', {}, { ok: true, outcome: 'BOOKED', count: 4 });
  assert.deepEqual([all.calls[0][1], all.ok, all.text, all.view], [{ ...YEAR, action: 'REST' }, true, '4 entries were booked.', '']);
  assert.equal((await press(html, 'rest', {}, { ok: true, outcome: 'BOOKED', count: 1 })).text, 'One entry was booked.');
  const none = await press(html, 'rest', {}, { ok: true, outcome: 'UNCHANGED', count: 0 });
  assert.deepEqual([none.ok, none.text], [false, 'Nothing could be booked. Look at the accounts below; the reason stands there.']);
  assert.ok(!page(planOf([])).includes('id="rest"'));
});

test('who may not change reads the whole set; every press is grey, and the server refuses the same', () => {
  for (const x of YEAR_END_STEPS) assert.equal(clientMay(`/app/yearend/${x}`), false, x);
  const all = (opts) => [page(planOf(), { rest: { lines: 1, pay_runs: 0 }, ...opts }, 'REVIEWED'), page(planOf(BOOKED, PRESSED), opts)];
  for (const html of [...all({ may: false }), ...all({}).flatMap((x) => [forClient(x), forRights(x, { reader: true })])]) {
    const forms = html.match(/<form method="post" action="\/app\/yearend\/[^]*?<\/form>/g);
    assert.ok(forms.length >= 1);
    for (const form of forms) for (const [tag] of form.matchAll(/<(?:input|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  }
});

// ------------------------------------------------------------------------------------------------------ what the bank pays without a paper
test('the confirmation of bank lines names the pay run, the deductions and the return that a line pays; the tick can be taken off (14.17, 14.18)', async () => {
  const line = (n, over = {}) => ({ line_id: id(90 + n), statement_id: id(100), line_no: n, date: '2026-07-15', description: `SYNTHETIC <${n}>`, out_minor: 10000 * n, currency: 'CAD', class: 'OPERATING_EXPENSE', mark: `${n}.1.0`, ...over });
  const bank = { account_id: id(70), account: 'Chequing', kind: 'BANK', currency: 'CAD' };
  const r = { ok: true, accounts: [bank], waiting: [{ ...bank, statements: 1, lines: 4, in_minor: 40000, out_minor: 60000, to_clarify: 0 }], statements: [{ statement_id: id(100), account_id: id(70), from: '2026-07-01', to: '2026-07-31', currency: 'CAD', lines: 4, waiting: 4 }],
    lines: [line(1), line(2), line(3), line(4, { out_minor: null, in_minor: 40000, class: 'REVENUE_RECEIPT' })], offers: { [id(91)]: OWED_OFFERS.WAGES, [id(92)]: OWED_OFFERS.REMITTANCE, [id(93)]: OWED_OFFERS.GST, [id(94)]: OWED_OFFERS.GST } };
  const html = bookkeepingHtml(r, 't', CID, { line: '', statement: '', account: '', month: '', all: false, question: false }, { y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' } }).body;
  const form = html.match(/<form method="post" action="\/app\/lines\/confirm"[^>]*>[^]*?<\/form>/)[0];
  has(plain(form), 'What these lines pay', '2026-07-15 -100.00 CAD Net wages of the pay run 2026-06-01 – 2026-06-30', '-200.00 CAD Payroll deductions for the CRA 2026-06-01 – 2026-06-30', '-300.00 CAD GST/HST return 2026-04-01 – 2026-06-30', '400.00 CAD GST/HST refund 2026-04-01 – 2026-06-30');
  const all = sent(form);
  const few = sent(form); few.delete('take'); few.append('take', `${id(100)} 2.1.0.R20260601`);
  const k = recorder({ ok: true, outcome: 'RECORDED', lines: 4, statements: 1, to_clarify: 0 });
  await linesPost('confirm', all, CID, k);
  await linesPost('confirm', few, CID, k);
  assert.deepEqual(k.calls.map(([, p]) => p.statements[0].lines), ['1.1.0.W12 2.1.0.R20260601 3.1.0.G20260630 4.1.0.G20260630', '1.1.0 2.1.0.R20260601 3.1.0 4.1.0']);
});

test('a bank line that waits is given to what it pays, with one press; the entry of an act leads to the page of that act (14.17)', async () => {
  const shown = (kind, over) => { const record = shownAnswer(kind, over); return entryHtml({ entries: entryList(), record }, 't', CID, { id: String(record.record.no) }, { years: [{ name: '2026', end: '2026-12-31' }] }).body; };
  const html = shown('SHOP', { ...WAITING, offers: Object.values(OWED_OFFERS) });
  const forms = html.match(/<form method="post" action="\/app\/entries\/line\/owed"[^>]*>[^]*?<\/form>/g);
  assert.equal(forms.length, 3);
  has(plain(html), 'Net wages of the pay run 2026-06-01 – 2026-06-30', 'Payroll deductions for the CRA', 'GST/HST return 2026-04-01 – 2026-06-30', 'It is this one');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: { no: 33 } });
  const r = await entryPost('line', 'owed', sent(forms[0]), CID, k);
  assert.deepEqual([k.calls[0][0], k.calls[0][1], r.ok, r.text], ['entry_do', { company_id: CID, action: 'OWED', line: LINE.SHOP, owed: 'W12' }, true, 'The bank line pays what was owed.']);
  knows('entry_do', k.calls[0][1]);
  // a value that no page offers is not passed on
  await entryPost('line', 'owed', withValues(sent(forms[0]), { owed: "W12'; x" }), CID, k);
  assert.ok(!('owed' in k.calls[1][1]));
  const owner = (kind, number) => ({ owner: { what: 'ACT', kind, number, live: true } });
  for (const [kind, number, to, label] of [['PAYROLL', PERIOD, `payroll/${PERIOD}`, 'Open the pay run'], ['GST', '2026-06-30', 'gst', 'Open the GST/HST page'], ['YEAR_END', ROWS.BANK.key, 'reconcile?year=2026#year-end', 'Open the year-end entries'], ['CPA', id(330), 'cpa#entries', 'Open the entries of the CPA'],
    ['DIVIDEND', id(701), `dividends?id=${id(701)}`, 'Open the dividend plan']]) {
    const act = shown('BILL', owner(kind, number));
    assert.ok(links(act).includes(`${BASE}/${to}`), `${kind} ${links(act)}`);
    has(plain(act), label);
  }
  assert.ok(!links(shown('BILL', owner('constructor', 'x'))).some((x) => x.includes('undefined')));
});

// ------------------------------------------------------------------------------------------------------ the pages of the acts
test('a pay run shows its entry: before the approval what will be booked, afterwards the way to it; on Wave the proposal stays (14.17)', () => {
  const of = (over) => periodHtml(payAnswer(over), 't', CID).body;
  const booked = of({ entry_no: 12 });
  has(plain(booked), 'Entry in the books Account Debit Credit Wages and vacation expense 4,160.00 Payroll deductions owed to the CRA 1,000.00 Net pay (bank, or wages payable) 3,160.00 Open the transaction');
  assert.ok(links(booked).includes(`${BASE}/transactions?id=12`) && !booked.includes('made in the ledger by hand'));
  has(plain(of({ state: 'DRAFT' })), 'Entry for the books', 'The approval of the pay run enters it in the books.');
  has(plain(of({ own: false })), 'Entry for the ledger', 'made in the ledger by hand');
});

test('a filed return leads to its entry, where the company keeps a part of the tax (14.18)', () => {
  const filed = { event_id: 7, kind: 'FILED', period_end: '2026-06-30', day: '2026-07-09', amount_minor: 88000 };
  const html = gstHtml(gstAnswer([{ ...filed, entry_no: 21 }, { ...filed, event_id: 8, kind: 'PAID', amount_minor: -88000 }]), 't', CID).body;
  const rows = html.slice(html.indexOf('id="account"')).match(/<tr><td>[^]*?<\/tr>/g);
  assert.deepEqual([links(rows[0]), links(rows[1])], [[`${BASE}/transactions?id=21`], []]);
  has(plain(rows[0]), 'Entry in the books', '880.00');
});

test('the CPA area of own books: entries stand in the books, codes are set at the accounts, and the points lead to their pages (R-266)', async () => {
  const ctx = (over = {}) => ({ at: BASE, head: '', y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' }, client: false, open: true, closed: false, ...over });
  const s = { own: true, entries: ENTRIES, chart: CHART, gate: [] };
  const html = entriesHtml(ctx(), s);
  has(plain(html), 'The books of this year are kept here. Each entry stands in the books; the papers show it as an adjustment.', 'In the books Transaction', 'It goes into the books at once and stays marked as an entry of the CPA.', 'Only for an account that the books do not hold');
  assert.ok(links(html).includes(`${BASE}/transactions?id=61`) && !html.includes('Does the ledger already hold this entry?'));
  const codes = codesHtml(ctx(), s);
  has(plain(codes), 'These accounts of the books have no code:');
  assert.deepEqual([links(codes), codes.includes('<form')], [[`${BASE}/accounts?id=${ACCOUNT.DOLLARS}&edit=1`, `${BASE}/accounts`], false]);
  has(plain(codesHtml(ctx(), { ...s, chart: CHART.slice(0, 3) })), 'Every account of the chart of accounts has a code.');
  const F = () => { const f = new FormData(); for (const [k, v] of [['fiscal_year', '2026'], ['period_end', '2026-12-31'], ['kind', 'BOOK'], ['entry_date', '2026-12-31'], ['reference', 'AJE 2'], ['description', 'Synthetic'], ['account', 'Depreciation'], ['debit', '500.00'], ['credit', ''], ['account', 'Customers owe us'], ['debit', ''], ['credit', '500.00']]) f.append(k, v); return f; };
  assert.equal((await setPost('entry', F(), CID, recorder({ ok: true, outcome: 'RECORDED', entry_no: 62 }))).text, 'The entry is recorded and stands in the books.');
  assert.equal((await setPost('entry', F(), CID, recorder({ ok: true, outcome: 'RECORDED' }))).text, 'The entry is recorded and counts in the papers.');
  assert.equal((await setPost('entry', F(), CID, recorder({ ok: false, code: 'E-INPUT', field: 'account', rule: 'KEPT', row: 2 }))).text, 'Not done: line 2: this account is kept by the invoices and bills; choose another one, or change the invoice.');
  assert.equal((await setPost('entry', F(), CID, recorder({ ok: false, code: 'E-ACCOUNT-ARCHIVED', field: 'account', row: 1, account: 'Depreciation' }))).text, 'Not done: line 1: an account of this entry is archived; take it back into use first.');
  for (const [code, to, says] of [['PAY_RUNS_NOT_BOOKED', 'payroll', 'Pay runs have no entry in the books yet'], ['YEAR_END_NOT_BOOKED', 'reconcile#year-end', 'The year-end entries are not booked as they stand now']]) {
    const point = pointHtml(ctx(), { code, count: 2 });
    assert.deepEqual(links(point), [`${BASE}/${to}`]);
    has(plain(point), says, '(2)');
    assert.deepEqual(untranslated(point), []);
  }
  for (const x of [html, codes]) assert.deepEqual(untranslated(x), []);
});

test('every text of these pages, the answers and the reasons of the program have their Chinese text', () => {
  const pages = [page(planOf()), page(planOf([...BOOKED, GONE], PRESSED), { rest: { lines: 3, pay_runs: 2 } }, 'FILED'), page(planOf([{ ...BOOKED[0], state: 'CHANGED' }]), { rest: { lines: 1, pay_runs: 1 } }, 'REVIEWED'), page(planOf([ROWS.BANK], { stops: STOPS, carried: CARRIED })), page(planOf([], { carried: [...CARRIED, ...CARRIED] })), page({ state: 'RUNNING', until: '2026-12-31' }),
    page({ ...planOf([]), state: 'CLOSED' }, {}, 'CLOSED'), page({ ...planOf(BOOKED), state: 'CLOSED', ...PRESSED }, {}, 'CLOSED'), periodHtml(payAnswer({ entry_no: 12 }), 't', CID).body, periodHtml(payAnswer({}), 't', CID).body, gstHtml(gstAnswer([{ event_id: 7, kind: 'FILED', period_end: '2026-06-30', day: '2026-07-09', amount_minor: 88000, entry_no: 21 }]), 't', CID).body];
  for (const html of pages) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of [...yearEndLabels(), ...['the fiscal year is not over yet', 'the points that are named come first', 'the amounts changed in the meantime. Look at them and press again'].map((x) => `Nothing was done: ${x}.`), 'The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters.', 'The return of 2026 was filed. Enter the reason for the change, at least 3 characters.',
    'The pay run was approved.', 'The return was filed.', 'The payment was matched to the payroll deductions.', 'The payment was matched to the GST/HST return.', 'The payment was taken back.', 'The bank line is something else.', 'The year-end entries were worked out again.', 'The year-end entry changed.', 'Entry of the CPA.']) chinese(t);
  for (const t of ['The pay run was approved.', 'The return was filed.', 'The act was recorded again.', 'The year-end entry changed.', 'Entry of the CPA.']) assert.ok(billSaysLabels().includes(t), t);
});
