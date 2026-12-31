// Next version, step 7, block 7.4: all transactions of a company on one page, those that a person enters, a bank line with its purpose, several parts, two lines that belong
// together, and one change for many (entry_form.js, entry_view.js; R-263 to R-265; F-501 to F-507, F-520; criteria 15.18 to 15.26 and 15.32 to 15.34 as far as a page has a part
// in them). What each page shows, what each button sends, and what is said after a refusal. The rules and the figures of the database have their tests in
// tests/test_transactions.py; the script of the form is tried in a real browser in tests/test_step7_browser.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { entryHtml, entryLabels, entryLink, entryLive, entryPost, entryQuery, entryReads, entryRefusal, entryTitle } from '../src/entry_view.js';
import { settleHtml, settleQuery } from '../src/settle_view.js';
import { billHtml } from '../src/bill_view.js';
import { bookkeepingHtml, linesPost } from '../src/bookkeeping_view.js';
import { matterHtml, matters } from '../src/home_view.js';
import { ENTRY_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { icon } from '../src/look.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { formAnswer as billForm } from './bill_world.mjs';
import { paidLines, waitOf } from './settle_world.mjs';
import { ALL, BIRCH, BOOKING, CARD, CHEQUING, COMPUTERS, DOLLARS, FILES, LINE, LOAN, MAPLE, OFFICE, PROOF, RENT, SALES, WAITING, changeAnswer, formAnswer, listAnswer, rowOf, shownAnswer } from './entry_world.mjs';

const BASE = `/app/c/${CID}`;
const address = (s) => new URL(`https://tfai.test${BASE}/transactions${s}`);
const q = (s) => entryQuery(address(s));
const reads = (s) => entryReads(address(s));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const formsOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/entries/${action}"[^>]*>[^]*?</form>`, 'g')) ?? [];
const formOf = (html, action) => formsOf(html, action)[0];
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/entries\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const here = (html) => links(html).filter((l) => l.startsWith(`${BASE}/transactions`)).map((l) => entryQuery(new URL(l, 'https://tfai.test')));
const pays = (html) => links(html).filter((l) => l.startsWith(`${BASE}/payments?`)).map((l) => settleQuery(new URL(l, 'https://tfai.test')));
// what a browser sends of a form: texts, chosen options, marked boxes
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner, area, text] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>|<textarea\b([^>]*)>([^]*?)<\/textarea>/g)) {
    const attrs = box ?? list ?? area;
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : text ?? at('value') ?? ''));
  }
  return f;
}
const withValues = (form, o) => { for (const [k, v] of Object.entries(o)) form.set(k, v); return form; };
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const page = (got, query, opts = {}) => entryHtml(got, 't', CID, query, opts);
const WHOSE = { OUT: 'out', EMPTY: 'out', IN: 'in', MOVE: 'move', CHANGED: 'move', PRIVATE: 'private', ASSET: 'asset', JOURNAL: 'journal' };
const whose = (kind) => (WHOSE[kind] ? { fresh: WHOSE[kind] } : { line: LINE.SHOP });
const FORMS = [...Object.keys(WHOSE), 'SPLIT', 'LINE'];
const STEP = (kind) => `${kind === 'ASSET' ? 'out' : WHOSE[kind] ?? 'out'}/record`;
const fresh = (kind, over = {}, opts = {}) => page({ record: formAnswer(kind, over) }, whose(kind), opts).body;
const again = (r) => page({}, entryQuery(address(r.view)), { typed: r.typed }).body;
const change = (kind, over = {}, opts = {}) => page({ record: changeAnswer(kind, over) }, { id: BOOKING[kind], edit: true }, opts).body;
const list = (rows, over = {}, query = {}) => page({ entries: listAnswer(rows, over) }, query).body;
const shown = (kind, over = {}, more = {}, opts = {}) => { const record = shownAnswer(kind, over, more); return page({ entries: listAnswer(), record }, { id: String(record.record.no) }, opts).body; };
const recordOf = (html) => html.slice(html.indexOf('<section class="record"'));
const many = (rows, opts = {}, over = {}, query = {}) => page({ entries: listAnswer(rows, over), choices: formAnswer('EMPTY') }, { many: true, ...query }, opts).body;
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const press = async (html, action, ...answers) => { const k = recorder(...answers); const [kind, step] = action.split('/'); const r = await entryPost(kind, step, html instanceof FormData ? html : sent(formOf(html, action)), CID, k); return { ...r, calls: k.calls }; };
const RECORDED = { ok: true, outcome: 'RECORDED', record: { no: 33 } };
const REVIEWED = 'The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters.';
const wrong = (...faults) => ({ ok: false, code: 'E-FIELDS', faults: faults.map(([field, says]) => ({ field, says })) });

test('the address names one page and nothing else, and every link of the pages leads back to it', () => {
  assert.deepEqual(q(''), {});
  assert.deepEqual(q('?new=constructor&id=x&state=nothing&kind=toString&paper=x&account=1&first=2026-13-45&from=0&q=%20&many=2'), {}, 'what is not known is left out');
  const known = ['?new=out', `?new=in&line=${LINE.SHOP}`, `?line=${LINE.SHOP}`, '?copy=33', '?id=33&edit=1', `?id=${BOOKING.OUT}`, '?many=1&state=clarify', `?state=all&account=${id(61)}&kind=cost&paper=missing&party=ab&tag=x&first=2026-07-01&last=2026-07-31&since=2026-07-10&q=12.50&from=50`];
  assert.deepEqual(known.map(q), [{ fresh: 'out' }, { fresh: 'in', line: LINE.SHOP }, { line: LINE.SHOP }, { copy: '33' }, { id: '33', edit: true }, { id: BOOKING.OUT }, { many: true, state: 'clarify' },
    { state: 'all', kind: 'cost', paper: 'missing', account: id(61), party: 'ab', tag: 'x', first: '2026-07-01', last: '2026-07-31', since: '2026-07-10', q: '12.50', from: 50 }]);
  for (const s of known) assert.deepEqual(entryQuery(new URL(entryLink(`https://tfai.test${BASE}`, q(s)))), q(s), s);
  assert.deepEqual(q(`?new=journal&line=${LINE.SHOP}`), { fresh: 'journal' }, 'a journal belongs to no bank line');
  assert.deepEqual([{ fresh: 'out' }, { line: LINE.SHOP }, { copy: '33' }, { id: '33', edit: true }, {}, { id: '33' }].map(entryTitle), ['Enter a transaction', 'Enter a transaction', 'Enter a transaction', 'Change the transaction', 'Transactions', 'Transactions']);
});

test('each page asks the database for what it shows, with parameters that the tool knows (15.18)', () => {
  const all = (p) => ['entries', 'entry_list', p, 'LIST'];
  const one = (p) => ['record', 'entry_list', p];
  assert.deepEqual(reads(''), [all({})]);
  assert.deepEqual(reads(`?state=clarify&account=${id(61)}&kind=cost&paper=missing&party=ab&tag=x&first=2026-07-01&last=2026-07-31&since=2026-07-10&q=12.50&from=50`),
    [all({ state: 'CLARIFY', kind: 'COST', paper: 'MISSING', account: id(61), party: 'ab', tag: 'x', from: '2026-07-01', to: '2026-07-31', since: '2026-07-10', q: '12.50', offset: 50 })]);
  assert.deepEqual([reads('?id=33'), reads('?many=1')], [[all({}), one({ view: 'RECORD', id: '33' })], [all({}), ['choices', 'entry_list', { view: 'FORM', kind: 'OUT' }]]]);
  assert.deepEqual(['?new=asset', `?new=move&line=${LINE.SHOP}`, `?line=${LINE.SHOP}`, '?copy=33', '?id=33&edit=1'].map(reads), [[one({ view: 'FORM', kind: 'OUT' })], [one({ view: 'FORM', kind: 'MOVE', line: LINE.SHOP })], [one({ view: 'FORM', line: LINE.SHOP })], [one({ view: 'FORM', copy: '33' })], [one({ view: 'FORM', id: '33' })]], 'a form needs the whole width: no list is read for it');
  const c = contract('entry_list');
  assert.ok(c['x-read-only']);
  for (const s of [`?state=all&account=${id(61)}&kind=cost&paper=none&party=ab&tag=x&first=2026-07-01&last=2026-07-31&since=2026-07-10&q=ab&from=50`, '?id=33', '?copy=33', `?line=${LINE.SHOP}`, '?new=journal']) for (const [, tool, p] of reads(s)) assert.ok(tool === 'entry_list' && Object.keys(p).every((k) => k in c.properties), `${s} ${Object.keys(p)}`);
});

