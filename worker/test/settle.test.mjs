// Next version, step 7, blocks 7.3 and 7.4: payments of customers and to suppliers, credits, refunds, write-offs, the bank lines that wait, receipts and statements of account
// (settle_view.js, paper_view.js, bookkeeping_view.js, store_write.js; R-258 to R-262; criteria 16.33 to 16.42 and 16.47 as far as a page has a part in them). What each page shows, what each
// button sends, and what is said after a refusal. The rules and the figures of the database have their tests in tests/test_settle_papers.py; the script of the
// form is tried in a real browser in tests/test_step7_browser.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { accountHtml, settleHtml, settleLabels, settleLink, settleLive, settlePost, settleQuery, settleReads, settleRefusal, settleTitle } from '../src/settle_view.js';
import { bookkeepingHtml, linesPost } from '../src/bookkeeping_view.js';
import { gstHtml } from '../src/gst_view.js';
import { saleHtml } from '../src/sale_view.js';
import { tradeHtml } from '../src/trade_view.js';
import { salePage } from '../src/store_write.js';
import { PAID_STEPS, SETTLE_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { SAYS, checkField, formScript } from '../src/form_script.js';
import { bindSettle } from '../src/settle_script.js';
import { icon } from '../src/look.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, formAnswer as tradeForm, id, listAnswer as tradeList, recordOf as tradeRecord } from './trade_world.mjs';
import { listAnswer as saleList, rowOf as saleRow, shownAnswer as saleShown } from './sale_world.mjs';
import { MAPLE } from './bill_world.mjs';
import { BILLS, BIRCH, FIELDS, LINE, OFFER, OPEN, PAID_FIELDS, PDF, PROVED, SM, accountPaper, changeAnswer, customerAnswer, emptyAnswer, formAnswer, linesAnswer, listAnswer, paidChange, paidEmpty, paidForm, paidLines, paidList, paidOf, paidShown, receiptOf, rowOf, shownAnswer, statementAnswer, supplierAnswer, waitOf } from './settle_world.mjs';

const KIND = { payment: 'PAYMENT', credit: 'CREDIT_USE', refund: 'REFUND', writeoff: 'WRITE_OFF' };
const BASE = `/app/c/${CID}`;
const address = (s) => new URL(`https://tfai.test${BASE}/payments${s}`);
const q = (s) => settleQuery(address(s));
const reads = (s) => settleReads(address(s));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/payments/${action}"[^>]*>[^]*?</form>`))?.[0];
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/payments\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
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
const page = (got, query, opts = {}) => settleHtml(got, 't', CID, query, opts);
const fresh = (kind, answer = formAnswer(KIND[kind]), query = {}, opts = {}) => page({ record: answer }, { fresh: kind, ...query }, opts);
const change = (kind, row = {}, over = {}, opts = {}) => page({ record: changeAnswer(KIND[kind], row, over) }, { id: rowOf(KIND[kind]).id, edit: true }, opts);
const list = (rows, over = {}, query = {}) => page({ settle: listAnswer(rows, over) }, query).body;
const shown = (kind, row = {}, over = {}, opts = {}) => page({ settle: listAnswer([rowOf(KIND[kind], row)]), record: shownAnswer(KIND[kind], row, over) }, { id: rowOf(KIND[kind]).id }, opts).body;
const waits = (rows, over = {}, query = {}) => page({ settle: linesAnswer(rows, over) }, { lines: true, ...query }).body;
const statement = (view, over = {}, query = {}) => page({ statement: statementAnswer(view, over) }, { statement: true, customer: id(1), as: view === 'PERIOD' ? 'period' : 'open', ...query });
const FORMS = Object.keys(KIND);
// the pages of the payments to suppliers: the same functions with side EXPENSE
const PAYS = ['payment', 'credit', 'refund'];
const paidIn = (html, action) => html.match(new RegExp(`<form method="post" action="/app/paid/${action}"[^>]*>[^]*?</form>`))?.[0];
const paidActions = (html) => [...html.matchAll(/<form method="post" action="\/app\/paid\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();
const outgo = (k) => ({ ...k, side: 'EXPENSE' });
const freshOut = (kind, answer = paidForm(KIND[kind]), query = {}, opts = {}) => page({ record: answer }, { side: 'EXPENSE', fresh: kind, ...query }, opts);
const changeOut = (kind, row = {}, over = {}, opts = {}) => page({ record: paidChange(KIND[kind], row, over) }, { id: paidOf(KIND[kind]).id, edit: true }, opts);
const listOut = (rows, over = {}, query = {}) => page({ settle: paidList(rows, over) }, { side: 'EXPENSE', ...query }).body;
const shownOut = (kind, row = {}, over = {}, opts = {}) => page({ settle: paidList([paidOf(KIND[kind], row)]), record: paidShown(KIND[kind], row, over) }, { side: 'EXPENSE', id: paidOf(KIND[kind]).id }, opts).body;
const waitsOut = (rows, over = {}) => page({ settle: paidLines(rows, over) }, { side: 'EXPENSE', lines: true }).body;
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };

test('the address names one page and nothing else, and every link of the pages leads back to it', () => {
  assert.deepEqual(q(''), {});
  assert.deepEqual(q('?new=constructor&id=x&state=nothing&from=0&q=%20&statement=1'), {}, 'what is not known is left out');
  const known = [`?id=${id(80)}&edit=1&state=unproved&q=ab&from=50`, `?new=refund&note=${id(39)}`, `?new=payment&customer=${id(1)}&invoice=${id(31)}&line=${id(90)}`, '?show=lines&q=ab&from=50', `?statement=1&customer=${id(1)}&as=period&currency=USD&first=2026-06-01&last=2026-07-10`, `?state=void&customer=${id(1)}`];
  assert.deepEqual(known.map(q), [{ id: id(80), edit: true, state: 'unproved', q: 'ab', from: 50 }, { fresh: 'refund', note: id(39) }, { fresh: 'payment', customer: id(1), invoice: id(31), line: id(90) }, { lines: true, q: 'ab', from: 50 },
    { statement: true, customer: id(1), as: 'period', currency: 'USD', first: '2026-06-01', last: '2026-07-10' }, { customer: id(1), state: 'void' }]);
  for (const s of known) assert.deepEqual(settleQuery(new URL(settleLink(`https://tfai.test${BASE}`, q(s)))), q(s), s);
  assert.deepEqual([{ fresh: 'payment' }, { fresh: 'credit' }, { fresh: 'refund' }, { fresh: 'writeoff' }, { statement: true }, { lines: true }, {}].map(settleTitle), ['Record a payment', 'Use the credit of a customer', 'Record a refund', 'Write off an invoice', 'Statement of account', 'Bank lines that wait', 'Payments received']);
});

test('each page asks the database for what it shows, with parameters that the tools know', () => {
  assert.deepEqual(reads(''), [['settle', 'settle_list', {}]]);
  assert.deepEqual(reads(`?state=credit_use&customer=${id(1)}&q=ab&from=50`), [['settle', 'settle_list', { state: 'CREDIT_USE', customer: id(1), q: 'ab', offset: 50 }]]);
  assert.deepEqual(reads(`?id=${id(80)}`), [['settle', 'settle_list', {}], ['record', 'settle_list', { id: id(80) }]]);
  assert.deepEqual(reads(`?id=${id(80)}&edit=1`), [['record', 'settle_list', { view: 'FORM', id: id(80) }]], 'a form needs the whole width: no list is read for it');
  assert.deepEqual(reads(`?new=payment&line=${id(90)}&invoice=${id(31)}`), [['record', 'settle_list', { view: 'FORM', kind: 'PAYMENT', invoice: id(31), line: id(90) }]]);
  assert.deepEqual(reads(`?new=refund&note=${id(39)}`), [['record', 'settle_list', { view: 'FORM', kind: 'REFUND', credit_note: id(39) }]]);
  assert.deepEqual(reads('?show=lines&q=ab'), [['settle', 'settle_list', { view: 'LINES', q: 'ab' }]]);
  assert.deepEqual(reads(`?statement=1&customer=${id(1)}&first=2026-06-01`), [['statement', 'customer_statement', { customer: id(1), view: 'OPEN' }]], 'the open invoices are those of today');
  assert.deepEqual(reads(`?statement=1&customer=${id(1)}&as=period&first=2026-06-01&last=2026-07-10`), [['statement', 'customer_statement', { customer: id(1), view: 'PERIOD', from: '2026-06-01', to: '2026-07-10' }]]);
  for (const s of ['', `?state=void&customer=${id(1)}&q=ab&from=50`, `?new=payment&customer=${id(1)}&line=${id(90)}&invoice=${id(31)}`, `?new=refund&note=${id(39)}`, `?statement=1&customer=${id(1)}&as=period&currency=CAD&first=2026-06-01&last=2026-07-10`]) for (const [, tool, p] of reads(s)) {
    const c = contract(tool);
    assert.ok(c['x-read-only'] && Object.keys(p).every((k) => k in c.properties), `${tool} ${Object.keys(p)}`);
  }
});

test('the press sends exactly what the form shows: value, invoices and the number of the form (R-258)', async () => {
  const known = contract('settle_do').properties;
  const expected = {
    payment: { ...FIELDS.PAYMENT, difference: null, deposit: null, shares: [{ invoice: id(31), amount: '400.00' }, { invoice: id(32), amount: '200.00' }] },
    credit: { ...FIELDS.CREDIT_USE, note: null, shares: [{ invoice: id(32), amount: '35.00' }] },
    refund: { ...FIELDS.REFUND, note: null }, writeoff: FIELDS.WRITE_OFF };
  const said = { payment: 'The payment is recorded.', credit: 'The credit is used.', refund: 'The refund is recorded.', writeoff: 'The invoice is written off.' };
  for (const kind of FORMS) {
    const { status, body } = fresh(kind);
    const form = sent(formOf(body, `${kind}/record`));
    const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf(KIND[kind]) });
    const r = await settlePost(kind, 'record', form, CID, k);
    assert.deepEqual([status, k.calls.length, k.calls[0][0]], [200, 1, 'settle_do']);
    const { values, new_id: number, ...rest } = k.calls[0][1];
    assert.deepEqual(rest, { company_id: CID, action: 'RECORD', kind: KIND[kind], ...(kind === 'writeoff' ? { seen: 'CAD 565.00' } : {}) });
    assert.deepEqual(values, expected[kind], kind);
    assert.match(number, /^[0-9a-f-]{36}$/);
    assert.ok(Object.keys(k.calls[0][1]).every((p) => p in known));
    assert.deepEqual([r.ok, r.text, r.view], [true, said[kind], `?id=${rowOf(KIND[kind]).id}`]);
  }
});

test('a second press changes nothing and says who recorded it, also when the name is not known', async () => {
  const form = sent(formOf(fresh('payment').body, 'payment/record'));
  const twice = (over) => settlePost('payment', 'record', form, CID, recorder({ ok: true, outcome: 'UNCHANGED', record: rowOf('PAYMENT'), at: '2026-07-10T15:00:00Z', ...over }));
  assert.match((await twice({ by: 'Synthetic Owner' })).text, /^This was done already, by Synthetic Owner at 2026-07-10 [0-9:]{5}\.$/);
  assert.match((await twice({})).text, /^This was done already at 2026-07-10 [0-9:]{5}\.$/);
});

