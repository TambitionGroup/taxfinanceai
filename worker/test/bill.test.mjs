// Next version, step 7, block 7.4: bills of suppliers and the invoices from files in the books of the company, what is to be paid, the papers that wait, a bill whose paper
// follows, and the question for a thing that is used for years (bill_view.js, bill_codes.js, invoice_review_view.js, home_view.js; R-262, R-266; criteria 16.43 to 16.47 as
// far as a page has a part in them). What each page shows, what each button sends, and what is said after a refusal. The rules and the figures of the database have their
// tests in tests/test_bill_papers.py; the script of the form is tried in a real browser in tests/test_step7_browser.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { CATEGORY, billHtml, billLabels, billLink, billLive, billPost, billQuery, billReads, billRefusal, billStrip, billTitle } from '../src/bill_view.js';
import { billSaysLabels, reasonText } from '../src/bill_codes.js';
import { settleQuery } from '../src/settle_view.js';
import { filesRefusal } from '../src/files_view.js';
import { decisionRefusal } from '../src/decision_view.js';
import { decideRefusal, reviewHtml, reviewPost } from '../src/invoice_review_view.js';
import { matchRefusal } from '../src/match_view.js';
import { matterHtml, matters } from '../src/home_view.js';
import { BILL_STEPS, PAID_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { icon } from '../src/look.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { COMPUTERS, LINES, MAPLE, OFFICE, RENT, WAITS, changeAnswer, formAnswer, listAnswer, payAnswer, rowOf, shownAnswer, waitsAnswer } from './bill_world.mjs';

const BASE = `/app/c/${CID}`;
const address = (s) => new URL(`https://tfai.test${BASE}/bills${s}`);
const q = (s) => billQuery(address(s));
const reads = (s) => billReads(address(s));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/bills/${action}"[^>]*>[^]*?</form>`))?.[0];
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/bills\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const pays = (html) => links(html).filter((l) => l.startsWith(`${BASE}/payments?`) && /[?&]new=/.test(l)).map((l) => settleQuery(new URL(l, 'https://tfai.test')));
// what a browser sends of a form: texts, chosen options, marked boxes
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : at('value') ?? ''));
  }
  return f;
}
const withValues = (form, o) => { for (const [k, v] of Object.entries(o)) form.set(k, v); return form; };
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const page = (got, query, opts = {}) => billHtml(got, 't', CID, query, opts);
const HANDS = ['HAND', 'EMPTY'];
const whose = (kind) => (HANDS.includes(kind) ? { fresh: true } : { ...(kind === 'INCOME' ? { side: 'INCOME' } : {}), source: formAnswer(kind).source_id });
const fresh = (kind, over = {}, opts = {}) => page({ record: formAnswer(kind, over) }, whose(kind), opts).body;
const again = (kind, typed) => page({ record: formAnswer(kind) }, whose(kind), { typed }).body;
const change = (kind, over = {}, opts = {}) => page({ record: changeAnswer(kind, over) }, { id: rowOf(kind === 'HAND' ? 'HAND' : 'PAPER').id, edit: true }, opts).body;
const list = (rows, over = {}, query = {}) => page({ bills: listAnswer(rows, over) }, query).body;
const shown = (kind, row = {}, over = {}, opts = {}) => page({ bills: listAnswer([rowOf(kind, row)], { side: rowOf(kind).side }), record: shownAnswer(kind, row, over) }, { ...(rowOf(kind).side === 'INCOME' ? { side: 'INCOME' } : {}), id: rowOf(kind).id }, opts).body;
const recordOf = (html) => html.slice(html.indexOf('<section class="record"'));
const pay = (over = {}) => page({ bills: payAnswer(over) }, { view: 'pay' }).body;
const waits = (rows, over = {}, query = {}) => page({ bills: waitsAnswer(rows, over) }, { view: 'waits', ...query }).body;
const FORMS = ['PAPER', 'LINES', 'ASSET', 'JOIN', 'CREDIT', 'HAND', 'EMPTY', 'INCOME'];
const STEP = (kind) => (HANDS.includes(kind) ? 'hand/record' : 'paper/book');
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const NONE = { account: id(51), tag: '', note: '', from: '', to: '' };  // the only line of a form that nobody has changed

test('the address names one page and nothing else, and every link of the pages leads back to it', () => {
  assert.deepEqual(q(''), {});
  assert.deepEqual(q('?new=constructor&id=x&state=nothing&from=0&q=%20&view=all'), {}, 'what is not known is left out');
  const known = [`?id=${id(101)}&edit=1&state=overdue&q=ab&from=50`, `?new=1&supplier=${id(5)}`, `?side=INCOME&source=${id(204)}`, '?view=pay&from=50', '?side=INCOME&view=waits', `?state=missing&customer=${id(5)}`];
  assert.deepEqual(known.map(q), [{ id: id(101), edit: true, state: 'overdue', q: 'ab', from: 50 }, { fresh: true, supplier: id(5) }, { side: 'INCOME', source: id(204) }, { view: 'pay', from: 50 }, { side: 'INCOME', view: 'waits' }, { customer: id(5), state: 'missing' }]);
  for (const s of known) assert.deepEqual(billQuery(new URL(billLink(`https://tfai.test${BASE}`, q(s)))), q(s), s);
  assert.deepEqual(q('?side=INCOME&view=pay'), { side: 'INCOME' }, 'what customers owe is not on the page To pay');
  assert.deepEqual([{ fresh: true }, { source: id(201) }, { id: id(101), edit: true }, { view: 'pay' }, { view: 'waits' }, {}, { side: 'INCOME' }].map(billTitle), ['Enter a bill', 'Book the bill', 'Change the bill', 'To pay', 'Invoices that wait', 'Bills', 'Invoices from files in the books']);
});

test('each page asks the database for what it shows, with parameters that the tools know', () => {
  assert.deepEqual(reads(''), [['bills', 'bill_list', {}]]);
  assert.deepEqual(reads(`?side=INCOME&state=overdue&customer=${id(1)}&q=ab&from=50`), [['bills', 'bill_list', { side: 'INCOME', state: 'OVERDUE', customer: id(1), q: 'ab', offset: 50 }]]);
  assert.deepEqual(reads(`?id=${id(101)}`), [['bills', 'bill_list', {}], ['record', 'bill_list', { id: id(101) }]]);
  assert.deepEqual(reads(`?id=${id(101)}&edit=1`), [['record', 'bill_list', { view: 'FORM', id: id(101) }]], 'a form needs the whole width: no list is read for it');
  assert.deepEqual([reads('?new=1'), reads(`?new=1&supplier=${id(5)}`)], [[['record', 'bill_list', { view: 'FORM' }]], [['record', 'bill_list', { view: 'FORM', values: { supplier: id(5) } }]]]);
  assert.deepEqual(reads(`?source=${id(201)}`), [['record', 'bill_list', { view: 'FORM', source: id(201) }]]);
  assert.deepEqual([reads('?view=pay&from=50'), reads('?side=INCOME&view=waits')], [[['bills', 'bill_list', { view: 'TOPAY', offset: 50 }]], [['bills', 'bill_list', { side: 'INCOME', view: 'WAITS' }]]]);
  const c = contract('bill_list');
  for (const s of [`?side=INCOME&state=void&customer=${id(1)}&q=ab&from=50`, `?new=1&supplier=${id(5)}`, `?id=${id(101)}`, `?source=${id(201)}`, '?view=pay']) for (const [, tool, p] of reads(s)) assert.ok(tool === 'bill_list' && c['x-read-only'] && Object.keys(p).every((k) => k in c.properties), `${s} ${Object.keys(p)}`);
});

