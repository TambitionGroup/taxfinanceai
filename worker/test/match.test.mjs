// Next version, step 7: the page Match invoices, the purchases without an invoice and Rename earlier files (match_view.js, files_view.js;
// OD-200 to OD-206; R-281 to R-287). What the page shows and what each of its forms sends; the rules of the database have their tests
// in tests/test_match_invoices.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { matchHtml, matchLabels, matchPanel, matchPost, matchQuery, matchRefusal } from '../src/match_view.js';
import { processedPage, processedQuery, renamePost } from '../src/files_view.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111';
const id = (n) => `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`;
const key = (kind, n) => `${kind}:${id(n)}`;
const token = (n) => `${id(n)}.1.1`;
const Y = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31' };
const bank = (n, over = {}) => ({ id: id(n), token: token(n), date: '2025-09-08', text: `SYNTHETIC SUPPLY ${n}`, amount: '113.00', currency: 'CAD', account: 'Synthetic Chequing', ...over });
const row = (n, over = {}) => ({ key: key('SRC', n), group: 'MATCHED', side: 'EXPENSE', booked: false, source_id: id(n), record_id: id(n + 500), name: `synthetic ${n}.pdf`, copy_file_id: `Synthetic-Copy-${n}`, party: `Synthetic Supply ${n}`,
  number: `S-${n}`, issue: '2025-09-01', currency: 'CAD', total: '113.00', tax: '13.00', account: '5000', account_by: 'AI', payment: 'BANK', lines: [bank(n + 900)], asks: [], needs: [], tick: true, ...over });
const PAID = row(1, { party: 'Synthetic <b>Supply</b>', total: '1130.00', lines: [bank(901, { amount: '1130.00' })] });
const OPEN = row(2, { group: 'OPEN', payment: 'OPEN', lines: [], currency: 'USD', total: '45.20', tax: undefined });
const NOACCOUNT = row(3, { group: 'OPEN', payment: undefined, lines: [], account: undefined, account_by: undefined, needs: ['account', 'payment'], tick: false });
const ASK = row(4, { group: 'QUESTION', payment: undefined, lines: [], candidates: [bank(904, { text: 'SYNTHETIC OTHER NAME' })], asks: ['AMOUNT_ONLY', 'DUPLICATE'], needs: ['payment'], tick: false });
const BILL = row(5, { key: key('DOC', 5), booked: true, given: 'T-Y25-0005', record_id: undefined });
const LINE = { key: key('LINE', 6), group: 'LINE', side: 'EXPENSE', party: 'SYNTHETIC PARKING', issue: '2025-10-02', currency: 'CAD', total: '56.50', account: '5100', lines: [bank(6, { text: 'SYNTHETIC PARKING', amount: '56.50', date: '2025-10-02', account: 'Synthetic Card' })], asks: [], needs: [], tick: true };
const READ = { key: key('FILE', 7), group: 'READ', side: 'EXPENSE', name: 'synthetic 7.pdf', copy_file_id: 'Synthetic-Copy-7', state: 'READ' };
const group = (code, rows, more = false, count = rows.length) => ({ code, count, rows, more });
const answer = (over = {}) => ({ ok: true, view: 'LIST', fiscal_year: 2025, year_name: '2025', period_end: '2026-05-31', books: 'WAVE', locked: false, can_confirm: true, counts: { files: 6, payment: 2, open: 2, question: 1, read: 1, booked: 1, lines: 1 },
  no_invoice: { count: 1, sums: [{ currency: 'CAD', total: '20.00' }] }, accounts: { EXPENSE: [{ account: '5000', name: 'Office', role: 'EXPENSE' }, { account: '5100', name: 'Parking & travel', role: 'EXPENSE' }], INCOME: [{ account: '4000', name: 'Sales' }] },
  persons: [{ key: `SHAREHOLDER:${id(70)}`, name: 'Synthetic Shareholder' }, { key: 'OWNER', name: 'Synthetic Owner' }],
  groups: [group('MATCHED', [PAID, BILL]), group('OPEN', [OPEN, NOACCOUNT]), group('QUESTION', [ASK]), group('READ', [READ]), group('LINE', [LINE])], ...over });
