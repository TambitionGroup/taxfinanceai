// Step 5 of the next version: the reconciliation on the page Ledger and comparison (rec_view.js, ledger_view.js; TFAI-NVR-002, R-086 to
// R-092, R-175, R-193). What the page shows and what its forms send; the comparison itself has its tests in
// tests/test_reconcile_year.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ledgerHtml, ledgerPost, ledgerQuery } from '../src/ledger_view.js';
import { makeTranslator } from '../src/lang.js';
import { recHtml, recPost, recQuery, recRefusal } from '../src/rec_view.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111', RUN = '22222222-2222-4222-8222-222222222222', OLD = '33333333-3333-4333-8333-333333333333', DOC = '44444444-4444-4444-8444-444444444444', ADJ = '55555555-5555-4555-8555-555555555555', ACC = '66666666-6666-4666-8666-666666666666', LINE = '77777777-7777-4777-8777-777777777777';
const Y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
const url = (q) => new URL(`https://app.invalid/app/x${q}`);
const doc = (over = {}) => ({ type: 'DOC', id: DOC, source_id: DOC, side: 'EXPENSE', day: '2026-05-20', text: 'Synthetic Supplies', number: 'S-1', amount: 11300, ...over });
const row = (over = {}) => ({ key: 'r1', account: '5200', day: '2026-05-20', text: 'Synthetic <b>office</b>', amount: 13100, entry: 'JE-1', ...over });
const item = (over = {}) => ({ key: `DOC:${DOC}`, source: 'INVOICES', group: 'DIFFERS', code: 'AMOUNT', state: 'OPEN', text: 'Synthetic Supplies', number: 'S-1', amount: 11300, ledger: 13100, difference: 1800, diffs: ['AMOUNT'], docs: [doc()], rows: [row()], ...over });
const answer = (over = {}) => ({ ok: true, fiscal_year: 2026, year_name: '2026', period_from: '2026-01-01', period_end: '2026-12-31', stage: 'OPEN', currency: 'CAD', open: [], open_count: 0, runs: [], items: [], total: 0, start: 0, left: 0, proposed: 0, groups: {}, counts: {}, gaps: [], accounts: [], choices: [], entries: [], ...over });
const ran = (over = {}) => answer({ run: { run_id: RUN, run_at: '2027-03-10T15:00:00Z', by: 'Synthetic Person', latest: true, current: true }, counts: { INVOICES: { n: 4, agrees: 3, open: 1, explained: 0 }, BANK: { n: 40, agrees: 40, open: 0, explained: 0 } }, groups: { AGREES: 43 }, ...over });
const show = (r, opt = {}) => recHtml(r, 't', CID, { y: Y, ...opt });
const plain = (t) => t.replace(/<[^>]*>/g, '');

test('while something is open the control is grey, every point is named with its way, and the interim view is offered (11.1, 11.12)', () => {
  const open = [{ code: 'LINES_UNCONFIRMED', statement_id: OLD, account_id: ACC, name: 'Synthetic Bank', from: '2026-05-01', to: '2026-05-31', count: 2 }, { code: 'INVOICES_WAITING', count: 1 }, { code: 'BANK_ACCOUNT_NOT_LINKED', account_id: ACC, name: 'Synthetic Card' }, { code: 'EARLY_ROWS', count: 2, year: '2025' }];
  let t = show(answer({ open, open_count: 4 }));
  assert.match(t, /<button disabled>[^]*?Reconcile<\/button>/);
  for (const x of [`/app/c/${CID}/bookkeeping?statement=${OLD}`, `/app/c/${CID}/review`, `/app/c/${CID}/import?year=2025#early`, 'href="#accounts"', '/ledger?interim=1#reconcile', '2026-05-01 to 2026-05-31', 'Synthetic Bank']) assert.ok(t.includes(x), x);
  assert.ok(!t.includes('Not reconciled yet'));
  t = show(answer({ open, open_count: 2, interim: true, items: [item({ group: 'WAITING', code: 'NOT_REVIEWED', open: true, ledger: undefined, difference: undefined, diffs: undefined, rows: [] })], total: 1, groups: { WAITING: 1 } }), { asked: { interim: true } });
  assert.ok(plain(t).includes('Not complete, 2 open') && plain(t).includes('It cannot be used for a paper') && t.includes('Not confirmed yet') && !t.includes('/app/ledger/explain'));
  t = show(answer());
  assert.ok(/<button>[^]*?Reconcile<\/button>/.test(t) && t.includes('Not reconciled yet for this year.'));
});