test('a bill with three accounts: the form, the press and the page show the same three lines (16.43)', async () => {
  const html = fresh('LINES');
  const form = formOf(html, 'paper/book');
  assert.equal((form.match(/<fieldset class="line"/g) ?? []).length, 3);
  has(plain(html), 'Before GST/HST CAD 300.00 GST/HST CAD 39.00 Total CAD 339.00', `${OFFICE} CAD 150.00 ${RENT} CAD 100.00 ${OFFICE} CAD 50.00 GST/HST to claim or owed CAD 39.00`);
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAPER') });
  const r = await billPost('paper', 'book', sent(form), CID, k);
  assert.deepEqual(k.calls, [['bill_do', { company_id: CID, action: 'BOOK', source: id(201), values: { payer: 'OPEN', note: null, lines: [
    { account: id(51), amount: '150.00', hst: 'YES', tag: 'Synthetic project', note: 'Synthetic paper', from: '', to: '' }, { account: id(52), amount: '100.00', hst: 'YES', tag: '', note: '', from: '', to: '' }, { account: id(51), amount: '50.00', hst: 'NO', tag: '', note: '', from: '', to: '' }] } }]]);
  assert.ok(Object.keys(k.calls[0][1]).every((p) => p in contract('bill_do').properties));
  assert.deepEqual([r.ok, r.text, r.view], [true, 'It is booked.', `?id=${id(101)}`]);
  has(plain(recordOf(shown('PAPER'))), `${OFFICE} Synthetic paper · Synthetic project CAD 150.00 ${RENT} CAD 100.00 ${OFFICE} CAD 50.00`);
  assert.ok(!plain(shown('PAPER')).includes('In the books, CAD'), 'the same figure stands once');
  has(plain(shown('PAPER', { currency: 'USD', cad: '464.43', rate: '1.3700', rate_date: '2026-06-19' }, { record: { ...rowOf('PAPER', { currency: 'USD', cad: '464.43', rate: '1.3700', rate_date: '2026-06-19' }), lines: [{ ...LINES[1], money: '137.00' }] } })), 'In the books, CAD', 'USD 100.00 137.00', '464.43 (1.3700, 2026-06-19)');
});

test('one line that nobody changed follows the account of the review; a changed one is the person\'s own', async () => {
  const form = formOf(fresh('PAPER'), 'paper/book');
  const values = async (o) => { const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAPER') }); await billPost('paper', 'book', withValues(sent(form), o), CID, k); return k.calls[0][1].values; };
  assert.deepEqual(await values({}), { payer: 'OPEN', note: null, lines: [NONE], auto: 'YES' });
  assert.deepEqual(await values({ 'k1.tag': 'Synthetic project', payer: 'EMPLOYEE:7' }), { payer: 'EMPLOYEE:7', note: null, lines: [{ ...NONE, tag: 'Synthetic project' }], auto: 'YES' }, 'a tag does not take it from the review');
  assert.deepEqual(await values({ 'k1.account': id(52) }), { payer: 'OPEN', note: null, lines: [{ ...NONE, account: id(52) }] });
  assert.deepEqual(await values({ 'k1.from': '2026-07-01', 'k1.to': '2027-06-30' }), { payer: 'OPEN', note: null, lines: [{ ...NONE, from: '2026-07-01', to: '2027-06-30' }] }, 'a cost of several months is stored as typed');
  const open = fresh('PAPER', { lines: [{ n: 1, account: 'CLARIFY', amount: '300.00', money: '300.00' }] });
  assert.match(open, /<select id="t-k1\.account"[^>]*><option value="" selected>To be clarified<\/option>/);
  assert.equal(sent(formOf(open, 'paper/book')).get('auto_line'), 'YES:');
  assert.equal(sent(formOf(change('LINES'), 'paper/change')).get('auto_line'), 'NO', 'the lines of a person stay the lines of the person');
  has(plain(form), 'Paid by Open until the company pays it The company, in cash The owner Synthetic Person');
});

test('a bill whose paper follows: every field is sent once, and the form keeps its number (16.44)', async () => {
  const form = formOf(fresh('HAND'), 'hand/record');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('HAND') });
  const r = await billPost('hand', 'record', sent(form), CID, k);
  const { new_id: number, ...rest } = k.calls[0][1];
  assert.match(number, /^[0-9a-f-]{36}$/);
  assert.deepEqual(rest, { company_id: CID, action: 'RECORD', values: { supplier: id(5), number: null, day: '2026-07-01', due: null, amount: '226.00', currency: 'CAD', tax: '26.00', note: 'Synthetic note', lines: [NONE] } });
  assert.deepEqual([r.ok, r.text, r.view], [true, 'The bill is recorded. Its paper is on the list of missing papers.', `?id=${id(102)}`]);
  has(plain(form), 'Counted from the days to pay of the supplier : 2026-07-31', 'The GST/HST counts in the return when the paper of the bill is there.');
  const empty = fresh('EMPTY');
  has(plain(empty), 'For a purchase whose paper follows later.', 'The figures stand here as soon as supplier, day and amount are there.', 'Add a supplier');
  assert.ok(!/class="msg"/.test(empty), 'an empty form finds nothing wrong');
  has(plain(fresh('EMPTY', { choices: { suppliers: [], currencies: ['CAD'], accounts: [] } })), 'The first step is a supplier.');
  // a stored one: its number, its version and the reason go with it
  const next = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('HAND', { version_no: 2 }) });
  const done = await billPost('hand', 'change', withValues(sent(formOf(change('HAND'), 'hand/change')), { amount: '230.00', reason: 'Synthetic reason' }), CID, next);
  const { values, ...more } = next.calls[0][1];
  assert.deepEqual([more, values.amount, done.text], [{ company_id: CID, action: 'CHANGE', id: id(102), version_no: 1, reason: 'Synthetic reason' }, '230.00', 'The change is saved.']);
});

test('a second press changes nothing and says so', async () => {
  const twice = async (kind, step, html) => (await billPost(kind, step, sent(formOf(html, `${kind}/${step}`)), CID, recorder({ ok: true, outcome: 'UNCHANGED', record: rowOf('HAND') }))).text;
  assert.deepEqual([await twice('hand', 'record', fresh('HAND')), await twice('paper', 'book', fresh('PAPER')), await twice('hand', 'change', change('HAND')), await twice('paper', 'change', change('LINES'))], ['This was done already.', 'This was done already.', 'Nothing was changed.', 'Nothing was changed.']);
});