test('money out: the form with its figures, and exactly this goes to the database (15.19)', async () => {
  const html = fresh('OUT');
  has(plain(html), 'Transactions Bank lines', 'Enter a transaction Money out Money in Moved between accounts Not paid by the company Asset bought Journal', 'For a cost or another payment without a bill.', 'What it was for', 'What is booked Amount CAD 113.00', `In the books ${OFFICE} CAD 100.00 GST/HST to claim or owed CAD 13.00`, 'The GST/HST counts in the return when a complete invoice is there.', 'The paper is missing.');
  assert.deepEqual([actions(html), here(html).filter((x) => x.fresh).map((x) => x.fresh)], [['out/record'], ['out', 'in', 'move', 'private', 'asset', 'journal']]);
  const r = await press(html, 'out/record', RECORDED);
  const [tool, p] = r.calls[0];
  const { new_id, ...rest } = p;
  assert.deepEqual([tool, rest], ['entry_do', { company_id: CID, action: 'RECORD', kind: 'OUT', values: { day: '2026-07-06', what: 'Synthetic paper', account: id(61), amount: '113.00', party: id(5), no_paper: null, note: null, files: [], parts: [{ account: id(51), tax: '13', tag: 'Synthetic project' }] } }]);
  assert.match(new_id, /^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$/);
  assert.deepEqual([r.ok, r.text, r.view, r.calls.length], [true, 'The transaction is recorded.', '?id=33', 1]);
  const c = contract('entry_do').properties;
  assert.ok(Object.keys(p).every((k) => k in c), Object.keys(p).join(' '));
  // without a complete invoice: the person says that none will come; the database then takes no GST/HST
  const none = await press(withValues(sent(formOf(html, 'out/record')), { no_paper: 'YES' }), 'out/record', RECORDED);
  assert.equal(none.calls[0][1].values.no_paper, 'YES');
  // the accounts stand in their groups, a name with signs stays a name
  assert.match(html, /<optgroup label="Costs"><option value="[^"]+" translate="no" selected>/);
  assert.ok(!html.includes('Oak <') && html.includes('Synthetic Maple &amp; Co &lt;b&gt;'));
});

test('money in, a transfer, a purchase that a person paid, and something for years: what each form sends', async () => {
  const values = async (kind) => { const { action, kind: k, values: v } = (await press(fresh(kind), STEP(kind), RECORDED)).calls[0][1]; return [action, k, v]; };
  assert.deepEqual(await values('IN'), ['RECORD', 'IN', { day: '2026-07-05', what: 'Synthetic desk rent', account: id(61), amount: '1,250.00', party: null, no_paper: 'YES', note: null, files: [], parts: [{ account: id(56), tax: '0' }] }]);
  assert.deepEqual(await values('MOVE'), ['RECORD', 'MOVE', { day: '2026-07-04', what: 'Synthetic card payment', account: id(61), to: id(64), amount: '500.00', note: null, files: [] }]);
  assert.deepEqual(await values('CHANGED'), ['RECORD', 'MOVE', { day: '2026-07-04', what: null, account: id(61), to: id(62), amount: '140.00', to_amount: '100.00', note: null, files: [] }]);
  assert.deepEqual(await values('PRIVATE'), ['RECORD', 'PRIVATE', { day: '2026-07-03', what: 'Synthetic pens', person: 'SHAREHOLDER:7', party: null, amount: '22.60', currency: 'CAD', no_paper: null, note: null, files: [], parts: [{ account: id(51), tax: '13' }] }]);
  assert.deepEqual(await values('ASSET'), ['RECORD', 'OUT', { day: '2026-07-02', what: null, account: id(61), amount: '1,130.00', party: null, no_paper: null, note: null, files: [], parts: [{ account: id(53), tax: '13', category: 'COMPUTER', class: '50', in_service: '2026-07-02' }] }]);
  has(plain(fresh('IN')), 'Into account', 'Amount received', 'Received from', 'What it came for', 'Not a sale', 'A sale without GST/HST');
  has(plain(fresh('CHANGED')), 'Amount that arrives', 'In the currency of the account: USD', 'Amount that arrives USD 100.00', 'Rate 1.4', 'Own rate');
  assert.ok(!fresh('MOVE').includes('name="to_amount"') && !fresh('MOVE').includes('name="no_paper"'), 'one currency has one amount, and a transfer needs no paper');
  has(plain(fresh('PRIVATE')), 'Who paid', 'Synthetic Person', 'The owner', 'Bought from');
});

test('a journal: both sides stand beside each other with their difference, and an unequal one is refused (15.21)', async () => {
  const html = fresh('JOURNAL');
  has(plain(html), 'Debit and credit', 'What is booked Debit CAD 100.10 Credit CAD 100.00 Difference CAD 0.10 The debit is higher.');
  const says = 'Debit is 0.10 higher than credit.';
  const r = await press(html, 'journal/record', wrong(['lines', says]), formAnswer('JOURNAL', { faults: [{ field: 'lines', says }] }));
  assert.deepEqual(r.calls[0][1].values, { day: '2026-06-30', what: 'Synthetic correction', no_paper: null, note: null, files: [], lines: [{ account: id(51), debit: '100.10' }, { account: id(52), credit: '100.00' }] });
  assert.deepEqual([r.ok, r.view], [false, '?new=journal']);
  has(again(r), `id="m-lines">${says}<`);
  has(plain(fresh('JOURNAL', { difference: '0.00', debit: '100.00' })), 'Both sides are equal.');
  has(plain(fresh('JOURNAL', { difference: '0.10', higher: 'CREDIT' })), 'The credit is higher.');
  assert.ok(!html.includes('name="drop"'), 'two lines are the least');
  assert.equal([...fresh('JOURNAL', { items: [{ account: id(51) }, { account: id(52) }, {}] }).matchAll(/name="drop" value="(k[0-9])"/g)].length, 3);
  // an account that is kept in another currency takes only this one; the person enters the amount and the rate
  const dollars = fresh('JOURNAL', { items: [{ account: id(62), debit: '137.00' }, { account: id(52), credit: '137.00' }] });
  assert.match(dollars, /<details class="wide" id="foreign-k1" open>/);
  assert.match(dollars, /<details class="wide" id="foreign-k2">/);
  assert.equal(sent(formOf(dollars, 'journal/record')).get('k1.currency'), 'USD');
});

test('a bank line gets its purpose: what the statement shows is not typed over, and one line can have several parts (15.22)', async () => {
  const html = fresh('SPLIT', { proposed: 'LAST' });
  has(plain(html), 'SYNTHETIC SHOP 12 <b>', 'The account is proposed as it was the last time.', `The bank statement shows these. They are not typed over. Day 2026-07-08 Account ${CHEQUING} Amount CAD 100.00`, 'CAD 33.33', 'CAD 33.34', 'One part may stay empty; it takes the rest');
  assert.ok(!/name="(day|account|amount)"/.test(html), 'no field for what is fixed');
  assert.deepEqual(here(html).filter((x) => x.fresh), [{ fresh: 'out', line: LINE.SHOP }, { fresh: 'move', line: LINE.SHOP }]);
  const r = await press(html, 'out/record', RECORDED);
  assert.deepEqual([r.calls[0][1].line, r.calls[0][1].values], [LINE.SHOP, { what: null, party: null, no_paper: null, note: null, files: [], parts: [{ account: id(51), amount: '33.33', tax: '13' }, { account: id(52), amount: '33.33' }, { account: id(57) }] }]);
  assert.match(html, /id="t-k3\.amount"[^>]* placeholder="33\.34" value="">/, 'the last part shows what is left for it');
  assert.ok(!html.includes('name="k3.tax"'), 'a loan has no GST/HST');
  // the parts do not add up
  const says = 'The parts add up to 90.00, the line is 100.00.';
  const no = await press(withValues(sent(formOf(html, 'out/record')), { 'k3.amount': '23.34' }), 'out/record', wrong(['parts', says]), formAnswer('SPLIT', { faults: [{ field: 'parts', says }] }));
  assert.equal(no.view, `?new=out&line=${LINE.SHOP}`);
  has(again(no), `id="m-parts">${says}<`, 'value="23.34"');
});

test('a second press changes nothing and says so (15.34)', async () => {
  const twice = async (html, action) => (await press(html, action, { ok: true, outcome: 'UNCHANGED', record: { no: 33 } })).text;
  assert.deepEqual([await twice(fresh('OUT'), 'out/record'), await twice(fresh('JOURNAL'), 'journal/record'), await twice(change('OUT'), 'out/change'), await twice(shown('OUT'), 'out/void')], ['This was done already.', 'This was done already.', 'Nothing was changed.', 'Nothing was changed.']);
  // the number of the request stays with the form, so that the same press after a lost connection is known again
  const form = sent(formOf(fresh('OUT'), 'out/record'));
  const r = await press(form, 'out/record', { ok: false, code: 'E-UNAVAILABLE' }, formAnswer('OUT'));
  assert.equal(sent(formOf(again(r), 'out/record')).get('new_id'), form.get('new_id'));
});

test('after a refusal the form keeps what was typed and names each field (F-501 to F-507)', async () => {
  const typed = withValues(sent(formOf(fresh('OUT'), 'out/record')), { amount: '', 'k1.account': '', what: 'Synthetic <i>words</i>', note: 'Synthetic\nnote' });
  const faults = [['amount', 'Enter an amount above 0.00.'], ['parts_1_account', 'Choose an account.']];
  const r = await press(typed, 'out/record', wrong(...faults), formAnswer('OUT', { ...wrong(...faults), ok: true, items: [{ n: 1 }] }));
  assert.deepEqual([r.ok, r.text, r.view], [false, 'Nothing was saved: some fields need a correction; the reason stands beside each.', '?new=out']);
  assert.deepEqual(r.calls[1], ['entry_list', { company_id: CID, view: 'FORM', kind: 'OUT', values: r.calls[0][1].values }], 'the form is asked for with exactly what was sent');
  const html = again(r);
  assert.match(html, /<input type="text" id="t-amount"[^>]* aria-invalid="true" aria-describedby="m-amount"[^>]* value="">/);
  has(html, 'id="m-amount">Enter an amount above 0.00.<', 'id="m-k1.account">Choose an account.<', 'value="Synthetic &lt;i&gt;words&lt;/i&gt;"', '>Synthetic\nnote</textarea>');
  // the parts are named by their number; the page finds the place, also after a part in the middle was taken away
  const three = sent(formOf(fresh('SPLIT'), 'out/record'));
  const gone = await entryLive('out', withValues(three, { drop: 'k2' }), CID, 't', recorder(formAnswer('SPLIT', { items: [], faults: [{ field: 'parts_2_account', says: 'Choose another account.' }] })));
  assert.match(gone.html, /id="m-k3\.account">Choose another account\.</);
  // a change without its reason
  const no = await press(change('OUT'), 'out/change', wrong(['reason', 'Enter the reason, at least 3 characters.']), changeAnswer('OUT'));
  assert.equal(no.view, `?id=${BOOKING.OUT}&edit=1`);
  has(again(no), 'id="m-reason">Enter the reason, at least 3 characters.<');
  // it is no longer there, or it cannot be read again
  const lost = await press(change('OUT'), 'out/change', { ok: false, code: 'E-NOT-FOUND' });
  assert.deepEqual([lost.text, lost.view], ['Nothing was saved: it is no longer there.', '']);
  const shut = await press(change('OUT'), 'out/change', { ok: false, code: 'E-BOOKING-STATE', number: 'T-0001', state: 'VOID' }, { ok: false, code: 'E-BOOKING-STATE', number: 'T-0001', state: 'VOID' });
  assert.deepEqual([shut.text, shut.view], ['Nothing was saved: T-0001 is taken out already.', `?id=${BOOKING.OUT}`]);
});