test('a report names its numbers per source, both sides of a difference with their links, and the amounts (11.2, 11.3, 11.4, 11.5)', () => {
  let t = plain(show(ran({ counts: { INVOICES: { n: 4, agrees: 4, open: 0, explained: 0 } } })));
  assert.ok(t.includes('0 differences') && t.includes('Invoices4400'));
  t = show(ran({ left: 1, total: 1, items: [item({ mark: 'NEW' })] }));
  assert.ok(plain(t).includes('1 difference') && t.includes(`/app/c/${CID}/review?id=${DOC}`) && t.includes('/ledger?day=2026-05-20') && !t.includes('<b>office</b>'));
  for (const x of ['113.00', '131.00', '18.00', 'Amount or date differs', 'New']) assert.ok(plain(t).includes(x), x);
  t = show(ran({ left: 2, total: 2, items: [item({ group: 'DOCUMENTS_ONLY', code: 'NOT_IN_LEDGER', ledger: undefined, difference: undefined, diffs: undefined, rows: [] }), item({ key: 'ROW:0123456789abcdef01234567', source: 'BANK', group: 'LEDGER_ONLY', code: 'NO_DOCUMENT', amount: undefined, docs: [], diffs: undefined })] }));
  assert.ok(plain(t).includes('In the documents, not in the ledger') && plain(t).includes('In the ledger, no document'));
  assert.ok(show(ran(), { client: true }).includes('Last report'));
});