test('after a refusal the form keeps what was typed and names each field (F-500, F-507, F-519)', async () => {
  const typed = withValues(sent(formOf(fresh('HAND'), 'hand/record')), { amount: '', 'k1.account': '', note: 'Synthetic <i>note</i>' });
  const faults = [{ field: 'amount', says: 'Enter the amount of the bill.' }, { field: 'account', says: 'Choose an account.' }];
  const k = recorder({ ok: false, code: 'E-FIELDS', faults }, formAnswer('HAND', { faults, lines: [{ n: 1 }] }));
  const r = await billPost('hand', 'record', typed, CID, k);
  assert.deepEqual([r.ok, r.text, r.view], [false, 'Nothing was saved: some fields need a correction; the reason stands beside each.', '?new=1']);
  assert.deepEqual(k.calls[1], ['bill_list', { company_id: CID, view: 'FORM', values: k.calls[0][1].values }], 'the form is asked for with exactly what was sent');
  const html = again('HAND', r.typed);
  assert.match(html, /<input type="text" id="t-amount"[^>]* aria-invalid="true" aria-describedby="m-amount"[^>]* value="">/);
  has(html, 'id="m-amount">Enter the amount of the bill.<', 'id="m-k1.account">Choose an account.<', 'value="Synthetic &lt;i&gt;note&lt;/i&gt;"');
  assert.equal(sent(formOf(html, 'hand/record')).get('new_id'), typed.get('new_id'));
  // a line is named by its number; the page finds its place, also after a line in the middle was taken away
  const three = sent(formOf(fresh('LINES'), 'paper/book'));
  const second = [{ field: 'lines_2_account', says: 'Choose an account.' }];
  const gone = await billLive('paper', withValues(three, { drop: 'k2' }), CID, 't', recorder(formAnswer('LINES', { lines: [LINES[0], LINES[2]], faults: second })));
  assert.match(gone.html, /id="m-k3\.account">Choose an account\.</);
  // a change without its reason
  const why = [{ field: 'reason', says: 'Enter the reason, at least 3 characters.' }];
  const no = await billPost('hand', 'change', sent(formOf(change('HAND'), 'hand/change')), CID, recorder({ ok: false, code: 'E-FIELDS', faults: why }, changeAnswer('HAND')));
  assert.equal(no.view, `?id=${id(102)}&edit=1`);
  has(change('HAND', {}, { typed: no.typed }), 'id="m-reason">Enter the reason, at least 3 characters.<');
});

test('lines that do not add up: the difference stands there before the press, and the reason after it (16.43)', async () => {
  const short = { left: '9.00', lines: [LINES[0], LINES[1], { ...LINES[2], amount: '41.00', money: '41.00' }] };
  has(plain(fresh('LINES', short)), 'Not in the lines yet: CAD 9.00');
  const says = 'The lines add up to 291.00, the bill without GST/HST is 300.00. The difference is 9.00.';
  const k = recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'lines', says }] }, formAnswer('LINES', { ...short, faults: [{ field: 'lines', says }] }));
  const r = await billPost('paper', 'book', withValues(sent(formOf(fresh('LINES'), 'paper/book')), { 'k3.amount': '41.00' }), CID, k);
  const html = again('LINES', r.typed);
  has(html, `id="m-lines">${says}<`);
  assert.ok(!html.includes('id="lines-left"') && sent(formOf(html, 'paper/book')).get('k3.amount') === '41.00');
});

test('the answer to what is typed: a line more, a line less, the lines of the paper; nothing is stored', async () => {
  const one = () => sent(formOf(fresh('PAPER'), 'paper/book'));
  const more = recorder(formAnswer('PAPER', { values: { payer: 'OPEN' }, lines: [formAnswer('PAPER').lines[0], { n: 2 }] }));
  const added = await billLive('paper', withValues(one(), { add: '1' }), CID, 'token', more);
  assert.deepEqual(more.calls, [['bill_list', { company_id: CID, view: 'FORM', source: id(201), values: { payer: 'OPEN', note: null, lines: [NONE, {}] } }]]);
  assert.deepEqual([...added.html.matchAll(/id="line-(k[0-9]+)"( data-fresh)?/g)].map((m) => [m[1], Boolean(m[2])]), [['k1', false], ['k2', true]], 'the new line gets the focus');
  assert.ok(added.html.includes('value="token"') && added.html.startsWith('<form method="post" action="/app/bills/paper/book"'));
  const less = recorder(formAnswer('LINES', { lines: [LINES[0], LINES[2]] }));
  const taken = await billLive('paper', withValues(sent(formOf(fresh('LINES'), 'paper/book')), { drop: 'k2' }), CID, 't', less);
  assert.deepEqual(less.calls[0][1].values.lines.map((l) => l.amount), ['150.00', '50.00']);
  assert.deepEqual([...taken.html.matchAll(/id="line-(k[0-9]+)"/g)].map((m) => m[1]), ['k1', 'k3']);
  // the last one takes the whole amount again
  const last = recorder(formAnswer('PAPER', { values: { payer: 'OPEN' } }));
  await billLive('paper', withValues(sent(formOf(taken.html, 'paper/book')), { drop: 'k1' }), CID, 't', last);
  assert.deepEqual(last.calls[0][1].values.lines.map((l) => l.amount), ['']);
  // the lines that stand on the paper, each on the account that stands there now
  const read = recorder(formAnswer('PAPER'), formAnswer('LINES'));
  const taken2 = await billLive('paper', withValues(one(), { read: '1' }), CID, 't', read);
  assert.deepEqual(read.calls[1][1].values.lines, [{ account: id(51), amount: '150.00', note: 'Synthetic paper' }, { account: id(51), amount: '100.00', note: 'Synthetic insurance for a year' }, { account: id(51), amount: '50.00', note: 'Synthetic pens' }]);
  assert.equal([...taken2.html.matchAll(/<fieldset class="line"/g)].length, 3);
  // while a person types, only a field that is filled in is found wrong
  const early = await billLive('hand', withValues(sent(formOf(fresh('HAND'), 'hand/record')), { amount: '', tax: '300.00' }), CID, 't', recorder(formAnswer('HAND', { faults: [{ field: 'amount', says: 'Enter the amount of the bill.' }, { field: 'tax', says: 'The GST/HST is part of the amount and below it.' }] })));
  assert.ok(!early.html.includes('m-amount') && early.html.includes('id="m-tax">The GST/HST is part of the amount and below it.<'));
  assert.deepEqual(await billLive('paper', one(), CID, 't', recorder({ ok: false, code: 'E-NOT-FOUND' })), { ok: false, html: '' });
  assert.deepEqual(await billLive('paper', one(), CID, 't', recorder(formAnswer('PAPER', { state: 'OUT', why: 'REVIEW' }))), { ok: false, html: '' });
  const never = async () => assert.fail('no tool is called');
  for (const [kind, step] of [['constructor', 'call'], ['all', 'check'], ['hand', 'apart'], ['paper', 'void'], ['hand', 'book']]) assert.equal(await billPost(kind, step, one(), CID, { call: never }), null, `${kind}/${step}`);
  for (const kind of ['constructor', 'all', '']) assert.equal(await billLive(kind, one(), CID, 't', { call: never }), null, kind);
});

test('without the script the button Count anew gives the same page with its figures', async () => {
  const k = recorder(formAnswer('HAND'));
  const good = await billPost('hand', 'check', sent(formOf(fresh('HAND'), 'hand/record')), CID, k);
  assert.deepEqual([k.calls.map((c) => c[0]), good.ok, good.text, good.view], [['bill_list'], true, 'The figures are counted anew. Nothing is saved yet.', '?new=1']);
  const bad = await billPost('hand', 'check', sent(formOf(fresh('EMPTY'), 'hand/record')), CID, recorder(formAnswer('EMPTY', { faults: [{ field: 'supplier', says: 'Choose a supplier.' }] })));
  assert.deepEqual([bad.ok, bad.text], [false, 'Some fields need a correction; the reason stands beside each.']);
  has(again('EMPTY', bad.typed), 'id="m-supplier">Choose a supplier.<');
  const add = await billPost('paper', 'check', withValues(sent(formOf(fresh('PAPER'), 'paper/book')), { add: '1' }), CID, recorder(formAnswer('PAPER', { lines: [formAnswer('PAPER').lines[0], { n: 2 }], faults: [{ field: 'lines_2_account', says: 'Choose an account.' }] })));
  assert.deepEqual([add.ok, add.text, add.view], [true, '', `?source=${id(201)}`], 'a new line is not found wrong at once');
  assert.ok(!again('PAPER', add.typed).includes('class="msg"'));
});