test('in a reviewed year the form asks for the reason only then, and sends it with the next press (15.26)', async () => {
  assert.ok(!fresh('OUT').includes('name="reason"'));
  const r = await press(fresh('OUT'), 'out/record', wrong(['reason', REVIEWED]), formAnswer('OUT'));
  const html = again(r);
  has(html, `id="m-reason">${REVIEWED}<`);
  has(plain(html), 'Why it is entered now');
  const next = withValues(sent(formOf(html, 'out/record')), { reason: 'Synthetic reason' });
  assert.equal((await press(next, 'out/record', RECORDED)).calls[0][1].reason, 'Synthetic reason');
  const live = await entryLive('out', next, CID, 't', recorder(formAnswer('OUT')));
  has(live.html, 'name="reason"', 'value="Synthetic reason"');
  // a small step: the refusal opens the reason in the form of this step, and in no other
  const steps = shown('SHOP', WAITING);
  const no = await press(steps, 'line/transfer', wrong(['reason', REVIEWED]));
  assert.deepEqual([no.ok, no.view, no.calls.length], [false, '?id=31', 1]);
  const asked = shown('SHOP', WAITING, {}, { typed: no.typed });
  assert.equal([...asked.matchAll(/name="reason"/g)].length, 1);
  has(formOf(asked, 'line/transfer'), `id="m-transfer-reason">${REVIEWED}<`);
  assert.equal((await press(withValues(sent(formOf(asked, 'line/transfer')), { reason: 'Synthetic reason' }), 'line/transfer', RECORDED)).calls[0][1].reason, 'Synthetic reason');
});