test('a proposal of the AI stays open and marked; a person accepts it or writes another reason (11.9, 11.13)', async () => {
  const x = item({ group: 'OTHER_RATE', code: 'OTHER_RATE', cur: 'USD', famt: 100000, rates: { paper: '1.4000', ledger: '1.4200' }, amount: 140000, ledger: 142000, difference: 2000, diffs: undefined, state: 'PROPOSED', said: { kind: 'PROPOSE', reason_code: 'RATE_ACCEPTED', reason: 'Synthetic reason', at: '2027-03-10T16:00:00Z' } });
  const t = show(ran({ left: 1, proposed: 1, total: 1, items: [x], entries: [{ id: ADJ, no: 'A-1', day: '2026-12-31', text: 'Synthetic', amount: 5000 }] }));
  for (const w of ['Proposed by the AI, open', '1.4000', '1.4200', '20.00', 'Accept the proposed reason', 'The other exchange rate is accepted', `value="${ADJ}"`]) assert.ok(t.includes(w), w);
  assert.ok(!show(ran({ left: 1, total: 1, items: [item()] })).includes('value="RATE_ACCEPTED"'), 'only a rate can be accepted as a rate');
  assert.ok(!show(ran({ left: 1, total: 1, items: [x] }), { client: true }).includes('/app/ledger/explain'));
  const sent = [];
  let next = { ok: true, open_differences: 0 };
  const call = async (tool, p) => { sent.push([tool, p]); return next; };
  const f = (o) => { const p = new URLSearchParams({ fiscal_year: '2026', period_end: '2026-12-31', ...o }); p.append('key', x.key); return p; };
  const year = { company_id: CID, fiscal_year: 2026, period_end: '2026-12-31', keys: [x.key] };
  let r = await recPost('explain', f({ do: 'accept' }), CID, { call });
  assert.deepEqual(sent.pop(), ['difference_explain', { ...year, accept: true }]);
  assert.equal(r.text, 'The reason is recorded. Differences left: 0.');
  await recPost('explain', f({ do: 'explain', reason_code: 'ADJUSTING_ENTRY', adjustment_id: ADJ }), CID, { call });
  assert.deepEqual(sent.pop(), ['difference_explain', { ...year, reason_code: 'ADJUSTING_ENTRY', adjustment_id: ADJ }]);
  await recPost('explain', f({ do: 'explain', reason_code: 'OTHER', reason: 'Synthetic words', adjustment_id: ADJ }), CID, { call });
  assert.deepEqual(sent.pop(), ['difference_explain', { ...year, reason_code: 'OTHER', reason: 'Synthetic words' }]);
  r = await recPost('explain', f({ do: 'withdraw' }), CID, { call });
  assert.ok(sent.pop()[1].withdraw === true && r.text.startsWith('The answer is taken back'));
  assert.equal((await recPost('explain', f({ do: 'explain', reason_code: 'constructor' }), CID, { call })).ok, false);
  assert.equal((await recPost('explain', new URLSearchParams({ fiscal_year: '2026', do: 'accept' }), CID, { call })).ok, false);
  assert.equal(sent.length, 0, 'nothing is sent without a reason or without a line');
  next = { ok: false, code: 'E-STATE-TRANSITION', field: 'keys' };
  r = await recPost('explain', f({ do: 'accept' }), CID, { call });
  assert.deepEqual([r.text, r.why.field], ['Not done: mark only differences that have a proposed reason.', 'key']);
  r = await recPost('explain', f({ do: 'withdraw' }), CID, { call });
  assert.deepEqual([r.text, r.why.field], ['Not done: mark only differences that have a reason or a proposed reason.', 'key']);
  next = { ok: false, code: 'E-INPUT', field: 'reason' };
  assert.match((await recPost('explain', f({ do: 'explain', reason_code: 'OTHER' }), CID, { call })).text, /^Not done: write the reason/);
});

test('an explained difference shows the entry that explains it; what the system explained cannot be taken back (11.7)', () => {
  const own = item({ key: `BALANCE:${ACC}`, source: 'BALANCE', group: 'EXPLAINED', state: 'EXPLAINED', code: 'ADJUSTING_ENTRY', text: 'Synthetic Bank', number: undefined, diffs: undefined, docs: [{ type: 'STATEMENT', id: OLD, account_id: ACC, day: '2026-12-31', text: 'Synthetic Bank', amount: 11300 }], entries: [{ id: ADJ, no: 'A-1' }] });
  let t = show(ran({ total: 1, items: [own], groups: { EXPLAINED: 1 } }));
  assert.ok(plain(t).includes('Entry A-1') && t.includes(`bookkeeping?statement=${OLD}`) && !t.includes('Take the reason back'));
  // 16.12: a balance in another currency shows its amount there, the rate and the day of the rate
  t = show(ran({ total: 1, items: [{ ...own, cur: 'USD', famt: 500000, rate: '1.3800', rate_day: '2026-12-30' }], groups: { EXPLAINED: 1 } }));
  assert.ok(plain(t).includes('USD 5,000.00 at 1.3800 of 2026-12-30'));
  t = show(ran({ total: 1, items: [{ ...own, said: { kind: 'EXPLAIN', reason_code: 'OTHER', reason: 'Synthetic words', by: 'Synthetic Person', at: '2027-03-10T16:00:00Z' } }], groups: { EXPLAINED: 1 } }));
  assert.ok(t.includes('Take the reason back') && t.includes('Synthetic words'));
});

