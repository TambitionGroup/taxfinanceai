// Step 4 of the next version: the page Bookkeeping (bookkeeping_view.js; TFAI-NVR-002 OD-161, R-195 to R-197). What the page shows
// and what its three forms send; the rules have their tests in tests/test_statement_batch.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { bookkeepingHtml, bookkeepingLabels, bookkeepingQuery, bookkeepingRead, linesPost } from '../src/bookkeeping_view.js';
import { forClient, forRights } from '../src/role_view.js';
import { pageRequest } from '../src/page_reads.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const u = (n) => `${String(n).padStart(8, '0')}-0000-4000-8000-000000000000`;
const CID = u(9), ST = u(10);
const Y = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31' };
const line = (i, over = {}) => ({ line_id: u(100 + i), statement_id: ST, line_no: i, date: '2025-07-01', description: `SYNTHETIC <b>${i}</b>`, out_minor: 1000 * i, currency: 'CAD', class: 'OPERATING_EXPENSE', mark: `${i}.1.1`, ...over });
const R = { ok: true, accounts: [{ account_id: u(1), account: 'Chequing', kind: 'BANK', currency: 'CAD' }], waiting: [{ account_id: u(1), account: 'Chequing', kind: 'BANK', currency: 'CAD', statements: 1, lines: 3, in_minor: 500000, out_minor: 4000, to_clarify: 1 }],
  statements: [{ statement_id: ST, account_id: u(1), source_id: u(20), from: '2025-07-01', to: '2025-07-31', currency: 'CAD', opening_minor: 100, closing_minor: 496100, in_minor: 500000, out_minor: 4000, lines: 4, waiting: 3 }],
  lines: [line(1), line(2, { in_minor: 500000, out_minor: null, class: 'REVENUE_RECEIPT', corrected: true }), line(3, { class: 'UNRESOLVED' }), line(4, { confirmation: { basis: 'BEFORE', at: '2026-01-01T00:00:00Z' } })],
  failed: [{ statement_id: u(11), account_id: u(1), source_id: u(21), from: '2025-08-01', to: '2025-08-31', reason: 'BALANCE_MISMATCH', currency: 'CAD', opening_minor: 0, closing_minor: 1100, difference_minor: 100 }],
  missing: [{ account_id: u(1), account: 'Chequing', from: '2025-09-01', to: '2025-09-30' }], originals: { [u(20)]: { file_id: 'Synthetic-1', name: 'july.pdf' }, [u(21)]: { file_id: 'Synthetic-2', name: 'august.pdf' }, [u(22)]: { file_id: 'Synthetic-3', name: 'bill.pdf' } },
  notes: [{ line_id: u(101), note: 'Chairs', source_id: u(22) }], papers: [{ line_id: u(102), source_id: u(22), party: 'Synthetic Supply', number: 'T-1', side: 'EXPENSE' }],
  readings: [{ record_id: u(30), source_id: u(21), kind: 'BANK_STATEMENT', reasons: ['READINGS_DIFFER'] }], repeated: [{ source_id: u(20), name: 'july (1).pdf' }] };
const Q = { line: '', statement: '', account: '', month: '', all: false, question: false };
const DOCS = [{ source_id: u(22), party: 'Synthetic Supply', number: 'T-1', issue: '2025-07-01', total_minor: 1000, currency: 'CAD' }];
const page = (r = R, q = {}, more = {}) => bookkeepingHtml(r, 't', CID, { ...Q, ...q }, { y: Y, years: [], docs: DOCS, ...more });
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/lines/${action}"[^>]*>[^]*?</form>`))?.[0];