test('another supplier brings its usual account and its currency; an account that a person chose stays', async () => {
  const form = () => sent(formOf(fresh('HAND'), 'hand/record'));
  const ask = async (o) => { const k = recorder(formAnswer('HAND')); await billLive('hand', withValues(form(), o), CID, 't', k); return k.calls[0][1].values; };
  const own = { number: null, day: '2026-07-01', due: null, amount: '226.00', tax: '26.00', note: 'Synthetic note' };
  assert.deepEqual(await ask({ supplier: id(6) }), { supplier: id(6), ...own }, 'account and currency are proposed anew');
  assert.deepEqual(await ask({ supplier: id(6), 'k1.account': id(52) }), { supplier: id(6), ...own, lines: [{ ...NONE, account: id(52) }] });
  assert.deepEqual(await ask({}), { supplier: id(5), ...own, currency: 'CAD', lines: [NONE] });
});

test('a cost of several months can be spread; a thing that is used for years cannot', () => {
  const spread = (html) => html.match(/<details class="wide" id="spread-k1"( open)?>[^]*?<\/details>/);
  const shut = spread(fresh('PAPER'));
  assert.ok(shut && !shut[1]);
  has(plain(shut[0]), 'Spread over months', 'The part of the time after the year-end is moved to the next year with the year-end entries.', 'First day', 'Last day');
  assert.ok(spread(fresh('PAPER', { values: { payer: 'OPEN' }, lines: [{ ...formAnswer('PAPER').lines[0], from: '2026-07-01', to: '2027-06-30' }] }))[1], 'open when it is used');
  assert.equal(spread(fresh('ASSET')), null);
  assert.equal(spread(fresh('CREDIT')), null);
});

test('something that is used for years asks for its class and its first day of use before it is booked (16.46)', async () => {
  const html = fresh('ASSET');
  has(plain(html), 'It holds something that is used for years. Say when it was first used.', 'This is used for years', 'First day of use', 'Class for the tax (CCA)', 'Name in the register');
  const form = sent(formOf(html, 'paper/book'));
  assert.deepEqual(['in_service', 'class', 'category', 'name'].map((x) => form.get(`k1.${x}`)), ['', '50', 'COMPUTER', ''], 'the class of the account is proposed, the day never');
  const faults = [{ field: 'lines_1_in_service', says: 'Enter the first day of use.' }];
  const k = recorder({ ok: true, outcome: 'WAIT', why: 'ASSET', faults }, formAnswer('ASSET', { faults }));
  const r = await billPost('paper', 'book', form, CID, k);
  assert.deepEqual(k.calls[0][1].values, { payer: 'OPEN', note: null, lines: [{ account: id(53), tag: '', note: '', class: '50', in_service: '', category: 'COMPUTER', name: '' }], auto: 'YES' });
  assert.deepEqual([r.ok, r.text, r.view], [false, 'It is not booked yet. It holds something that is used for years. Say when it was first used.', `?source=${id(201)}`]);
  has(again('ASSET', r.typed), 'id="m-k1.in_service">Enter the first day of use.<');
  // the class follows the account until a person writes another one; land has none
  const other = async (o) => sent((await billLive('paper', withValues(sent(formOf(html, 'paper/book')), o), CID, 't', recorder(formAnswer('ASSET', { lines: [{ n: 1, account: o['k1.account'], amount: '2,000.00' }] })))).html);
  const machine = await other({ 'k1.account': id(54) });
  assert.deepEqual([machine.get('k1.class'), machine.get('k1.category')], ['8', 'EQUIPMENT']);
  const mine = await other({ 'k1.account': id(54), 'k1.class': '43', 'k1.category': 'OTHER' });
  assert.deepEqual([mine.get('k1.class'), mine.get('k1.category')], ['43', 'OTHER']);
  assert.equal((await other({ 'k1.account': id(55) })).has('k1.class'), false);
  assert.ok(!fresh('PAPER').includes('This is used for years'));
  has(plain(recordOf(shown('PAPER', {}, { items: [{ line: 1, kind: 'ASSET', item_id: id(401), name: 'Synthetic laptop', class: '50', in_service: '2026-06-25' }, { line: 2, kind: 'DEFERRAL', item_id: id(402), name: 'Synthetic cover', from: '2026-07-01', to: '2027-06-30' }] }))),
    'Synthetic laptop Register of assets Class 50 In use from 2026-06-25', 'Synthetic cover Spread over months 2026-07-01 to 2027-06-30');
});

test('a paper that looks like a bill by hand: a person joins them or books it as another purchase (16.44)', async () => {
  const html = fresh('JOIN');
  has(plain(html.match(/<section class="notice warn same" id="bill-join">[^]*?<\/section>/)[0]), 'Is it the same purchase? Then both become one bill.', 'B-0008 · 2026-07-01 · CAD 226.00');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAPER', { id: id(102), joined: true }) });
  const joined = await billPost('paper', 'join', sent(formOf(html, 'paper/join')), CID, k);
  assert.deepEqual([k.calls, joined.text, joined.view], [[['bill_do', { company_id: CID, action: 'JOIN', id: id(102), source: id(201) }]], 'The bill and its paper are joined.', `?id=${id(102)}`]);
  // the press without an answer books nothing
  const form = formOf(html, 'paper/book');
  const wait = await billPost('paper', 'book', sent(form), CID, recorder({ ok: true, outcome: 'WAIT', why: 'JOIN' }, formAnswer('JOIN')));
  assert.deepEqual([wait.ok, wait.text], [false, 'It is not booked yet. A bill that was entered by hand looks like this one. Say whether it is the same purchase.']);
  const own = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAPER') });
  await billPost('paper', 'book', withValues(sent(form), { apart: 'YES' }), CID, own);
  assert.equal(own.calls[0][1].apart, true);
  assert.equal((await billPost('paper', 'book', sent(form), CID, recorder({ ok: true, outcome: 'RECORDED', joined: true, record: rowOf('PAPER') }))).text, 'It is booked. It was joined with the bill that was entered by hand.');
  // the same from the page of the bill, and the way back
  const hand = shown('HAND', {}, { candidates: [{ source_id: id(201), customer: MAPLE, number: 'SM-1009', date: '2026-07-01', currency: 'CAD', total: '236.00' }] });
  has(plain(hand), 'Its GST/HST counts from then on.', `Is one of these its paper? It is this one ${MAPLE} · SM-1009 · 2026-07-01 · CAD 236.00 Original`);
  const there = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('HAND') });
  await billPost('hand', 'join', sent(formOf(hand, 'hand/join')), CID, there);
  assert.deepEqual(there.calls[0][1], { company_id: CID, action: 'JOIN', id: id(102), version_no: 1, source: id(201) });
  const part = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAPER') });
  const parted = await billPost('paper', 'apart', withValues(sent(formOf(shown('PAPER', { joined: true }), 'paper/apart')), { reason: 'Synthetic reason' }), CID, part);
  assert.deepEqual([part.calls[0][1], parted.text], [{ company_id: CID, action: 'APART', id: id(101), version_no: 1, reason: 'Synthetic reason' }, 'The paper has a bill of its own now, and the bill that was entered by hand waits for its paper again.']);
  assert.equal(formOf(shown('PAPER'), 'paper/apart'), undefined, 'only what was joined can be parted');
});