// finding F1 of the review of step 5
test('a balance that an entry of the CPA moves off its statement stands open, with the amount of the entry', () => {
  const own = item({ key: `BALANCE:${ACC}`, source: 'BALANCE', group: 'DIFFERS', state: 'OPEN', code: 'BALANCE', text: 'Synthetic Bank', number: undefined, diffs: undefined, amount: 1050000, ledger: 950000, difference: -100000, adjusted: -100000, rest: -100000,
    docs: [{ type: 'STATEMENT', id: OLD, account_id: ACC, day: '2026-12-31', text: 'Synthetic Bank', amount: 1050000 }], rows: [{ account: '1010 Synthetic Cash', day: '2026-12-31', text: '', amount: 1050000 }], entries: [{ id: ADJ, no: 1 }] });
  const t = show(ran({ left: 1, total: 1, items: [own], groups: { DIFFERS: 1 } }));
  assert.ok(plain(t).includes('9,500.00') && /Of this, entries of the CPA \S*1,000\.00\S* Entry 1/.test(plain(t)) && t.includes('name="key"'), plain(t));
  assert.ok(!plain(show(ran({ total: 1, items: [{ ...own, adjusted: undefined, group: 'EXPLAINED', state: 'EXPLAINED', code: 'ADJUSTING_ENTRY' }], groups: { EXPLAINED: 1 } }))).includes('Of this, entries of the CPA'));
});

test('a new report says what changed since the last, an earlier one stays readable, a changed fact asks for a new one (11.8)', () => {
  let t = show(ran({ since: { run_at: '2027-03-09T15:00:00Z', new: 1, changed: 0, settled: [{ source: 'INVOICES', group: 'DIFFERS', code: 'AMOUNT', text: 'Synthetic Supplies', difference: 1800 }] }, runs: [{ run_id: RUN, run_at: '2027-03-10T15:00:00Z', found: 1 }, { run_id: OLD, run_at: '2027-03-09T15:00:00Z', found: 2 }] }));
  assert.ok(plain(t).includes('new 1, changed 0, settled 1.') && t.includes(`/ledger?run=${OLD}#reconcile`) && plain(t).includes('differences found: 2') && !t.includes(`run=${RUN}`));
  t = show(ran({ run: { run_id: OLD, run_at: '2027-03-09T15:00:00Z', latest: false, current: false }, left: 1, total: 1, items: [item()] }));
  assert.ok(t.includes('Earlier report') && t.includes('Show the last report') && !t.includes('/app/ledger/explain'));
  assert.ok(show(ran({ run: { run_id: RUN, run_at: '2027-03-10T15:00:00Z', latest: true, current: false } })).includes('Press Reconcile again.'));
  t = show(ran({ stage: 'CLOSED', left: 1, total: 1, items: [item()] }));
  assert.ok(t.includes('This fiscal year is closed.') && !t.includes('/app/ledger/reconcile') && !t.includes('/app/ledger/explain'));
  t = show(ran({ left: 150, total: 150, next: 100, items: [item()] }), { asked: { group: 'DIFFERS' } });
  assert.ok(t.includes('/ledger?group=DIFFERS&amp;from=100#reconcile') && plain(t).includes('Lines 1 to 1 of 150') && plain(t).includes('150 differences'));
});