test('the oldest invoice is proposed first, every share can be changed, and what is open stands beside it (16.33)', async () => {
  const html = formOf(fresh('payment').body, 'payment/record');
  const shares = html.match(/<ul class="shares">[^]*?<\/ul>/)[0];
  assert.deepEqual([...shares.matchAll(/<li class="share">/g)].length, 2);
  has(plain(shares), 'Syn-Y26-0001', '2026-05-01 Due 2026-05-31', 'Open amount CAD 400.00', 'Syn-Y26-0002', 'Open amount CAD 300.00');
  assert.deepEqual([...shares.matchAll(/<input type="text"[^>]* value="([^"]*)"/g)].map((m) => m[1]), ['400.00', '200.00']);
  assert.ok(!/<input type="text"[^>]*(readonly|disabled)/.test(shares));
  has(plain(html), 'Amount received CAD 600.00');
  // as the database proposed them, the shares are asked for anew when the figures are counted anew; one that a person typed is sent as typed
  const k = recorder(formAnswer('PAYMENT'));
  const r = await settlePost('payment', 'check', sent(html), CID, k);
  assert.deepEqual(k.calls, [['settle_list', { company_id: CID, view: 'FORM', kind: 'PAYMENT', customer: id(1), values: { ...FIELDS.PAYMENT, difference: null, deposit: null } }]]);
  assert.deepEqual([r.ok, r.text, r.view], [true, 'The figures are counted anew. Nothing is saved yet.', '?new=payment']);
  await settlePost('payment', 'check', withValues(sent(html), { [`share.${id(32)}`]: '150.00' }), CID, k);
  assert.deepEqual(k.calls[1][1].values.shares, [{ invoice: id(31), amount: '400.00' }, { invoice: id(32), amount: '150.00' }]);
});

test('another customer, amount or account: the invoices are filled in anew and looked at before anything is saved', async () => {
  const html = formOf(fresh('payment', formAnswer('PAYMENT'), { invoice: id(31) }).body, 'payment/record');
  for (const other of [{ customer: id(2) }, { amount: '650.00' }, { account: id(72) }]) {
    const k = recorder(formAnswer('PAYMENT', { values: { ...FIELDS.PAYMENT, ...other } }));
    const r = await settlePost('payment', 'record', withValues(sent(html), other), CID, k);
    assert.deepEqual([r.ok, r.text, k.calls.map((c) => c[0])], [false, 'Nothing was saved yet: the invoices were filled in anew. Look at them and press again.', ['settle_list']]);
    const p = k.calls[0][1];
    assert.ok(!p.values.shares && (other.customer ? p.customer === id(2) && !p.invoice && !('deposit' in p.values) : p.invoice === id(31)), JSON.stringify(p));
    const next = sent(formOf(fresh('payment', r.typed.answer, {}, { typed: r.typed }).body, 'payment/record'));
    assert.equal(next.get('new_id'), sent(html).get('new_id'), 'the same form keeps its number');
    const again = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT') });
    await settlePost('payment', 'record', next, CID, again);
    assert.deepEqual(again.calls.map((c) => c[0]), ['settle_do'], 'the second press records');
  }
  // a share of the person's own stays, also with another amount: the database says whether they fit
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT') });
  await settlePost('payment', 'record', withValues(sent(html), { amount: '650.00', [`share.${id(32)}`]: '250.00' }), CID, k);
  assert.deepEqual(k.calls.map((c) => c[0]), ['settle_do']);
});

test('while a person types, the same form comes back with its figures; nothing is stored', async () => {
  const form = sent(formOf(fresh('payment').body, 'payment/record'));
  const k = recorder(formAnswer('PAYMENT', { figures: { currency: 'CAD', amount: '735.00', rest: '35.00' }, faults: [{ field: 'account', rule: 'F-498', says: 'Choose the account of the money.' }], values: { ...FIELDS.PAYMENT, account: '' } }));
  const r = await settleLive('payment', form, CID, 't', k);
  assert.deepEqual([r.ok, k.calls.map((c) => [c[0], c[1].view])], [true, [['settle_list', 'FORM']]]);
  assert.match(r.html, /^<form method="post" action="\/app\/payments\/payment\/record"[^>]* data-settle/);
  assert.equal(sent(r.html).get('new_id'), form.get('new_id'));
  has(plain(r.html), 'Amount received CAD 735.00', 'Stays as credit of the customer CAD 35.00');
  assert.ok(!r.html.includes('Choose the account of the money.'), 'an empty field is asked for at the press, not while a person types');
  assert.deepEqual(await settleLive('payment', form, CID, 't', recorder({ ok: false, code: 'E-COMPANY-FROZEN' })), { ok: false, html: '' });
  assert.equal(await settleLive('constructor', form, CID, 't', k), null);
  assert.equal(await settlePost('constructor', 'record', form, CID, k), null);
  assert.equal(await settlePost('writeoff', 'change', form, CID, k), null, 'a write-off is not changed');
  // the script goes to the browser as text: it needs nothing from another file
  new Function(`return () => { ${formScript()} }`);
  assert.ok(formScript().includes(bindSettle.toString()) && !/\bimport\b|https?:/.test(bindSettle.toString()));
});

test('money above the invoices stays as credit; without an open invoice it is a deposit (16.34)', async () => {
  const over = fresh('payment', formAnswer('PAYMENT', { figures: { currency: 'CAD', amount: '600.00', rest: '35.00' } })).body;
  has(plain(over), 'Stays as credit of the customer CAD 35.00');
  const none = plain(fresh('payment', formAnswer('PAYMENT', { invoices: [], proposed: false })).body);
  has(none, 'This customer has no open invoice. The money stays as credit and is offered with the next invoice.');
  assert.ok(!none.includes('Paid in advance:'));
  const ahead = formOf(fresh('payment', formAnswer('PAYMENT', { values: { ...FIELDS.PAYMENT, deposit: 'YES' }, proposed: false, invoices: OPEN.map(({ share, ...i }) => i) })).body, 'payment/record');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT') });
  await settlePost('payment', 'record', sent(ahead), CID, k);
  assert.deepEqual([k.calls[0][1].values.deposit, k.calls[0][1].values.shares], ['YES', []]);
});

test('two invoices of the same amount: the page asks which one, and fills in none (16.36)', () => {
  const two = OPEN.map(({ share, ...i }) => ({ ...i, total: '113.00', left: '113.00' }));
  const html = formOf(fresh('payment', formAnswer('PAYMENT', { ask: 'WHICH', proposed: false, invoices: two })).body, 'payment/record');
  has(plain(html), 'Several open invoices have this amount. Choose which one is paid.');
  assert.deepEqual([...sent(html).entries()].filter(([k]) => k.startsWith('share.')).map(([, v]) => v), ['', '']);
});

test('less than the invoice: a fee of the bank, or a part payment; the person says which (16.37)', async () => {
  const ask = (difference, figures = {}) => fresh('payment', formAnswer('PAYMENT', { ask: 'DIFFERENCE', values: { ...FIELDS.PAYMENT, amount: '1115.00', ...(difference ? { difference } : {}) }, invoices: [{ ...OPEN[0], total: '1,130.00', left: '1,130.00', share: '1130.00' }], figures: { currency: 'CAD', amount: '1,115.00', over: '15.00', ...figures } })).body;
  has(plain(ask()), 'What is the difference?', 'Not covered by the payment: CAD 15.00', 'The bank kept it as a fee', 'It is not paid yet');
  assert.equal(sent(ask()).get('difference'), null, 'nothing is chosen for the person');
  has(plain(ask('FEE', { fee: '15.00' })), 'Bank fee CAD 15.00');
  for (const v of ['FEE', 'OPEN']) {
    const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT') });
    await settlePost('payment', 'record', sent(formOf(ask(v), 'payment/record')), CID, k);
    assert.equal(k.calls[0][1].values.difference, v);
  }
});

test('the same money twice: the hand payment is proved by its bank line, or the person says that it is other money (16.35)', async () => {
  const line = { ...LINE, account: 'Chequing', amount: '600.00', currency: 'CAD', incoming: true };
  const html = fresh('payment', formAnswer('PAYMENT', { line, offers: [OFFER.PAYMENT] }), { line: id(90) }).body;
  has(plain(html), 'Bank line', 'SYNTHETIC E-TRANSFER <7>', 'This amount is recorded already and waits for its proof by the bank. Is it the same money?', 'This is it 0001 · 2026-07-05');
  const form = formOf(html, 'payment/record');
  assert.ok(!/name="(day|amount|account)"/.test(form), 'day, account and amount are those of the bank');
  assert.match(form, new RegExp(`<button class="quiet" name="prove" value="${id(80)}" formaction="/app/payments/payment/prove"`));
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT', PROVED) });
  const r = await settlePost('payment', 'prove', withValues(sent(form), { prove: id(80) }), CID, k);
  assert.deepEqual(k.calls, [['settle_do', { company_id: CID, action: 'PROVE', id: id(80), line: id(90) }]]);
  assert.deepEqual([r.ok, r.text, r.view], [true, 'The bank statement now proves it.', `?id=${id(80)}`]);
  await settlePost('payment', 'record', withValues(sent(form), { separate: 'YES' }), CID, k);
  assert.deepEqual([k.calls[1][1].separate, k.calls[1][1].line, k.calls[1][1].values.amount], ['YES', id(90), undefined]);
  // by hand, while the bank line stands there already
  const hand = fresh('payment', formAnswer('PAYMENT', { fits: [{ line: id(90), day: '2026-07-06', says: LINE.says, amount: 'CAD 600.00' }] })).body;
  has(plain(hand), 'The bank statement shows this amount already.', 'Take this bank line 2026-07-06 · CAD 600.00');
  assert.ok(links(hand).includes(`${BASE}/payments?new=payment&line=${id(90)}`));
  // refused, because nobody has answered: the tick is there, and what was typed stays
  const no = recorder({ ok: false, code: 'E-SETTLE-LINE', reason: 'FITS', items: [] }, formAnswer('PAYMENT', { fits: [{ line: id(90), day: '2026-07-06', says: 'SYN', amount: 'CAD 600.00' }] }));
  const back_ = await settlePost('payment', 'record', sent(formOf(fresh('payment').body, 'payment/record')), CID, no);
  assert.deepEqual([back_.ok, back_.text], [false, 'Nothing was saved: the bank statement shows this amount already. Use its line below, or mark that this is another one.']);
  has(fresh('payment', back_.typed.answer, {}, { typed: back_.typed }).body, 'name="separate" value="YES"');
});

test('a wrong field has its message beside it and keeps what was typed; before the press an empty one is not wrong', async () => {
  const start = fresh('payment', emptyAnswer('PAYMENT')).body;
  assert.ok(!/class="msg"|aria-invalid/.test(start), 'an empty form shows no error');
  has(plain(start), 'The figures stand here as soon as customer and amount are there.', 'This records money that has arrived. It moves no money.');
  const faults = [{ field: 'amount', rule: 'F-497', says: 'Enter an amount above 0.00.' }, { field: `share.${id(31)}`, rule: 'F-497', says: 'Only 400.00 is open.' }, { field: 'account', rule: 'F-498', says: 'Choose the account of the money.' }];
  const typed = { ...FIELDS.PAYMENT, amount: '0', account: '' };
  const k = recorder({ ok: false, code: 'E-FIELDS', faults }, formAnswer('PAYMENT', { values: typed, faults, proposed: false, invoices: [{ ...OPEN[0], share: '450.00' }, OPEN[1]] }));
  const r = await settlePost('payment', 'record', withValues(sent(formOf(fresh('payment').body, 'payment/record')), { [`share.${id(31)}`]: '450.00', amount: '0', account: '' }), CID, k);
  assert.deepEqual([r.ok, r.text, r.view, k.calls.map((c) => c[0])], [false, 'Nothing was saved: some fields need a correction; the reason stands beside each.', '?new=payment', ['settle_do', 'settle_list']]);
  const html = fresh('payment', r.typed.answer, {}, { typed: r.typed }).body;
  for (const f of faults) assert.match(html, new RegExp(`<span class="msg" id="m-${f.field.replaceAll('.', '\\.')}">${f.says}</span>`));
  assert.match(html, new RegExp(`name="share\\.${id(31)}"[^>]* value="450\\.00" aria-invalid="true" aria-describedby="m-share\\.${id(31)}"`));
  assert.match(html, /name="amount"[^>]* value="0"/);
  // the database filled the empty shares itself: they are looked at first
  const filled = await settlePost('payment', 'record', withValues(sent(formOf(fresh('payment').body, 'payment/record')), { [`share.${id(31)}`]: '', [`share.${id(32)}`]: '' }), CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'shares', says: 'x' }] }, formAnswer('PAYMENT')));
  assert.match(filled.text, /^Nothing was saved yet: the invoices were filled in anew\./);
  // the same checks while a person types
  assert.deepEqual(['0', '0.00', '', '-5', 'ten', '1,250.00', '0.01'].map((v) => checkField('AMOUNT:above', v, SAYS)), ['Enter an amount above 0.00.', 'Enter an amount above 0.00.', 'Enter an amount above 0.00.', 'Enter an amount from 0.00 to 999,999,999.99.', 'Enter an amount from 0.00 to 999,999,999.99.', '', '']);
  assert.deepEqual([['NEED:day', ''], ['NEED:account', ''], ['NEED:why', ''], ['NEED:why', 'Synthetic'], ['NEED:customer', '']].map(([c, v]) => checkField(c, v, SAYS)), ['Enter the day.', 'Choose the account of the money.', 'Enter the reason, at least 3 characters.', '', 'Choose a customer.']);
});

