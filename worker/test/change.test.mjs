// Next version, step 7, block 7.5: the page "Change to own books" (change_view.js; R-269, R-276; F-507, F-510, F-511; criteria 15.37 to 15.41 and 16.25 as far as the page has a part
// in them): every state of it, the five steps with what each form sends, the checks with their figures, what is said after a refusal, and the pages that lead to it. The rules and the
// figures of the database have their tests in tests/test_change_over.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { CHANGE_TITLE, changeHtml, changeLabels, changePost, changeQuery, changeReads, changeRefusal } from '../src/change_view.js';
import { billHtml } from '../src/bill_view.js';
import { entryHtml } from '../src/entry_view.js';
import { pointHtml } from '../src/cpa_papers_view.js';
import { CHANGE_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { CARD, CHEQUING, COMPUTERS, DOLLARS, MAPLE, OFFICE, listAnswer as entryList, shownAnswer as entryShown } from './entry_world.mjs';
import { listAnswer as billList, rowOf as billRow, shownAnswer as billShown } from './bill_world.mjs';
import { ABROAD, AT, BILLS, CPA, DAY, FRESH, INVOICES, NEW, OPEN, OWNER, ROWS, SEEN, STOPPED, STOPS, UNDONE, YEARS, checksOf, draftAnswer, listOf, newAnswer, noneAnswer, ownAnswer, takenAnswer, trialOf } from './change_world.mjs';

const BASE = `/app/c/${CID}`;
const HERE = `${BASE}/change`;
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const formsOf = (html, step) => html.match(new RegExp(`<form method="post" action="/app/change/${step}"[^>]*>[^]*?</form>`, 'g')) ?? [];
const steps = (html) => [...html.matchAll(/<form method="post" action="\/app\/change\/([a-z]+)"/g)].map((m) => m[1]);
const options = (html, name) => [...html.match(new RegExp(`<select id="[^"]*" name="${name}"[^>]*>([^]*?)</select>`))[1].matchAll(/<option value="([^"]*)"/g)].map((m) => m[1]);
// what a browser sends of a form: texts and the chosen entries of its lists
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs)) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : at('value') ?? ''));
  }
  return f;
}
const withValues = (form, o) => { for (const [k, v] of Object.entries(o)) form.set(k, v); return form; };
const recorder = (answer) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answer; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const page = (r, q = {}, opts = {}) => changeHtml(r, CID, q, { csrf: 't', years: YEARS, ...opts }).body;
const part = (html, name) => html.slice(html.indexOf(`<section class="part" id="${name}">`));
const check = (html, code) => plain(html.split('<li id="check-').find((x) => x.startsWith(`${code}"`)).slice(code.length + 2));
// presses one form of a page: what the program is asked for, and what the person reads
async function press(html, step, values, answer, at = 0) {
  const k = recorder(answer);
  const r = await changePost(step, withValues(sent(formsOf(html, step)[at]), values), CID, k);
  assert.equal(k.calls.length, 1);
  const [tool, p] = k.calls[0];
  assert.deepEqual([tool, p.company_id, Object.keys(p).filter((x) => !(x in contract(tool).properties))], ['change_over_do', CID, []]);
  const { company_id, ...asked } = p;
  return { ...r, asked };
}
const OK = { ok: true, outcome: 'RECORDED', state: 'DRAFT', version_no: 4, first_day: DAY };
const SAME = { ...OK, outcome: 'UNCHANGED' };
const bad = (...faults) => ({ ok: false, code: 'E-FIELDS', faults: faults.map(([field, rule, says]) => ({ field, rule, says })) });
const FIELDS = 'Nothing was done: some fields need a correction; the reason stands beside each.';

// ------------------------------------------------------------------------------------------------------ step 1: the year
test('the first step proposes the next possible year and names why others cannot be taken; the press sends the day and the kind of the earlier books (15.37, F-510)', async () => {
  const html = page(noneAnswer());
  const form = formsOf(html, 'start')[0];
  assert.deepEqual([options(form, 'first_day'), options(form, 'books'), sent(form).get('first_day'), sent(form).get('books')], [[DAY, '2027-01-01'], ['WAVE', 'NEW'], DAY, 'WAVE']);
  has(plain(html), 'The first day of a fiscal year that is not reviewed or closed', 'The books were kept in Wave or another program', 'A new company without earlier books', 'Begin the change', 'Fiscal years that cannot be taken', '2024 2024-01-01 to 2024-12-31 Closed', '2025 2025-01-01 to 2025-12-31 Reports of the earlier program cover it');
  assert.deepEqual(steps(html), ['start']);
  const done = await press(html, 'start', { books: 'NEW' }, OK);
  assert.deepEqual([done.asked, done.ok, done.text, done.view], [{ action: 'START', first_day: DAY, books: 'NEW' }, true, 'The fiscal year is set. Go on with the next step.', '']);
  // a company that began on that day is proposed as a new one
  assert.equal(sent(formsOf(page(noneAnswer({ books: 'NEW' })), 'start')[0]).get('books'), 'NEW');
  const no = await press(html, 'start', { first_day: '2027-01-01' }, bad(['first_day', 'F-510', 'The next possible day is 2026-01-01.']));
  assert.deepEqual([no.ok, no.text, no.view], [false, FIELDS, '#year']);
  const again = page(noneAnswer(), {}, { typed: no.typed });
  has(again, '<span class="msg" id="m-start-first_day">The next possible day is 2026-01-01.</span>', 'aria-describedby="m-start-first_day"');
  assert.equal(sent(formsOf(again, 'start')[0]).get('first_day'), '2027-01-01', 'what was chosen stays');
  // a year that went away in the meantime is not replaced without a word
  const gone = formsOf(page(noneAnswer(), {}, { typed: { form: 'start', values: { first_day: ['2024-01-01'], books: ['WAVE'] }, faults: [] } }), 'start')[0];
  assert.deepEqual([options(gone, 'first_day')[0], sent(gone).get('first_day')], ['', '']);
});