test('a credit note of a supplier lowers a bill or stays as credit (16.47)', async () => {
  const html = fresh('CREDIT');
  has(plain(html), 'Credit note SM-C12', 'It lowers It stays as credit at the supplier SM-1005 · 2026-06-01 · CAD 113.00');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('CREDIT') });
  await billPost('paper', 'book', sent(formOf(html, 'paper/book')), CID, k);
  assert.deepEqual(k.calls[0][1].values, { payer: 'OPEN', from: id(105), note: null, lines: [{ account: id(51), tag: '', note: '' }], auto: 'YES' });
  const note = recordOf(shown('CREDIT', {}, { of: { id: id(105), number: 'SM-1005' }, settled: { rows: [], credit: '56.50', currency: 'CAD' } }));
  has(plain(note), 'Lowers SM-1005', 'Credit at this supplier: CAD 56.50');
  assert.ok(links(note).includes(`${BASE}/bills?id=${id(105)}`) && !plain(note).includes('Open amount'));
  assert.deepEqual(pays(note), [{ side: 'EXPENSE', fresh: 'credit', customer: id(5) }, { side: 'EXPENSE', fresh: 'refund', note: id(103) }]);
  const bill = recordOf(shown('PAPER', { state: 'PARTLY_PAID', total: '113.00', open: '56.50', credited: '56.50' }, { credits: [{ ...rowOf('CREDIT'), used: '56.50' }] }));
  has(plain(bill), 'Open amount CAD 56.50', 'Credit note SM-C12 CAD 56.50 2026-07-05');
});

test('the list: one row for each bill, a tab for each state that occurs, sums, search and pages', () => {
  const rows = [rowOf('PAPER'), rowOf('HAND'), rowOf('CREDIT')];
  const html = list(rows);
  const text = plain(html);
  has(text, `${MAPLE} CAD 339.00 SM-1007 2026-06-20 Due 2026-07-20 Open`, `${MAPLE} CAD 226.00 B-0008 2026-07-01 Due 2026-07-31 Open Paper missing`, `${MAPLE} -CAD 56.50 SM-C12 2026-07-05 Credit note`, 'All Open 2 Credit notes 1 Paper missing 1', 'Overdue 0.00 CAD Due within 7 days 339.00 CAD Open 565.00 CAD');
  assert.ok(!text.includes('Taken out') && !html.includes('type="search"') && links(html).includes(`${BASE}/bills?new=1`));
  const sums = { open: '1.00', overdue: '0.00', soon: '0.00', missing: 0 };
  has(plain(list(rows, { sums: { ...sums, waits: 1 } })), 'One accepted invoice of a supplier waits and is not booked yet. Look at them');
  const three = list(rows, { sums: { ...sums, waits: 3 } });
  has(plain(three), '3 accepted invoices of suppliers wait and are not booked yet.');
  assert.ok(links(three).includes(`${BASE}/bills?view=waits`));
  const long = list(rows, { all: 120, count: 120 }, { from: 50, state: 'open', q: 'ab' });
  has(plain(long), '51 to 53 of 120', 'Rows before', 'Next rows');
  assert.match(long, /<input type="hidden" name="state" value="open">[^]*?<input type="search" name="q"[^>]* value="ab">/);
  assert.deepEqual(links(long).filter((l) => l.includes('q=ab') && !l.includes('id=')).map((l) => billQuery(new URL(l, 'https://tfai.test'))), [{ state: 'open', q: 'ab' }, { state: 'open', q: 'ab', from: 100 }]);
  has(plain(list([], { all: 9 }, { q: 'x' })), 'Nothing in this list fits your words.');
  has(plain(list([], { all: 9 }, { state: 'void' })), 'Nothing is in this state.');
  const only = list(rows, { customer: { id: id(5), name: MAPLE } }, { customer: id(5) });
  has(plain(only), `Shown for one supplier: ${MAPLE} Show all suppliers`);
  assert.ok(links(only).includes(`${BASE}/bills?new=1&supplier=${id(5)}`));
  const first = list([]);
  has(plain(first), 'No bill is booked yet.');
  assert.ok(!first.includes('class="tally') && !first.includes('type="search"'));
  for (const [got, query] of [[{ bills: { ok: false, code: 'E-COMPANY-FROZEN' } }, {}], [{ bills: listAnswer([]), record: { ok: false, code: 'E-NOT-FOUND' } }, { id: id(101) }], [{ record: { ok: false, code: 'E-NOT-FOUND' } }, { source: id(201) }], [{}, { fresh: true }]]) {
    const { status, body } = page(got, query);
    assert.equal(status, 409);
    has(plain(body), 'Nothing can be shown:', 'Back to the list');
  }
});

test('To pay: every open bill by its due day, the sum of each week, and what the company has beside it (16.45)', () => {
  const html = pay();
  assert.deepEqual([...html.matchAll(/<section class="week"><h3>([^]*?)<\/h3>/g)].map((m) => plain(m[1]).trim()), ['Overdue CAD 100.00', 'Week from 2026-07-13 to 2026-07-19 CAD 250.50', 'Week from 2026-07-20 to 2026-07-26 CAD 300.00', 'Week from 2026-07-27 to 2026-08-02 CAD 75.25', 'Week from 2026-08-03 to 2026-08-09 CAD 1,370.00']);
  assert.deepEqual(html.match(/<section class="week">[^]*?<\/section>/g).map((w) => (w.match(/<li class="wait-line">/g) ?? []).length), [1, 2, 1, 1, 1]);
  has(plain(html), 'By week Overdue 100.00 2026-07-13 to 2026-07-19 250.50', 'Total CAD 2,095.75', 'Chequing CAD 4,250.00 Cash CAD 20.00 Synthetic card CAD -310.40', 'Payments that no bank statement has shown yet: CAD 113.00', 'SM-2112 Due 2026-07-14 Open', 'USD 1000.00');
  assert.deepEqual(pays(html), [111, 112, 113, 114, 115, 116].map((n) => ({ side: 'EXPENSE', fresh: 'payment', invoice: id(n) })));
  assert.ok(!html.includes('<form method="post"'), 'the page shows and records nothing itself');
  has(plain(html), 'The company pays in its own bank; then press "It is paid" to record the payment.');
  const empty = pay({ rows: [], weeks: [], count: 0, all: 0, sum: '0.00' });
  has(plain(empty), 'No bill is open.', 'What the company has today');
  assert.ok(!empty.includes('By week'));
  const none = pay({ may: false });
  assert.deepEqual([pays(none).length, (none.match(/<button class="quiet" disabled>/g) ?? []).length], [0, 6]);
  has(plain(pay({ recorded: { count: 0, sum: '0.00' } })), 'What the company has today');
  assert.ok(!plain(pay({ recorded: { count: 0, sum: '0.00' } })).includes('no bank statement has shown'));
});