test('a change needs its reason and the version that the person saw; what the bank proves is not typed (16.38)', async () => {
  const hand = change('payment', { version_no: 4 });
  const form = sent(formOf(hand.body, 'payment/change'));
  has(plain(hand.body), 'Change the payment 0001', 'Why it is changed');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PAYMENT') });
  const r = await settlePost('payment', 'change', withValues(form, { reason: 'Synthetic reason' }), CID, k);
  assert.deepEqual(k.calls, [['settle_do', { company_id: CID, action: 'CHANGE', id: id(80), version_no: 4, reason: 'Synthetic reason', values: { ...FIELDS.PAYMENT, difference: null, deposit: null, shares: [{ invoice: id(31), amount: '400.00' }, { invoice: id(32), amount: '200.00' }] } }]]);
  assert.deepEqual([r.ok, r.text], [true, 'The change is saved.']);
  assert.equal((await settlePost('payment', 'change', form, CID, recorder({ ok: true, outcome: 'UNCHANGED', record: rowOf('PAYMENT') }))).text, 'Nothing was changed.');
  const proved = change('payment', PROVED).body;
  has(plain(proved), 'Proved by the bank', 'Day, account and amount are those of the bank statement. They stay as they are.', 'SYNTHETIC E-TRANSFER <7>');
  assert.ok(!/name="(day|amount|account)"/.test(formOf(proved, 'payment/change')));
  // without a reason: the message stands at the reason, and the shares stay as they were typed
  const missing = await settlePost('payment', 'change', withValues(sent(formOf(proved, 'payment/change')), { reason: '' }), CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'reason', says: 'Enter the reason, at least 3 characters.' }] }, changeAnswer('PAYMENT', PROVED)));
  assert.equal(missing.view, `?id=${id(80)}&edit=1`);
  assert.match(change('payment', PROVED, {}, { typed: missing.typed }).body, /name="reason"[^>]* aria-invalid="true"[^]*?id="m-reason">Enter the reason, at least 3 characters\./);
  const late = await settlePost('payment', 'change', form, CID, recorder({ ok: false, code: 'E-STATE-TRANSITION', version_no: 5 }, changeAnswer('PAYMENT', { version_no: 5 })));
  assert.equal(late.text, 'Nothing was saved: it was changed in the meantime. What you typed is kept; look at it and save again.');
  assert.equal((await settlePost('payment', 'change', form, CID, recorder({ ok: false, code: 'E-NOT-FOUND' }))).view, '');
});

test('one payment: its facts, the receipt, the mail and the steps that fit its state', () => {
  const html = shown('payment');
  has(plain(html), 'Payment received 0001 Not yet checked', `Customer ${BIRCH}`, 'Amount CAD 600.00', 'Payment method E-transfer', 'Syn-Y26-0001 CAD 400.00', 'Syn-Y26-0002 CAD 200.00', 'Entry in the books 12', 'Synthetic correction', 'Open the PDF', 'Write the mail with the receipt', 'Synthetic text of the receipt');
  assert.ok(!html.includes('Co <b>') && links(html).includes(`${BASE}/sales?kind=invoices&id=${id(31)}`) && links(html).includes(`${BASE}/payments?id=${id(80)}&edit=1`));
  assert.ok(links(html).some((x) => x.includes('mail.google.com') && x.includes('books%40synthetic.example')), 'the own mailbox opens; nothing is mailed from here');
  assert.deepEqual(actions(html), ['payment/void']);
  assert.deepEqual(actions(shown('payment', PROVED)), ['payment/back'], 'what the bank proves is not taken out; its line is set free');
  has(plain(shown('payment', PROVED)), 'Checked', 'Give it to another invoice', 'Bank line 2026-07-06 · SYNTHETIC E-TRANSFER <7>');
  assert.deepEqual(actions(shown('payment', { state: 'VOID' })), []);
  has(plain(shown('payment', { state: 'VOID' })), 'Taken out');
  const ready = { payment: [{ output: undefined }, ['payment/paper', 'payment/void'], 'Make the receipt'], credit: [{}, ['credit/void'], 'Credit used 0002'], refund: [{}, ['refund/void'], 'Credit note Syn-Y26-0009'], writeoff: [{}, ['writeoff/void'], 'GST/HST taken back CAD 65.00'] };
  for (const [kind, [over, steps, words]] of Object.entries(ready)) { const h = shown(kind, {}, over); assert.deepEqual(actions(h), steps, kind); has(plain(h), words); for (const s of steps) assert.ok(SETTLE_STEPS[kind].includes(s.split('/')[1])); }
  assert.ok(links(shown('writeoff')).includes(`${BASE}/payments?new=payment&invoice=${id(33)}`), 'paid after all (16.41)');
  has(plain(shown('payment', {}, { output: { state: 'FAILED' } })), 'The PDF could not be made.', 'Make the PDF again');
  has(plain(shown('payment', {}, { output: { state: 'REQUESTED' } })), 'The receipt is being made. The payment is recorded and stays.');
  has(plain(shown('payment', {}, { output: { state: 'REQUESTED' }, desk: 'E-OUTPUT-NO-AGENT' })), 'The receipt follows as soon as this is settled. The payment is recorded and stays.');
  const fits = shown('payment', {}, { fits: [{ line: id(90), day: '2026-07-06', says: 'SYN', amount: 'CAD 600.00' }] });
  assert.deepEqual([sent(formOf(fits, 'payment/prove')).get('id'), sent(formOf(fits, 'payment/prove')).get('line')], [id(80), id(90)]);
  has(plain(shown('payment', { currency: 'USD', amount: '100.00', cad: '137.00', rate: '1.3700', fee: '5.00', rest: '10.00', exchange: '-2.00', shares: [{ invoice: id(33), number: 'Syn-Y26-0003', amount: '95.00', back: true }], share_currency: 'USD', hst: '13.00', hst_day: '2026-07-05' })),
    'Value in CAD 137.00 (1.3700)', 'Bank fee USD 5.00', 'Stays as credit USD 10.00', 'Exchange difference CAD -2.00', 'Paid after the write-off', 'GST/HST owed again CAD 13.00', 'Counts on 2026-07-05');
});

test('take out, set free, prove, make the paper: each step sends its own values, and a refusal keeps what was typed (16.38)', async () => {
  const steps = [['payment', 'void', shown('payment'), 'It is taken out. What it had settled is open again.'], ['payment', 'back', shown('payment', PROVED), 'The bank line is free again. It stands under "To be clarified" until it is given to something else.'], ['writeoff', 'void', shown('writeoff'), 'It is taken out. What it had settled is open again.']];
  for (const [kind, action, html, text] of steps) {
    const k = recorder({ ok: true, outcome: 'RECORDED', record: rowOf(KIND[kind], { state: 'VOID' }) });
    const r = await settlePost(kind, action, withValues(sent(formOf(html, `${kind}/${action}`)), { reason: 'Synthetic reason' }), CID, k);
    assert.deepEqual(k.calls, [['settle_do', { company_id: CID, action: action.toUpperCase(), id: rowOf(KIND[kind]).id, version_no: action === 'back' ? 2 : 1, reason: 'Synthetic reason' }]]);
    assert.deepEqual([r.ok, r.text], [true, text]);
  }
  const k = recorder({ ok: true, outcome: 'UNCHANGED', id: id(80) });
  const paper = await settlePost('payment', 'paper', sent(formOf(shown('payment', {}, { output: undefined }), 'payment/paper')), CID, k);
  assert.deepEqual([k.calls[0][1], paper.text], [{ company_id: CID, action: 'PAPER', id: id(80) }, 'The PDF is being made again.']);
  const no = await settlePost('payment', 'void', withValues(sent(formOf(shown('payment'), 'payment/void')), { reason: 'Synthetic <x>' }), CID, recorder({ ok: false, code: 'E-SETTLE-CREDIT', day: '2026-07-08', left: 'CAD -35.00' }));
  assert.deepEqual([no.ok, no.text, no.view], [false, 'Nothing was done: the credit of the customer is used already. On 2026-07-08 it would be CAD -35.00.', `?id=${id(80)}`]);
  assert.match(shown('payment', {}, {}, { typed: no.typed }), /<details class="part" open>[^]*?name="reason"[^>]* value="Synthetic &lt;x&gt;"/);
  const why = await settlePost('payment', 'void', sent(formOf(shown('payment'), 'payment/void')), CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'reason', says: 'Enter the reason, at least 3 characters.' }] }));
  assert.match(shown('payment', {}, {}, { typed: why.typed }), /id="m-void-reason">Enter the reason, at least 3 characters\./);
});