test('without a year that can be taken the page says what to do first; after an undo it says who took the change back and why (15.38, 15.40)', async () => {
  const shut = { years: noneAnswer().years.filter((y) => y.why), next_day: '2027-01-01', next_known: false };
  const html = page(noneAnswer(shut));
  has(plain(html), 'The next possible day is 2027-01-01. Add this fiscal year in the settings first.', 'Open the settings', 'Fiscal years that cannot be taken');
  assert.deepEqual([steps(html), links(html).includes(`${BASE}/settings`)], [[], true]);
  has(plain(page(noneAnswer({ years: [], next_day: undefined, next_known: false }))), 'Add the fiscal year in the settings first.');
  const undone = page(noneAnswer(UNDONE));
  has(plain(undone), 'The change was taken back on 2026-07-09', OWNER, 'Synthetic wrong year <b>', 'Begin the change');
  assert.ok(!undone.includes('wrong year <b>'), 'a reason is data');
  assert.ok(!('version_no' in (await press(undone, 'start', {}, OK)).asked), 'a new change does not ask for the version of the old one');
});

// ------------------------------------------------------------------------------------------------------ everything in order
test('with everything in order the five steps are done, each with its figures, and one press takes the books over (15.37)', async () => {
  const html = page(draftAnswer());
  const way = html.match(/<ol class="way"[^]*?<\/ol>/)[0];
  has(plain(way), 'Fiscal year Done', 'Trial balance Done', 'Accounts Done', 'Open invoices and bills Done', 'Checks Done');
  assert.deepEqual(links(way), ['year', 'trial', 'accounts', 'papers', 'checks'].map((x) => `${HERE}#${x}`));
  for (const x of ['year', 'trial', 'accounts', 'papers', 'checks']) assert.ok(html.includes(` id="${x}"`), x);
  has(plain(part(html, 'year')), 'First day of the books here 2026-01-01 Last day of this fiscal year 2026-12-31 Earlier books The books were kept in Wave or another program');
  has(plain(part(html, 'trial')), 'Trial balance Read Trial balance of 2025-12-31, the last day before the books here. File: synthetic trial balance.csv Debit 28,200.00 Credit 28,200.00 ');
  assert.ok(links(html).some((x) => x.endsWith('synthetic_file_0372')), 'the trial balance can be opened');
  const accounts = plain(part(html, 'accounts'));
  has(accounts, 'Accounts In order Each account of the earlier books has its place here.', '11 accounts have their place', `Synthetic chequing old 1010 10,000.00 ${CHEQUING} By the bank account`, 'Synthetic receivable 1200 5,650.00 Customers owe us By what it is for', `Synthetic computer equipment 1500 3,000.00 ${COMPUTERS} Same CRA code`,
    'Synthetic common shares 3500 -100.00 Common shares By its name', 'Synthetic consulting <b> 4000 -20,000.00 Synthetic consulting income As before', 'Change the accounts');
  const papers = plain(part(html, 'papers'));
  has(papers, 'What customers owed and what was owed to suppliers on 2025-12-31. Each one can be paid here later.', 'Open invoices of customers In order From the report of the earlier program. synthetic aged receivables.csv',
    `${MAPLE} S-101 synthetic invoice 101.pdf 2025-11-20 2025-12-20 3,390.00`, 'Synthetic Birch Studio S-102 2025-12-15 2026-01-14 2,260.00', 'Sum of this list 5,650.00 Account "Customers owe us" 5,650.00', 'Open bills of suppliers In order', 'Synthetic Cedar Paper B-77 2025-12-10 2026-01-09 1,130.00', 'Account "We owe suppliers" 1,130.00');
  assert.ok(!papers.includes('Value, CAD') && !papers.includes('Amount of the difference'));
  for (const [code, says] of [['trial', 'Both sides of the trial balance are equal Debit is 28,200.00, credit is 28,200.00. In order'], ['accounts', 'Every account has its place here In order'], ['invoices', 'The open invoices equal the account "Customers owe us" Open invoices are 5,650.00, the account shows 5,650.00. In order'],
    ['bills', 'The open bills equal the account "We owe suppliers" Open bills are 1,130.00, the account shows 1,130.00. In order'], ['prior', 'The balances equal the closing balances of the year before in this system In order'],
    ['clarify', 'Nothing stands on "To be clarified" 75.00 stand on "To be clarified". The amount is taken over and stays as a question. Stays as a question'], ['codes', 'Every account has a CRA code In order']]) has(check(html, code), says);
  has(check(html, 'bank'), `${CARD} The books and the statement show 450.00. synthetic card january.pdf Equal`, `${CHEQUING} The books and the statement show 10,000.00. synthetic january.csv Equal`);
  has(plain(part(html, 'checks')), 'Nothing stops the change.', 'One press books the opening balances of 2026-01-01 and opens the books. The years before stay in the earlier program and can be read here as before. The change can be taken back as long as nothing else is booked.', 'Each side of the opening entry 18,725.00 Take over');
  assert.ok(!html.includes('id="cpa"'));
  const done = await press(html, 'take', {}, { ok: true, outcome: 'BOOKED', state: 'TAKEN', version_no: 4, first_day: DAY, entry_no: 1, papers: 3 });
  assert.deepEqual([done.asked, done.ok, done.text, done.view], [{ action: 'TAKE', version_no: 3, seen: SEEN }, true, 'The books are kept here from now on.', '']);
  const late = await press(html, 'take', {}, { ok: false, code: 'E-VALUE-CHANGED', field: 'seen' });
  assert.deepEqual([late.ok, late.text, late.view], [false, 'Nothing was done: the figures changed in the meantime. Look at the checks and press again.', '#checks']);
});