test('the answer to what is typed: a part more, a part less, a bank line taken; nothing is stored', async () => {
  const one = () => sent(formOf(fresh('OUT'), 'out/record'));
  const more = recorder(formAnswer('OUT', { items: [...formAnswer('OUT').items, { n: 2 }] }));
  const added = await entryLive('out', withValues(one(), { add: '1', live: '1' }), CID, 'token', more);
  assert.deepEqual([more.calls.length, more.calls[0][0], more.calls[0][1].view, more.calls[0][1].values.parts], [1, 'entry_list', 'FORM', [{ account: id(51), tax: '13', tag: 'Synthetic project' }, {}]]);
  assert.deepEqual([...added.html.matchAll(/id="line-(k[0-9]+)"( data-fresh)?/g)].map((m) => [m[1], Boolean(m[2])]), [['k1', false], ['k2', true]], 'the new part gets the focus');
  assert.ok(added.html.includes('value="token"') && added.html.startsWith('<form method="post" action="/app/entries/out/record"'));
  assert.match(added.html, /id="t-k1\.amount"[^>]* placeholder="113\.00" value="">/, 'the first part shows the amount that it holds');
  const less = recorder(formAnswer('SPLIT', { items: [formAnswer('SPLIT').items[0], formAnswer('SPLIT').items[2]] }));
  const taken = await entryLive('out', withValues(sent(formOf(fresh('SPLIT'), 'out/record')), { drop: 'k2' }), CID, 't', less);
  assert.deepEqual([less.calls[0][1].line, less.calls[0][1].values.parts], [LINE.SHOP, [{ account: id(51), amount: '33.33', tax: '13' }, { account: id(57) }]]);
  assert.deepEqual([...taken.html.matchAll(/id="line-(k[0-9]+)"/g)].map((m) => m[1]), ['k1', 'k3']);
  // the last one takes the whole amount again; a line more after that has a number of its own
  const last = recorder(formAnswer('LINE'));
  const single = await entryLive('out', withValues(sent(formOf(taken.html, 'out/record')), { drop: 'k3' }), CID, 't', last);
  assert.deepEqual(last.calls[0][1].values.parts, [{ account: id(51), tax: '13' }]);
  assert.ok(!single.html.includes('name="drop"') && single.html.includes('Divide it into parts'));
  // the bank line that shows the amount already
  const fits = [{ line: LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP 12 <b>', amount: '113.00', account: CHEQUING }];
  const offered = fresh('OUT', { fits });
  has(plain(offered), 'The bank statement shows this amount already.', `2026-07-08 · 113.00 · ${CHEQUING} · SYNTHETIC SHOP 12 <b>`, 'No, this is other money');
  const proved = recorder(formAnswer('LINE'));
  const withLine = await entryLive('out', withValues(sent(formOf(offered, 'out/record')), { take: LINE.SHOP }), CID, 't', proved);
  assert.equal(proved.calls[0][1].line, LINE.SHOP);
  assert.ok(withLine.html.includes('id="from-bank"') && sent(withLine.html).get('bank') === LINE.SHOP);
  assert.equal((await press(sent(withLine.html), 'out/record', RECORDED)).calls[0][1].line, LINE.SHOP);
  assert.deepEqual(here(fresh('JOURNAL', { fits })).filter((x) => x.line), [{ line: LINE.SHOP }], 'a journal is not turned into the purpose of a bank line; the line is opened instead');
  // while a person types, only a field that is filled in is found wrong
  const early = await entryLive('out', withValues(one(), { amount: '', day: '2027-07-06' }), CID, 't', recorder(formAnswer('OUT', { faults: [{ field: 'amount', says: 'Enter an amount above 0.00.' }, { field: 'day', says: 'This day is too far ahead. Choose a day up to 2026-07-10.' }] })));
  assert.ok(!early.html.includes('m-amount') && early.html.includes('id="m-day">This day is too far ahead. Choose a day up to 2026-07-10.<'));
  assert.deepEqual(await entryLive('out', one(), CID, 't', recorder({ ok: false, code: 'E-NOT-FOUND' })), { ok: false, html: '' });
  for (const [kind, step] of [['constructor', 'call'], ['line', 'record'], ['many', 'record'], ['many', 'check'], ['out', 'transfer'], ['journal', 'double'], ['line', 'check'], ['out', 'constructor']]) assert.equal(await entryPost(kind, step, one(), CID, never), null, `${kind}/${step}`);
  for (const kind of ['constructor', 'line', 'many', '']) assert.equal(await entryLive(kind, one(), CID, 't', never), null, kind);
});

test('without the script the button Count anew gives the same page with its figures', async () => {
  const good = await press(sent(formOf(fresh('OUT'), 'out/record')), 'out/check', formAnswer('OUT'));
  assert.deepEqual([good.calls.map((c) => c[0]), good.ok, good.text, good.view], [['entry_list'], true, 'The figures are counted anew. Nothing is saved yet.', '?new=out']);
  const bad = await press(sent(formOf(fresh('EMPTY'), 'out/record')), 'out/check', formAnswer('EMPTY', { faults: [{ field: 'account', says: 'Choose the account of the money.' }] }));
  assert.deepEqual([bad.ok, bad.text], [false, 'Some fields need a correction; the reason stands beside each.']);
  has(again(bad), 'id="m-account">Choose the account of the money.<');
  const add = await press(withValues(sent(formOf(fresh('OUT'), 'out/record')), { add: '1' }), 'out/check', formAnswer('OUT', { items: [...formAnswer('OUT').items, { n: 2 }], faults: [{ field: 'parts_2_account', says: 'Choose an account.' }] }));
  assert.deepEqual([add.ok, add.text], [true, '']);
  assert.ok(!again(add).includes('class="msg"') && again(add).includes('id="line-k2"'), 'a new part is not found wrong at once');
  const of = await press(sent(formOf(change('OUT'), 'out/change')), 'out/check', changeAnswer('OUT'));
  assert.deepEqual([of.calls[0][1].id, of.view], [BOOKING.OUT, `?id=${BOOKING.OUT}&edit=1`]);
  const asset = await press(sent(formOf(fresh('ASSET'), 'out/record')), 'out/check', formAnswer('ASSET'));
  assert.equal(asset.view, '?new=asset');
  const no = await press(sent(formOf(fresh('OUT'), 'out/record')), 'out/check', { ok: false, code: 'E-SETTLE-LINE', reason: 'GONE' });
  assert.deepEqual([no.ok, no.text, no.view], [false, 'Nothing was done: this bank line is no longer there, or it belongs to nothing here.', '']);
});

test('the same money is not entered twice: the bank line, a transaction by hand, or an open invoice is shown first (15.23)', async () => {
  const fits = [{ line: LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP', amount: '113.00', account: CHEQUING }];
  const r = await press(fresh('OUT'), 'out/record', { ok: false, code: 'E-SETTLE-LINE', reason: 'FITS', items: fits }, formAnswer('OUT', { fits }));
  assert.equal(r.text, 'Nothing was saved: the bank statement shows this amount already. Take its line, or mark that this is other money.');
  const html = again(r);
  assert.match(html, new RegExp(`name="take" value="${LINE.SHOP}"`));
  const other = withValues(sent(formOf(html, 'out/record')), { separate: 'YES' });
  assert.equal((await press(other, 'out/record', RECORDED)).calls[0][1].separate, 'YES');
  assert.ok(!('separate' in r.calls[0][1]), 'only the person says that it is other money');
  // the bank line has a purpose already that waits for its proof
  const items = [{ id: BOOKING.OUT, no: 33, kind: 'BOOKING', number: 'T-0001', customer: MAPLE, day: '2026-07-06' }, { id: id(80), no: 4, kind: 'PAYMENT', number: '0004', customer: MAPLE, day: '2026-07-05' }];
  const had = await press(fresh('LINE'), 'out/record', { ok: false, code: 'E-SETTLE-LINE', reason: 'RECORDED', items }, formAnswer('LINE'));
  const seen = again(had);
  has(plain(seen), 'This amount is recorded already and waits for its proof by the bank.', `2026-07-06 · T-0001 · ${MAPLE}`);
  assert.deepEqual([here(seen).filter((x) => x.id), pays(seen)], [[{ id: BOOKING.OUT }], [{ side: 'EXPENSE', id: id(80) }]]);
  // an open bill of exactly this amount: it is paid, not entered once more
  const bills = [{ id: id(101), number: 'SM-1007', customer: MAPLE, customer_id: id(5), day: '2026-06-20' }];
  const bill = fresh('LINE', { bills });
  has(plain(bill), 'An open bill has exactly this amount.', 'It pays this bill', `SM-1007 · ${MAPLE} · 2026-06-20`);
  assert.deepEqual(pays(bill), [{ side: 'EXPENSE', fresh: 'payment', invoice: id(101), line: LINE.SHOP }]);
  const invoice = fresh('IN', { bills });
  has(plain(invoice), 'An open invoice has exactly this amount.', 'It pays this invoice');
  assert.deepEqual(pays(invoice), [{ fresh: 'payment', invoice: id(101) }]);
});

test('something that is used for years asks for its class and its first day; a cost of several months for its two days (F-520)', async () => {
  const html = fresh('ASSET');
  has(plain(html), 'This is used for years', 'First day of use', 'Class for the tax (CCA)', 'Name in the register');
  assert.deepEqual([...html.match(/<select id="t-k1\.account"[^]*?<\/select>/)[0].matchAll(/<option value="([^"]+)"/g)].map((m) => m[1]), [id(53)], 'Asset bought offers only accounts of things that are used for years');
  assert.ok(!fresh('OUT').includes('id="asset-k1"') && fresh('OUT').includes('id="spread-k1"') && !html.includes('id="spread-k1"'));
  // another account: its class follows, unless the person wrote one
  const FURNITURE = { ...formAnswer('ASSET').choices.accounts.find((a) => a.id === id(53)), asset: { category: 'FURNITURE', class: '8', needs_class: true } };
  const live = async (o) => sent((await entryLive('out', withValues(sent(formOf(html, 'out/record')), o), CID, 't', recorder(formAnswer('ASSET', { choices: { accounts: [FURNITURE] } })))).html);
  const own = await live({});
  assert.deepEqual([own.get('k1.class'), own.get('k1.category')], ['8', 'FURNITURE']);
  assert.equal((await live({ 'k1.class': '12' })).get('k1.class'), '12');
  const spread = fresh('OUT', { items: [{ ...formAnswer('OUT').items[0], from: '2026-07-01', to: '2027-06-30' }] });
  assert.match(spread, /<details class="wide" id="spread-k1" open>/);
  const { parts } = (await press(spread, 'out/record', RECORDED)).calls[0][1].values;
  assert.deepEqual([parts[0].from, parts[0].to], ['2026-07-01', '2027-06-30']);
});

test('the GST/HST in the amount: the usual rates, another amount, and none for a company that is not registered (15.19)', () => {
  const rates = (html) => [...html.match(/<select id="t-k1\.tax"[^]*?<\/select>/)[0].matchAll(/<option value="([^"]*)"/g)].map((m) => m[1]);
  assert.deepEqual([rates(fresh('OUT')), rates(fresh('IN'))], [['', '5', '13', '14', '15', 'AMOUNT'], ['', '0', '5', '13', '14', '15', 'AMOUNT']]);
  const typed = fresh('OUT', { items: [{ ...formAnswer('OUT').items[0], tax: 'AMOUNT', gst: '12.00' }] });
  assert.equal(sent(formOf(typed, 'out/record')).get('k1.gst'), '12.00');
  assert.ok(!fresh('OUT').includes('name="k1.gst"'));
  const bare = fresh('OUT', { gst: { registered: false }, items: [{ n: 1, account: id(51) }] });
  assert.ok(!bare.includes('name="k1.tax"'));
  has(plain(fresh('OUT', { figures: { currency: 'USD', amount: '113.00', cad: '154.81', rate: '1.37', source: 'BANK_OF_CANADA', cost_hst: '13.00', paper: 'NONE' } })), 'Amount USD 113.00 Value in CAD CAD 154.81 Rate 1.37 Bank of Canada', 'GST/HST in the cost USD 13.00');
});

test('up to 20 papers from the Inbox belong to a transaction; a copy has the day of today and no paper (15.32)', async () => {
  const html = fresh('OUT', { values: { ...formAnswer('OUT').values, files: [id(202)] } });
  assert.match(html, /<details class="wide" id="files" open>/);
  has(plain(html), 'Papers 1 At most 20 files. They come from the Inbox.', 'synthetic receipt 2 <b>.pdf');
  assert.deepEqual((await press(html, 'out/record', RECORDED)).calls[0][1].values.files, [id(202)]);
  const says = 'At most 20 files.';
  const r = await press(html, 'out/record', wrong(['files', says]), formAnswer('OUT', { faults: [{ field: 'files', says }] }));
  has(again(r), `id="m-files">${says}<`);
  has(plain(fresh('OUT', { choices: { files: [] } })), 'No file of this company is there yet. Put it into the Inbox first.');
  const copy = page({ record: formAnswer('OUT', { copy: 'T-0001', values: { ...formAnswer('OUT').values, day: '2026-07-10' } }) }, { copy: '33' }).body;
  has(plain(copy), 'Copy of T-0001', 'The day is today and no paper is taken over.');
  const sentCopy = (await press(copy, 'out/record', RECORDED)).calls[0][1];
  assert.deepEqual([sentCopy.action, sentCopy.values.day, sentCopy.values.files], ['RECORD', '2026-07-10', []]);
});

test('a change names what is changed, asks for its reason, and never types over what the bank proves', async () => {
  const html = change('OUT');
  has(plain(html), 'Change the transaction T-0001', 'Why it is changed', 'Save the change');
  const form = withValues(sent(formOf(html, 'out/change')), { reason: 'Synthetic reason', 'k1.tag': '' });
  const r = await press(form, 'out/change', RECORDED);
  assert.deepEqual([r.calls[0][1].action, r.calls[0][1].id, r.calls[0][1].version_no, r.calls[0][1].reason, r.calls[0][1].values.parts, r.text], ['CHANGE', BOOKING.OUT, 1, 'Synthetic reason', [{ account: id(51), tax: '13' }], 'The change is saved.']);
  assert.ok(!('new_id' in r.calls[0][1]) && !('kind' in r.calls[0][1]));
  const proved = change('SPLIT', { proved: true });
  assert.ok(proved.includes('id="from-bank"') && !/name="(day|account|amount)"/.test(proved));
  const stale = await press(html, 'out/change', { ok: false, code: 'E-STATE-TRANSITION', version_no: 3 }, changeAnswer('OUT', { version_no: 3 }));
  assert.equal(stale.text, 'Nothing was saved: it was changed in the meantime. What you typed is kept; look at it and save again.');
  assert.equal(sent(formOf(again(stale), 'out/change')).get('version_no'), '3');
  for (const kind of ['IN', 'MOVE', 'PRIVATE', 'JOURNAL']) assert.equal((await press(change(kind), `${WHOSE[kind]}/change`, RECORDED)).calls[0][1].id, BOOKING[kind]);
});

test('the list: every transaction in one row, its sums above it, and one tab for what still needs a person (15.18)', () => {
  const html = list();
  const text = plain(html);
  has(text, 'Enter a transaction', 'Change many at once', 'Money in 1,387.00 CAD', 'Money out 113.00 CAD', 'All To be clarified 2 Paper missing 1 Taken out');
  has(text, `SYNTHETIC SHOP 12 <b> -100.00 31 2026-07-08 ${CHEQUING} Bank line To be clarified`, 'To be clarified Proposal', `${MAPLE} · Synthetic paper -113.00 T-0001 2026-07-06 ${OFFICE} Cost Paper missing`, `Synthetic desk rent 1,250.00 T-0002 2026-07-05 ${SALES} Income`, `Synthetic card payment 500.00 T-0003 2026-07-04 ${CHEQUING}, ${CARD} Transfer`, `${MAPLE} SM-1007 339.00 SM-1007 2026-06-20 ${OFFICE}, ${RENT} Bill`, `Synthetic payment abroad 137.00 USD 100.00 36 2026-06-19 ${DOLLARS} Payment`);
  assert.equal([...html.matchAll(/<ul class="records">([^]*?)<\/ul>/g)][0][1].match(/<li>/g).length, 7);
  assert.deepEqual(here(html).filter((x) => x.id).map((x) => x.id), ['31', '32', '33', '34', '35', '21', '36']);
  assert.ok(!html.includes('<b>. ') && !html.includes('12 <b>'));
  // the choice stays with every link of the list, and one account shows debit and credit
  const some = list([rowOf('OUT', { debit: '100.00' }), rowOf('IN', { credit: '25.00' })], { account: { id: id(51), name: OFFICE }, sums: { debit: '100.00', credit: '25.00' } }, { account: id(51), first: '2026-07-01' });
  has(plain(some), 'Debit 100.00 CAD', 'Credit 25.00 CAD', '-25.00', 'Take the filter away');
  assert.ok(here(some).filter((x) => x.id).every((x) => x.account === id(51) && x.first === '2026-07-01'));
  has(plain(list([rowOf('VOID')], {}, { state: 'void' })), 'Synthetic mistake -15.00 T-0007 2026-06-18', 'Taken out');
  // 300 rows: 50 on one page
  const long = list(ALL.map((k) => rowOf(k)), { count: 300, all: 300 }, { from: 50, q: 'syn' });
  has(plain(long), '51 to 57 of 300', 'Rows before', 'Next rows');
  assert.deepEqual(here(long).filter((x) => x.q && !x.id && !x.many), [{ q: 'syn' }, { q: 'syn', from: 100 }]);
});

test('the filter is a form whose address gives the same list in another window (15.18)', () => {
  const query = { state: 'posted', kind: 'cost', paper: 'missing', account: id(51), party: 'Maple & Co', tag: 'Synthetic project', first: '2026-07-01', last: '2026-07-31', since: '2026-07-10', q: '113' };
  const form = list(undefined, {}, query).match(/<form method="get"[^>]*id="filter">[^]*?<\/form>/)[0];
  assert.match(form, new RegExp(`^<form method="get" action="${BASE}/transactions" role="search"`));
  assert.deepEqual(q(`?${new URLSearchParams([...sent(form).entries()])}`), query);
  assert.match(form, /<details class="part" open>/);
  assert.match(list().match(/<form method="get"[^>]*id="filter">[^]*?<\/form>/)[0], /<details class="part"><summary>Filter/);
  has(plain(form), 'All kinds', 'Opening balances', 'All that count', 'With and without paper', 'No invoice', 'Changed since', 'All tags');
  assert.ok(sent(many([rowOf('OUT')]).match(/<form method="get"[^>]*id="filter">[^]*?<\/form>/)[0]).get('many') === '1', 'the filter keeps the boxes');
});

test('an empty list says what to do first', () => {
  has(plain(list([], { all: 0, sums: {} })), 'Here stand all transactions: from invoices, bills and bank lines, and those that a person enters.', 'Enter a transaction');
  assert.ok(!list([], { all: 0 }).includes('id="filter"') && !list([], { all: 0 }).includes('Change many at once'));
  has(plain(list([], { all: 9 }, { q: 'x' })), 'Nothing in this list fits your choice.');
  has(plain(list([], { all: 9 })), 'Nothing is in this state.');
  assert.ok(!plain(many([], {}, { all: 9 })).includes('Change the marked ones'));
});

test('one transaction: what it is, its parts, what stands in the books, its papers and its history', () => {
  const html = shown('OUT', { paper: 'THERE', paper_source: { source_id: id(201) }, booking: { note: 'Synthetic <note>', files: [{ source_id: id(202), name: FILES[1].name }] } });
  const text = plain(recordOf(html));
  has(text, 'Cost T-0001', 'Day 2026-07-06', 'What it is Synthetic paper', `Customer, supplier or person ${MAPLE}`, `Account ${CHEQUING}`, 'Amount CAD 113.00', 'GST/HST to claim or owed CAD 13.00', 'Invoice or receipt Paper there', 'Original', 'synthetic receipt 2 <b>.pdf', 'Note Synthetic <note>', `What it was for Account What it is GST/HST In the books, CAD ${OFFICE} Synthetic project 13.00 100.00`, 'Entry in the books 33', 'What happened', 'Booked 2026-07-10 11:00 Synthetic Owner');
  assert.deepEqual([actions(html), here(recordOf(html)).filter((x) => x.edit || x.copy)], [['out/void'], [{ id: '33', edit: true }, { copy: '33' }]]);
  assert.deepEqual([[...html.matchAll(/ aria-current="page"/g)].length, [...html.matchAll(/ aria-current="true"/g)].length], [1, 2], 'the area; the tab and the open row');
  const history = [{ version_no: 3, state: 'VOID', day: '2026-07-06', says: 'Synthetic paper', total: '113.00', reason: 'The invoice arrived.', origin: 'PROGRAM', at: '2026-07-10T16:00:00Z' }, { version_no: 2, state: 'POSTED', day: '2026-07-06', says: 'Synthetic paper', total: '113.00', reason: 'My own words', by: 'Synthetic Owner', origin: 'PERSON', at: '2026-07-10T15:30:00Z' }, { version_no: 1, state: 'POSTED', day: '2026-07-05', says: 'Synthetic paper', total: '113.00', by: 'Synthetic Owner', origin: 'PERSON', at: '2026-07-10T15:00:00Z' }];
  const gone = shown('VOID', { owner: { what: 'BOOKING' }, booking: { ...shownAnswer('OUT').record.booking, state: 'VOID' }, history });
  has(plain(recordOf(gone)), 'Taken out 2026-07-10 12:00 The program', 'The invoice arrived.', 'Changed 2026-07-10 11:30 Synthetic Owner', 'My own words', 'Booked 2026-07-10 11:00');
  assert.deepEqual([actions(gone), here(recordOf(gone)).filter((x) => x.edit || x.copy)], [[], [{ copy: '37' }]], 'what is taken out can only be copied');
  has(plain(shown('ABROAD', { lines: [{ account: DOLLARS, debit: '137.00', foreign: '100.00', currency: 'USD', rate: '1.37', source: 'BANK_OF_CANADA', party: BIRCH }] })), `${DOLLARS} ${BIRCH} · USD 100.00 × 1.37 Bank of Canada 137.00`);
  has(plain(shown('OUT', { items: [{ kind: 'ASSET', name: 'Synthetic laptop', class: '50', in_service: '2026-07-02' }, { kind: 'DEFERRAL', name: 'Synthetic cover', from: '2026-07-01', to: '2027-06-30' }] })), 'Synthetic laptop Register of assets Class 50 In use from 2026-07-02', 'Synthetic cover Spread over months 2026-07-01 to 2027-06-30');
  has(plain(shown('MOVE', { booking: { to_amount: '73.00', to_currency: 'USD', cad: '500.00' } })), `From account ${CHEQUING}`, `To account ${CARD}`, 'Amount that arrived USD 73.00');
  has(plain(shown('PRIVATE')), 'Who paid Synthetic Person');
});

test('an entry of an invoice, a bill or a payment leads to its own page, where it is changed', () => {
  const to = (owner) => { const html = recordOf(shown('BILL', { owner })); return [actions(html), links(html).filter((l) => !l.includes('/transactions'))]; };
  assert.deepEqual(to({ what: 'BILL', side: 'EXPENSE', id: id(101) }), [[], [`${BASE}/bills?id=${id(101)}`]]);
  assert.deepEqual(to({ what: 'BILL', side: 'INCOME', id: id(101) }), [[], [`${BASE}/bills?side=INCOME&id=${id(101)}`]]);
  assert.deepEqual(to({ what: 'SALE', kind: 'INVOICE', id: id(31) }), [[], [`${BASE}/sales?kind=invoices&id=${id(31)}`]]);
  assert.deepEqual(to({ what: 'SALE', kind: 'CREDIT_NOTE', id: id(39) }), [[], [`${BASE}/sales?kind=invoices&id=${id(39)}`]]);
  assert.deepEqual(to({ what: 'PAYMENT', side: 'EXPENSE', id: id(80) }), [[], [`${BASE}/payments?side=EXPENSE&id=${id(80)}`]]);
  has(plain(shown('BILL')), 'Open the bill');
  const related = recordOf(shown('BILL', { links: [{ no: 36, kind: 'PAYMENT', day: '2026-07-05', says: 'Synthetic payment', amount: '339.00' }] }));
  has(plain(related), 'Belongs to Payment Synthetic payment CAD 339.00 2026-07-05');
  assert.ok(here(related).some((x) => x.id === '36'));
});

test('taking out, and taking the step of a bank line back: with the reason, and the history keeps both (15.23, 15.25)', async () => {
  const html = shown('OUT');
  has(plain(html), 'Take out It no longer counts. The history keeps it.');
  assert.ok(formOf(html, 'out/void').includes('name="reason"'));
  const r = await press(withValues(sent(formOf(html, 'out/void')), { reason: 'Synthetic reason' }), 'out/void', RECORDED);
  assert.deepEqual([r.calls[0][1], r.text, r.view], [{ company_id: CID, action: 'VOID', id: BOOKING.OUT, version_no: 1, reason: 'Synthetic reason' }, 'It is taken out. It no longer counts.', '?id=33']);
  const why = await press(html, 'out/void', wrong(['reason', 'Enter the reason, at least 3 characters.']));
  assert.equal(why.view, `?id=${BOOKING.OUT}`);
  const asked = shown('OUT', {}, {}, { typed: why.typed });
  assert.match(asked, /<details class="part" open><summary><h3>Take out<\/h3>/);
  has(asked, 'id="m-void-reason">Enter the reason, at least 3 characters.<');
  // the bank proves it: it is parted from its line first
  const proved = shown('OUT', { proofs: [PROOF.SHOP], booking: { proved: true } });
  has(plain(proved), `On the bank statement 2026-07-08 · ${CHEQUING} · -CAD 100.00 · SYNTHETIC SHOP 12 <b> Open the statement Original`, 'Part it from the bank line The transaction stays and waits for its proof again');
  assert.deepEqual(actions(proved), ['out/back']);
  assert.ok(links(proved).includes(`${BASE}/bookkeeping?statement=${id(301)}&line=${LINE.SHOP}`));
  const free = await press(withValues(sent(formOf(proved, 'out/back')), { reason: 'Synthetic reason' }), 'out/back', RECORDED);
  assert.deepEqual([free.calls[0][1], free.text], [{ company_id: CID, action: 'BACK', id: BOOKING.OUT, version_no: 1, reason: 'Synthetic reason' }, 'The step is undone.']);
  has(plain(shown('MOVE', { proofs: [PROOF.SHOP, PROOF.CARD], booking: { proved: true, origin: 'BANK' } })), 'Take the purpose back The bank line waits for its purpose again.', `${CARD} · CAD 500.00`);
  const held = await press(html, 'out/void', { ok: false, code: 'E-BOOKING-PROVED', number: 'T-0001' });
  assert.equal(held.text, 'Nothing was done: the bank statement shows T-0001. Part it from the bank line first.');
  // a closed year: everything can be read, nothing changed
  const closed = shown('OUT', { closed: true });
  has(plain(closed), 'The fiscal year is closed. The transaction can be read, not changed.');
  assert.match(formOf(closed, 'out/void'), /<button class="quiet" disabled>/);
  assert.ok(!here(recordOf(closed)).some((x) => x.edit));
});

test('a bank line that waits: its proposal, the invoice that it pays, the other half of a transfer, and the same payment twice (15.20, 15.23)', async () => {
  const html = recordOf(shown('SHOP', WAITING));
  const text = plain(html);
  has(text, 'Bank line 0031 To be clarified', `What was it for? The account is proposed as it was the last time. ${OFFICE} · 13 % · ${MAPLE}`, 'Say what it was for', 'Moved between accounts', 'It fits', 'Recorded by hand: Synthetic paper · 2026-07-06', `Bill SM-1007 ${MAPLE}`, `One transfer with the line on ${CARD} · 2026-07-05`, `Payment made 0004 ${MAPLE}`,
    'The other half of a transfer', `2026-07-06 · ${DOLLARS} · USD 73.00 · SYNTHETIC EXCHANGE`, 'The same payment on two statements', `2026-07-08 · ${CHEQUING} · -CAD 100.00 · SYNTHETIC SHOP AGAIN`);
  assert.equal(text.split('SYNTHETIC PAYMENT THANK YOU').length, 1, 'a transfer that is offered does not stand there twice');
  assert.deepEqual(here(html).filter((x) => x.line), [{ fresh: 'out', line: LINE.SHOP }, { fresh: 'move', line: LINE.SHOP }]);
  assert.deepEqual(pays(html), [{ side: 'EXPENSE', fresh: 'payment', invoice: id(101), line: LINE.SHOP }, { side: 'EXPENSE', id: id(80) }]);
  assert.deepEqual(actions(html), ['line/double', 'line/prove', 'line/transfer', 'line/transfer']);
  const go = async (action, n = 0, answer = RECORDED) => { const r = await press(sent(formsOf(html, action)[n]), action, answer); const { company_id, ...p } = r.calls[0][1]; assert.equal(company_id, CID); return [p, r.text, r.view]; };
  assert.deepEqual(await go('line/prove'), [{ action: 'PROVE', id: BOOKING.OUT, line: LINE.SHOP }, 'The bank statement now proves it.', '?id=33']);
  assert.deepEqual(await go('line/transfer'), [{ action: 'TRANSFER', line: LINE.SHOP, other: LINE.CARD }, 'Both bank lines are one transfer now.', '?id=33']);
  assert.deepEqual(await go('line/transfer', 1), [{ action: 'TRANSFER', line: LINE.SHOP, other: LINE.KNOWN }, 'Both bank lines are one transfer now.', '?id=33']);
  assert.deepEqual(await go('line/double', 0, { ok: true, outcome: 'RECORDED' }), [{ action: 'DOUBLE', line: LINE.TWICE, other: LINE.SHOP }, 'The payment counts once now.', '?state=clarify'], 'the line that stays is named first');
  for (const [reason, says] of [['SAME_ACCOUNT', 'both lines stand on the same account'], ['AMOUNT', 'the two amounts are different'], ['DAYS', 'the two days are too far apart'], ['STATEMENT', 'the two statements do not overlap, so these are two payments'], ['OTHER_SIDE', 'the money of this bank line goes in the other direction'], ['USED', 'this bank line belongs to another entry already']])
    assert.deepEqual((await go('line/transfer', 0, { ok: false, code: 'E-SETTLE-LINE', reason })).slice(1), [`Nothing was done: ${says}.`, '?id=31']);
  // money that came in
  const came = recordOf(shown('SHOP', { line: LINE.SHOP, proofs: [{ ...PROOF.SHOP, incoming: true }], offers: [{ code: 'I7', kind: 'INVOICE', id: id(31), no: 7, number: 'Syn-Y26-0001', customer: BIRCH, day: '2026-06-01' }] }));
  has(plain(came), 'Say what it came for', 'It pays this invoice', `Invoice Syn-Y26-0001 ${BIRCH}`);
  assert.deepEqual([here(came).find((x) => x.line), pays(came)], [{ fresh: 'in', line: LINE.SHOP }, [{ fresh: 'payment', invoice: id(31), line: LINE.SHOP }]]);
  // a line marked "No invoice" stands on its account and can be told more about
  const marked = recordOf(shown('SHOP', { line: LINE.MARKED, marked: true, state: 'POSTED', kind: 'COST' }));
  has(plain(marked), 'This bank line has no invoice; it stands on the account that was chosen for it.');
  assert.deepEqual(here(marked).filter((x) => x.line), [{ line: LINE.MARKED }]);
});

test('a transaction finds its bank line later, and a payment that was read twice is taken apart again (15.23)', async () => {
  const html = shown('OUT', { fits: [{ line: LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP', amount: '113.00', account: CHEQUING }] });
  has(plain(html), `A bank line fits this transaction. Is it the same money? It is this one 2026-07-08 · ${CHEQUING} · 113.00 · SYNTHETIC SHOP`);
  assert.deepEqual((await press(html, 'out/prove', RECORDED)).calls[0][1], { company_id: CID, action: 'PROVE', id: BOOKING.OUT, line: LINE.SHOP });
  const twice = shown('OUT', { proofs: [PROOF.SHOP], doubles: [{ ...PROOF.SHOP, line: LINE.TWICE, again: true }, { ...PROOF.SHOP, line: LINE.KNOWN }], booking: { proved: true } });
  has(plain(twice), 'The same payment, shown a second time:');
  assert.equal(formsOf(twice, 'line/back').length, 1, 'only a step of a person can be undone');
  const r = await press(twice, 'line/back', { ok: true, outcome: 'RECORDED' });
  assert.deepEqual([r.calls[0][1], r.text, r.view], [{ company_id: CID, action: 'BACK', line: LINE.TWICE }, 'The step is undone.', '?id=33']);
});

test('one change for many: only the marked ones, each with its answer (15.24)', async () => {
  const html = many();
  assert.deepEqual([...html.matchAll(/name="pick" value="([^"]+)"/g)].map((m) => m[1]), [`LINE:${LINE.SHOP}`, `LINE:${LINE.KNOWN}`, `ID:${BOOKING.OUT}`, `ID:${BOOKING.IN}`]);
  assert.equal([...html.matchAll(/<input type="checkbox" disabled aria-label="This transaction is changed on its own page">/g)].length, 3, 'a transfer, a bill and a payment have their own pages');
  has(plain(html), 'All of this page', 'Change the marked ones', 'As proposed, line by line', `The account is proposed as it was the last time. ${OFFICE} · 13 % · ${MAPLE}`, 'Back to the list');
  const form = (picks, o = {}) => { const f = withValues(sent(formOf(html, 'many/change')), o); for (const x of picks) f.append('pick', x); return f; };
  const [shop, known, out, income] = [`LINE:${LINE.SHOP}`, `LINE:${LINE.KNOWN}`, `ID:${BOOKING.OUT}`, `ID:${BOOKING.IN}`];
  const r = await press(form([shop, out], { account: id(51), tax: '13', party: 'NONE', tag: 'Synthetic tag', reason: 'Synthetic reason' }), 'many/change', { ok: true, done: 2, same: 0, left: [] });
  assert.deepEqual(r.calls, [['entry_do', { company_id: CID, action: 'MANY', rows: [{ line: LINE.SHOP }, { id: BOOKING.OUT }], values: { account: id(51), tax: '13', party: null, tag: 'Synthetic tag' }, reason: 'Synthetic reason' }]]);
  assert.deepEqual([r.ok, r.text, r.view, r.typed], [true, '2 transactions are changed.', '?many=1', null]);
  // as proposed: each line with its own account; one without a proposal stays and says so
  const own = await press(form([shop, known], { account: 'PROPOSED' }), 'many/change', { ok: true, done: 1, same: 0, left: [] });
  assert.deepEqual([own.calls[0][1].rows, own.calls[0][1].values], [[{ line: LINE.KNOWN, account: id(51), tax: '13', party: id(5) }], {}]);
  assert.deepEqual([own.ok, own.text], [false, 'One transaction is changed. One was not changed; the reason stands beside it.']);
  const rest = many(undefined, { typed: own.typed });
  has(plain(rest), 'Not changed: no account is proposed for it.');
  assert.deepEqual(sent(formOf(rest, 'many/change')).getAll('pick'), [shop], 'only what is left stays marked');
  assert.deepEqual((await press(form([known], { account: 'PROPOSED', tax: 'NONE' }), 'many/change', { ok: true, done: 1, left: [] })).calls[0][1], { company_id: CID, action: 'MANY', rows: [{ line: LINE.KNOWN, account: id(51), party: id(5) }], values: { tax: null }, reason: '' });
  // 60 marked, two in a closed year or with a purpose of their own
  const two = await press(form([shop, out, income], { tag: 'x' }), 'many/change', { ok: true, done: 58, same: 0, left: [{ line: LINE.SHOP, code: 'E-YEAR-LOCKED', detail: { period_end: '2025-12-31' } }, { id: BOOKING.OUT, code: 'E-BOOKING-KIND', detail: { number: 'T-0001', reason: 'PARTS' } }, { id: BOOKING.IN, code: 'E-FIELDS', detail: { faults: [{ field: 'parts_1_account', says: 'Choose another account.' }] } }] });
  assert.equal(two.text, '58 transactions are changed. 3 were not changed; the reason stands beside each.');
  has(plain(many(undefined, { typed: two.typed })), 'Not changed: the fiscal year is closed and takes no change.', 'Not changed: T-0001 has several parts. Change it on its own page.', 'Not changed: Choose another account.');
  // nothing marked, nothing chosen, nothing proposed: no call
  for (const [picks, o, says] of [[[], { tag: 'x' }, 'mark at least one transaction'], [[shop], {}, 'choose what is changed'], [[shop], { account: 'PROPOSED' }, 'no account is proposed for the marked transactions'], [['ID:x', `X:${id(1)}`], { tag: 'x' }, 'mark at least one transaction']]) {
    const no = await entryPost('many', 'change', form(picks, o), CID, never);
    assert.deepEqual([no.ok, no.text], [false, `Nothing was changed: ${says}.`]);
  }
  // the reason of a reviewed year; the choice of the list and the marks stay
  const kept = many(undefined, {}, {}, { state: 'clarify' });
  const asks = withValues(sent(formOf(kept, 'many/change')), { tag: 'x' }); asks.append('pick', shop);
  const no = await press(asks, 'many/change', wrong(['reason', REVIEWED]));
  assert.deepEqual([no.text, no.view], [`Nothing was changed: ${REVIEWED}`, '?many=1&state=clarify']);
  const why = many(undefined, { typed: no.typed }, {}, { state: 'clarify' });
  has(why, `id="m-m-reason">${REVIEWED}<`);
  assert.deepEqual([sent(formOf(why, 'many/change')).getAll('pick'), sent(formOf(why, 'many/change')).get('tag')], [[shop], 'x']);
  assert.ok(formOf(many(), 'many/change').includes('data-marks="pick"'));
});

test('who may not change, and a company on Wave: everything can be read, every press is grey (15.33)', () => {
  for (const [kind, steps] of Object.entries(ENTRY_STEPS)) for (const x of steps) assert.equal(clientMay(`/app/entries/${kind}/${x}`), false, `${kind}/${x}`);
  const pages = [fresh('OUT'), fresh('SPLIT'), change('OUT'), shown('OUT'), shown('SHOP', WAITING), many()];
  for (const html of pages) for (const grey of [forClient(html), forRights(html, { reader: true })]) for (const [form] of grey.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag] of form.matchAll(/<(?:input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  const wave = { may: true, own_books: false };
  for (const html of [list([], { all: 0, ...wave }), fresh('OUT', wave)]) has(plain(html), 'The books of this company are kept in another program. Entries are made there.');
  assert.ok(links(list([], { all: 0, ...wave })).includes(`${BASE}/bookkeeping`));
  for (const over of [wave, { may: false, own_books: true }]) {
    assert.match(list(undefined, over), /<button disabled><svg[^]*?<\/svg>Enter a transaction<\/button>/);
    assert.match(formOf(fresh('OUT', over), 'out/record'), /<div class="save"><button disabled>/);
    assert.ok(!here(list(undefined, over)).some((x) => x.many || x.fresh));
    assert.match(formOf(many(undefined, {}, over), 'many/change'), /<div class="save"><button disabled>/);
  }
  const reader = recordOf(shown('SHOP', WAITING, { may: false }));
  assert.ok(!here(reader).some((x) => x.fresh) && [...reader.matchAll(/<button class="quiet"([^>]*)>/g)].every((m) => m[1] === ' disabled'));
});

test('what cannot be shown says why, and what the program refuses has its words', () => {
  for (const [got, query, says] of [[{ entries: { ok: false, code: 'E-COMPANY-FROZEN' } }, {}, 'a reset, archive or deletion request holds the company'], [{ entries: listAnswer(), record: { ok: false, code: 'E-NOT-FOUND' } }, { id: '99' }, 'it is no longer there'], [{ record: { ok: false, code: 'E-BOOKING-STATE', number: 'T-0007', state: 'VOID' } }, { id: '37', edit: true }, 'T-0007 is taken out already'], [{ record: { ok: false, code: 'E-SETTLE-LINE', reason: 'USED' } }, { line: LINE.SHOP }, 'this bank line belongs to another entry already'], [{ entries: listAnswer(), choices: { ok: false, code: 'E-AUTH-ROLE' } }, { many: true }, 'only the owner or the CPA does this']]) {
    const r = page(got, query);
    assert.equal(r.status, 409);
    has(plain(r.body), `Nothing can be shown: ${says}.`, 'Back to the list');
  }
  assert.equal(entryRefusal({ code: 'E-BOOKING-KIND', number: 'T-0003' }), 'T-0003 has no single purpose. Change it on its own page');
  assert.equal(entryRefusal({ code: 'E-LINE-UNCONFIRMED' }), 'the bank line is not confirmed yet');
});

test('the other pages lead here: Home, the bank lines that wait, their confirmation, and the paper of a purchase by hand', async () => {
  const base = { st: { accepted: { unresolved: [] } }, n: {}, docs: {}, years: [], intake: {} };
  assert.deepEqual([1, 2].map((clarify) => matters({ ...base, clarify }).map((m) => [m.key, m.title])), [[['clarify', '1 bank line waits for the purpose']], [['clarify', '2 bank lines wait for the purpose']]]);
  assert.deepEqual([matters({ ...base, clarify: 0 }), matters({ ...base, clarify: 2, client: true })], [[], []]);
  const card = matterHtml(matters({ ...base, clarify: 2 })[0], base, {}, { company_id: CID, legal_name: 'Synthetic Company' }, 't');
  assert.deepEqual(here(card.body), [{ state: 'clarify' }]);
  // the bank lines that wait on the page of the payments
  const BY_HAND = { code: 'T33', kind: 'BOOKING', id: BOOKING.OUT, no: 1, number: 'Synthetic paper', day: '2026-07-06' };
  const HALF = { code: 'T40', kind: 'TRANSFER', id: LINE.CARD, no: 40, customer: CARD, day: '2026-07-05' };
  const waits = settleHtml({ settle: paidLines([waitOf({ incoming: false, offer: BY_HAND }), waitOf({ id: id(91), incoming: false, offer: HALF }), waitOf({ id: id(92), incoming: false })]) }, 't', CID, { side: 'EXPENSE', lines: true }).body;
  const items = waits.match(/<li class="wait-line">[^]*?<\/li>/g);
  has(plain(items[0]), 'It is this one', 'Recorded by hand: Synthetic paper · 2026-07-06', 'Cost, income or transfer');
  has(plain(items[1]), 'It is one transfer', `One transfer with the line on ${CARD} · 2026-07-05`);
  assert.deepEqual(items.map((x) => here(x)), [[{ line: id(90) }], [{ line: id(91) }], [{ line: id(92) }]]);
  assert.deepEqual([(await press(items[0], 'line/prove', RECORDED)).calls[0][1], (await press(items[1], 'line/transfer', RECORDED)).calls[0][1]], [{ company_id: CID, action: 'PROVE', id: BOOKING.OUT, line: id(90) }, { company_id: CID, action: 'TRANSFER', line: id(91), other: LINE.CARD }]);
  const no = await press(items[1], 'line/transfer', wrong(['reason', REVIEWED]));
  assert.equal(no.view, `?id=${id(91)}`, 'the page of the bank line has the place for the reason');
  // the confirmation of the bank lines: both offers go with their code
  const line = (n) => ({ line_id: id(90 + n), statement_id: id(100), line_no: n, date: '2026-07-06', description: 'SYNTHETIC', out_minor: 10000, currency: 'CAD', class: 'OPERATING_EXPENSE', mark: `${n}.1.0` });
  const form = bookkeepingHtml({ ok: true, accounts: [{ account_id: id(70), account: CHEQUING, kind: 'BANK', currency: 'CAD' }], waiting: [{ account_id: id(70), account: CHEQUING, kind: 'BANK', currency: 'CAD', statements: 1, lines: 2, in_minor: 0, out_minor: 20000, to_clarify: 0 }], statements: [{ statement_id: id(100), account_id: id(70), from: '2026-07-01', to: '2026-07-31', currency: 'CAD', lines: 2, waiting: 2 }],
    lines: [line(1), line(2)], offers: { [id(91)]: BY_HAND, [id(92)]: HALF } }, 't', CID, { line: '', statement: '', account: '', month: '', all: false, question: false }, { y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' } }).body.match(/<form method="post" action="\/app\/lines\/confirm"[^>]*>[^]*?<\/form>/)[0];
  has(plain(form), '-100.00 CAD It proves Recorded by hand: Synthetic paper · 2026-07-06', `-100.00 CAD One transfer with the line on ${CARD} · 2026-07-05`);
  const k = recorder({ ok: true, outcome: 'RECORDED', lines: 2, statements: 1, to_clarify: 0 });
  await linesPost('confirm', sent(form), CID, k);
  assert.deepEqual(k.calls[0][1].statements, [{ statement_id: id(100), lines: '1.1.0.T33 2.1.0.T40' }]);
  // the paper of a purchase that was entered by hand
  const paper = (over) => billHtml({ record: billForm('PAPER', over) }, 't', CID, { source: billForm('PAPER').source_id }).body;
  const TOOK = { id: BOOKING.OUT, booking: true, ref: 'T-0001', number: 'Synthetic paper', day: '2026-07-06', currency: 'CAD', total: '113.00' };
  const takes = paper({ takes: TOOK }).match(/<p class="notice" id="bill-takes">[^]*?<\/p>/)[0];
  has(plain(takes), 'This purchase was entered by hand. With the paper it becomes one bill: T-0001 · Synthetic paper · 2026-07-06 · CAD 113.00');
  assert.deepEqual(here(takes), [{ id: BOOKING.OUT }]);
  has(plain(paper({ state: 'WAIT', why: 'JOIN', candidates: [TOOK] })), 'A transaction that was entered by hand looks like this paper. Is it the same purchase? Then both become one.', 'It is this one');
});

test('every text of the pages, the answers and the messages of the database has its Chinese text, and every drawing exists', () => {
  const abroad = { figures: { currency: 'USD', amount: '113.00', cad: '154.81', rate: '1.37', source: 'STATEMENT', cost_hst: '13.00', paper: 'MISSING' } };
  const fits = [{ line: LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP', amount: '113.00', account: CHEQUING }];
  const bills = [{ id: id(101), number: 'SM-1007', customer: MAPLE, day: '2026-06-20' }];
  const items = [{ kind: 'ASSET', name: 'Synthetic laptop', class: '50', in_service: '2026-07-02' }, { kind: 'DEFERRAL', name: 'Synthetic cover', from: '2026-07-01', to: '2027-06-30' }];
  const history = ['The purpose of the bank line is known.', 'The entry was changed.', 'The invoice arrived.', 'There is no invoice.', 'The step was undone.', 'The bank line pays an invoice.', 'This line stands twice on the statements.', 'Found on the bank statement.', 'The mark No invoice ended.'].map((reason, i) => ({ version_no: 9 - i, state: i ? 'POSTED' : 'VOID', day: '2026-07-06', says: 'Synthetic paper', total: '113.00', reason, origin: 'PROGRAM', at: '2026-07-10T15:00:00Z' }));
  const pages = [...FORMS.map((k) => fresh(k)), ...FORMS.map((k) => fresh(k, { may: false, own_books: false })), ...['OUT', 'IN', 'MOVE', 'PRIVATE', 'JOURNAL', 'SPLIT'].map((k) => change(k)), fresh('OUT', { ...abroad, fits, bills }), fresh('IN', { bills, proposed: 'PARTY' }), fresh('LINE', { proposed: 'AI' }), fresh('JOURNAL', { fits, difference: '0.00' }), fresh('JOURNAL', { higher: 'CREDIT' }),
    fresh('OUT', { choices: { files: [] }, gst: { registered: false } }), fresh('MOVE', { line: PROOF.SHOP, fixed: ['day', 'account', 'to', 'amount', 'to_amount'] }), page({ record: formAnswer('OUT', { copy: 'T-0001' }) }, { copy: '33' }).body,
    ...['OUT', 'IN', 'MOVE', 'PRIVATE', 'JOURNAL', 'SPLIT'].flatMap((k) => [shown(k), shown(k, { closed: true }), shown(k, { proofs: [PROOF.SHOP], doubles: [{ ...PROOF.CARD, again: true }], booking: { proved: true } }, { may: false }), shown(k, { proofs: [PROOF.CARD], booking: { proved: true, origin: 'BANK' } })]), shown('OUT', { items, history, fits, booking: { cad: '1.00', rate: '1.37', cost_hst: '1.00', person: 'The owner' } }), shown('VOID'), shown('ABROAD'), shown('SHOP', { line: LINE.MARKED, marked: true }),
    shown('SHOP', WAITING), shown('SHOP', WAITING, { may: false }), shown('SHOP', { ...WAITING, proofs: [{ ...PROOF.SHOP, incoming: true }] }), shown('OUT', {}, {}, { typed: { form: 'void', values: { reason: [''] }, faults: [{ field: 'reason', says: REVIEWED }] } }), ...['BILL', 'SALE', 'PAYMENT'].flatMap((what) => ['INCOME', 'EXPENSE'].map((side) => shown('BILL', { owner: { what, side, kind: side === 'INCOME' ? 'INVOICE' : 'CREDIT_NOTE', id: id(101) }, links: [{ no: 36, kind: 'PAYMENT', day: '2026-07-05', says: 'Synthetic', amount: '1.00' }] }))),
    list(), list([rowOf('VOID')], { count: 130, all: 130 }, { state: 'void', from: 50 }), list([], { all: 0 }), list([], { all: 9 }), list([], { all: 9 }, { q: 'x' }), list([], { all: 9, own_books: false }), list(undefined, { account: { id: id(51), name: OFFICE }, sums: { debit: '1.00', credit: '1.00' } }, { account: id(51) }), many(), many([rowOf('SHOP', { proposal: { ...rowOf('KNOWN').proposal, by: 'PARTY' } }), rowOf('KNOWN', { proposal: { ...rowOf('KNOWN').proposal, by: 'AI' } })]), many(undefined, {}, { may: false })];
  for (const kind of ['INVOICE', 'BILL', 'PAYMENT', 'CREDIT_NOTE', 'REFUND', 'WRITE_OFF', 'EXCHANGE', 'CLARIFY', 'PAYROLL', 'COST', 'INCOME', 'TRANSFER', 'OPENING', 'JOURNAL']) pages.push(shown('BILL', { kind }));
  for (const paper of ['THERE', 'ADDED', 'MISSING', 'NONE']) pages.push(shown('OUT', { paper }));
  for (const html of pages) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(html), 'a button without its drawing');
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of new Set(entryLabels())) chinese(t);
  // the sentences of the database (banking/sql/post_run.sql), each beside its field
  for (const t of ['Choose the account of the money.', 'Choose an account.', 'This account is kept by the invoices and bills. Record a payment instead.', 'Choose the account that the money is for.', 'Use "Moved between accounts" for money between own accounts.', 'Choose another account. The retained earnings follow from the years before.', 'At most 20 files.', 'Choose a file of the list.', 'A list is expected.', 'Add at least one part.', 'At most 50 parts.',
    'The parts add up to 90.00, the line is 100.00.', 'The parts add up to 90.00, the amount is 100.00.', 'Enter the amount. Only one part can take the rest.', 'Enter an amount, for example 120.00.', 'A part cannot be 0.00.', 'Nothing is left for this part.', 'The other parts are 9.00 above the amount.', 'Enter the first and the last day.', 'The last day is before the first day.', 'At most ten years.', 'Only a cost can be spread over months.', 'Only income can be spread over months.',
    'Only an amount above 0.00 can be spread over months.', 'Enter the class as a number, for example 50 or 14.1.', 'Enter the class, for example 50 for computers.', 'Enter the first day of use.', 'Enter the amount of the GST/HST.', 'The GST/HST is part of the amount and must be lower.', 'Enter at least two lines.', 'At most 200 lines.', 'Debit is 0.10 higher than credit.', 'Credit is 0.10 higher than debit.', 'Enter a debit or a credit, not both.', 'Enter a debit or a credit.',
    'This account is kept in Canadian dollars.', 'This account is kept in USD. Enter the amount in USD with its rate.', 'Choose the currency of this amount.', 'Enter the amount in USD.', 'Enter the rate and where it comes from.', 'At this rate it is 137.00 in Canadian dollars.', 'Enter what the entry is for.', 'Choose who paid.', 'Choose the person who paid.', 'Choose a supplier or customer of the list.', 'Choose two different accounts.', 'The two bank lines have different amounts.', 'Enter the amount that arrived, in USD.',
    'These two amounts give no rate. Check them.', 'Enter an amount above 0.00.', 'Enter an amount from 0.00 to 999,999,999.99.', 'An amount in CAD has at most 2 decimals.', 'This amount is too small for the books.', 'Enter the day.', 'There is no rate for this day. Enter one with its source.', 'A line that a bank statement shows cannot be changed.', 'The return of 2026 was filed. Enter the reason for the change, at least 3 characters.', REVIEWED, 'Enter the reason, at least 3 characters.',
    'Nothing was done: the two statements do not overlap, so these are two payments.', 'Nothing was saved: this amount is recorded already. Open it and take the bank line there, or mark that this is other money.', 'Nothing was changed: mark at least one transaction.', `Nothing was changed: ${REVIEWED}`, '58 transactions are changed. 2 were not changed; the reason stands beside each.', 'Not changed: T-0006 has several parts. Change it on its own page.', '1 bank line waits for the purpose', '1 bank line waits for the purpose.', '2 bank lines wait for the purpose', '2 bank lines wait for the purpose.']) chinese(t);
  assert.deepEqual(['edit', 'no', 'file', 'save', 'refresh', 'back', 'link', 'search', 'yes', 'reset', 'confirm', 'copy'].filter((n) => !icon(n)), []);
  assert.ok([COMPUTERS, LOAN].every((n) => fresh('OUT').includes(n)));
});