test('every refusal of the program has its own sentence', () => {
  const sql = ['settle_run', 'settle_act'].map((f) => readFileSync(new URL(`../../banking/sql/${f}.sql`, import.meta.url), 'utf8')).join('\n');
  const codes = [...new Set([...sql.matchAll(/tfai_refuse\('(E-[A-Z-]+)'/g)].map((m) => m[1]))];
  assert.ok(codes.length >= 10, codes.join());
  const unknown = settleRefusal({ code: 'E-SYNTHETIC-UNKNOWN' });
  for (const code of codes) assert.notEqual(settleRefusal({ code }).replace(code, ''), unknown.replace('E-SYNTHETIC-UNKNOWN', ''), code);
  const reasons = ['GONE', 'USED', 'OTHER_SIDE', 'RECORDED', 'FITS', 'OTHER_LINE'].map((reason) => settleRefusal({ code: 'E-SETTLE-LINE', reason }));
  assert.equal(new Set(reasons).size, 6);
  assert.deepEqual([settleRefusal({ code: 'E-SETTLE-LATER', number: '1001' }), settleRefusal({ code: 'E-SETTLE-FILED', day: '2026-06-30' }), settleRefusal({ code: 'E-SETTLE-STATE', state: 'VOID' })],
    ['invoice 1001 has a later write-off or payment that builds on this. Take that out first', 'its GST/HST stands in the return that was filed up to 2026-06-30', 'it is taken out already']);
});

test('a refund lowers the credit of the customer, in the currency of that credit (16.39)', () => {
  const html = fresh('refund').body;
  has(plain(html), 'Record a refund', 'Credit note Syn-Y26-0009', 'Credit of the customer CAD 113.00', 'Paid back CAD 113.00', 'Account that the money left', 'It moves no money.');
  assert.ok(!html.includes('id="shares"'), 'a refund belongs to no invoice');
  const two = fresh('refund', formAnswer('REFUND', { ask: 'CREDIT', values: { ...FIELDS.REFUND, currency: 'USD', credit_note: undefined }, credits: [{ currency: 'CAD', amount: '113.00' }, { currency: 'USD', amount: '50.00' }], figures: { currency: 'CAD', amount: '68.00', credit: '50.00', credit_currency: 'USD', free: '50.00', exchange: '0.50' } })).body;
  has(plain(two), 'Credit that is paid back', 'Part of the credit in USD', 'Lowers the credit by USD 50.00', 'Exchange difference CAD 0.50');
  assert.equal(sent(formOf(two, 'refund/record')).get('currency'), 'USD');
  has(plain(fresh('refund', formAnswer('REFUND', { credits: [], figures: {} })).body), 'This customer has no credit.');
  has(plain(fresh('credit').body), 'Credit of the customer CAD 35.00', 'Used now CAD 35.00', 'Invoices that the credit pays');
});

test('a write-off asks the three questions of the CRA; without them the whole amount is a cost (16.41)', async () => {
  const html = fresh('writeoff').body;
  has(plain(html), 'Syn-Y26-0003', 'Open amount CAD 565.00', 'Was the GST/HST of this invoice reported in a GST/HST return and remitted?', "Is the customer at arm's length", 'Is this a bad debt that is written off in the books because it cannot be collected?', 'GST/HST that the company can get back: CAD 65.00', 'Written off CAD 565.00', 'Cost CAD 500.00', 'GST/HST taken back CAD 65.00', 'Counts on 2026-07-08');
  const start = fresh('writeoff', formAnswer('WRITE_OFF', { values: { invoice: id(33), day: '2026-07-10' }, ask: 'QUESTIONS', figures: { currency: 'CAD', amount: '565.00', possible: '65.00', cost: '565.00', gst_method: 'REGULAR', number: 'Syn-Y26-0003', invoice: id(33) } })).body;
  assert.deepEqual(['reported', 'arms_length', 'uncollectable'].map((k) => sent(start).get(k)), [null, null, null], 'no answer is given for the person');
  assert.ok(!plain(start).includes('GST/HST taken back'));
  const quick = plain(fresh('writeoff', formAnswer('WRITE_OFF', { figures: { currency: 'CAD', amount: '565.00', cost: '565.00', gst_method: 'QUICK', number: 'Syn-Y26-0003', invoice: id(33) } })).body);
  has(quick, 'The company uses the Quick Method.');
  assert.ok(!quick.includes('Was the GST/HST of this invoice'));
  // the open amount is another one by now: the press is refused, the page shows the new amount, and the next press carries it
  const k = recorder({ ok: false, code: 'E-SALE-CHANGED', next: 'CAD 465.00' }, formAnswer('WRITE_OFF', { figures: { currency: 'CAD', amount: '465.00', number: 'Syn-Y26-0003', invoice: id(33) } }));
  const r = await settlePost('writeoff', 'record', sent(formOf(html, 'writeoff/record')), CID, k);
  assert.deepEqual([r.text, r.view], ['Nothing was saved: the open amount is now CAD 465.00. Look at it and press again.', `?new=writeoff&invoice=${id(33)}`]);
  assert.equal(sent(formOf(fresh('writeoff', r.typed.answer, { invoice: id(33) }, { typed: r.typed }).body, 'writeoff/record')).get('seen'), 'CAD 465.00');
  const none = fresh('writeoff', emptyAnswer('WRITE_OFF')).body;
  assert.ok(!formOf(none, 'writeoff/record') && links(none).includes(`${BASE}/sales?kind=invoices&state=overdue`), 'a write-off begins at its invoice');
});

test('the list: the empty one, the sums, the states, the search, the pages, and a company that keeps its books elsewhere', () => {
  has(plain(list([])), 'No payment is recorded yet.', 'Record a payment');
  const all = FORMS.map((k) => rowOf(KIND[k]));
  const html = list(all);
  has(plain(html), `${BIRCH} CAD 600.00 Payment received 0001 2026-07-05 Syn-Y26-0001 , Syn-Y26-0002 Not yet checked`, '-CAD 113.00', 'Written off', 'Credit used 0002', 'Received in 30 days 600.00 CAD', 'Credit of customers 35.00 CAD', 'All Payments 1 Not yet checked 2 Credit used 1 Refunds 1 Written off 1');
  assert.ok(!html.includes('Co <b>') && !html.includes('role="search"') && !html.includes('state=void'), 'a state without a row has no tab');
  has(plain(list([rowOf('PAYMENT', { shares: [] })])), 'Paid in advance');
  has(plain(list([rowOf('PAYMENT', PROVED)])), 'Checked');
  has(plain(list(all, { sums: { received: '0.00', credit: '0.00', unproved: 0, lines: 1 } })), 'One confirmed bank line has no invoice yet. Look at them');
  has(plain(list(all, { sums: { received: '0.00', credit: '0.00', unproved: 0, lines: 3 } })), '3 confirmed bank lines have no invoice yet.');
  const long = list(all, { count: 120, all: 130 }, { from: 50, state: 'payment', q: 'ab' });
  has(plain(long), '51 to 54 of 120');
  assert.ok([`${BASE}/payments?state=payment&q=ab`, `${BASE}/payments?state=payment&q=ab&from=100`].every((x) => links(long).includes(x)), links(long).join(' '));
  assert.match(long, /<input type="hidden" name="state" value="payment">[^]*?<input type="search" name="q"[^>]* value="ab">/);
  has(plain(list([], { all: 9 }, { q: 'x' })), 'Nothing in this list fits your words.');
  has(plain(list([], { all: 9 }, { state: 'refund' })), 'Nothing is in this state.');
  has(plain(list(all, { customer: { id: id(1), name: BIRCH } }, { customer: id(1) })), `Shown for one customer: ${BIRCH} Show all customers`);
  has(plain(list([], { own_books: false })), 'The books of this company are kept in another program.');
  assert.match(formOf(fresh('payment', formAnswer('PAYMENT', { own_books: false })).body, 'payment/record'), /<div class="save"><button disabled>/);
  for (const [got, query] of [[{ settle: { ok: false, code: 'E-COMPANY-FROZEN' } }, {}], [{ settle: listAnswer([]), record: { ok: false, code: 'E-NOT-FOUND' } }, { id: id(1) }], [{ record: { ok: false, code: 'E-SETTLE-LINE', reason: 'USED' } }, { fresh: 'payment', line: id(90) }]]) assert.equal(page(got, query).status, 409);
});

test('the bank lines that wait: given to an invoice, proved, a refund, or put aside (16.35, 16.36)', async () => {
  has(plain(waits([])), 'No bank line waits.');
  const html = waits([waitOf({ offer: OFFER.INVOICE }), waitOf({ id: id(91), offer: OFFER.PAYMENT }), waitOf({ id: id(92), amount: '113.00', incoming: false, offer: OFFER.REFUND }), waitOf({ id: id(93), several: [OFFER.INVOICE, { ...OFFER.INVOICE, id: id(32), number: 'Syn-Y26-0002' }] }), waitOf({ id: id(94), booked: 21 })]);
  const items = html.match(/<li class="wait-line">[^]*?<\/li>/g);
  assert.equal(items.length, 5);
  has(plain(items[0]), 'SYNTHETIC E-TRANSFER <7> CAD 400.00 2026-07-06 Chequing', 'It pays this invoice', `Invoice Syn-Y26-0001 ${BIRCH}`);
  assert.ok(links(items[0]).includes(`${BASE}/payments?new=payment&invoice=${id(31)}&line=${id(90)}`));
  assert.deepEqual([...sent(formOf(items[1], 'payment/prove')).entries()].filter(([k]) => ['id', 'line'].includes(k)), [['id', id(80)], ['line', id(91)]]);
  has(plain(items[2]), '-CAD 113.00', 'Refund to a customer');
  assert.ok(formOf(items[2], 'refund/prove') && links(items[2]).includes(`${BASE}/payments?new=refund&line=${id(92)}`));
  has(plain(items[3]), 'Several fit. Choose the right one.', 'Syn-Y26-0001', 'Syn-Y26-0002');
  has(plain(items[4]), 'It stands under "To be clarified" in the books.');
  assert.deepEqual([actions(items[0]), actions(items[4])], [['line/aside'], []]);
  const k = recorder({ ok: true, outcome: 'RECORDED' });
  const r = await settlePost('line', 'aside', sent(formOf(items[0], 'line/aside')), CID, k);
  assert.deepEqual([k.calls[0][1], r.text, r.view], [{ company_id: CID, action: 'ASIDE', line: id(90) }, 'The line stands under "To be clarified" in the books.', '?show=lines']);
  assert.match((await settlePost('line', 'aside', sent(formOf(items[0], 'line/aside')), CID, recorder({ ok: false, code: 'E-SETTLE-LINE', reason: 'USED' }))).text, /^Nothing was done: this bank line belongs to another payment already\.$/);
});

test('the confirmation of bank lines says what each line pays; the person can take a tick off (16.35, 16.36)', async () => {
  const line = (n, over = {}) => ({ line_id: id(90 + n), statement_id: id(100), line_no: n, date: '2026-07-06', description: `SYNTHETIC <${n}>`, in_minor: 40000, currency: 'CAD', class: 'REVENUE_RECEIPT', mark: `${n}.1.0`, ...over });
  const r = { ok: true, accounts: [{ account_id: id(70), account: 'Chequing', kind: 'BANK', currency: 'CAD' }], waiting: [{ account_id: id(70), account: 'Chequing', kind: 'BANK', currency: 'CAD', statements: 1, lines: 4, in_minor: 160000, out_minor: 0, to_clarify: 0 }],
    statements: [{ statement_id: id(100), account_id: id(70), from: '2026-07-01', to: '2026-07-31', currency: 'CAD', lines: 4, waiting: 4 }], lines: [line(1), line(2), line(3), line(4, { in_minor: null, out_minor: 11300 })], offers: { [id(91)]: OFFER.INVOICE, [id(92)]: OFFER.PAYMENT, [id(93)]: { several: 2 }, [id(94)]: OFFER.REFUND } };
  const Y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
  const show = (more = {}) => bookkeepingHtml(r, 't', CID, { line: '', statement: '', account: '', month: '', all: false, question: false, ...more }, { y: Y }).body;
  const form = show().match(/<form method="post" action="\/app\/lines\/confirm"[^>]*>[^]*?<\/form>/)[0];
  has(plain(form), 'What these lines pay', '2026-07-06 400.00 CAD It pays Invoice Syn-Y26-0001', '400.00 CAD It proves Payment received 0001', '-113.00 CAD It proves Refund 0003', 'For one line several open invoices fit. Choose the right one after the confirmation.');
  assert.ok(!show({ question: true }).includes('What these lines pay'));
  const all = sent(form);
  assert.deepEqual(all.getAll('take'), [`${id(100)} 1.1.0.I7`, `${id(100)} 2.1.0.P1`, `${id(100)} 4.1.0.P3`]);
  const k = recorder({ ok: true, outcome: 'RECORDED', lines: 4, statements: 1, to_clarify: 0 });
  const done = await linesPost('confirm', all, CID, k);
  assert.deepEqual(k.calls[0][1].statements, [{ statement_id: id(100), lines: '1.1.0.I7 2.1.0.P1 3.1.0 4.1.0.P3' }]);
  has(plain(done.more), 'Payments and transfers recorded or proved with it: 3.');
  // one tick taken off; and a value that nobody was offered is not passed on
  const few = sent(form); few.delete('take'); for (const t of [`${id(100)} 2.1.0.P1`, `${id(100)} 3.1.0.X9`, `${id(101)} 1.1.0.I7`]) few.append('take', t);
  await linesPost('confirm', few, CID, k);
  assert.deepEqual(k.calls[1][1].statements, [{ statement_id: id(100), lines: '1.1.0 2.1.0.P1 3.1.0 4.1.0' }]);
});

test('the statement of account: open invoices with their age, or every movement with its balance (16.40)', async () => {
  const open = statement('OPEN').body;
  has(plain(open), `Statement of account ${BIRCH}`, 'Syn-Y26-0002 2026-06-01 2026-07-01 9 days late 300.00 100.00', '1 to 30 days late 100.00', 'Credit of the customer -35.00', 'Balance CAD 65.00', 'Write the mail with the statement');
  has(plain(statement('OPEN', { rows: [{ ...statementAnswer('OPEN').rows[0], late: 1 }] }).body), '1 day late');
  has(plain(statement('OPEN', { rows: [], ages: [] }).body), 'No invoice is open.');
  const period = statement('PERIOD', {}, { first: '2026-01-01', last: '2026-07-10' }).body;
  has(plain(period), '2026-01-01 Balance before 20.00', '2026-06-01 Invoice Syn-Y26-0002 300.00 320.00', 'Credit note Syn-Y26-0009 -113.00 207.00', 'Payment received 0001 -255.00 -48.00', 'Refund 0003 113.00 65.00', '2026-07-10 Balance 65.00');
  // each row leads to what it stands for; an invoice that came as a file stands with the bills
  const to = (html) => [...html.matchAll(/<a href="([^"]+)" translate="no">([^<]+)<\/a>/g)].map((m) => `${m[2]} ${m[1].replaceAll('&amp;', '&').split(CID)[1]}`);
  assert.deepEqual(to(open), [`Syn-Y26-0002 /sales?kind=invoices&id=${id(32)}`]);
  assert.deepEqual(to(statement('OPEN', { files: [id(32)] }).body), [`Syn-Y26-0002 /bills?side=INCOME&id=${id(32)}`]);
  assert.deepEqual(to(period), [`Syn-Y26-0002 /sales?kind=invoices&id=${id(32)}`, `Syn-Y26-0009 /sales?kind=invoices&id=${id(39)}`, `0001 /payments?id=${id(80)}`, `0003 /payments?id=${id(82)}`]);
  for (const [html, p] of [[open, { view: 'OPEN' }], [period, { view: 'PERIOD', from: '2026-01-01', to: '2026-07-10' }]]) {
    const k = recorder({ ok: true, outcome: 'RECORDED' });
    const r = await settlePost('statement', 'paper', sent(formOf(html, 'statement/paper')), CID, k);
    assert.deepEqual(k.calls, [['settle_do', { company_id: CID, action: 'STATEMENT', customer: id(1), currency: 'CAD', ...p }]]);
    assert.deepEqual([r.ok, r.text, settleQuery(address(r.view)).as], [true, 'The PDF is being made.', p.view.toLowerCase()]);
  }
  has(plain(statement('OPEN', { output: PDF }).body), 'Open the PDF');
  assert.ok(!formOf(statement('OPEN', { own_books: false }).body, 'statement/paper'));
  assert.equal(sent(statement('OPEN', { currencies: ['CAD', 'USD'], currency: 'USD' }).body).get('currency'), 'USD');
  // days that cannot be: the message stands beside the day, and both days stay
  const bad = page({ statement: { ok: false, code: 'E-FIELDS', faults: [{ field: 'from', says: 'The first day is after the last day.' }] } }, { statement: true, customer: id(1), as: 'period', first: '2026-07-10', last: '2026-06-01' });
  assert.equal(bad.status, 409);
  assert.match(bad.body, /name="first"[^>]* aria-invalid="true"[^>]* value="2026-07-10"[^]*?id="m-first">The first day is after the last day\.[^]*?name="last"[^>]* value="2026-06-01"/);
  assert.equal(page({ statement: { ok: false, code: 'E-NOT-FOUND' } }, { statement: true, customer: id(1), as: 'open' }).status, 409);
});

test('the page of a customer shows the account; the page of an invoice shows what was paid and the next steps', () => {
  const html = accountHtml(customerAnswer(), CID);
  has(plain(html), 'Account of the customer', 'Open 100.00 CAD', 'Overdue 100.00 CAD', 'Paid in 12 months 600.00 CAD', 'Credit left 35.00 CAD', 'Invoice Syn-Y26-0002', 'Quote Q-Y26-0001', 'Credit note Syn-Y26-0009', 'Payment received 0001');
  assert.ok(['new=payment', 'new=credit', 'new=refund', 'statement=1'].every((x) => links(html).some((l) => l.includes(`${x}&customer=${id(1)}`))), links(html).join(' '));
  assert.ok(!links(accountHtml(customerAnswer({ may: false }), CID)).some((l) => l.includes('new=refund')), 'the user of a CPA does not pay back');
  assert.ok(!links(accountHtml(customerAnswer({ own_books: false }), CID)).some((l) => l.includes('new=')));
  assert.equal(accountHtml({ ok: false, code: 'E-NOT-FOUND' }, CID), '');
  const customer = tradeHtml({ trade: tradeList('CUSTOMER', []), record: tradeForm('CUSTOMER', tradeRecord('CUSTOMER')), account: html }, 't', CID, { kind: 'customers', id: id(1) }, {}).body;
  has(customer, 'id="account"');
  const invoice = (row, settle, over = {}) => saleHtml({ sale: saleList('INVOICE', [saleRow('INVOICE')]), record: saleShown(row.kind ?? 'INVOICE', { settle: { rows: [], currency: 'CAD', ...settle }, ...over }, row) }, 't', CID, { kind: 'invoices', id: id(5) }).body.match(/<section class="related" id="payments">[^]*?<\/section>/)?.[0] ?? '';
  const part = invoice({ state: 'PARTLY_PAID', open: '52.55' }, { rows: [rowOf('PAYMENT', { share: '100.00' })], credit: '35.00' });
  has(plain(part), 'Payments Payment received 0001 CAD 100.00 2026-07-05', 'Credit of this customer: CAD 35.00 Use it for this invoice');
  assert.deepEqual(links(part).map((l) => l.split('?')[1]), [`id=${id(80)}`, `new=credit&invoice=${id(5)}`, `new=payment&invoice=${id(5)}`, `new=writeoff&invoice=${id(5)}`]);
  assert.match(invoice({ open: '52.55' }, {}, { may: false }), /<button class="quiet" disabled>(?:(?!<button)[^])*Write off<\/button>/);
  assert.equal(invoice({ state: 'PAID', open: '0.00' }, {}), '');
  assert.deepEqual(links(invoice({ state: 'WRITTEN_OFF', open: '0.00' }, {})).map((l) => l.split('?')[1]), [`new=payment&invoice=${id(5)}`]);
  has(links(invoice({ kind: 'CREDIT_NOTE' }, { credit: '113.00' })).join(' '), `new=refund&note=${id(5)}`);
  assert.equal(invoice({ open: '52.55' }, {}, { own_books: false }), '', 'payments of a company on Wave are recorded there');
});

test('the user of a CPA records payments and uses a credit; paying back and writing off are for the owner and the CPA', () => {
  const may = Object.entries(SETTLE_STEPS).flatMap(([k, xs]) => xs.map((x) => [k, clientMay(`/app/payments/${k}/${x}`)]));
  assert.deepEqual([...new Set(may.filter(([, y]) => y).map(([k]) => k))], ['payment', 'credit', 'line', 'statement']);
  assert.ok(may.every(([k, y]) => y === !['refund', 'writeoff'].includes(k)));
  for (const kind of FORMS) {
    const form = formOf(forClient(fresh(kind).body), `${kind}/record`);
    const grey = [...form.matchAll(/<(?:input|select|button)\b[^>]*>/g)].map((m) => m[0]).filter((t) => !/type="hidden"/.test(t)).map((t) => / disabled/.test(t));
    assert.ok(grey.length > 5 && grey.every((x) => x === ['refund', 'writeoff'].includes(kind)), kind);
  }
  has(plain(shown('payment', {}, { may: false, mail: undefined })), 'The owner or the CPA of the company writes the mail.');
  for (const html of [...FORMS.map((k) => fresh(k).body), shown('payment'), waits([waitOf({ offer: OFFER.PAYMENT })]), statement('OPEN').body]) {
    const reader = forRights(html, { reader: true });
    for (const [form] of reader.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag] of form.matchAll(/<(?:input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  }
});

test('receipt and statement on paper: three layouts in three languages, with the figures of the page (16.40)', () => {
  const W = { EN: ['Receipt', 'Customer', 'Received by', 'E-transfer', 'Still open', 'Kept as your credit', 'Payment received CAD'], ZH: ['收款收据', '客户', '收款方式', '电子转账', '未付', '留作贵方余额', '收到付款 CAD'], ZHT: ['收款收據', '客戶', '收款方式', '電子轉帳', '未付', '留作貴方餘額', '收到付款 CAD'] };
  const S = { EN: ['Statement of account', 'From - to', 'Opening balance', 'Invoice Syn-Y26-0002', 'Credit note Syn-Y26-0009', 'Payment received 0001', 'Refund 0003', 'Closing balance CAD'], ZH: ['对账单', '起止日期', '期初余额', '发票 Syn-Y26-0002', '贷项通知单 Syn-Y26-0009', '收到付款 0001', '退款 0003', '期末余额 CAD'], ZHT: ['對帳單', '起止日期', '期初餘額', '發票 Syn-Y26-0002', '貸項通知單 Syn-Y26-0009', '收到付款 0001', '退款 0003', '期末餘額 CAD'] };
  for (const layout of ['CLEAR', 'FRAMED', 'TWO_LANGUAGES']) for (const language of ['EN', 'ZH', 'ZHT']) {
    const one = layout !== 'TWO_LANGUAGES';
    const receipt = salePage(receiptOf({ layout, language }), null);
    const account = salePage(accountPaper('PERIOD', { layout, language }), null);
    has(plain(receipt), '0001', 'July 5, 2026', BIRCH, '123456782 RT0001', 'Syn-Y26-0002 2026-06-01 300.00 200.00 100.00', '635.00', '35.00', one ? W[language] : [W[language][0], W.EN[0]]);
    has(plain(account), 'June 1, 2026 - July 10, 2026', '20.00', '-255.00 -48.00', '113.00 65.00', one ? S[language] : [S[language][0], S.EN[0]]);
    for (const html of [receipt, account]) assert.ok(!/Co <b>|undefined|\[object|NaN|<script|<link|class=/.test(html) && !plain(html).includes('Draft') && !plain(html).includes('草稿'), `${layout} ${language}`);
  }
  has(plain(salePage(accountPaper('OPEN'), null)), 'Syn-Y26-0002 2026-06-01 2026-07-01 300.00 100.00', '1 to 30 days late 100.00', 'Your credit -35.00', 'Balance CAD 65.00');
  const ahead = plain(salePage(receiptOf({ table: { columns: [], rows: [] }, sums: [{ key: 'RECEIVED', value: '500.00' }, { key: 'REST', value: '500.00' }] }), null));
  assert.ok(ahead.includes('Kept as your credit 500.00') && !ahead.includes('Still open'), 'a deposit has no table of invoices');
});

test('the return names every bad debt in it and opens its record', () => {
  const result = { checks: { held: [], compare: { QUICK: 10000 }, tie: { state: 'NOT_CHECKED' }, unconfirmed: 0 },
    bad_debts: [{ id: id(31), no: 4, what: 'OFF', number: 'Syn-Y26-0001', day: '2026-07-05', tax: 6500, entry_no: 9 }, { id: id(32), no: 5, what: 'BACK', number: 'Syn-Y26-0002', day: '2026-08-05', tax: 1300, entry_no: 12 }] };
  const gst = (over) => gstHtml({ ok: true, state: 'READY', registration: { registered: true, since: '2020-01-01', number: '123456789RT0001', basis: 'QUARTERLY' }, periods: [{ from: '2026-07-01', to: '2026-09-30', due: '2026-10-31', state: 'PREPARED', method: 'REGULAR', lines: { 101: 100000, 103: 13000, 104: 1300, 107: 6500, 109: 7800 }, result: { ...result, ...over } }] }, 't', CID).body;
  const html = gst({});
  has(plain(html), 'Bad debts in it (2)', '2026-07-05 Written off Syn-Y26-0001 65.00', '2026-08-05 Paid after all Syn-Y26-0002 13.00', '104 Adjustments to be added 13.00', '107 Adjustments to be deducted 65.00');
  assert.deepEqual(links(html).filter((l) => l.includes('/payments')).map((l) => settleQuery(new URL(l, 'https://tfai.test'))), [{ id: id(31) }, { id: id(32) }]);
  assert.deepEqual(untranslated(html), []);
  assert.ok(!gst({ bad_debts: undefined }).includes('Bad debts'));
});

test('payments to suppliers have pages of their own; a write-off and a statement of account are not among them (R-262)', () => {
  assert.deepEqual([q(`?side=EXPENSE&new=payment&customer=${id(5)}`), q('?side=EXPENSE&new=writeoff'), q(`?side=EXPENSE&statement=1&customer=${id(5)}`), q('?side=constructor')], [{ side: 'EXPENSE', fresh: 'payment', customer: id(5) }, { side: 'EXPENSE' }, { side: 'EXPENSE', customer: id(5) }, {}]);
  for (const s of [`?side=EXPENSE&new=refund&customer=${id(5)}`, `?side=EXPENSE&id=${id(180)}&edit=1`, '?side=EXPENSE&show=lines&q=ab', `?side=EXPENSE&state=refund&customer=${id(5)}&from=50`]) assert.deepEqual(settleQuery(new URL(settleLink(`https://tfai.test${BASE}`, q(s)))), q(s), s);
  assert.deepEqual([{ side: 'EXPENSE', fresh: 'payment' }, { side: 'EXPENSE', fresh: 'credit' }, { side: 'EXPENSE', fresh: 'refund' }, { side: 'EXPENSE' }].map(settleTitle), ['Record a payment to a supplier', 'Use the credit at a supplier', 'Record a refund of a supplier', 'Payments made']);
  assert.deepEqual([reads('?side=EXPENSE'), reads('?side=EXPENSE&show=lines'), reads(`?side=EXPENSE&new=payment&invoice=${id(101)}&line=${id(90)}`)], [[['settle', 'settle_list', { side: 'EXPENSE' }]], [['settle', 'settle_list', { side: 'EXPENSE', view: 'LINES' }]], [['record', 'settle_list', { side: 'EXPENSE', view: 'FORM', kind: 'PAYMENT', invoice: id(101), line: id(90) }]]]);
  assert.deepEqual(reads(`?side=EXPENSE&id=${id(180)}`), [['settle', 'settle_list', { side: 'EXPENSE' }], ['record', 'settle_list', { id: id(180) }]]);
  for (const tool of ['settle_list', 'settle_do']) assert.ok('side' in contract(tool).properties);
  const none = plain(listOut([]));
  has(none, 'No payment is recorded yet. When a bill is paid, record it here or give the line of the bank statement to its bill.', 'Record a payment to a supplier');
  assert.deepEqual(actions(listOut([]) + shownOut('payment') + waitsOut([waitOf({ incoming: false })])), [], 'nothing of these pages goes to the payments of customers');
});

test('a payment to a supplier: the press sends its bills and its side, and moves no money (R-262)', async () => {
  const known = contract('settle_do').properties;
  const expected = { payment: { ...PAID_FIELDS.PAYMENT, note: null, difference: null, deposit: null, shares: [{ invoice: id(101), amount: '339.00' }] }, credit: { ...PAID_FIELDS.CREDIT_USE, note: null, shares: [{ invoice: id(105), amount: '56.50' }] }, refund: { ...PAID_FIELDS.REFUND, method: null, note: null } };
  const words = { payment: ['Bills that it pays', 'SM-1007', 'Open amount CAD 339.00', 'Account that the money left', 'Amount paid CAD 339.00', 'This records money that has left the company. It moves no money.'], credit: ['Bills that the credit pays', 'Credit at the supplier CAD 56.50', 'Used now CAD 56.50'], refund: ['Record a refund of a supplier', 'Account that received the money', 'Credit at the supplier CAD 56.50', 'Paid back CAD 20.00'] };
  for (const kind of PAYS) {
    const { status, body } = freshOut(kind);
    has(plain(body), 'Supplier', MAPLE, words[kind]);
    assert.ok(!/customer|invoice/i.test(plain(paidIn(body, `${kind}/record`))), 'the words of the other side');
    const k = recorder({ ok: true, outcome: 'RECORDED', record: paidOf(KIND[kind]) });
    const r = await settlePost(kind, 'record', sent(paidIn(body, `${kind}/record`)), CID, outgo(k));
    const { values, new_id: number, ...rest } = k.calls[0][1];
    assert.deepEqual([status, k.calls.length, rest, values], [200, 1, { company_id: CID, action: 'RECORD', side: 'EXPENSE', kind: KIND[kind] }, expected[kind]], kind);
    assert.ok(/^[0-9a-f-]{36}$/.test(number) && Object.keys(k.calls[0][1]).every((p) => p in known));
    assert.deepEqual([r.ok, r.view], [true, `?side=EXPENSE&id=${paidOf(KIND[kind]).id}`]);
  }
  const form = sent(paidIn(freshOut('payment').body, 'payment/record'));
  // counted anew, and while a person types: the same side is asked, and the form that comes back goes to the same place
  const k = recorder(paidForm('PAYMENT'));
  const r = await settlePost('payment', 'check', form, CID, outgo(k));
  assert.deepEqual([k.calls[0], r.view], [['settle_list', { company_id: CID, side: 'EXPENSE', view: 'FORM', kind: 'PAYMENT', customer: id(5), values: { ...PAID_FIELDS.PAYMENT, note: null, difference: null, deposit: null } }], '?side=EXPENSE&new=payment']);
  const live = await settleLive('payment', form, CID, 't', outgo(k));
  assert.match(live.html, /^<form method="post" action="\/app\/paid\/payment\/record"[^>]* data-settle/);
  assert.deepEqual([k.calls[1][1].side, sent(live.html).get('new_id')], ['EXPENSE', form.get('new_id')]);
  for (const [kind, action] of [['writeoff', 'record'], ['statement', 'paper'], ['payment', 'paper'], ['constructor', 'record']]) assert.equal(await settlePost(kind, action, form, CID, outgo(k)), null, `${kind}/${action}`);
  assert.equal(k.calls.length, 2, 'what these pages do not have asks nothing');
  has(plain(freshOut('payment', paidForm('PAYMENT', { invoices: [], proposed: false })).body), 'This supplier has no open bill. The money stands as paid ahead and is offered with the next bill.');
  has(plain(freshOut('credit', paidForm('CREDIT_USE', { credits: [], invoices: [], figures: {} })).body), 'There is no credit at this supplier.', 'This supplier has no open bill.');
  has(plain(freshOut('payment', paidForm('PAYMENT', { ask: 'WHICH', proposed: false })).body), 'Several open bills have this amount. Choose which one is paid.');
});

test('more than the bills ask for: paid ahead, or a fee of the bank; less than the bills: they stay open (R-262)', async () => {
  const ask = (values, figures) => freshOut('payment', paidForm('PAYMENT', { ask: 'REST', values: { ...PAID_FIELDS.PAYMENT, amount: '344.00', ...values }, figures: { currency: 'CAD', amount: '344.00', ...figures } })).body;
  const ahead = ask({}, { rest: '5.00' });
  has(plain(ahead), 'What is the rest?', 'Paid beyond the bills: CAD 5.00', 'It is paid ahead', 'It stays as credit at the supplier and pays the next bill.', 'It is a fee of the bank', 'The fee is a cost.', 'Stays as credit at the supplier CAD 5.00');
  const fee = ask({ difference: 'FEE' }, { fee: '5.00' });
  has(plain(fee), 'Paid beyond the bills: CAD 5.00', 'Bank fee CAD 5.00');
  for (const [html, v] of [[ahead, 'OPEN'], [fee, 'FEE']]) {
    const k = recorder({ ok: true, outcome: 'RECORDED', record: paidOf('PAYMENT') });
    await settlePost('payment', 'record', sent(paidIn(html, 'payment/record')), CID, outgo(k));
    assert.equal(k.calls[0][1].values.difference, v);
  }
  const less = freshOut('payment', paidForm('PAYMENT', { ask: 'DIFFERENCE', values: { ...PAID_FIELDS.PAYMENT, amount: '300.00' }, figures: { currency: 'CAD', amount: '300.00', over: '39.00' } })).body;
  has(plain(less), 'What is the difference?', 'Not covered by the payment: CAD 39.00', 'It is not paid yet', 'The last bill of the list stays open for this amount.');
  assert.ok(!plain(less).includes('kept it as a fee') && sent(less).get('difference') === null, 'a bank does not keep a fee out of what the company pays, and nothing is chosen for the person');
});

test('one payment to a supplier: its bills, no receipt, and the steps that fit its state; the refusals speak of bills', async () => {
  const html = shownOut('payment');
  has(plain(html), 'Payment made 0005 Not yet checked', `Supplier ${MAPLE}`, 'Pays SM-1007 CAD 339.00', 'Payment method Cheque', 'Entry in the books 12', 'Synthetic correction');
  assert.ok(!html.includes('Co <b>') && !/receipt|Open the PDF|customer/i.test(plain(html)), 'the supplier gives the receipt');
  for (const l of [`${BASE}/bills?id=${id(101)}`, `${BASE}/records?kind=suppliers&id=${id(5)}`, `${BASE}/payments?side=EXPENSE&id=${id(180)}&edit=1`]) assert.ok(links(html).includes(l), l);
  assert.deepEqual([paidActions(html), paidActions(shownOut('payment', PROVED)), paidActions(shownOut('payment', { state: 'VOID' })), paidActions(shownOut('refund'))], [['payment/void'], ['payment/back'], [], ['refund/void']]);
  has(plain(shownOut('payment', PROVED)), 'Checked', 'Give it to another bill');
  has(plain(shownOut('refund')), 'Refund of a supplier 0007');
  const k = recorder({ ok: true, outcome: 'RECORDED', record: paidOf('PAYMENT', { state: 'VOID' }) });
  const r = await settlePost('payment', 'void', withValues(sent(paidIn(html, 'payment/void')), { reason: 'Synthetic reason' }), CID, outgo(k));
  assert.deepEqual([k.calls, r.view], [[['settle_do', { company_id: CID, action: 'VOID', id: id(180), version_no: 1, reason: 'Synthetic reason' }]], `?side=EXPENSE&id=${id(180)}`]);
  const changed = recorder({ ok: true, outcome: 'RECORDED', record: paidOf('PAYMENT') });
  await settlePost('payment', 'change', withValues(sent(paidIn(changeOut('payment').body, 'payment/change')), { reason: 'Synthetic reason' }), CID, outgo(changed));
  assert.deepEqual([changed.calls[0][1].action, changed.calls[0][1].id, 'side' in changed.calls[0][1], changed.calls[0][1].values.shares], ['CHANGE', id(180), false, [{ invoice: id(101), amount: '339.00' }]], 'the record knows its side');
  const no = async (code, more = {}) => (await settlePost('payment', 'void', sent(paidIn(html, 'payment/void')), CID, outgo(recorder({ ok: false, code, ...more })))).text;
  assert.deepEqual([await no('E-SETTLE-CREDIT', { day: '2026-07-08', left: 'CAD -35.00' }), await no('E-SETTLE-LATER', { number: 'SM-1007' })], ['Nothing was done: the credit at the supplier is used already. On 2026-07-08 it would be CAD -35.00.', 'Nothing was done: bill SM-1007 has a later payment that builds on this. Take that out first.']);
  assert.match(await no('E-SETTLE-PROVED'), /It can be given to another bill, or the bank line is set free first\.$/);
  assert.equal(await no('E-YEAR-LOCKED'), 'Nothing was done: the fiscal year is closed and takes no change.', 'what is the same on both sides is said once');
});

test('the list of the payments made, and the lines of the bank that left the account (16.56)', async () => {
  const html = listOut(PAYS.map((k) => paidOf(KIND[k])));
  has(plain(html), `${MAPLE} CAD 339.00 Payment made 0005 2026-07-05 SM-1007 Not yet checked`, 'Credit used 0006', '-CAD 20.00 Refund of a supplier 0007', 'Paid in 30 days 339.00 CAD', 'Credit at suppliers 56.50 CAD');
  assert.ok(links(html).filter((l) => l.includes('/payments?')).every((l) => l.includes('side=EXPENSE')), links(html).join(' '));
  const some = listOut([paidOf('PAYMENT')], { all: 60, count: 60, customer: { id: id(5), name: MAPLE }, sums: { received: '0.00', credit: '0.00', unproved: 0, lines: 2 } }, { customer: id(5) });
  has(plain(some), `Shown for one supplier: ${MAPLE} Show all suppliers`, '2 confirmed bank lines have no bill yet. Look at them');
  assert.match(some, /<form method="get"[^>]*><input type="hidden" name="side" value="EXPENSE">/);
  const rows = [waitOf({ amount: '339.00', incoming: false, offer: BILLS.BILL }), waitOf({ id: id(91), amount: '339.00', incoming: false, offer: BILLS.PAYMENT }), waitOf({ id: id(92), amount: '10.00', incoming: false })];
  const items = waitsOut(rows).match(/<li class="wait-line">[^]*?<\/li>/g);
  has(plain(items[0]), '-CAD 339.00', 'It pays this bill', `Bill SM-1007 ${MAPLE}`, 'Payment to a supplier', 'Refund to a customer', 'Something else');
  assert.ok(links(items[0]).includes(`${BASE}/payments?side=EXPENSE&new=payment&invoice=${id(101)}&line=${id(90)}`));
  has(plain(items[1]), 'It is this one', `Payment made 0005 ${MAPLE}`);
  assert.deepEqual([...sent(paidIn(items[1], 'payment/prove')).entries()].filter(([k]) => ['id', 'line'].includes(k)), [['id', id(180)], ['line', id(91)]]);
  assert.deepEqual(links(items[2]).map((l) => l.split('?')[1]), [`side=EXPENSE&new=payment&line=${id(92)}`, `new=refund&line=${id(92)}`, `line=${id(92)}`], 'the last one says what the money was for when it is no payment of a bill');
  const k = recorder({ ok: true, outcome: 'RECORDED' });
  const r = await settlePost('line', 'aside', sent(paidIn(items[2], 'line/aside')), CID, outgo(k));
  assert.deepEqual([k.calls[0][1], r.view], [{ company_id: CID, action: 'ASIDE', line: id(92) }, '?side=EXPENSE&show=lines']);
  // money that came in can be the refund of a supplier: it stands with the lines of the customers and goes to the supplier
  const came = waits([waitOf({ amount: '20.00', offer: BILLS.REFUND })]);
  has(plain(came), `Refund of a supplier 0007 ${MAPLE}`);
  assert.ok(paidIn(came, 'refund/prove') && links(came).includes(`${BASE}/payments?side=EXPENSE&new=refund&line=${id(90)}`));
});

test('the confirmation of bank lines pays bills too, and names the lines of each direction that several papers fit (16.56)', async () => {
  const line = (n, over = {}) => ({ line_id: id(90 + n), statement_id: id(100), line_no: n, date: '2026-07-06', description: 'SYNTHETIC', out_minor: 33900, currency: 'CAD', class: 'OPERATING_EXPENSE', mark: `${n}.1.0`, ...over });
  const show = (offers, lines = [line(1), line(2), line(3)]) => bookkeepingHtml({ ok: true, accounts: [{ account_id: id(70), account: 'Chequing', kind: 'BANK', currency: 'CAD' }], waiting: [{ account_id: id(70), account: 'Chequing', kind: 'BANK', currency: 'CAD', statements: 1, lines: lines.length, in_minor: 0, out_minor: 101700, to_clarify: 0 }],
    statements: [{ statement_id: id(100), account_id: id(70), from: '2026-07-01', to: '2026-07-31', currency: 'CAD', lines: lines.length, waiting: lines.length }], lines, offers }, 't', CID, { line: '', statement: '', account: '', month: '', all: false, question: false }, { y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' } }).body.match(/<form method="post" action="\/app\/lines\/confirm"[^>]*>[^]*?<\/form>/)[0];
  const form = show({ [id(91)]: BILLS.BILL, [id(92)]: BILLS.PAYMENT, [id(93)]: { several: 2 } });
  has(plain(form), '-339.00 CAD It pays Bill SM-1007', '-339.00 CAD It proves Payment made 0005');
  assert.deepEqual(links(form), [`${BASE}/payments?side=EXPENSE&show=lines`]);
  const k = recorder({ ok: true, outcome: 'RECORDED', lines: 3, statements: 1, to_clarify: 1 });
  const done = await linesPost('confirm', sent(form), CID, k);
  assert.deepEqual(k.calls[0][1].statements, [{ statement_id: id(100), lines: '1.1.0.B7 2.1.0.P5 3.1.0' }]);
  has(plain(done.more), 'Payments and transfers recorded or proved with it: 2.', 'Payments received', 'Payments made', 'Transactions');
  const both = show({ [id(91)]: { several: 2 }, [id(92)]: { several: 3 } }, [line(1), line(2, { out_minor: null, in_minor: 100 })]);
  assert.deepEqual(links(both), [`${BASE}/payments?show=lines`, `${BASE}/payments?side=EXPENSE&show=lines`]);
  has(plain(both), 'Money received', 'Money paid');
  // wages, deductions and GST/HST have no list of open papers: the choice is made on the transaction
  const wages = show({ [id(91)]: { several: 1, owed: true }, [id(92)]: { several: 2, owed: true } });
  has(plain(wages), 'For 2 lines it is not clear which wages, deductions, GST/HST or dividend they pay. Choose it after the confirmation.');
  assert.deepEqual(links(wages), [`${BASE}/transactions?state=clarify`]);
  assert.ok(!plain(wages).includes('open invoices'));
});

test('the page of a supplier shows the account: what is open, what was paid, the credit, and the next steps', () => {
  const html = accountHtml(supplierAnswer(), CID);
  has(plain(html), 'Account of the supplier', 'Open 565.00 CAD', 'Overdue 0.00 CAD', 'Paid in 12 months 339.00 CAD', 'Credit left 56.50 CAD', 'Bills and payments', 'Bill SM-1007 CAD 339.00', 'Bill B-0008 CAD 226.00', 'Credit note SM-C12', 'Payment made 0005');
  const at = links(html);
  for (const l of [`${BASE}/bills?new=1&supplier=${id(5)}`, ...PAYS.map((k) => `${BASE}/payments?side=EXPENSE&new=${k}&customer=${id(5)}`), `${BASE}/bills?id=${id(101)}`, `${BASE}/payments?side=EXPENSE&id=${id(180)}`]) assert.ok(at.includes(l), `${l} in ${at.join(' ')}`);
  assert.ok(!at.some((l) => l.includes('statement=1')), 'the supplier writes the statement of its account');
  const user = accountHtml(supplierAnswer({ may: false }), CID);
  assert.ok(!links(user).some((l) => l.includes('new=')) && [...user.matchAll(/<button class="quiet" disabled>/g)].length === 4, 'a user of a CPA reads the page and sees the steps grey');
  assert.ok(!/new=|<button/.test(accountHtml(supplierAnswer({ own_books: false }), CID)));
  has(links(accountHtml(supplierAnswer({ papers_all: 60, rows_all: 60 }), CID)).join(' '), `${BASE}/bills?customer=${id(5)}`, `${BASE}/payments?side=EXPENSE&customer=${id(5)}`);
  const page_ = tradeHtml({ trade: tradeList('SUPPLIER', []), record: tradeForm('SUPPLIER', tradeRecord('SUPPLIER')), account: html }, 't', CID, { kind: 'suppliers', id: id(5) }, {}).body;
  has(page_, 'id="account"');
  // a customer whose invoices came as files: they stand in the account and lead to their own page
  const files = accountHtml(customerAnswer({ files: [{ id: id(104), side: 'INCOME', kind: 'BILL', number: 'OLD-55', state: 'OVERDUE', date: '2026-05-01', currency: 'CAD', total: '565.00', open: '500.00' }], files_all: 1 }), CID);
  has(plain(files), 'Invoices from files', 'Invoice OLD-55 CAD 565.00');
  assert.ok(links(files).includes(`${BASE}/bills?side=INCOME&id=${id(104)}`));
});

test('payments to suppliers are for the owner and the CPA: a user of a CPA sees them grey, and the program refuses the path', () => {
  assert.deepEqual(Object.entries(PAID_STEPS).flatMap(([k, xs]) => xs.map((x) => `/app/paid/${k}/${x}`)).filter(clientMay), []);
  for (const kind of PAYS) {
    const tags = [...paidIn(forClient(freshOut(kind).body), `${kind}/record`).matchAll(/<(?:input|select|button)\b[^>]*>/g)].map((m) => m[0]).filter((t) => !/type="hidden"/.test(t));
    assert.ok(tags.length > 5 && tags.every((t) => / disabled/.test(t)), kind);
  }
});

test('every text of the pages, the answers and the messages of the database has its Chinese text, and every drawing exists', () => {
  const abroad = { currency: 'USD', amount: '100.00', cad: '137.00', rate: '1.3700', fee: '5.00', rest: '10.00', exchange: '-2.00', hst: '13.00', hst_day: '2026-07-05' };
  const pages = [...FORMS.flatMap((k) => [fresh(k).body, fresh(k, emptyAnswer(KIND[k])).body]), ...['payment', 'credit', 'refund'].flatMap((k) => [change(k).body, change(k, PROVED).body]), ...FORMS.flatMap((k) => [shown(k), shown(k, PROVED), shown(k, { state: 'VOID' })]),
    fresh('payment', formAnswer('PAYMENT', { figures: { ...abroad, over: '15.00' }, ask: 'DIFFERENCE', own_books: false, offers: [OFFER.PAYMENT], invoices: OPEN.map((i) => ({ ...i, back: true })) })).body, fresh('payment', formAnswer('PAYMENT', { ask: 'WHICH', invoices: OPEN, fits: [{ line: id(90), day: '2026-07-06', says: 'SYNTHETIC', amount: 'CAD 1.00' }] })).body, fresh('payment', formAnswer('PAYMENT', { invoices: [] })).body, fresh('credit', formAnswer('CREDIT_USE', { invoices: [], credits: [] })).body,
    fresh('refund', formAnswer('REFUND', { ask: 'CREDIT', credits: [{ currency: 'CAD', amount: '1.00' }, { currency: 'USD', amount: '2.00' }], figures: { ...abroad, free: '9.00', credit: '3.00', credit_currency: 'CAD' } })).body, fresh('writeoff', formAnswer('WRITE_OFF', { figures: { currency: 'CAD', amount: '1.00', gst_method: 'QUICK', number: 'Syn-1', invoice: id(33) } })).body,
    shown('payment', { ...abroad, share_currency: 'USD', shares: [{ invoice: id(31), number: 'Syn-Y26-0001', amount: '95.00', back: true }] }, { fits: [{ line: id(90), day: '2026-07-06', says: 'SYNTHETIC', amount: 'CAD 1.00' }], output: { state: 'FAILED' }, may: false, mail: undefined }), shown('payment', {}, { output: { state: 'REQUESTED' } }), shown('payment', {}, { output: { state: 'REQUESTED' }, desk: 'E-OUTPUT-NO-AGENT' }), shown('payment', {}, { output: undefined }),
    list([]), list(FORMS.map((k) => rowOf(KIND[k])), { all: 130, count: 120, own_books: false, customer: { id: id(1), name: BIRCH }, sums: { received: '1.00', credit: '1.00', unproved: 0, lines: 1 } }), list([rowOf('PAYMENT', { shares: [] })], { sums: { received: '1.00', credit: '1.00', unproved: 0, lines: 3 } }), list([], { all: 9 }, { q: 'x' }), list([], { all: 9 }, { state: 'refund' }),
    waits([]), waits([waitOf({ offer: OFFER.INVOICE }), waitOf({ offer: OFFER.PAYMENT }), waitOf({ incoming: false, offer: OFFER.REFUND }), waitOf({ several: [OFFER.INVOICE] }), waitOf({ booked: 21 })], { all: 9 }), waits([], { all: 9 }, { q: 'x' }),
    statement('OPEN').body, statement('OPEN', { rows: [], ages: ['NOT_DUE', 'D30', 'D60', 'D90', 'OLDER'].map((key) => ({ key, value: '1.00' })), output: { state: 'REQUESTED' }, may: false, mail: undefined }).body, statement('OPEN', { rows: [{ ...statementAnswer('OPEN').rows[0], late: 1 }], currencies: ['CAD', 'USD'] }).body,
    statement('PERIOD', { rows: ['INVOICE', 'CREDIT_NOTE', 'WRITTEN_OFF', 'BACK', 'RECEIVED', 'REFUND'].map((kind) => ({ day: '2026-06-01', kind, number: 'Syn-1', amount: '1.00', balance: '1.00' })), output: PDF }).body, accountHtml(customerAnswer({ papers_all: 60, rows_all: 60, sums: ['CAD', 'USD'].map((currency) => ({ currency, open: '1.00', overdue: '1.00', paid: '1.00', credit: '1.00' })) }), CID),
    ...PAYS.flatMap((k) => [freshOut(k).body, freshOut(k, paidEmpty(KIND[k])).body, changeOut(k).body, shownOut(k), shownOut(k, PROVED), shownOut(k, { state: 'VOID' })]), freshOut('payment', paidForm('PAYMENT', { invoices: [], own_books: false })).body, freshOut('credit', paidForm('CREDIT_USE', { invoices: [], credits: [] })).body,
    ...[{ ask: 'REST', figures: { currency: 'CAD', rest: '5.00' } }, { ask: 'DIFFERENCE', figures: { currency: 'CAD', over: '5.00' } }, { ask: 'WHICH', offers: [BILLS.PAYMENT] }, { fits: [{ line: id(90), day: '2026-07-06', says: 'SYNTHETIC', amount: 'CAD 1.00' }] }].map((x) => freshOut('payment', paidForm('PAYMENT', { invoices: SM, ...x })).body),
    listOut([]), listOut(PAYS.map((k) => paidOf(KIND[k])), { all: 130, count: 120, own_books: false, customer: { id: id(5), name: MAPLE }, sums: { received: '1.00', credit: '1.00', unproved: 0, lines: 1 } }), listOut([paidOf('PAYMENT', { shares: [] })], { sums: { received: '1.00', credit: '1.00', unproved: 0, lines: 3 } }),
    waitsOut([]), waitsOut(Object.values(BILLS).map((offer) => waitOf({ incoming: offer.kind === 'REFUND', offer })), { all: 9 }), accountHtml(supplierAnswer({ papers_all: 60, rows_all: 60 }), CID), accountHtml(supplierAnswer({ may: false }), CID)];
  for (const html of pages) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(html), 'a button without its drawing');
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of new Set(settleLabels())) chinese(t);
  for (const t of ['Choose a customer.', 'Enter the day.', 'Choose the account of the money.', 'Choose the account that received the money.', 'Choose the account that the money left.', 'Enter an amount above 0.00.', 'Choose the invoice.', 'Enter the reason, at least 3 characters.', 'A payment cannot be in the future.', 'A write-off cannot be in the future.',
    'An amount in CAD has at most 2 decimals.', 'There is no rate for this day. Enter one with its source.', 'A list is expected.', 'An invoice of the list is no longer open. Open this page again.', 'This invoice stands twice in the list.', 'One payment goes to invoices of one currency.', 'Only 565.00 is open.', 'This invoice is of 2026-05-01, after the day of the payment.',
    'One payment goes to at most 90 invoices.', 'The shares add up to 600.00, the payment is 565.00.', 'A bank fee of 200.00 is too high for this payment. Lower a share.', 'Enter which invoices are paid, or mark the money as paid ahead.', 'On this day only 35.00 of the credit is there.', 'Enter how much of the credit goes to which invoice.', 'The credit is in USD, the invoices are in CAD.',
    'The payment is worth 100.00 CAD, the shares 150.00 CAD on this day. Change a share or the amount.', 'This credit note does not belong to the customer.', 'Enter how much of the credit in USD was paid back.', 'Answer the three questions first.', 'This invoice is not open.', 'The invoice is of 2026-05-01.', 'Enter a day in the form 2026-07-15.', 'A statement cannot end in the future.',
    'The first day is after the last day.', 'A statement has at most 2,000 lines. Choose fewer days.', 'Nothing was done: this bank line belongs to another payment already.', 'Nothing was saved: the open amount is now CAD 465.00. Look at it and press again.', 'The figures are counted anew. Nothing is saved yet.', 'This was done already, by Uma at 2026-07-10 11:00.', 'Payments and transfers recorded or proved with it: 3.']) chinese(t);
  const used = ['settle_view', 'paper_view'].flatMap((f) => [...readFileSync(new URL(`../src/${f}.js`, import.meta.url), 'utf8').matchAll(/icon\('([a-z]+)'\)/g)].map((m) => m[1]));
  assert.deepEqual([used.length > 8, used.filter((n) => !icon(n))], [true, []]);
});