// ------------------------------------------------------------------------------------------------------ step 2: the trial balance
test('a trial balance that is missing, waits, was not taken over or has two different sides stops the change and says what to do (15.38)', async () => {
  const none = { INCOME: listOf([], 0, { from: 'NONE', source_id: undefined }), EXPENSE: listOf([], 0, { from: 'NONE', source_id: undefined }) };
  for (const [state, chip, says] of [['MISSING', 'Not here yet', 'Download it from the earlier program as CSV or PDF and import it.'], ['WAITING', 'Waits for the confirmation', 'The trial balance was read from a picture. Confirm it on the page Import the year.'], ['STOPPED', 'Not taken over', 'The trial balance was read, but it was not taken over. The reason stands on the page Import the year.']]) {
    const html = page(draftAnswer({ trial: trialOf(state), rows: [], papers: none, total_minor: 0, checks: [{ ...trialOf(state), code: 'TRIAL', state: 'STOP', why: state }] }));
    has(plain(part(html, 'trial')), `Trial balance ${chip} Trial balance of 2025-12-31`, `${says} Import the year`);
    has(check(html, 'trial'), `Both sides of the trial balance are equal ${says} Stops the change`);
    has(plain(part(html, 'accounts')), 'The accounts stand here as soon as the trial balance is read.');
    has(plain(part(html, 'papers')), 'Open invoices of customers No open invoice.', 'Open bills of suppliers No open bill.');
    has(plain(html.match(/<ol class="way"[^]*?<\/ol>/)[0]), 'Fiscal year Done', 'Trial balance Open', 'Accounts Open', 'Open invoices and bills Open', 'Checks Open');
    assert.ok(links(html).includes(`${BASE}/import?year=2025`), 'the page Import the year opens with the year before');
    assert.ok(!html.includes('Sum of this list') && /<button disabled>[^]*?Take over/.test(formsOf(html, 'take')[0]));
  }
  const html = page(draftAnswer({ trial: trialOf('UNEQUAL', { credit_minor: 2810000, difference_minor: 10000 }), checks: checksOf({ TRIAL: STOPS.TRIAL }) }));
  has(plain(part(html, 'trial')), 'Trial balance The two sides differ', 'Debit 28,200.00 Credit 28,100.00 Amount of the difference 100.00 Correct the trial balance in the earlier program, or download it again, and import it anew.');
  has(check(html, 'trial'), 'Debit is 28,200.00, credit is 28,100.00. The difference is 100.00. Stops the change');
  has(plain(part(html, 'checks')), 'One check stops the change.');
  assert.ok(/<button disabled>/.test(formsOf(html, 'take')[0]));
  const no = await press(html, 'take', {}, { ok: false, code: 'E-CHANGE-OVER', reason: 'STOPS', items: ['TRIAL 28200.00 28100.00'] });
  assert.equal(no.text, 'Nothing was done: the checks that are marked come first.');
});

// ------------------------------------------------------------------------------------------------------ step 3: the accounts
test('only what is open is asked for: an account here, or the account under its own name; balances in another currency are typed (15.37, F-511)', async () => {
  const html = page(draftAnswer(STOPPED));
  const form = formsOf(html, 'accounts')[0];
  has(plain(part(html, 'accounts')), 'Accounts Stops the change 2 accounts need a decision: choose the account here that takes each balance.', 'Synthetic computer equipment 1500 3,000.00', 'Synthetic office supplies 5200 9,475.00', '9 accounts have their place', 'Enter what each of these accounts held in its own currency on 2025-12-31.');
  assert.deepEqual([sent(form).get('key_1'), sent(form).get('key_2'), sent(form).has('key_3'), sent(form).get('account_1')], ['1500', '5200', false, ''], 'nothing is chosen for the person');
  const choices = options(form, 'account_1');
  assert.deepEqual([choices.slice(0, 6), choices.includes(AT.COMPUTERS), choices.length], [['', 'NEW:ASSET', 'NEW:LIABILITY', 'NEW:EQUITY', 'NEW:INCOME', 'NEW:EXPENSE'], true, 18]);
  has(back(form), '<optgroup label="New, under its own name">', '<optgroup label="Costs">', `${COMPUTERS} (1774)`);
  // the amount in its own currency; where a statement is here it is said what it shows
  assert.deepEqual([sent(form).get('bank_1'), sent(form).get('foreign_1'), sent(form).get('bank_2'), sent(form).get('foreign_2')], [id(363), '', id(364), '200.00']);
  has(plain(form), `${DOLLARS} (USD)`, 'Synthetic euro <b> (EUR) The first statement shows 200.00. Empty takes this amount.', 'Save the accounts');
  const done = await press(html, 'accounts', { account_1: AT.COMPUTERS, account_2: 'NEW:EXPENSE', foreign_1: '1000.00' }, OK);
  assert.deepEqual([done.asked, done.ok, done.text, done.view], [{ action: 'ACCOUNTS', version_no: 3, rows: [{ key: '1500', account: AT.COMPUTERS }, { key: '5200', account: 'NEW:EXPENSE' }], foreign: [{ account_id: id(363), amount: '1000.00' }, { account_id: id(364), amount: '200.00' }] }, true, 'The accounts are set.', '#accounts']);
  const no = await press(html, 'accounts', { account_1: AT.COMPUTERS, foreign_1: 'ten' }, bad(['account_2', 'F-511', 'Choose an account.'], ['foreign_1', 'F-511', 'Enter an amount from 0.00 to 999,999,999.99.']));
  assert.deepEqual([no.ok, no.text, no.view], [false, FIELDS, '#accounts']);
  const again = page(draftAnswer(STOPPED), {}, { typed: no.typed });
  has(again, '<span class="msg" id="m-set-account_2">Choose an account.</span>', '<span class="msg" id="m-set-foreign_1">Enter an amount from 0.00 to 999,999,999.99.</span>');
  assert.deepEqual(['account_1', 'account_2', 'foreign_1'].map((k) => sent(formsOf(again, 'accounts')[0]).get(k)), [AT.COMPUTERS, '', 'ten']);
  has(plain(part(page(draftAnswer({ rows: ROWS.map((x) => (x.key === '1500' ? OPEN(x) : x)) })), 'accounts')), 'One account needs a decision: choose the account here that takes its balance.');
});