test('the account of a bank account in the ledger is chosen on the page; the address asks only for what the tool knows', async () => {
  const accounts = [{ account_id: ACC, name: 'Synthetic Bank', kind: 'BANK', currency: 'CAD', linked: false }, { account_id: OLD, name: 'Synthetic own', kind: 'BANK', currency: 'CAD', own: true, linked: true }];
  const t = show(answer({ accounts, choices: [{ account: '1010', name: 'Synthetic Cash' }] }));
  assert.ok(t.includes(`name="account_id" value="${ACC}"`) && !t.includes(`value="${OLD}"`) && t.includes('<option value="1010" translate="no">1010 Synthetic Cash</option>') && t.includes('<details id="accounts" open>'));
  assert.ok(!show(answer({ accounts, choices: undefined }), { client: true }).includes('id="accounts"'));
  const sent = [];
  const call = async (tool, p) => { sent.push([tool, p]); return { ok: true, open_differences: 1 }; };
  await ledgerPost('account', new URLSearchParams({ account_id: ACC, ledger_account: '1010' }), CID, { call });
  assert.deepEqual(sent.pop(), ['ledger_account_link', { company_id: CID, account_id: ACC, ledger_account: '1010' }]);
  await ledgerPost('account', new URLSearchParams({ account_id: ACC, ledger_account: '' }), CID, { call });
  assert.deepEqual(sent.pop(), ['ledger_account_link', { company_id: CID, account_id: ACC }]);
  assert.equal((await ledgerPost('reconcile', new URLSearchParams({ fiscal_year: '2026', period_end: '2026-12-31' }), CID, { call })).text, 'The year is reconciled: 1 difference.');
  assert.deepEqual(sent.pop(), ['reconcile_year', { company_id: CID, fiscal_year: 2026, period_end: '2026-12-31' }]);
  assert.equal(await ledgerPost('other', new URLSearchParams({ fiscal_year: '2026' }), CID, { call }), null);
  assert.deepEqual([recQuery(url('?interim=1&run=x')), recQuery(url(`?run=${RUN}&group=AGREES&from=100`)), recQuery(url('?group=constructor&from=-1'))], [{ interim: true }, { run_id: RUN, group: 'AGREES', start: 100 }, {}]);
  assert.deepEqual([ledgerQuery(url('?day=2026-05-20')), ledgerQuery(url('')), ledgerQuery(url(`?report=${RUN}&after=20`))], [{ day: '2026-05-20' }, { content: true }, { report_id: RUN, after_line: 20 }]);
});

test('the page shows the content of each report one after the other, and the entries of one day with their source', () => {
  const lines = [{ day: '2026-05-20', account: '5200', name: 'Synthetic line', debit: 10000, credit: 0, balance: 10000 }];
  const q = (over) => ({ report_id: RUN, kind: 'GL_DETAIL', name: 'synthetic.csv', copy_file_id: 'Synthetic-Copy-1', from_day: '2026-01-01', to_day: '2026-12-31', rows: 41, imported_at: '2027-03-01T15:00:00Z', newer: false, lines, ...over });
  let t = ledgerHtml({ ok: true, reports: [q(), q({ report_id: OLD, kind: 'TRIAL_BALANCE', as_of: '2026-12-31', from_day: undefined, rows: 1 }), q({ report_id: DOC, newer: true, lines: undefined })], not_imported: [] }, ran(), 't', CID, { y: Y }).body;
  assert.ok(t.indexOf('id="reconcile"') < t.indexOf(`id="r-${RUN}"`) && t.indexOf(`id="r-${RUN}"`) < t.indexOf(`id="r-${OLD}"`) && !t.includes(`id="r-${DOC}"`));
  assert.ok(t.includes(`?report=${RUN}">All lines (41)</a>`) && !t.includes('All lines (1)') && t.includes('Earlier versions (1)') && t.includes('100.00'));
  t = ledgerHtml({ ok: true, day: '2026-05-20', entries: [{ no: 1, day: '2026-05-20', account: '5200', name: 'Synthetic', debit: 100, credit: 0 }, { no: 2, day: '2026-05-20', account: '1010', name: 'Synthetic', debit: 0, credit: 100, entry: 'A-1', origin: 'CPA' }] }, undefined, 't', CID, { y: Y }).body;
  for (const x of ['Entries in the ledger on 2026-05-20', 'Report of the ledger', 'Adjusting entry of the CPA', '/ledger#reconcile']) assert.ok(t.includes(x), x);
});