test('one row for one transaction, with the original, the use, the paper and the state; nothing of a statement runs as markup', () => {
  const { status, body } = page();
  assert.equal(status, 200);
  const rows = [...body.matchAll(/<table class="lines">([^]*?)<\/table>/g)][0][1].match(/<tr/g).length;
  assert.equal(rows, 5, 'the head and four lines');
  assert.ok(body.includes('SYNTHETIC &lt;b&gt;1&lt;/b&gt;') && !body.includes('<b>1</b>'));
  assert.ok(body.includes('5,000.00') && body.includes('Chairs') && body.includes('Synthetic Supply T-1') && body.includes('To be clarified') && body.includes('Accepted earlier') && body.includes('Corrected'));
  assert.match(body, new RegExp(`\\?line=${u(101)}`), 'the state leads to the history');
  assert.ok(!/<input type="text"[^>]*name="(amount|date|description)/.test(body), 'no figure is typed over in the list (11.23)');
});

test('what stays out is named with its reason and difference; the others go on', () => {
  const { body } = page();
  const out = body.match(/<section class="notice warn" id="outside">[^]*?<\/section>/)[0];
  assert.match(out, /The balances and the lines do not add up<\/strong>, <span>Amount of the difference<\/span>: <b>1\.00<\/b>/);
  assert.ok(out.includes(`?statement=${u(11)}`) && out.includes('Two readings of this statement differ.') && out.includes(`/confirm/${u(30)}`) && out.includes('No statement for these days') && out.includes('july (1).pdf'));
  assert.ok(formOf(body, 'confirm'), 'the good statements can be confirmed');
  assert.ok(!page({ ...R, failed: [], missing: [], readings: [], repeated: [] }).body.includes('id="outside"'));
});

test('one press carries exactly the lines shown that wait, never a confirmed one; a list with a part of the lines has no press', () => {
  const f = formOf(page().body, 'confirm');
  assert.deepEqual([...f.matchAll(/name="statement" value="([^"]*)"/g)].map((m) => m[1]), [`${ST} 1.1.1 2.1.1 3.1.1`]);
  assert.match(page().body, /<td class="num">1<\/td><td class="num">3<\/td><td class="num">5,000\.00<\/td><td class="num">40\.00<\/td>/, 'statements, lines and sums before the press');
  const q = page(R, { question: true }).body;
  assert.ok(!formOf(q, 'confirm') && q.includes('Show all lines to confirm them.'));
  assert.equal(q.match(/name="line"/g).length, 1, 'only the line with a question');
  assert.ok(!formOf(page({ ...R, waiting: [], lines: [R.lines[3]] }).body, 'confirm'));
});

test('a client says what a line is for and confirms nothing; the CPA and the owner have every control', () => {
  const c = forClient(page().body);
  assert.match(formOf(c, 'confirm'), /<button disabled>/);
  assert.ok(!formOf(c, 'answer').includes('disabled'));
  assert.ok(!forRights(page().body, { holder: true, cpaDoes: true }).includes('disabled'));
  assert.ok(forRights(page().body, { suspended: true }).includes('disabled'));
});

test('the answer goes for all marked lines at once, with a reason only in a filed year', async () => {
  assert.ok(!formOf(page().body, 'answer').includes('name="reason_code"'));
  assert.match(formOf(page(R, {}, { years: [{ ...Y, filed: true }] }).body, 'answer'), /name="reason_code"[^]*<input type="text" name="reason"/);
  const sent = [];
  const call = async (tool, input) => { sent.push([tool, input]); return { ok: true, outcome: 'RECORDED', lines: 2, changed: 2, confirmed: 1 }; };
  const form = new FormData();
  for (const [k, v] of [['line', u(101)], ['line', u(102)], ['line', u(102)], ['line', 'x'], ['class', 'CAPITAL_EXPENDITURE'], ['note', ' Desk '], ['source_id', 'NONE'], ['back', '?state=ALL']]) form.append(k, v);
  const r = await linesPost('answer', form, CID, { call });
  assert.deepEqual(sent, [['line_answer', { company_id: CID, line_ids: [u(101), u(102)], class: 'CAPITAL_EXPENDITURE', note: 'Desk', source_id: '' }]]);
  assert.deepEqual([r.ok, r.view, r.text], [true, '?state=ALL', 'Lines changed: 2. Confirmed with it: 1.']);
  const none = new FormData();
  assert.equal((await linesPost('answer', none, CID, { call })).text, 'Not done: mark at least one line.');
  none.append('line', u(101)); none.append('back', 'https://example.org');
  const no = await linesPost('answer', none, CID, { call });
  assert.deepEqual([no.ok, no.view, sent.length], [false, '', 1]);
});

test('the confirmation sends what the page held; a line that changed meanwhile is marked and nothing is said to be confirmed', async () => {
  const form = new FormData(); form.append('statement', `${ST} 1.1.1 2.1.1`); form.append('statement', `${u(12)} 1.1.1`);
  let sent;
  const with_ = (answer) => linesPost('confirm', form, CID, { call: async (tool, input) => { sent = [tool, input]; return answer; } });
  const r = await with_({ ok: true, outcome: 'RECORDED', lines: 3, statements: 2, to_clarify: 1 });
  assert.deepEqual(sent, ['line_confirm', { company_id: CID, statements: [{ statement_id: ST, lines: '1.1.1 2.1.1' }, { statement_id: u(12), lines: '1.1.1' }] }]);
  assert.equal(r.text, 'Lines confirmed: 3, in statements: 2. To be clarified: 1.');
  assert.equal((await with_({ ok: true, outcome: 'UNCHANGED' })).text, 'These lines were confirmed already. Nothing changed.');
  const bad = await with_({ ok: false, code: 'E-LINE-CHANGED', items: [{ statement_id: ST, line_no: 2 }] });
  assert.ok(!bad.ok && bad.text.includes('a line changed after this page was opened'));
  assert.match(page(R, {}, { bad: bad.bad }).body, new RegExp(`<tr class="bad"><td><input type="checkbox" name="line" value="${u(102)}"`));
});

test('a line is corrected beside the original: only what was changed is sent, with its version; the history shows every version', async () => {
  const one = { ...R, statements: [], lines: R.lines.slice(0, 2) };
  const r = page(one, { statement: u(11) });
  assert.ok(r.frame && r.body.includes('/file/d/Synthetic-2/preview'));
  const f = formOf(r.body, 'correct');
  assert.match(f, /name="a_1" value="10\.00"/);
  const fresh = () => {
    const x = new FormData();
    for (const m of f.matchAll(/name="([^"]+)" value="([^"]*)"/g)) if (!/^r_/.test(m[1])) x.append(m[1], m[2].replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>'));
    x.append('r_1', 'OUT'); x.append('r_2', 'IN'); x.append('reason_code', 'WRONG_AMOUNT');
    return x;
  };
  const sent = [];
  const call = async (tool, input) => { sent.push(input); return { ok: true, outcome: 'RECORDED', lines: 1, balance_state: 'BALANCED' }; };
  assert.equal((await linesPost('correct', fresh(), CID, { call })).text, 'Not done: no line was changed.');
  const form = fresh(); form.set('a_1', '11.00'); form.append('reason', 'Typed from the paper');
  const done = await linesPost('correct', form, CID, { call });
  assert.deepEqual(sent.map((x) => [x.statement_id, x.lines]), [[u(11), [{ line_no: 1, version_no: 1, amount: '11.00' }]]]);
  assert.deepEqual([done.ok, done.view, sent[0].reason_code, sent[0].reason], [true, '', 'WRONG_AMOUNT', 'Typed from the paper']);
  const h = page({ ok: true, line_id: u(101), statement_id: ST, source_id: u(20), line_no: 1, originals: R.originals, classes: [{ class: 'UNRESOLVED', basis: 'NONE', at: '2026-01-01T00:00:00Z' }], notes: [],
    versions: [{ version_no: 1, date: '2025-07-01', amount_minor: 1000, currency: 'CAD', description: 'x', confirmation: { basis: 'PERSON', by: 'Synthetic CPA', at: '2026-01-01T00:00:00Z' }, replaced_at: '2026-01-02T00:00:00Z', reason: 'Wrong amount' },
      { version_no: 2, date: '2025-07-01', amount_minor: 1100, currency: 'CAD', description: 'x' }] }, { line: u(101) }).body;
  assert.ok(h.includes('10.00') && h.includes('11.00') && h.includes('Synthetic CPA') && h.includes('Waits for the confirmation'));
});

test('a refused correction keeps what the person changed and nothing else, so that a correction of another person is never undone', async () => {
  const one = { ...R, statements: [], lines: R.lines.slice(0, 2) };
  const f = formOf(page(one, { statement: u(11) }).body, 'correct');
  const fresh = () => {
    const x = new FormData();
    for (const m of f.matchAll(/name="([^"]+)" value="([^"]*)"/g)) if (!/^r_/.test(m[1])) x.append(m[1], m[2].replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>'));
    x.append('r_1', 'OUT'); x.append('r_2', 'IN'); x.append('reason_code', 'WRONG_AMOUNT');
    return x;
  };
  const form = fresh(); form.set('a_1', '11.00');
  const r = await linesPost('correct', form, CID, { call: async () => ({ ok: false, code: 'E-LINE-CHANGED', row: 1 }) });
  assert.equal(r.ok, false);
  assert.deepEqual([...form.keys()].filter((k) => /^[adrt]_/.test(k)), ['a_1'], 'only the field that this person changed stands in the page again');
  assert.deepEqual([r.typed.own, Object.keys(r.typed.was)], [[1], ['1', '2']]);
  // meanwhile both lines were corrected by somebody else: both are marked, and the one that is typed over says what it reads now
  const now = page({ ...one, lines: [line(1, { out_minor: 4200, mark: '1.2.1' }), line(2, { in_minor: 700000, out_minor: null, mark: '2.2.1' })] }, { statement: u(11) }, { typed: r.typed }).body;
  const rows = formOf(now, 'correct').match(/<tr[^>]*>[^]*?<\/tr>/g).filter((x) => /name="a_/.test(x));
  assert.deepEqual(rows.map((x) => [x.includes('Now it reads'), /class="bad"/.test(x)]), [[true, true], [false, true]]);
  assert.ok(rows[0].includes('42.00'));
  // a refusal of the database names the field of its line
  const wrong = fresh(); wrong.set('d_2', '2025-07-05'); wrong.set('t_1', 'Synthetic');
  for (const [field, name] of [['date', 'd_2'], ['amount', 'a_2'], ['description', 't_2']]) assert.equal((await linesPost('correct', wrong, CID, { call: async () => ({ ok: false, code: 'E-INPUT', row: 2, field }) })).why.field, name);
  const none = fresh(); none.set('t_1', '  ');
  const empty = await linesPost('correct', none, CID, { call: async () => assert.fail('nothing is sent') });
  assert.deepEqual([empty.ok, empty.why.field], [false, 't_1']);
});

test('more lines than one step takes are refused, never cut; a statement over two years names its other lines', async () => {
  const form = new FormData();
  for (let i = 0; i < 501; i += 1) form.append('line', u(1000 + i));
  form.append('note', 'Synthetic');
  const r = await linesPost('answer', form, CID, { call: async () => assert.fail('nothing is sent') });
  assert.equal(r.text, 'Not done: mark at most 500 lines at once.');
  const body = (x) => page({ ...R, statements: [{ ...R.statements[0], ...x }] }).body;
  assert.ok(body({ others: 2, others_waiting: 1 }).includes('2 lines of this statement lie outside the days shown here.') && body({ others: 2, others_waiting: 1 }).includes('1 of them waits for the confirmation.'));
  assert.ok(!body({}).includes('outside the days shown'));
});

test('the address chooses the month and the account; the page asks the database once', () => {
  const url = new URL(`https://a.example/app/c/${CID}/bookkeeping?month=2025-02&account=${u(1)}&state=ALL&line=x`);
  assert.deepEqual(bookkeepingRead(url), { input: { state: 'ALL', account_id: u(1), from: '2025-02-01', to: '2025-02-28' }, year: 'FY' });
  assert.equal(bookkeepingQuery(new URL('https://a.example/?month=2025-13')).month, '');
  const reads = pageRequest({ name: 'book', cid: CID }, new URL('https://a.example/')).reads;
  assert.deepEqual(reads.slice(-2).map((x) => [x.tool, x.year]), [['line_confirm_list', 'FY'], ['invoice_documents', 'FY']]);
  assert.match(page(R, {}).body, /<option value="2026-05"/);
});

test('every fixed text has its Chinese text', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(bookkeepingLabels().filter((x) => t(x) === null), []);
  for (const html of [page().body, page(R, { question: true }).body, page({ ...R, lines: [], statements: [], waiting: [] }).body, page(R, { statement: u(11) }).body]) assert.deepEqual(untranslated(html), []);
});