test('every account can be changed again; an account taken over under its own name and a part that comes from the CPA are marked (15.37, 15.39)', async () => {
  const rows = ROWS.map((x) => (x.key === '5200' ? FRESH(x, 'EXPENSE') : x.key === '1500' ? { ...x, cpa_minor: -20000, amount_minor: 280000 } : x));
  const html = page(draftAnswer({ rows }));
  has(plain(part(html, 'accounts')), 'Synthetic office supplies 5200 9,475.00 Synthetic office supplies New, under its own name', `Synthetic computer equipment 1500 2,800.00 Of it from the CPA: -200.00 ${COMPUTERS} Same CRA code`);
  assert.deepEqual([steps(html).includes('accounts'), links(html).includes(`${HERE}?edit=accounts#accounts`)], [false, true]);
  const all = page(draftAnswer({ rows }), changeQuery(new URL(`https://tfai.test${HERE}?edit=accounts`)));
  const form = formsOf(all, 'accounts')[0];
  assert.deepEqual([...Array(11)].map((_, i) => sent(form).get(`account_${i + 1}`)), rows.map((x) => x.value));
  assert.ok(links(form).includes(`${HERE}#accounts`), 'the way back without a change');
  const same = await press(all, 'accounts', {}, SAME);
  assert.deepEqual([same.asked.rows.length, same.asked.foreign, same.text, same.view], [11, [], 'Nothing was changed.', '#accounts']);
  const no = await press(all, 'accounts', { account_3: '' }, bad(['account_3', 'F-511', 'Choose an account.']));
  assert.equal(no.view, '?edit=accounts#accounts');
  const again = formsOf(page(draftAnswer({ rows }), {}, { typed: no.typed }), 'accounts')[0];
  assert.deepEqual([sent(again).get('account_3'), sent(again).get('account_4'), sent(again).get('account_11')], ['', AT.CLARIFY, 'NEW:EXPENSE']);
});

// ------------------------------------------------------------------------------------------------------ step 4: open invoices and bills
test('the open invoices can be corrected line by line: another currency, a credit, a missing day, a new line; empty lines are left out (15.37, F-511)', async () => {
  const r = draftAnswer({ papers: { INCOME: listOf(ABROAD, 565000, { missing: 1, faults: [{ field: 'rows_2_due', rule: 'F-511', says: 'The due date is before the day of the invoice.' }] }), EXPENSE: listOf(BILLS, 113000) } });
  const list = plain(part(page(r), 'income'));
  has(list, 'Open invoices of customers Stops the change', 'Value, CAD', 'Synthetic Lake LLC S-103 2025-12-01 USD 1,000.00 1,400.00 Rate of the day', `${MAPLE} CR-9 2025-12-29 -50.00`, 'Synthetic Oak Inc 200.00 Day missing', '2,260.00 Needs a correction', 'Sum of this list 7,200.00 Account "Customers owe us" 5,650.00 Amount of the difference 1,550.00', 'Correct the open invoices');
  const html = page(r, { edit: 'income' });
  const form = formsOf(html, 'papers')[0];
  const f = sent(form);
  assert.deepEqual([form.match(/<fieldset class="line">/g).length, f.get('side'), f.get('rows_1_source_id'), f.get('rows_3_currency'), f.get('rows_3_amount'), f.get('rows_3_cad'), f.get('rows_4_amount'), f.get('rows_6_party')], [8, 'INCOME', id(375), 'USD', '1000.00', '', '-50.00', ''], 'the rate of the day is not turned into a typed value');
  has(form, '<span class="msg" id="m-income-rows_2_due">The due date is before the day of the invoice.</span>', '<datalist id="currencies"><option value="CAD"></option>');
  has(plain(form), 'A credit has a minus before its amount. Empty lines are left out; after saving there are new ones. For another currency the rate of the day counts when no value is entered.', 'Customer', 'Open amount', 'Value in Canadian dollars', 'Save the list');
  const done = await press(html, 'papers', { rows_5_day: '2025-12-30', rows_7_party: 'Synthetic New', rows_7_number: 'N-1', rows_7_day: '2025-12-31', rows_7_currency: 'usd', rows_7_amount: '10.00' }, OK);
  assert.deepEqual([done.asked.action, done.asked.version_no, done.asked.side, done.asked.rows.length, done.text, done.view], ['PAPERS', 3, 'INCOME', 7, 'The list is saved.', '#income']);
  assert.deepEqual([done.asked.rows[0], done.asked.rows[2], done.asked.rows[4], done.asked.rows[5], done.asked.rows[6]], [
    { party: MAPLE, number: 'S-101', day: '2025-11-20', due: '2025-12-20', currency: 'CAD', amount: '3390.00', source_id: id(375) }, { party: 'Synthetic Lake LLC', number: 'S-103', day: '2025-12-01', currency: 'USD', amount: '1000.00' },
    { party: 'Synthetic Oak Inc', day: '2025-12-30', currency: 'CAD', amount: '200.00' }, {}, { party: 'Synthetic New', number: 'N-1', day: '2025-12-31', currency: 'USD', amount: '10.00' }], 'an empty line keeps its place, so that a message stands at the line that was typed');
  // a line that was emptied goes away; a currency alone is no line
  const less = await press(page(draftAnswer(), { edit: 'income' }), 'papers', { rows_2_party: '', rows_2_number: '', rows_2_day: '', rows_2_due: '', rows_2_amount: '', rows_3_currency: 'CAD' }, OK);
  assert.deepEqual(less.asked.rows.map((x) => x.number), ['S-101']);
  const no = await press(html, 'papers', { rows_2_amount: '1.234', rows_6_party: 'Synthetic Half' }, bad(['rows_2_amount', 'F-511', 'An amount in CAD has at most 2 decimals.'], ['rows_6_day', 'F-511', 'Enter the day.']));
  assert.deepEqual([no.ok, no.text, no.view], [false, FIELDS, '?edit=income#income']);
  const again = formsOf(page(r, {}, { typed: no.typed }), 'papers')[0];
  has(again, 'id="m-income-rows_2_amount"', 'id="m-income-rows_6_day"');
  assert.deepEqual([sent(again).get('rows_2_amount'), sent(again).get('rows_6_party'), again.match(/<fieldset class="line">/g).length], ['1.234', 'Synthetic Half', 8]);
});