test('every text of the reconciliation has its Chinese', () => {
  const zh = makeTranslator(ZH);
  for (const r of [{ code: 'E-REC-OPEN', items: [{ code: 'INVOICES_WAITING', count: 1 }] }, { code: 'E-LEDGER-ACCOUNT-USED' }, { code: 'E-INPUT', field: 'keys' }, { code: 'E-INPUT', field: 'reason_code' }, { code: 'E-NOT-FOUND', field: 'adjustment_id' }, { code: 'E-NOT-FOUND', field: 'ledger_account' }, { code: 'E-YEAR-LOCKED' }, { code: 'E-CPA-DOES' }]) {
    const t = zh(`Not done: ${recRefusal(r)}.`);
    assert.ok(t && !/[a-z]{3}/.test(t), `${recRefusal(r)} -> ${t}`);
  }
  const gaps = [{ code: 'LEDGER_DAYS', from: '2026-11-01', to: '2026-12-31' }, { code: 'YEAR_RUNNING', to: '2026-11-30' }, { code: 'BALANCE_NOT_COMPARED', name: 'Synthetic Bank', to: '2026-12-31', why: 'OPENING_OPEN' }, { code: 'RATE_MISSING', name: 'USD', count: 2 }, { code: 'TB_OTHER_DAY', day: '2026-11-30' }, { code: 'INVESTMENT_NOT_CONFIRMED', source_id: DOC, name: '*8801' }];
  const many = Array.from({ length: 8 }, (_, i) => row({ key: `r${i}` }));
  const groups = { AGREES: 43, DIFFERS: 1, EXPLAINED: 1 };
  const pages = [show(answer({ open: [{ code: 'INBOX_WAITING', count: 2 }, { code: 'RATE_MISSING', currency: 'USD', from: '2026-01-02', to: '2026-01-05' }], open_count: 3 })),
    show(answer({ open: [{ code: 'NO_LEDGER', count: 1 }], open_count: 1, interim: true, gaps })),
    show(ran({ gaps, groups, left: 2, proposed: 1, total: 150, next: 100, start: 0, entries: [{ id: ADJ, no: 'A-1', day: '2026-12-31', text: 'Synthetic', amount: 5000 }], since: { run_at: '2027-03-09T15:00:00Z', new: 1, changed: 2, settled: [{ source: 'BANK', group: 'TWICE', text: 'Synthetic', difference: 1 }] }, runs: [{ run_id: OLD, run_at: '2027-03-09T15:00:00Z', found: 2 }],
      accounts: [{ account_id: ACC, name: 'Synthetic Bank', currency: 'CAD', linked: false }], choices: [{ account: '1010', name: 'Synthetic Cash' }],
      items: [item({ mark: 'CHANGED', payer: 'OWNER', rows: many, parts: [{ source: 'BANK', group: 'DIFFERS', code: 'AMOUNT', text: 'Synthetic', difference: 1800 }], taxes: { paper: 1300, ledger: 1500 }, back: true }), item({ source: 'CRA', state: 'PROPOSED', said: { kind: 'PROPOSE', reason_code: 'OTHER', reason: 'Synthetic' }, docs: [{ type: 'CRA', id: DOC, part: 'INCOME_TAX', what: 'INSTALMENT', day: '2026-06-30', amount: 100 }] }), item({ state: 'EXPLAINED', group: 'EXPLAINED', said: { kind: 'EXPLAIN', reason_code: 'AFTER_YEAR_END', by: 'Synthetic', at: '2027-03-10T16:00:00Z' } })] })),
    show(ran({ run: { run_id: OLD, run_at: '2027-03-09T15:00:00Z', latest: false } }), { asked: { group: 'AGREES' } }), show(ran({ stage: 'CLOSED', counts: {} })), show(answer({ interim: true, open_count: 0 })),
    ledgerHtml({ ok: true, day: '2026-05-20', entries: [] }, undefined, 't', CID, { y: Y }).body];
  for (const t of pages) assert.deepEqual(untranslated(t), []);
  assert.ok(plain(pages[1]).includes('The investment statement was read once only and is not confirmed: *8801'));
});