test('an accepted invoice that is not booked yet says what is missing, and one press books what is ready', async () => {
  const html = waits();
  const items = html.match(/<li class="wait-line">[^]*?<\/li>/g);
  has(plain(items[0]), `${MAPLE} CAD 2,260.00 SM-1008 2026-06-25 Original`, 'Say when it was first used.');
  has(plain(items[1]), 'USD 80.00', 'There is no exchange rate for its day yet.');
  has(plain(items[2]), '-CAD 56.50 Credit note SM-C12', 'Nothing is missing. It is booked with the next daily run, or now.');
  assert.deepEqual(items.map((x) => links(x).filter((l) => l.startsWith(BASE))), [[`${BASE}/bills?source=${id(201)}`], [`${BASE}/bills?source=${id(202)}`, `${BASE}/rates`], [`${BASE}/bills?source=${id(203)}`]]);
  const form = sent(formOf(html, 'all/book'));
  const press = async (count) => { const k = recorder({ ok: true, outcome: 'RECORDED', count }); const r = await billPost('all', 'book', form, CID, k); assert.deepEqual([k.calls, r.view], [[['bill_do', { company_id: CID, action: 'BOOK' }]], '?view=waits']); return r.text; };
  assert.deepEqual([await press(0), await press(1), await press(3)], ['None of them can be booked yet. The reason stands beside each.', 'One invoice is booked.', '3 invoices are booked.']);
  assert.equal((await billPost('all', 'book', form, CID, recorder({ ok: false, code: 'E-BOOK-SOURCE' }))).text, 'Nothing was booked: the books of this company are not kept here.');
  assert.equal(formOf(waits(WAITS.slice(0, 2)), 'all/book'), undefined);
  has(plain(waits([])), 'No invoice waits.');
  // an invoice that does not belong in the books has no form
  const out = (why) => fresh('PAPER', { state: 'OUT', why });
  for (const [why, says] of [['REVIEW', 'This invoice is not accepted yet.'], ['DOUBLE', 'This is a second copy of another invoice'], ['PERSONAL', 'It is private and a person paid it']]) { has(plain(out(why)), says); assert.deepEqual(actions(out(why)), []); }
});