test('the bills have their own list; a list that a person corrected can be read again from the reports; without a report the page asks for it (15.37, 15.38)', async () => {
  const html = page(draftAnswer({ papers: { INCOME: listOf(INVOICES, 565000, { from: 'PERSON', source_id: undefined }), EXPENSE: listOf([], 113000, { from: 'NONE', source_id: undefined }) } }));
  has(plain(part(html, 'income')), 'Corrected by a person.', 'Read the reports again');
  const read = await press(html, 'again', {}, OK);
  assert.deepEqual([read.asked, read.text, read.view], [{ action: 'PAPERS', version_no: 3, side: 'INCOME' }, 'The reports were read again.', '#income']);
  has(plain(part(html, 'expense')), 'Open bills of suppliers Stops the change The report of the overdue and open bills (aged payables) is not here. Import it, or enter the bills by hand. Import the year', 'Amount of the difference -1,130.00', 'Correct the open bills');
  has(plain(part(page(draftAnswer({ papers: { INCOME: listOf(INVOICES, 565000, { from: 'KNOWN', source_id: undefined }), EXPENSE: listOf(BILLS, 113000) } })), 'income')), 'From the invoices that are here and were not paid by that day.');
  const edit = page(draftAnswer(), { edit: 'expense' });
  has(plain(formsOf(edit, 'papers')[0]), 'Supplier');
  const done = await press(edit, 'papers', { rows_1_amount: '1,130.00' }, OK);
  assert.deepEqual([done.asked.side, done.asked.rows, done.view], ['EXPENSE', [{ party: 'Synthetic Cedar Paper', number: 'B-77', day: '2025-12-10', due: '2026-01-09', currency: 'CAD', amount: '1,130.00' }], '#expense']);
  const no = await press(edit, 'papers', {}, bad(['rows_1_day', 'F-511', 'Enter a day before 2026-01-01.']));
  assert.deepEqual([no.view, no.typed.form], ['?edit=expense#expense', 'expense']);
  const both = page(draftAnswer(), {}, { typed: no.typed });
  has(both, 'id="m-expense-rows_1_day"');
  assert.equal(formsOf(both, 'papers').length, 1, 'the other list stays as it was');
});

// ------------------------------------------------------------------------------------------------------ step 5: the checks
test('each check that stops the change names its figures and leads to the place where it is solved (15.38, 15.39)', () => {
  const html = page(draftAnswer(STOPPED));
  has(plain(part(html, 'checks')), '5 checks stop the change.');
  has(check(html, 'accounts'), '2 accounts need a decision. Open the accounts Stops the change');
  has(check(html, 'invoices'), 'Open invoices are 5,650.00, the account shows 5,600.00. Something is missing on one line. Open the list Stops the change');
  has(check(html, 'bills'), 'Open bills are 0.00, the account shows 1,130.00. Stops the change');
  has(check(html, 'bank'), `${CHEQUING} The books begin with 10,000.00, the statement shows 9,990.00. The difference is 10.00. synthetic january.csv Stops the change`, `${DOLLARS} USD Its balance in USD is not known. Enter it with the accounts. Stops the change`,
    'Synthetic euro <b> EUR Its balance in its own currency and its value in Canadian dollars stand on different sides. Stops the change', 'Synthetic savings No statement yet. The books begin with 0.00; the comparison follows with the first statement. Stays as a question',
    `${CARD} The first statement begins later, on 2026-03-01, with 600.00. The books begin with 450.00. Stays as a question`, 'Synthetic loose account It belongs to no account of the settings, so its 77.00 cannot be compared with a statement. Stays as a question');
  has(check(html, 'prior'), `${COMPUTERS} 3,000.00 2,800.00 200.00 Synthetic depreciation 0.00 200.00 -200.00`, 'One entry of the CPA is not in the trial balance. Open the entries of the CPA', 'For one entry of the CPA it is not clear whether the trial balance has it. Open the entries of the CPA Stops the change');
  has(check(html, 'codes'), 'Accounts without a code: Synthetic old account, Synthetic tools <b> The papers of the CPA wait for it. Accounts Stays as a question');
  for (const x of [`${HERE}#accounts`, `${HERE}#income`, `${HERE}#cpa`, `${BASE}/accounts`]) assert.ok(links(part(html, 'checks')).includes(x), x);
  assert.ok(/<button disabled>/.test(formsOf(html, 'take')[0]) && !html.includes('tools <b>'));

  const one = (k) => check(page(draftAnswer({ checks: [k] })), k.code.toLowerCase());
  has(one({ code: 'ACCOUNTS', state: 'STOP', open: 1, lines: 8 }), 'One account needs a decision.');
  has(one({ code: 'ACCOUNTS', state: 'STOP', open: 0, lines: 230 }), 'The opening entry would have 230 lines, and at most 200 are possible. Put several small accounts on the same account here.');
  has(one({ ...STOPS.INVOICES, missing: 3 }), 'Something is missing on 3 lines.');
  has(one({ code: 'BANK', state: 'NOTE', items: [] }), 'The company has no bank account yet. Stays as a question');
  has(one({ code: 'PRIOR', state: 'NOTE', why: 'NONE' }), 'There are no balances of the year before in this system, so nothing can be compared. Stays as a question');
  has(one({ ...STOPS.PRIOR, state: 'NOTE', why: 'SHORT', until: '2025-11-30', open: 2, cpa: 2, ask: 3 }), 'The ledger of the year before reaches only up to 2025-11-30. The difference can come from the days after it.', 'The balances of 2 accounts of the year before are not known in this system. They were not compared.', '2 entries of the CPA are not in the trial balance.', 'For 3 entries of the CPA it is not clear whether the trial balance has them.');
  has(one({ code: 'PRIOR', state: 'NOTE', items: [], open: 1 }), 'The balance of one account of the year before is not known in this system. It was not compared.');
  has(one({ code: 'CLARIFY', state: 'OK', amount_minor: 0 }), 'Nothing stands on "To be clarified" In order');

  // the year was closed, reviewed or filed while the change was open
  const shut = page(draftAnswer({ checks: [STOPS.YEAR, ...checksOf()] }));
  has(check(shut, 'year'), 'The fiscal year can be taken This fiscal year is closed. The next possible day is 2027-01-01. Choose another fiscal year Stops the change');
  assert.ok(shut.includes('<details class="part" open><summary>Choose another fiscal year</summary>') && links(shut).includes(`${HERE}#year`));
  for (const [why, says] of [['OWN', 'The books are kept here already.'], ['WAVE', 'Reports of the earlier program reach into this fiscal year.'], ['FILED', 'The return of this fiscal year is filed.'], ['REVIEWED', 'This fiscal year is marked as reviewed.'], ['WITHDRAWN', 'This fiscal year is no longer in the settings.']]) has(one({ code: 'YEAR', state: 'STOP', why }), says);
});