const page = (r = answer(), deps = {}, q = {}) => matchHtml(r, 't', CID, q, { y: Y, years: [], company: 'Synthetic Company', ...deps });
const section = (html, code) => html.match(new RegExp(`<section id="group-${code.toLowerCase()}">[^]*?</section>`))?.[0] ?? '';
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/match/${action}">[^]*?</form>`))?.[0];
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
// what a browser sends of a form: the hidden fields, the marked boxes, the texts and the chosen options
function sent(html) {
  const f = new URLSearchParams();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const at = (n) => attrs.match(new RegExp(`\\b${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : at('value') ?? ''));
  }
  return f;
}
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const CONFIRMED = { ok: true, outcome: 'RECORDED', confirmed: 1, counts: { invoices: 1, payments: 0, no_invoice: 0, undone: 0, lines: 1 }, numbers: [{ key: PAID.key, number: 'T-Y25-0001', name: 'T-Y25-0001_$1130.00.pdf' }], left: [], entries: 0, entries_left: [] };

test('the address asks for the list, one group, the purchases without an invoice or the choice for one row, and nothing else', () => {
  const q = (s) => matchQuery(new URL(`https://tfai.test/app/c/x/match${s}`));
  assert.deepEqual(q(''), {});
  assert.deepEqual(q('?side=EXPENSE&group=OPEN&from=50'), { side: 'EXPENSE', group: 'OPEN', offset: 50 });
  assert.deepEqual(q('?side=constructor&group=toString&from=5'), {});
  assert.deepEqual(q('?group=OPEN&from=-1'), { group: 'OPEN' });
  assert.deepEqual(q('?view=none&side=INCOME'), { view: 'NO_INVOICE' });
  assert.deepEqual(q(`?view=choose&key=${LINE.key}`), { view: 'CHOOSE', key: LINE.key });
  assert.deepEqual(q(`?view=choose&key=${PAID.key}&side=EXPENSE`), { view: 'CHOOSE', key: PAID.key, side: 'EXPENSE' });
  assert.deepEqual(q(`?view=choose&key=${PAID.key}`), {}, 'an invoice needs its side');
  assert.deepEqual(q('?view=choose&key=LINE:x'), {});
});

test('the list shows five groups; what the program found is marked, a question never is (16.48)', () => {
  const { status, body } = page();
  assert.equal(status, 200);
  const at = ['Payment found <', 'No payment found <', 'Question <', 'On the statement, no invoice <', 'Waiting to be read <'].map((t) => body.indexOf(`<h2>${t}`));
  assert.ok(at.every((x) => x > 0) && at.every((x, i) => !i || x > at[i - 1]), JSON.stringify(at));
  const marked = [...body.matchAll(/<input type="checkbox" name="(pay|open|ask|line)" value="([^"]+)" aria-label="Mark this row"( checked)?/g)].map((m) => [m[1], m[2], !!m[3]]);
  assert.deepEqual(marked, [['pay', PAID.key, true], ['pay', BILL.key, true], ['open', OPEN.key, true], ['open', NOACCOUNT.key, false], ['ask', ASK.key, false], ['line', LINE.key, true]]);
  assert.ok(!section(body, 'QUESTION').includes('data-marks'), 'no box marks all questions at once');
  assert.ok(section(body, 'MATCHED').includes('data-marks="pay" checked') && section(body, 'OPEN').includes('data-marks="open">'));
  const paid = section(body, 'MATCHED');
  assert.ok(paid.includes('Synthetic &lt;b&gt;Supply&lt;/b&gt;') && !body.includes('<b>Supply'));
  assert.ok(paid.includes('1,130.00') && paid.includes('SYNTHETIC SUPPLY 901') && paid.includes('/open?id=Synthetic-Copy-1"') && paid.includes(`review?id=${id(1)}`) && paid.includes('Proposed by the AI') && paid.includes('Accepted earlier; the payment is new'));
  assert.ok(section(body, 'OPEN').includes('45.20 USD') && section(body, 'OPEN').includes('Choose an account. The row stays unticked until then.') && section(body, 'OPEN').includes('Choose how this invoice was paid.'));
  assert.ok(section(body, 'QUESTION').includes('Only the amount fits this bank line') && section(body, 'QUESTION').includes('The same document twice') && section(body, 'QUESTION').includes(`<option value="LINE:${token(904)}">`));
  assert.ok(section(body, 'LINE').includes('Add the invoice') && section(body, 'LINE').includes('no GST/HST is claimed'));
  assert.ok(section(body, 'READ').includes('Waits to be read') && section(body, 'READ').includes('Read the invoices of Synthetic Company for the fiscal year 2025'));
  assert.ok(!formOf(body, 'confirm').includes('group-read'), 'a file that is not read yet can not be confirmed');
  assert.ok(body.includes('This press books nothing there') && !page(answer({ books: 'OWN' })).body.includes('This press books nothing there'));
  assert.ok(body.includes('Recorded without an invoice') && body.includes('20.00') && body.includes('match?view=none'));
  // each way to pay: an employee or the shareholder pays a purchase, never a sale and never a credit note
  assert.ok(paid.includes('Paid by Synthetic Owner'));
  assert.ok(!page(answer({ groups: [group('MATCHED', [row(8, { side: 'INCOME' }), row(9, { total: '-20.00' })])] })).body.includes('Paid by Synthetic Owner'));
  assert.deepEqual(untranslated(body), []);
});

test('an empty list, a list in pages, a run of the Inbox and a filed year each say what goes on', () => {
  const none = page(answer({ counts: {}, groups: [], no_invoice: { count: 0, sums: [] } })).body;
  assert.ok(none.includes('No new invoice of this fiscal year waits.') && formOf(none, 'start') && !formOf(none, 'confirm'));
  const reading = page(answer({ counts: { read: 1 }, groups: [group('READ', [{ ...READ, state: 'COPY' }])] })).body;
  assert.ok(reading.includes('The list shows an invoice as soon as it is read and reviewed.') && reading.includes('Waits in the Inbox') && !reading.includes('Your AI assistant reads'));
  const many = page(answer({ groups: [group('OPEN', Array.from({ length: 50 }, (_, i) => row(i + 100, { group: 'OPEN', lines: [], payment: 'OPEN' })), true, 120)] }), {}, { group: 'OPEN', offset: 50 }).body;
  assert.ok(many.includes('Rows 51 to 100 of 120') && many.includes('match?group=OPEN&amp;from=100') && many.includes('match?group=OPEN"') && many.includes('Show all groups'));
  assert.ok(formOf(many, 'confirm').includes('name="q_group" value="OPEN"') && formOf(many, 'confirm').includes('name="q_offset" value="50"'));
  const busy = page(answer(), { intake: { request: { state: 'RUNNING' } } }).body;
  assert.ok(busy.includes('The Inbox is being read.') && busy.includes('data-poll') && !page().body.includes('data-poll'));
  const filed = page(answer(), { years: [{ year: 2025, filed: true, closed: false }] }).body;
  assert.ok(formOf(filed, 'start').includes('name="reason_code"') && !formOf(page().body, 'start').includes('name="reason_code"'));
  assert.deepEqual([none, reading, many, busy, filed].flatMap(untranslated), []);
  assert.deepEqual([page({ ok: false, code: 'E-AUTH-SCOPE' }).status, page({ ok: false, code: 'E-YEAR-LOCKED' }).body], [409, '<p>the fiscal year is closed and takes no change</p>']);
});

test('who may not confirm sees the list grey; a closed year takes no press; a held year shows a notice only (16.59)', () => {
  const free = (html) => [...html.matchAll(/<(button|select|textarea|input)\b[^>]*>/g)].map((m) => m[0]).filter((x) => !/type="hidden"/.test(x) && !/ disabled/.test(x));
  const reader = page(answer({ can_confirm: false }), { client: true }).body;
  assert.deepEqual(free(formOf(reader, 'confirm')), []);
  assert.ok(reader.includes('Synthetic Supply 2') && !reader.includes('/review?id=') && !reader.includes('/inbox"'), 'a client reads the rows, without the pages of the CPA');
  const shut = page(answer({ locked: true })).body;
  assert.ok(shut.includes('The fiscal year is closed and takes no change.') && !formOf(shut, 'start'));
  assert.deepEqual(free(formOf(shut, 'confirm')), []);
  const held = page(answer({ held: true, groups: [] })).body;
  assert.ok(held.includes('You see them as soon as the CPA releases the year.') && !formOf(held, 'confirm'));
  assert.deepEqual([reader, shut, held].flatMap(untranslated), []);
});

test('one press sends every marked row with what the page showed, and nothing of the others (16.50)', async () => {
  const f = sent(formOf(page().body, 'confirm'));
  const { calls, call } = recorder({ ...CONFIRMED, confirmed: 4, counts: { invoices: 2, payments: 1, no_invoice: 1, lines: 3 }, left: [] });
  const r = await matchPost('confirm', f, CID, { call });
  assert.equal(calls.length, 1);
  assert.deepEqual([calls[0][0], calls[0][1].company_id, calls[0][1].fiscal_year], ['invoice_press_confirm', CID, 2025]);
  assert.deepEqual(calls[0][1].rows, [
    { key: PAID.key, account: '5000', record_id: id(501), payment: 'BANK', lines: [token(901)], seen: [] },
    { key: BILL.key, account: '5000', payment: 'BANK', lines: [token(905)], seen: [] },
    { key: OPEN.key, account: '5000', record_id: id(502), payment: 'OPEN', seen: [] },
    { key: LINE.key, account: '5100', lines: [token(6)] }]);
  assert.deepEqual([r.ok, r.text, r.view], [true, '4 rows are confirmed.', '']);
  assert.ok(r.more.includes('2 invoices accepted') && r.more.includes('3 bank lines confirmed') && r.more.includes('1 payment of an accepted invoice confirmed') && r.more.includes('1 purchase recorded without an invoice') && r.more.includes('T-Y25-0001_$1130.00.pdf'));
  assert.deepEqual(untranslated(r.more), []);
  const nothing = await matchPost('confirm', new URLSearchParams({ q_side: 'EXPENSE', q_group: 'OPEN', q_offset: '50' }), CID, { call });
  assert.deepEqual([nothing.ok, nothing.text, nothing.view, calls.length], [false, 'Not done: mark at least one row.', '?side=EXPENSE&group=OPEN&from=50', 1]);
});

test('each way to pay goes out as it was chosen; a marked row without one stays with its reason and the others go', async () => {
  const f = sent(formOf(page().body, 'confirm'));
  f.append('open', NOACCOUNT.key);
  f.append('ask', ASK.key);
  f.set(`p_${ASK.key}`, `LINE:${token(904)}`);
  f.set(`n_${ASK.key}`, 'the same supplier under its trade name');
  f.set(`p_${OPEN.key}`, `PERSON:SHAREHOLDER:${id(70)}`);
  f.set(`p_${PAID.key}`, 'CASH');
  f.set(`a_${PAID.key}`, '5100');
  const { calls, call } = recorder({ ...CONFIRMED, confirmed: 5 });
  const r = await matchPost('confirm', f, CID, { call });
  const rows = Object.fromEntries(calls[0][1].rows.map((x) => [x.key, x]));
  assert.deepEqual(rows[ASK.key], { key: ASK.key, account: '5000', record_id: id(504), payment: 'BANK', lines: [token(904)], seen: ['AMOUNT_ONLY', 'DUPLICATE'], reason: 'the same supplier under its trade name' });
  assert.deepEqual([rows[OPEN.key].payment, rows[OPEN.key].person, rows[PAID.key].payment, 'lines' in rows[PAID.key], rows[PAID.key].account], ['PERSON', `SHAREHOLDER:${id(70)}`, 'CASH', false, '5100']);
  assert.ok(!(NOACCOUNT.key in rows));
  assert.deepEqual(r.left, [{ key: NOACCOUNT.key, name: 'Synthetic Supply 3', code: 'PAYMENT' }]);
  // the page opens again with the row marked red, still marked, and with what was typed
  const again = page(answer(), { typed: f, left: r.left }).body;
  assert.match(section(again, 'OPEN'), new RegExp(`<tr class="bad"><td><input type="checkbox" name="open" value="${NOACCOUNT.key}" aria-label="Mark this row" checked>`));
  assert.ok(section(again, 'QUESTION').includes('value="the same supplier under its trade name"') && section(again, 'QUESTION').includes(`<option value="LINE:${token(904)}" selected>`));
  assert.ok(section(again, 'MATCHED').includes('<option value="CASH" selected>'));
  // a row that changed meanwhile shows the state of now, not what was typed for the old one
  const moved = page(answer(), { typed: f, left: [{ key: PAID.key, code: 'E-PRESS-CHANGED' }] }).body;
  assert.ok(section(moved, 'MATCHED').includes('<option value="BANK" selected>') && section(moved, 'MATCHED').includes('the row changed after the list was opened; look at it again'));
  assert.deepEqual([r.more, again, moved].flatMap(untranslated), []);
});

test('a long list goes out in calls of at most fifty rows, and what one bank line pays stays in one call (16.49)', async () => {
  const rows = Array.from({ length: 60 }, (_, i) => row(i + 100));
  const together = [148, 149, 150].map((n) => key('SRC', n));
  for (const x of rows) if (together.includes(x.key)) Object.assign(x, { how: 'TOGETHER', with: together.filter((k) => k !== x.key), lines: [bank(999, { amount: '339.00' })] });
  const f = sent(formOf(page(answer({ groups: [group('MATCHED', rows)] })).body, 'confirm'));
  const { calls, call } = recorder({ ...CONFIRMED, confirmed: 30, counts: { invoices: 30 }, numbers: [] });
  const r = await matchPost('confirm', f, CID, { call });
  const keys = calls.map(([, p]) => p.rows.map((x) => x.key));
  assert.ok(keys.every((k) => k.length <= 50) && keys.flat().length === 60 && new Set(keys.flat()).size === 60, JSON.stringify(keys.map((k) => k.length)));
  assert.equal(keys.filter((k) => together.some((t) => k.includes(t))).length, 1);
  assert.equal(r.text, '60 rows are confirmed.');
  // a refusal of the second call keeps what the first one confirmed on the page
  const stop = recorder({ ...CONFIRMED, confirmed: 48 }, { ok: false, code: 'E-YEAR-LOCKED' });
  const half = await matchPost('confirm', f, CID, stop);
  assert.deepEqual([half.ok, half.text], [false, 'Not done: the fiscal year is closed and takes no change.']);
  assert.ok(half.more.includes('T-Y25-0001') && half.typed === f);
});

test('the rows that the database leaves say why, and the entries for the other program lead to the ledger page (16.52, 16.58)', async () => {
  const f = sent(formOf(page().body, 'confirm'));
  const left = [{ key: PAID.key, name: 'Synthetic <i>one</i>', code: 'E-STATE-TRANSITION' }, { key: OPEN.key, name: 'Synthetic two', code: 'E-PRESS-AMOUNT', paid: '100.00', open: '13.00', currency: 'CAD' }];
  const r = await matchPost('confirm', f, CID, recorder({ ...CONFIRMED, confirmed: 0, counts: {}, numbers: [], left, entries: 0 }));
  assert.deepEqual([r.ok, r.text], [false, 'No row was confirmed.']);
  assert.ok(r.more.includes('it is confirmed already') && r.more.includes('Synthetic &lt;i&gt;one&lt;/i&gt;') && r.more.includes('100.00') && r.more.includes('the bank line has another amount; write the reason'));
  const wave = await matchPost('confirm', f, CID, recorder({ ...CONFIRMED, entries: 3, entries_left: [{ key: OPEN.key, name: 'Synthetic two', code: 'E-ACCOUNT-UNMAPPED' }] }));
  assert.ok(wave.ok && wave.more.includes('3 entries were added to the list of entries to make in the other program.') && wave.more.includes(`/app/c/${CID}/ledger`) && wave.more.includes('No entry could be prepared for these invoices.'));
  assert.deepEqual([r.more, wave.more].flatMap(untranslated), []);
});

test('the button takes in the Inbox: it tells how many are new, which files wait for a person, and asks a filed year for its reason (16.51)', async () => {
  const form = (o = {}) => new URLSearchParams({ q_side: 'EXPENSE', fiscal_year: '2025', period_end: '2026-05-31', ...o });
  let use = recorder({ ok: true, fiscal_year: 2025, accepted: 2, waiting: [{ name: 'synthetic three.pdf', file_id: 'Synthetic-File-3', findings: [{ code: 'DUPLICATE', name: 'synthetic two.pdf' }] }], requested: true, request_id: id(1), state: 'REQUESTED' });
  const r = await matchPost('start', form(), CID, use);
  assert.deepEqual(use.calls, [['invoice_collect', { company_id: CID, fiscal_year: 2025, period_end: '2026-05-31' }]]);
  assert.deepEqual([r.ok, r.view, r.text, r.woke.tool], [true, '?side=EXPENSE', 'The Inbox is being read. New invoices join the list as soon as they are read.', 'invoice_collect']);
  assert.ok(r.more.includes('2 new invoices are taken in.') && r.more.includes('synthetic three.pdf'));
  use = recorder({ ok: true, fiscal_year: 2025, accepted: 0, requested: false });
  assert.equal((await matchPost('start', form(), CID, use)).text, 'The list is up to date.');
  use = recorder({ ok: false, code: 'E-REASON-MISSING' });
  const filed = await matchPost('start', form({ reason_code: 'WRONG_AMOUNT', reason: '' }), CID, use);
  assert.deepEqual([filed.ok, filed.text, use.calls[0][1].reason_code], [false, 'Not done: the return of this year is filed; choose the reason of the change.', 'WRONG_AMOUNT']);
  assert.deepEqual(untranslated(r.more), []);
  assert.ok(formOf(matchPanel('t', CID, 'EXPENSE', Y, []), 'start').includes('name="q_side" value="EXPENSE"') && matchPanel('t', CID, 'EXPENSE', Y, []).includes('match?side=EXPENSE'));
  assert.deepEqual([await matchPost('all', form(), CID, use), await matchPost('start', form(), 'x', use)], [null, null]);
});

const NONE = (rows, over = {}) => ({ ok: true, view: 'NO_INVOICE', fiscal_year: 2025, locked: false, can_confirm: true, no_invoice: { count: rows.length, sums: rows.length ? [{ currency: 'CAD', total: '56.50' }] : [] }, rows, ...over });
const MARKED = { key: LINE.key, date: '2025-10-02', text: 'SYNTHETIC PARKING', amount: '56.50', currency: 'CAD', bank_account: 'Synthetic Card', account: '5100', note: 'synthetic <i>note</i>', marked_by: 'Synthetic CPA', marked_at: '2025-12-01T10:00:00Z' };

test('the purchases without an invoice stand in one list with their sum; each takes its invoice later or gives the mark back (16.61)', async () => {
  const { body } = page(NONE([MARKED]), {}, { view: 'NO_INVOICE' });
  assert.ok(body.includes('Purchases without an invoice') && body.includes('No GST/HST is claimed for them') && body.includes('synthetic &lt;i&gt;note') && body.includes(`match?view=choose&amp;key=${encodeURIComponent(LINE.key)}`));
  assert.match(body, /<tr class="total"><td><\/td><td>Total<\/td><td class="num"><span translate="no">56\.50<\/span>/);
  assert.ok(page(NONE([]), {}, { view: 'NO_INVOICE' }).body.includes('No purchase of this fiscal year is recorded without an invoice.'));
  assert.ok(/<button disabled/.test(formOf(page(NONE([MARKED], { can_confirm: false }), {}, { view: 'NO_INVOICE' }).body, 'undo')));
  const f = sent(formOf(body, 'undo'));
  f.set('reason', 'the invoice was found');
  const { calls, call } = recorder({ ...CONFIRMED, counts: { undone: 1 }, numbers: [] });
  const r = await matchPost('undo', f, CID, { call });
  assert.deepEqual(calls[0][1].rows, [{ key: LINE.key, undo: true, reason: 'the invoice was found' }]);
  assert.deepEqual([r.ok, r.view, r.text], [true, '?view=none', 'The mark is taken back. The purchase stands in the list again.']);
  assert.deepEqual(untranslated(body), []);
});

test('a purchase without an invoice takes the paper that a person chooses, and an invoice the bank lines (16.62, 16.65)', async () => {
  const papers = { ok: true, view: 'CHOOSE', key: LINE.key, fiscal_year: 2025, locked: false, can_confirm: true, line: LINE.lines[0], accounts: [{ account: '5000', name: 'Office' }], rows: [row(20, { total: '56.50', asks: ['AMOUNT_ONLY'] }), row(21, { total: '60.00', asks: ['DUPLICATE'] })] };
  const one = page(papers, {}, { view: 'CHOOSE', key: LINE.key }).body;
  assert.ok(one.includes('SYNTHETIC PARKING') && one.includes('60.00') && one.includes('The same document twice') && !one.includes('Only the amount fits this bank line') && !/type="radio"[^>]* checked/.test(one), 'the program chooses none');
  const f = sent(formOf(one, 'join'));
  let use = recorder(CONFIRMED);
  const none = await matchPost('join', f, CID, use);
  assert.deepEqual([none.ok, none.text, use.calls.length], [false, 'Not done: choose the invoice.', 0]);
  f.set('paper', back(one.match(/name="paper" value="([^"]+)"/)[1]));
  const r = await matchPost('join', f, CID, use);
  assert.deepEqual(use.calls[0][1].rows, [{ key: key('SRC', 20), record_id: id(520), payment: 'BANK', lines: [token(6)], account: '5000', seen: ['AMOUNT_ONLY'] }]);
  assert.deepEqual([r.ok, r.text], [true, 'The invoice and its payment are confirmed.']);
  // another amount is not joined without a reason, and the choice stays on the page
  use = recorder({ ...CONFIRMED, confirmed: 0, numbers: [], left: [{ key: key('SRC', 21), name: 'x', code: 'E-PRESS-AMOUNT', paid: '56.50', open: '3.50', currency: 'CAD' }] });
  const no = await matchPost('join', f, CID, use);
  assert.deepEqual([no.ok, no.view, no.text], [false, `?view=choose&key=${encodeURIComponent(LINE.key)}`, 'Not done: the bank line has another amount; write the reason.']);
  assert.match(page(papers, { typed: no.typed }, { view: 'CHOOSE', key: LINE.key }).body, /type="radio"[^>]* checked/);
  const lines = { ok: true, view: 'CHOOSE', key: PAID.key, side: 'EXPENSE', fiscal_year: 2025, locked: false, can_confirm: true, row: PAID, accounts: [], rows: [bank(901), bank(902), bank(903)] };
  const two = page(lines, {}, { view: 'CHOOSE', key: PAID.key, side: 'EXPENSE' }).body;
  const g = sent(formOf(two, 'join'));
  assert.deepEqual(g.getAll('line'), [token(901)]);
  g.append('line', token(902));
  g.append('line', 'x');
  g.set('reason', 'paid in two parts');
  use = recorder(CONFIRMED);
  await matchPost('join', g, CID, use);
  assert.deepEqual(use.calls[0][1].rows, [{ key: PAID.key, record_id: id(501), payment: 'BANK', lines: [token(901), token(902)], account: '5000', reason: 'paid in two parts', seen: [] }]);
  g.delete('line');
  assert.equal((await matchPost('join', g, CID, use)).text, 'Not done: choose the bank line.');
  const empty = page({ ...lines, rows: [] }, {}, { view: 'CHOOSE', key: PAID.key, side: 'EXPENSE' }).body;
  assert.ok(empty.includes('No bank line that fits is here.') && !formOf(empty, 'join'));
  assert.deepEqual([one, two, empty, no.more].flatMap(untranslated), []);
});

test('the earlier files show their old and new names before the one press; a file with several invoices keeps its name (16.60)', async () => {
  assert.deepEqual([processedQuery(new URL('https://tfai.test/x?view=rename')), processedQuery(new URL('https://tfai.test/x?view=other'))], [{ view: 'RENAME' }, {}]);
  const files = Array.from({ length: 230 }, (_, i) => ({ source_id: id(i + 1), copy_file_id: `Synthetic-Copy-${i + 1}`, number: `T-Y25-${String(i + 1).padStart(4, '0')}`, name: `T-Y25-${String(i + 1).padStart(4, '0')}.pdf`, new_name: `T-Y25-${String(i + 1).padStart(4, '0')}_$113.00.pdf` }));
  const kept = [{ copy_file_id: 'Synthetic-Copy-900', name: 'synthetic three in one.pdf', numbers: ['T-Y25-0301', 'T-Y25-0302', 'T-Y25-0303'] }];
  const show = (over) => processedPage({ ok: true, view: 'RENAME', count: 230, can_rename: true, files, kept, ...over }, 't', CID, { view: 'RENAME' }, { y: Y });
  const { status, body } = show();
  assert.equal(status, 200);
  assert.ok(body.includes('T-Y25-0001.pdf') && body.includes('T-Y25-0001_$113.00.pdf') && body.includes('T-Y25-0301, T-Y25-0302, T-Y25-0303') && body.includes('These files keep their names'));
  assert.ok(/<button disabled/.test(show({ can_rename: false }).body) && show({ files: [], kept: [] }).body.includes('Every invoice has its number and its amount in its name.'));
  const f = sent(body.match(/<form method="post" action="\/app\/processed\/rename">[^]*?<\/form>/)[0]);
  const use = recorder({ ok: true, outcome: 'RECORDED', files: 200, left: [] }, { ok: true, outcome: 'RECORDED', files: 30, left: [] });
  const r = await renamePost(f, CID, use);
  assert.deepEqual(use.calls.map(([t, p]) => [t, p.source_ids.length]), [['copy_rename', 200], ['copy_rename', 30]]);
  assert.deepEqual([r.ok, r.text], [true, '230 files get their new names.']);
  assert.equal((await renamePost(new URLSearchParams({ sources: 'x' }), CID, use)).ok, false);
  assert.deepEqual([body, show({ files: [], kept: [] }).body].flatMap(untranslated), []);
});

test('every label and every refusal of the page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(matchLabels().filter((x) => t(x) === null), []);
  for (const code of ['E-PRESS-CHANGED', 'E-PRESS-LINE', 'E-PRESS-LINE-USED', 'E-PRESS-AMOUNT', 'E-PRESS-TOGETHER', 'E-PRESS-ACCOUNT', 'E-PRESS-PERSON', 'E-INPUT-REASON', 'E-CONFIRM-PERSON', 'E-YEAR-LOCKED', 'NOTHING', 'PAYMENT']) assert.ok(t(`Not done: ${matchRefusal({ code })}.`), code);
  for (const x of ['No row was confirmed.', '1 row is confirmed.', '12 rows are confirmed.', 'The list is up to date.', 'The new invoices join the list as soon as they are read.', '1 file gets its new name.', '12 files get their new names.', 'Not done: no file waits for a new name.',
    'The Inbox is being read. New invoices join the list as soon as they are read.', 'The invoice and its payment are confirmed.', 'The mark is taken back. The purchase stands in the list again.']) assert.ok(t(x), x);
});