test('one bill: its facts, its entry, its history, what was paid of it and the next steps', async () => {
  const html = recordOf(shown('PAPER'));
  has(plain(html), 'Bill SM-1007 Open', `Supplier ${MAPLE}`, 'Day of the bill 2026-06-20 Due date 2026-07-20 Total CAD 339.00 GST/HST CAD 39.00 GST/HST to claim or owed CAD 39.00 Open amount CAD 339.00 Invoice or receipt Original Look at the invoice',
    `Entry in the books 21 Account Debit Credit ${OFFICE} 200.00 ${RENT} 100.00 HST 39.00 We owe suppliers 339.00`, 'What happened Booked 2026-07-10 11:00 Synthetic Owner 2026-06-20 · SM-1007 · CAD 339.00');
  assert.ok(links(html).includes(`${BASE}/records?kind=suppliers&id=${id(5)}`) && links(html).includes(`${BASE}/bills?id=${id(101)}&edit=1`));
  assert.deepEqual([pays(html), actions(html)], [[{ side: 'EXPENSE', fresh: 'payment', invoice: id(101) }], []], 'a bill with its paper is not taken out here');
  const paid = recordOf(shown('PAPER', { state: 'PARTLY_PAID', open: '239.00' }, { settled: { rows: [{ id: id(80), kind: 'PAYMENT', side: 'EXPENSE', no: 4, day: '2026-07-05', share: '100.00', currency: 'CAD', amount: '250.00' }], credit: '35.00', currency: 'CAD' } }));
  has(plain(paid), 'Payments Payment made 0004 CAD 100.00 2026-07-05', 'Credit at this supplier: CAD 35.00');
  assert.deepEqual(pays(paid).map((x) => x.fresh), ['payment', 'credit']);
  assert.ok(links(paid).includes(`${BASE}/payments?side=EXPENSE&id=${id(80)}`));
  // who paid it: then nothing is owed to the supplier
  const by = (payer) => recordOf(shown('PAPER', { payer, open: undefined, state: 'PAID' }));
  assert.ok(!by({ what: 'CASH' }).includes('id="payments"'));
  has(plain(by({ what: 'CASH' })), 'Paid by The company, in cash');
  has(plain(by({ what: 'PERSON', person: 'OWNER', name: 'The owner' })), 'Paid by The owner');
  has(plain(by({ what: 'PERSON', person: 'EMPLOYEE:7', name: 'Synthetic Person' })), 'Paid by Synthetic Person');
  // without its paper: the tax waits, and only then can the bill be taken out
  const hand = shown('HAND');
  has(plain(recordOf(hand)), 'Bill B-0008 Open The paper of this bill is missing.', 'It no longer counts. The history keeps it.');
  assert.ok(!plain(hand).includes('GST/HST to claim or owed'));
  assert.deepEqual(actions(recordOf(hand)), ['hand/void']);
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('HAND', { state: 'VOID' }) });
  const gone = await billPost('hand', 'void', withValues(sent(formOf(hand, 'hand/void')), { reason: 'Synthetic reason' }), CID, k);
  assert.deepEqual([k.calls[0][1], gone.text, gone.view], [{ company_id: CID, action: 'VOID', id: id(102), version_no: 1, reason: 'Synthetic reason' }, 'The bill is taken out. It no longer counts.', `?id=${id(102)}`]);
  const no = await billPost('hand', 'void', withValues(sent(formOf(hand, 'hand/void')), { reason: 'x' }), CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'reason', says: 'Enter the reason, at least 3 characters.' }] }));
  const kept = shown('HAND', {}, {}, { typed: no.typed });
  assert.match(kept, /<details class="part" open><summary><h3>Take out<\/h3>[^]*?value="x"[^]*?id="m-void-reason">Enter the reason, at least 3 characters\.</);
  const off = recordOf(shown('HAND', { state: 'VOID', missing: false, open: undefined }, { history: [{ version_no: 2, state: 'VOID', day: '2026-07-01', currency: 'CAD', total: '226.00', reason: 'Synthetic <i>reason</i>', by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' }] }));
  has(plain(off), 'Taken out', 'Synthetic <i>reason</i>');
  assert.deepEqual([actions(off), pays(off), off.includes('edit=1')], [[], [], false]);
});

test('every page says in words why a step on a bill is refused', () => {
  const paid = { code: 'E-BILL-PAID', number: 'B-0007', id: id(101), items: [{ kind: 'PAYMENT', no: 3, day: '2026-05-01', id: id(80), side: 'EXPENSE' }] };
  const says = 'a payment (0003, 2026-05-01) stands on B-0007. Take that out first, or give it to another one';
  assert.deepEqual([billRefusal, filesRefusal, decisionRefusal, decideRefusal].map((f) => f(paid)), Array(4).fill(says));
  assert.equal(billRefusal({ ...paid, items: [{ kind: 'CREDIT', no: 'SM-C12', day: '2026-07-05' }] }), 'a credit note (SM-C12, 2026-07-05) stands on B-0007. Take that out first, or give it to another one');
  assert.equal(billRefusal({ code: 'E-BILL-PAID', number: 'B-0007' }), 'a payment stands on B-0007. Take that out first, or give it to another one');
  assert.deepEqual([{ reason: 'REVIEW' }, { state: 'VOID', reason: 'JOIN' }, { reason: 'VOID', state: 'POSTED' }, { reason: 'JOIN', state: 'POSTED' }, { reason: 'APART', state: 'POSTED' }, {}].map((x) => billRefusal({ code: 'E-BILL-STATE', ...x })),
    ['this invoice is not accepted yet. It is booked when it is accepted', 'the bill is taken out already', 'a bill that has its paper is not taken out. Change the invoice itself', 'the bill has its paper already', 'the bill was not entered by hand', 'this step does not fit its state']);
  has(matchRefusal({ code: 'E-BILL-ASSET' }), 'open the invoice, accept it there and enter the first day of use');
  assert.match(reasonText('The paper arrived.'), /^<span>The paper arrived\.<\/span>$/);
  assert.match(reasonText('Synthetic <b>'), /^<span translate="no">Synthetic &lt;b&gt;<\/span>$/);
});

test('a bill that changed or went away in the meantime: the page says it and keeps what was typed', async () => {
  const form = () => withValues(sent(formOf(change('HAND'), 'hand/change')), { note: 'Synthetic typed', reason: 'Synthetic reason' });
  const r = await billPost('hand', 'change', form(), CID, recorder({ ok: false, code: 'E-STATE-TRANSITION', version_no: 2 }, changeAnswer('HAND', { version_no: 2 })));
  assert.deepEqual([r.ok, r.text], [false, 'Nothing was saved: it was changed in the meantime. What you typed is kept; look at it and save again.']);
  const next = sent(formOf(change('HAND', {}, { typed: r.typed }), 'hand/change'));
  assert.deepEqual([next.get('version_no'), next.get('note'), next.get('reason')], ['2', 'Synthetic typed', 'Synthetic reason']);
  const gone = await billPost('hand', 'change', form(), CID, recorder({ ok: false, code: 'E-NOT-FOUND' }));
  assert.deepEqual([gone.text, gone.view, gone.typed], ['Nothing was saved: it is no longer there.', '', undefined]);
  // the form cannot be shown any more: the list follows
  assert.equal((await billPost('hand', 'change', form(), CID, recorder({ ok: false, code: 'E-YEAR-LOCKED' }, { ok: false, code: 'E-COMPANY-FROZEN' }))).view, '');
});

test('an invoice of a customer that came as a file has the words and the steps of its side', async () => {
  const html = fresh('INCOME');
  has(plain(html), 'Invoice OLD-55', 'Received by Open until the customer pays it', 'Income account Sales and services Synthetic consulting income', 'Book the invoice');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('INCOME') });
  const r = await billPost('paper', 'book', sent(formOf(html, 'paper/book')), CID, k);
  assert.deepEqual([k.calls[0][1].values.auto, k.calls[0][1].values.lines[0].account, r.view], ['YES', '', `?side=INCOME&id=${id(104)}`]);
  const one = recordOf(shown('INCOME'));
  has(plain(one), 'Invoice OLD-55 Overdue', 'Customer Synthetic Birch & Co <b>', 'Invoice date 2026-05-01');
  assert.deepEqual(pays(one), [{ fresh: 'payment', invoice: id(104) }, { fresh: 'writeoff', invoice: id(104) }]);
  assert.ok(links(one).includes(`${BASE}/records?kind=customers&id=${id(1)}`));
  const all = list([rowOf('INCOME')], { side: 'INCOME' }, { side: 'INCOME' });
  assert.ok(!all.includes('Enter a bill') && links(all).includes(`${BASE}/bills?side=INCOME&id=${id(104)}`));
  assert.match(all, /<a href="[^"]*\/invoices\?side=INCOME" aria-current="page">/);
  has(plain(list([], { side: 'INCOME' }, { side: 'INCOME' })), 'No invoice from a file is booked yet.');
});

test('the page of the invoices from files names what is due next, or the way to the invoices in the books', () => {
  const due = billStrip(payAnswer(), CID, 'EXPENSE');
  has(plain(due), 'What is due next Overdue 100.00 CAD Week from 2026-07-13 to 2026-07-19 250.50 CAD Open 2,095.75 CAD To pay');
  assert.deepEqual(links(due), [`${BASE}/bills?view=pay`]);
  assert.deepEqual([billStrip(payAnswer({ count: 0 }), CID, 'EXPENSE'), billStrip(payAnswer({ own_books: false }), CID, 'EXPENSE'), billStrip({ ok: false }, CID, 'EXPENSE'), billStrip(undefined, CID, 'INCOME'), billStrip(listAnswer([], { side: 'INCOME' }), CID, 'INCOME')], ['', '', '', '', '']);
  const income = billStrip(listAnswer([rowOf('INCOME')], { side: 'INCOME' }), CID, 'INCOME');
  assert.deepEqual([plain(income).trim(), links(income)], ['The accepted invoices from files stand in the books. Look at them', [`${BASE}/bills?side=INCOME`]]);
  const wait = billStrip(listAnswer([], { side: 'INCOME', sums: { waits: 2 } }), CID, 'INCOME');
  has(plain(wait), '2 accepted invoices to customers wait and are not booked yet.');
  assert.deepEqual(links(wait), [`${BASE}/bills?side=INCOME&view=waits`]);
});

test('who may not confirm bank lines reads every page and presses nothing; a company on Wave sees why its form is grey', () => {
  for (const [path, all] of [['bills', BILL_STEPS], ['paid', PAID_STEPS]]) for (const [k, xs] of Object.entries(all)) for (const x of xs) assert.equal(clientMay(`/app/${path}/${k}/${x}`), false, `${path}/${k}/${x}`);
  const pages = [...FORMS.map((k) => fresh(k)), change('HAND'), shown('PAPER', { joined: true }), shown('HAND', {}, { candidates: [WAITS[0]] }), waits()];
  for (const html of pages) for (const grey of [forClient(html), forRights(html, { reader: true })]) for (const [form] of grey.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag] of form.matchAll(/<(?:input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  // the database says the same: without the right the buttons are grey, whoever looks
  for (const kind of FORMS) for (const over of [{ may: false }, { own_books: false }]) assert.match(formOf(fresh(kind, over), STEP(kind)), /<div class="save"><button disabled>/);
  const none = recordOf(shown('HAND', {}, { may: false }));
  assert.ok(pays(none).length === 0 && !links(none).some((l) => l.includes('edit=1')) && /<button class="quiet" disabled>/.test(formOf(none, 'hand/void')));
  assert.ok(!links(list([], { may: false })).some((l) => l.includes('new=1')));
  for (const html of [list([], { own_books: false }), fresh('EMPTY', { own_books: false }), pay({ own_books: false, rows: [] })]) has(plain(html), 'The books of this company are kept in another program. Bills are booked there.');
});

test('the review of an invoice asks for the first day of use when its account needs it, and Home names what waits (16.46)', async () => {
  const S = id(201);
  const invoice = { source_id: S, record_id: id(301), side: 'EXPENSE', kind: 'BILL', state: 'WAITING', currency: 'CAD', name: 'synthetic.pdf', fiscal_year: 2026, period_end: '2026-12-31', values: { total: { value: '2260.00' } }, findings: [], cost: 'COMPANY', reviews: [{ actor: 'AI', result: 'OK', current: true, points: [], at: '2026-07-10T15:00:00Z' }] };
  const answer = { ok: true, documents: [], fiscal_year: 2026, review: { filter: 'ALL', invoice, series: {}, accounts: [{ account: COMPUTERS, name: '', role: 'ASSET' }], rows: [] } };
  const y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
  const show = (note) => reviewHtml(answer, 't', CID, {}, y, note).body;
  assert.ok(!show().includes('id="asset"'));
  const f = (o) => new URLSearchParams({ source_id: S, fiscal_year: '2026', mark: 'ACCEPTED', side: 'EXPENSE', cost: 'COMPANY', v_total: '2260.00', ...o });
  const asks = { ok: false, code: 'E-BILL-ASSET', number: 'SM-1008', account: COMPUTERS, lines: [{ category: 'COMPUTER', class: '50', needs_class: true, line: 1, account: COMPUTERS }] };
  const no = await reviewPost('decide', f({}), CID, recorder(asks));
  has(no.text, 'enter the first day of use');
  const html = show({ typed: no.typed, refusal: no.refusal });
  const box = html.match(/<section class="question" id="asset">[^]*?<\/section>/)[0];
  assert.deepEqual([...sent(box).entries()], [['asset_in_service', ''], ['asset_class', '50'], ['asset_category', 'COMPUTER'], ['asset_name', '']]);
  assert.deepEqual(untranslated(box), []);
  const k = recorder({ ok: true, outcome: 'RECORDED', number: 'T-Y26-0001' });
  await reviewPost('decide', f({ asset_in_service: '2026-06-25', asset_class: '50', asset_category: 'COMPUTER', asset_name: '' }), CID, k);
  assert.deepEqual(k.calls[0][1].asset, { in_service: '2026-06-25', class: '50', category: 'COMPUTER' });
  assert.ok('asset' in contract('invoice_mark').properties);
  await reviewPost('decide', f({}), CID, k);
  assert.ok(!('asset' in k.calls[1][1]));
  // Home
  const base = { st: { accepted: { unresolved: [] } }, n: {}, docs: {}, years: [], intake: {} };
  assert.deepEqual([1, 2].map((bills) => matters({ ...base, bills }).map((m) => [m.key, m.title])), [[['bills', '1 accepted invoice is not booked yet']], [['bills', '2 accepted invoices are not booked yet']]]);
  assert.deepEqual([matters({ ...base, bills: 0 }), matters({ ...base, bills: 2, client: true })], [[], []]);
  const card = matterHtml(matters({ ...base, bills: 2 })[0], base, {}, { company_id: CID, legal_name: 'Synthetic Company' }, 't');
  has(card.body, 'the first day of use');
  assert.deepEqual(links(card.body), [`${BASE}/bills?view=waits`]);
});

test('every text of the pages, the answers and the messages of the database has its Chinese text, and every drawing exists', () => {
  const abroad = { currency: 'USD', cad: '137.00', rate: '1.3700', rate_date: '2026-06-19', owner: '10.00' };
  const more = { items: [{ kind: 'ASSET', name: 'Synthetic laptop', class: '50', in_service: '2026-06-25' }, { kind: 'DEFERRAL', name: 'Synthetic cover', from: '2026-07-01', to: '2027-06-30' }], settled: { rows: [{ id: id(80), kind: 'PAYMENT', side: 'EXPENSE', no: 4, day: '2026-07-05', share: '1.00' }, { id: id(81), kind: 'CREDIT_USE', side: 'EXPENSE', no: 5, day: '2026-07-05', share: '1.00' }], credit: '1.00', currency: 'CAD' }, credits: [{ ...rowOf('CREDIT'), used: '1.00' }] };
  const pages = [...FORMS.map((k) => fresh(k)), ...FORMS.map((k) => fresh(k, { may: false, own_books: false })), change('HAND'), change('LINES'), ...['REVIEW', 'DOUBLE', 'NOTHING', 'BOOKS', 'PERSONAL'].map((why) => fresh('PAPER', { state: 'OUT', why })), ...['RATE', 'YEAR'].map((why) => fresh('PAPER', { state: 'WAIT', why })),
    fresh('LINES', { left: '9.00' }), fresh('LINES', { figures: { ...formAnswer('LINES').figures, ...abroad, other: '1.00' } }), fresh('EMPTY', { choices: { suppliers: [], currencies: ['CAD'], accounts: [] } }),
    ...['PAPER', 'HAND', 'CREDIT', 'INCOME'].flatMap((k) => [shown(k), shown(k, abroad, more), shown(k, { state: 'VOID', missing: false }), shown(k, {}, { may: false })]), shown('PAPER', { joined: true, state: 'WRITTEN_OFF', open: '0.00' }), shown('INCOME', { state: 'WRITTEN_OFF', open: '0.00' }), shown('CREDIT', {}, { of: { id: id(105), number: 'SM-1005' } }),
    ...['CASH', 'PERSON'].map((what) => shown('PAPER', { payer: { what, person: 'OWNER' }, open: undefined })), shown('HAND', {}, { candidates: WAITS }),
    list([]), list(['PAPER', 'HAND', 'CREDIT'].map((k) => rowOf(k)), { all: 130, count: 120, customer: { id: id(5), name: MAPLE }, sums: { open: '1.00', overdue: '1.00', soon: '1.00', waits: 1 } }), list([rowOf('INCOME')], { side: 'INCOME', all: 9, customer: { id: id(1), name: 'Synthetic Birch' }, sums: { open: '1.00', overdue: '1.00', soon: '1.00', waits: 3 } }, { side: 'INCOME' }),
    list([], { all: 9 }, { q: 'x' }), list([], { all: 9 }, { state: 'void' }), list([], { side: 'INCOME', own_books: false }, { side: 'INCOME' }), pay(), pay({ rows: [], weeks: [], may: false, own_books: false }), waits(), waits([]), waits(['YEAR', 'JOIN', 'FIELDS'].map((why) => ({ ...WAITS[0], why }))),
    billStrip(payAnswer(), CID, 'EXPENSE'), billStrip(listAnswer([rowOf('INCOME')], { side: 'INCOME' }), CID, 'INCOME'), billStrip(listAnswer([], { side: 'INCOME', sums: { waits: 1 } }), CID, 'INCOME')];
  for (const html of pages) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(html), 'a button without its drawing');
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of new Set([...billLabels(), ...billSaysLabels(), ...Object.values(CATEGORY)])) chinese(t);
  for (const t of ['Choose a supplier.', 'Enter the day of the bill.', 'Enter the amount of the bill.', 'An amount in CAD has at most 2 decimals.', 'The GST/HST is part of the amount and below it.', 'The due date is before the day of the bill.', 'The due date is at most ten years later.', 'There is no rate for this day. Enter one with its source.', 'This supplier has a bill with this number already: B-0001.',
    'Enter the reason, at least 3 characters.', 'A list is expected.', 'Add at least one line.', 'At most 195 different accounts and tags.', 'At most 200 lines.', 'Choose an account.', 'Choose an open bill of the list.', 'Choose the person who paid.', 'Choose who paid.', 'Enter the amount. Only one line can take the rest.', 'Nothing is left for this line.', 'The other lines are 9.00 above the bill.',
    'The lines add up to 291.00, the bill without GST/HST is 300.00. The difference is 9.00.', 'At most ten years.', 'Enter the class as a number, for example 50 or 14.1.', 'Enter the class, for example 50 for computers.', 'Enter the first and the last day.', 'Enter the first day of use.', 'Only an amount above 0.00 can be spread over months.', 'The last day is before the first day.',
    'Nothing was saved: a payment (0003, 2026-05-01) stands on B-0007. Take that out first, or give it to another one.', 'Nothing was done: the bill has its paper already.', 'Nothing was booked: the books of this company are not kept here.', 'It is not booked yet. There is no exchange rate for its day yet.', 'It is booked. It was joined with the bill that was entered by hand.', '3 invoices are booked.',
    '1 accepted invoice is not booked yet', '1 accepted invoice is not booked yet.', '2 accepted invoices are not booked yet', '2 accepted invoices are not booked yet.']) chinese(t);
  assert.deepEqual(['edit', 'no', 'file', 'save', 'refresh', 'back', 'link', 'search', 'yes', 'reset', 'calendar'].filter((n) => !icon(n)), []);
});