test('an entry of the CPA that the trial balance does not have is offered; where it is not clear the person says so, and an answer can be changed (15.39)', async () => {
  const html = page(draftAnswer({ cpa: [CPA.MISSING, CPA.TAKEN, CPA.ASK, CPA.LEFT, CPA.BARE] }));
  has(plain(part(html, 'cpa')), 'Entries of the CPA These entries of the CPA were made for the years before. The trial balance does not have them, or it is not clear. What is taken over changes the opening balances; an answer holds for the trial balance that is here now.');
  const items = html.match(/<li class="wait-line">[^]*?<\/li>/g);
  const buttons = (x) => formsOf(x, 'cpa').map((f) => [sent(f).get('entry'), sent(f).get('take'), plain(f.match(/<button[^]*?<\/button>/)[0]).trim()]);
  assert.deepEqual(items.map(buttons), [[[id(381), 'YES', 'Take it over']], [[id(382), 'NO', 'Leave it out']], [[id(383), 'YES', 'Take it over'], [id(383), 'NO', 'The trial balance has it']], [[id(384), 'YES', 'Take it over']], [[id(385), 'YES', 'Take it over']]]);
  has(plain(items[0]), 'Synthetic depreciation <b> Not in the trial balance 2025-12-31 AJE 1 synthetic cpa letter.pdf Account Debit Credit Synthetic depreciation 200.00 Synthetic computer equipment 200.00');
  for (const [i, chip] of [[1, 'Synthetic second entry Taken over'], [2, 'Synthetic third entry To be clarified'], [3, 'Synthetic fourth entry In the trial balance'], [4, '2025-12-31 Not in the trial balance']]) has(plain(items[i]), chip);
  const yes = await press(html, 'cpa', {}, OK);
  assert.deepEqual([yes.asked, yes.text, yes.view], [{ action: 'CPA', version_no: 3, entry: id(381), take: 'YES' }, 'The entry of the CPA is taken over.', '#checks']);
  const no = await press(html, 'cpa', {}, OK, 1);
  assert.deepEqual([no.asked.entry, no.asked.take, no.text], [id(382), 'NO', 'The entry of the CPA is not added to the opening balances.']);
  const gone = await press(html, 'cpa', { entry: "x'; drop" }, { ok: false, code: 'E-NOT-FOUND', field: 'entry' });
  assert.deepEqual([gone.asked.entry, gone.ok, gone.text], ['', false, 'Nothing was done: it is no longer there.']);
});

// ------------------------------------------------------------------------------------------------------ a new company
test('a new company is asked for its bank accounts, its shares and the beginning of its invoice numbers, and for no trial balance (15.41)', async () => {
  const html = page(newAnswer());
  assert.deepEqual(links(html.match(/<ol class="way"[^]*?<\/ol>/)[0]), ['year', 'new', 'checks'].map((x) => `${HERE}#${x}`));
  assert.ok(!['id="trial"', 'id="accounts"', 'id="papers"'].some((x) => html.includes(x)) && !plain(html).includes('rial balance'));
  has(plain(part(html, 'new')), `Bank accounts and cards ${CHEQUING} CAD Stays as a question`, 'Add an account in the settings', 'Price of the shares that were issued', 'The owner owes this amount until it arrives on a bank account. Empty means 0.00.', 'Beginning of the numbers for sales', 'Beginning of the numbers for purchases');
  has(plain(part(html, 'checks')), 'Nothing stops the change.', 'One press opens the books. The change can be taken back as long as nothing else is booked.', 'Each side of the opening entry 100.00 Take over');
  const form = sent(formsOf(html, 'new')[0]);
  assert.deepEqual([form.get('shares'), form.get('income'), form.get('expense')], ['100.00', 'Coc', 'C']);
  const done = await press(html, 'new', { income: 'S', expense: 'P' }, OK);
  assert.deepEqual([done.asked, done.text, done.view], [{ action: 'NEW', version_no: 3, values: { shares: '100.00', income: 'S', expense: 'P' } }, 'The entries are saved.', '#checks']);
  const no = await press(html, 'new', { income: '1', expense: 'C' }, bad(['income', 'F-511', 'Enter a letter and up to 5 more letters or digits.']));
  const again = page(newAnswer(), {}, { typed: no.typed });
  has(again, '<span class="msg" id="m-new-income">Enter a letter and up to 5 more letters or digits.</span>');
  assert.equal(sent(formsOf(again, 'new')[0]).get('income'), '1');
  // a beginning that stands on invoices already is shown and not asked for
  const used = page(newAnswer({ shares_minor: 0, banks: [] }, { series: { EXPENSE: { prefix: 'C', used: false }, INCOME: { prefix: 'Syn', used: true } } }));
  has(plain(part(used, 'new')), 'The company has no bank account yet.', 'Beginning of the numbers for sales Syn Numbers with this beginning were given, so it stays.');
  const less = await press(used, 'new', {}, SAME);
  assert.deepEqual([less.asked.values, less.text], [{ shares: '', expense: 'C' }, 'Nothing was changed.']);
});

// ------------------------------------------------------------------------------------------------------ afterwards
test('after the change the page leads to the opening entry and its papers; it can be taken back until something else is booked (15.37, 15.40)', async () => {
  const html = page(takenAnswer());
  has(plain(html), 'The books are kept here since 2026-01-01. Opening entry 1 Each side of it 18,725.00 Open invoices taken over 2 Open bills taken over 1 Taken over on 2026-07-10', `By ${OWNER}`, 'Take the change back', 'The opening entry and the open invoices and bills leave the books, and the books are kept in the earlier program as before. What was chosen here stays and can be taken over again.');
  for (const x of [`${BASE}/transactions?id=1`, `${BASE}/bills?side=INCOME`, `${BASE}/bills`]) assert.ok(links(html).includes(x), x);
  const done = await press(html, 'undo', { reason: 'Synthetic wrong year' }, { ok: true, outcome: 'RECORDED', state: 'UNDONE', version_no: 10, first_day: DAY });
  assert.deepEqual([done.asked, done.text, done.view], [{ action: 'UNDO', version_no: 9, reason: 'Synthetic wrong year' }, 'The change is taken back. The books are kept in the earlier program as before.', '']);
  const no = await press(html, 'undo', { reason: 'x' }, bad(['reason', 'F-507', 'Enter the reason, at least 3 characters.']));
  const again = page(takenAnswer(), {}, { typed: no.typed });
  has(again, '<span class="msg" id="m-undo-reason">Enter the reason, at least 3 characters.</span>', '<details class="part" open><summary>Take the change back</summary>');
  assert.equal(sent(formsOf(again, 'undo')[0]).get('reason'), 'x');
  const late = await press(html, 'undo', { reason: 'Synthetic late' }, { ok: false, code: 'E-CHANGE-OVER', reason: 'BOOKED', number: 2, items: ['5', '6'] });
  assert.equal(late.text, 'Nothing was done: 2 entries were booked after the change.');

  const one = page(takenAnswer({ later: 1, later_nos: [5] }));
  has(plain(one), 'One entry was booked after the change, so it can no longer be taken back. 5');
  assert.deepEqual([steps(one), links(one).includes(`${BASE}/transactions?id=5`)], [[], true]);
  const many = page(takenAnswer({ later: 7, later_nos: [5, 6, 7, 8, 9] }));
  has(plain(many), '7 entries were booked after the change, so it can no longer be taken back. 5 6 7 8 9');
  // a new company without shares has no opening entry and no earlier papers
  const fresh = plain(page(takenAnswer({ kind: 'NEW', entry_no: undefined, total_minor: 0, invoices: 0, bills: 0 })));
  assert.ok(!['Opening entry', 'Each side of it', 'taken over'].some((x) => fresh.replace('can be taken over again', '').includes(x)), fresh);
  const own = page(ownAnswer());
  has(plain(own), 'The books are kept here since 2025-01-01.');
  assert.deepEqual(steps(own), []);
});

// ------------------------------------------------------------------------------------------------------ who may, and what is refused
test('who may not change reads every step; all presses are grey, and the server refuses the same (16.25, R-276)', () => {
  for (const x of CHANGE_STEPS) assert.equal(clientMay(`/app/change/${x}`), false, x);
  const states = [[noneAnswer, {}], [(p, o) => draftAnswer({ ...STOPPED, papers: { ...STOPPED.papers, EXPENSE: listOf(BILLS, 113000, { from: 'PERSON' }) } }, o), {}], [(p, o) => draftAnswer({}, o), { edit: 'income' }], [(p, o) => newAnswer({}, o), {}], [(p, o) => takenAnswer({}, o), {}]];
  const of = (may) => states.map(([f, q]) => page(f === noneAnswer ? noneAnswer({ may }) : f({}, { may }), q));
  for (const html of [...of(false), ...of(true).flatMap((x) => [forClient(x), forRights(x, { reader: true })])]) {
    const forms = html.match(/<form method="post" action="\/app\/change\/[^]*?<\/form>/g);
    assert.ok(forms.length >= 1);
    for (const form of forms) for (const [tag] of form.matchAll(/<(?:input|button|select|textarea)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  }
  assert.ok(!of(false).some((x) => x.includes('?edit=')), 'no way to a form that cannot be sent');
});

test('a refusal is said in words; an address with something else shows the page, and an unknown step does nothing', async () => {
  const says = (code, more) => changeRefusal({ ok: false, code, ...more });
  assert.deepEqual([says('E-CHANGE-OVER', { reason: 'OWN' }), says('E-CHANGE-OVER', { reason: 'TRIAL', state: 'MISSING' }), says('E-CHANGE-OVER', { reason: 'BOOKED', number: 1 }), says('E-STATE-TRANSITION', { version_no: 5 }), says('E-AUTH-ROLE'), says('E-USER-ACTION-REQUIRED')],
    ['the books are kept here already', 'the trial balance comes first', 'one entry was booked after the change', 'the page showed an older state. Look at it again', 'only the owner or the CPA does this', 'a person does this in the web application']);
  assert.ok(says('E-SOMETHING-NEW').length > 0 && !/undefined/.test(says('E-SOMETHING-NEW')));
  const shut = changeHtml({ ok: false, code: 'E-AUTH-ROLE' }, CID);
  assert.equal(shut.status, 409);
  has(plain(shut.body), 'Nothing can be shown: only the owner or the CPA does this.');
  assert.equal(await changePost('constructor', new FormData(), CID, never), null);
  const at = (q) => changeQuery(new URL(`https://tfai.test${HERE}${q}`));
  assert.deepEqual([at('?edit=accounts'), at('?edit=expense'), at('?edit=constructor'), at('')], [{ edit: 'accounts' }, { edit: 'expense' }, {}, {}]);
  assert.deepEqual([changeReads(), CHANGE_TITLE], [[['change', 'change_over_get', {}]], 'Change to own books']);
  assert.deepEqual(Object.keys(contract('change_over_get').properties), ['company_id'], 'the page is read without a choice');
  // names of an answer are data on every page, and the tab of the page is marked
  const html = page(draftAnswer({ ...STOPPED, papers: { INCOME: listOf(ABROAD, 565000), EXPENSE: listOf(BILLS, 113000) } }));
  assert.ok(!html.includes('Co <b>') && !html.includes('consulting <b>') && !html.includes('euro <b>'));
  has(html, `<a href="${HERE}" aria-current="page">Change to own books</a>`);
});

// ------------------------------------------------------------------------------------------------------ the pages that lead to it
test('an invoice that was open on the first day is only paid here; its entry and the amount to be clarified lead to their pages (15.37, 15.39)', () => {
  const old = { opening: DAY, number: 'S-101', lines_all: undefined, account: undefined };
  for (const may of [true, false]) {
    const html = billHtml({ bills: billList([billRow('INCOME', old)], { side: 'INCOME' }), record: billShown('INCOME', old, { may }) }, 't', CID, { side: 'INCOME', id: billRow('INCOME').id }, {}).body;
    const record = html.slice(html.indexOf('id="record"'));
    has(plain(record), 'It comes from the opening balances of 2026-01-01, with the amount that was open then. Change to own books', 'Open amount', '500.00');
    assert.ok(links(record).includes(HERE) && !plain(record).includes('What it is for') && !links(record).some((x) => x.includes('edit=')));
    assert.deepEqual(untranslated(html), []);
  }
  const act = entryHtml({ entries: entryList(), record: entryShown('BILL', { owner: { what: 'ACT', kind: 'OPENING', number: DAY, live: true } }) }, 't', CID, { id: '1' }, { years: YEARS }).body;
  assert.ok(links(act).includes(HERE));
  has(plain(act), 'Open the change to own books');
  const point = pointHtml({ at: BASE }, { code: 'OPENING_CLARIFY', account_id: AT.CLARIFY, amount_minor: 7500, day: DAY });
  has(plain(point), 'An amount of the opening balances stands under "To be clarified"', '75.00');
  assert.deepEqual([links(point), untranslated(act), untranslated(point)], [[`${BASE}/transactions?account=${AT.CLARIFY}`], [], []]);
});

test('every text of the page, of its states and of its refusals has its Chinese text, and the accounts have their names', () => {
  const states = [page(noneAnswer()), page(noneAnswer(UNDONE)), page(noneAnswer({ years: [], next_day: undefined })), page(noneAnswer({ years: noneAnswer().years.filter((y) => y.why), next_day: '2027-01-01' })), page(draftAnswer()), page(draftAnswer(STOPPED)), page(draftAnswer(STOPPED), { edit: 'accounts' }), page(draftAnswer(), { edit: 'income' }), page(draftAnswer(), { edit: 'expense' }),
    page(draftAnswer({ checks: [STOPS.YEAR, ...checksOf({ PRIOR: { ...STOPS.PRIOR, why: 'SHORT', until: '2025-11-30', open: 2, cpa: 2, ask: 3 }, ACCOUNTS: { code: 'ACCOUNTS', state: 'STOP', open: 1, lines: 230 }, INVOICES: { ...STOPS.INVOICES, missing: 3 } })] })), page(draftAnswer({ checks: checksOf({ PRIOR: { code: 'PRIOR', state: 'NOTE', why: 'NONE', open: 1 }, BANK: { code: 'BANK', state: 'NOTE', items: [] } }) })),
    ...['MISSING', 'WAITING', 'STOPPED', 'UNEQUAL'].map((state) => page(draftAnswer({ trial: trialOf(state), checks: [{ ...trialOf(state), code: 'TRIAL', state: 'STOP', why: state }] }))), page(newAnswer()), page(newAnswer({ shares_minor: 0, banks: [] }, { series: { EXPENSE: { prefix: 'C', used: true }, INCOME: { prefix: 'Syn', used: true } } })),
    page(draftAnswer({ papers: { INCOME: listOf(ABROAD, 565000, { missing: 1, faults: [{ field: 'rows_2_due', rule: 'F-511', says: 'The due date is before the day of the invoice.' }] }), EXPENSE: listOf([], 0, { from: 'PERSON' }) } })), page(draftAnswer({ cpa: [CPA.MISSING, CPA.TAKEN, CPA.ASK, CPA.LEFT] })), page(takenAnswer()), page(takenAnswer({ later: 1, later_nos: [5] })), page(takenAnswer({ later: 7, later_nos: [5, 6, 7, 8, 9] })), page(ownAnswer()), changeHtml({ ok: false, code: 'E-AUTH-ROLE' }, CID).body];
  for (const html of states) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|Wave|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of [...changeLabels(), CHANGE_TITLE, 'One entry was booked after the change, so it can no longer be taken back.', ...['the books are kept here already', 'the trial balance comes first', 'the checks that are marked come first', 'one entry was booked after the change', '3 entries were booked after the change', 'the page showed an older state. Look at it again'].map((x) => `Nothing was done: ${x}.`),
    // what the database says at a field, and what it writes into the log and the history
    'Add the fiscal year in the settings first.', 'The next possible day is 2027-01-01.', 'There are reports of earlier books. Choose the other entry.', 'An account with this name exists here. Choose it in the list.', 'Enter a day before 2026-01-01.', 'The due date is before the day of the invoice.', 'Both amounts have a minus, or none of them.', 'Enter a letter and up to 5 more letters or digits.', 'Invoices have numbers with C already. It cannot change.', 'Choose two different beginnings.',
    'The books are kept here from 2026-01-01. The opening balances are entry 1.', 'The change to own books from 2026-01-01 was taken back.', 'Change to own books from 2026-01-01.', 'Change to own books: the account of this bank account or card.', 'Chart of accounts of the ledger', 'Opening balances']) chinese(t);
  has(plain(page(draftAnswer(), {}, { lang: 'zh' })), '应收账款', '留存收益', '办公费');
  has(plain(page(draftAnswer(), {}, { lang: 'zht' })), '應收帳款');
  assert.ok(NEW.kind === 'NEW' && OFFICE.startsWith('Synthetic'));
});
