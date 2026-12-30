// Step 5 of the next version: the CPA area (cpa_papers_view.js, cpa_year_view.js; TFAI-NVR-002, R-093 to R-101, R-138, R-139, R-176
// to R-179). What the page shows and what its forms send; the list, the figures and the comparison themselves have their tests in
// tests/test_papers.py and tests/test_t2_draft.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { codesHtml, entriesHtml, pointHtml, setHtml, setPost, setRefusal } from '../src/cpa_papers_view.js';
import { comparedHtml, findingsHtml, noticeHtml, reviewHtml, yearPost } from '../src/cpa_year_view.js';
import { makeTranslator } from '../src/lang.js';
import { papersHtml } from '../src/papers_view.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111', OUT = '22222222-2222-4222-8222-222222222222', LINE = '33333333-3333-4333-8333-333333333333', DOC = '44444444-4444-4444-8444-444444444444', ADJ = '55555555-5555-4555-8555-555555555555', REP = '66666666-6666-4666-8666-666666666666';
const Y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
const HEAD = `<input type="hidden" name="csrf" value="t"><input type="hidden" name="company_id" value="${CID}">`;
const ctx = (over = {}) => ({ at: `/app/c/${CID}`, head: HEAD, y: Y, client: false, open: true, closed: false, ...over });
const AT = '2027-03-10T15:00:00Z';
const out = (over = {}) => ({ output_id: OUT, report: 'FINANCIAL_STATEMENTS', version: 1, name: 'P01 Financial statements 2026 v1', state: 'WRITTEN', out_of_date: false, requested_at: AT, closed_at: AT, files: [{ file_id: 'Synthetic-File-1', format: 'PDF', name: 'x.pdf' }, { file_id: 'Synthetic-File-2', format: 'XLSX', name: 'x.xlsx' }], ...over });
const paper = (over = {}) => ({ kind: 'PAPER', sort: 'PAPER', code: 'FINANCIAL_STATEMENTS', number: 'P01', title: 'Financial statements', state: 'NEEDED', source: 'RULE', reason_code: 'FIXED', fixed: true, waits: [], ...over });
const PAPERS = [paper({ output: out() }), paper({ code: 'LETTER_T2', number: 'P05', title: 'Letter - T2 filing and payment', fixed: undefined, reason_code: 'START' }), paper({ code: 'PAPER_LOANS', number: 'P24', title: 'Loans and interest', state: 'ADDITIONAL', source: 'AI', reason: 'Synthetic reason', fact: 'ACCOUNT:2500', at: AT, fixed: undefined, reason_code: undefined }),
  paper({ code: 'COURTESY_LETTER', number: 'P12', title: 'Legal courtesy letter', state: 'NOT_NEEDED', source: 'PERSON', by: 'Synthetic CPA', reason: 'Synthetic words', at: AT, fixed: undefined, reason_code: undefined }), paper({ code: 'PAPER_INVENTORY', number: 'P21', title: 'Inventory and cost of sales', state: 'NOT_NEEDED', suggested: true, count: 2, fixed: undefined, reason_code: 'ACCOUNTS' }),
  paper({ code: 'PAPER_LEASES', number: 'P26', title: 'Leases', state: 'NOT_NEEDED', fixed: undefined, reason_code: 'NO_ACCOUNT' })];
const SCHEDULES = [{ kind: 'SCHEDULE', code: '1', title: 'Net income for income tax purposes', state: 'NEEDED', source: 'RULE', rule: 'NEEDED', why: 'Every return.', fixed: true, calculated: true }, { kind: 'SCHEDULE', code: '9', title: 'Related and associated corporations', state: 'NEEDED', source: 'RULE', rule: 'NEEDED', why: 'An associated corporation is stated for the year.', calculated: false },
  { kind: 'SCHEDULE', code: '53', title: 'General rate income pool (GRIP)', state: 'NOT_NEEDED', source: 'PERSON', rule: 'UNCLEAR', by: 'Synthetic CPA', at: AT, reason: 'Synthetic words', calculated: false }];
const list = (over = {}) => ({ ok: true, fiscal_year: 2026, year_name: '2026', stage: 'OPEN', gate: [], papers: PAPERS, schedules: SCHEDULES, uncovered: [], answered: [], entries: [], chart: [], facts: [], letters: [], firm: {}, ...over });
const F = (o, more = []) => { const p = new URLSearchParams({ fiscal_year: '2026', period_end: '2026-12-31', ...o }); for (const [k, v] of more) p.append(k, v); return p; };
const year = { company_id: CID, fiscal_year: 2026, period_end: '2026-12-31' };
const wire = (next = { ok: true }) => { const sent = []; return { sent, set: (x) => { next = x; }, call: async (tool, p) => { sent.push([tool, p]); return typeof next === 'function' ? next(tool, p) : next; } }; };
const plain = (t) => t.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ');
// an entry has a table of its own inside its row: up to the row of the next one
const entryOf = (t, no) => { const from = t.indexOf(`<tr id="entry-${no}"`); assert.ok(from > 0, `no entry ${no}`); const to = [`<tr id="entry-${no + 1}"`, '<details id="new-entry"'].map((x) => t.indexOf(x, from)).filter((x) => x > 0); return t.slice(from, Math.min(...to)); };
const rowOf = (t, id) => t.slice(t.indexOf(`<tr id="${id}"`), t.indexOf('</tr>', t.indexOf(`<tr id="${id}"`)));

test('the papers of the year stand in a list with their reason, state and one button; a fixed one cannot be taken off (12.1, 12.16)', () => {
  const t = setHtml(ctx(), list());
  const first = rowOf(t, 'p-P01');
  assert.ok(plain(first).includes('Financial statements') && plain(first).includes('Every year has this paper.') && first.includes('Make it again') && !first.includes('/app/cpa/choose'));
  assert.ok(first.includes('open?id=Synthetic-File-1') && plain(first).includes('Version 1') && first.includes('>Excel<'));
  assert.ok(rowOf(t, 'p-P05').includes('Make this paper') && rowOf(t, 'p-P05').includes('Take it off the list') && plain(rowOf(t, 'p-P05')).includes('Not made yet'));
  const ai = plain(rowOf(t, 'p-P24'));
  assert.ok(ai.includes('Synthetic reason') && ai.includes('Proposed by the AI') && ai.includes('Account in the ledger') && ai.includes('2500') && rowOf(t, 'p-P24').includes(`/app/c/${CID}/ledger`));
  // what is not needed stays below, a suggestion with its own control; the choice of a person has a name and a way back
  assert.ok(!t.includes('<tr id="p-P12"') && t.includes('Suggested further papers') && t.includes('Add the suggested papers') && plain(t).includes('Papers that are not needed (2)') && plain(t).includes('Synthetic CPA') && t.includes('Take my choice back'));
  // a schedule the program does not work out is named as such (12.19)
  assert.ok(plain(t).includes('9 Related and associated corporations Needed, not calculated here') && plain(t).includes('Schedules that are not needed (1)'));
});

test('a paper that waits names its point with the way there, and its button is grey; a closed year keeps its papers (12.3, 12.8)', () => {
  const gate = [{ code: 'NOT_RECONCILED', reason: 'DIFFERENCES', count: 3 }, { code: 'ACCOUNT_WITHOUT_CODE', count: 1, accounts: ['5900'] }];
  let t = setHtml(ctx(), list({ gate, papers: [paper({ waits: [{ code: 'NOT_RECONCILED', count: 3 }] }), paper({ code: 'T2_RETURN', number: 'P04', title: 'T2 return with T183', waits: [{ code: 'NOT_RECONCILED' }, { code: 'TAX_NOT_CALCULATED', count: 2 }] })] }));
  assert.ok(t.includes(`/app/c/${CID}/ledger#reconcile`) && t.includes('href="#codes"') && plain(t).includes('differences without a reason') && t.includes('5900'));
  assert.ok(/<button disabled>/.test(rowOf(t, 'p-P01')) && plain(rowOf(t, 'p-P01')).includes('Waits for the points above.') && rowOf(t, 'p-P04').includes('href="#missing"'));
  assert.match(t, /<button disabled>[^]{0,900}Make all papers/);
  t = setHtml(ctx({ open: false, closed: true }), list({ stage: 'CLOSED' }));
  assert.ok(t.includes('This fiscal year is closed. Its papers stay as they are.') && t.includes('open?id=Synthetic-File-1'));
  const buttons = [...t.slice(0, t.indexOf('id="firm"')).matchAll(/<button([^>]*)>/g)].map((m) => m[1]);
  assert.ok(buttons.length > 4 && buttons.every((x) => x.includes('disabled')), buttons.join('|'));
  t = setHtml(ctx({ open: false }), list({ stage: 'REVIEWED' }));
  assert.ok(t.includes('The list can be changed again when the review is withdrawn.') && !/<button disabled>/.test(rowOf(t, 'p-P01')) && /class="quiet" disabled/.test(rowOf(t, 'p-P05')), 'a reviewed year still makes its papers');
});

test('one press adds a paper or takes it off; a reason is optional there, and needed for an account without a paper (12.17, 12.18)', async () => {
  const uncovered = [{ code: 'ACCOUNT_WITHOUT_PAPER', account: '2500', name: 'Synthetic loan', group: 'Long-term debt', amount_minor: -1000000, paper: 'PAPER_LOANS' }];
  const t = setHtml(ctx(), list({ uncovered, answered: [{ account: '1900', reason: 'Synthetic small', by: 'Synthetic CPA', at: AT }] }));
  assert.ok(t.includes('name="code" value="2500"') && t.includes('-10,000.00') && plain(t).includes('Loans and interest') && t.includes('Take the answer back'));
  const w = wire();
  let r = await setPost('choose', F({ kind: 'PAPER', code: 'PAPER_INVENTORY', state: 'NEEDED', reason: '' }), CID, w);
  assert.deepEqual(w.sent.pop(), ['paper_choose', { ...year, kind: 'PAPER', codes: ['PAPER_INVENTORY'], state: 'NEEDED', reason: 'Added in the CPA area' }]);
  assert.ok(r.ok && r.view === '#set');
  await setPost('choose', F({ kind: 'SCHEDULE', code: '9', state: 'DEFAULT', reason: 'not sent' }), CID, w);
  assert.deepEqual(w.sent.pop(), ['paper_choose', { ...year, kind: 'SCHEDULE', codes: ['9'], state: 'DEFAULT' }]);
  w.set({ ok: false, code: 'E-INPUT-TEXT', field: 'reason' });
  r = await setPost('choose', F({ kind: 'ACCOUNT', state: 'NOT_NEEDED', reason: '' }, [['code', '2500'], ['code', '2600']]), CID, w);
  assert.deepEqual(w.sent.pop(), ['paper_choose', { ...year, kind: 'ACCOUNT', codes: ['2500', '2600'], state: 'NOT_NEEDED' }]);
  assert.deepEqual([r.view, r.text], ['#uncovered', 'Not done: write the reason in at least three letters.']);
  assert.equal((await setPost('choose', F({ kind: 'ACCOUNT', state: 'NOT_NEEDED', reason: 'Synthetic' }), CID, w)).ok, false);
  assert.equal(w.sent.length, 0, 'nothing is sent when nothing is marked');
});

test('one paper or all of them are ordered; the answer says what changed and what waits (12.7)', async () => {
  const w = wire({ ok: true, papers: [{ code: 'T2_RETURN', state: 'ORDERED' }] });
  assert.equal((await setPost('make', F({ code: 'T2_RETURN' }), CID, w)).text, 'The paper is ordered. It appears here as soon as it is written.');
  assert.deepEqual(w.sent.pop(), ['paper_make', { ...year, codes: ['T2_RETURN'] }]);
  w.set({ ok: true, papers: [{ code: 'T2_RETURN', state: 'UNCHANGED' }] });
  assert.equal((await setPost('make', F({ code: 'T2_RETURN' }), CID, w)).text, 'Nothing changed since the last version; it stays.');
  w.set({ ok: true, papers: [{ state: 'ORDERED' }, { state: 'ORDERED' }, { state: 'WAITS' }, { state: 'NOT_APPLICABLE' }] });
  assert.equal((await setPost('make', F({}), CID, w)).text, 'Papers of the year: ordered: 2, waiting: 1.');
  assert.deepEqual(w.sent.at(-1), ['paper_make', year]);
  w.set({ ok: true, papers: [], blocked: 'E-OUTPUT-NO-AGENT' });
  assert.equal((await setPost('make', F({}), CID, w)).ok, false);
  w.set({ ok: false, code: 'E-PAPER-WAITS', items: [{ code: 'NOT_RECONCILED' }, { code: 'NOT_RECONCILED' }, { code: 'TAX_NOT_CALCULATED' }] });
  assert.equal((await setPost('make', F({ code: 'T2_RETURN' }), CID, w)).text, 'Not done: these points come first: The year is not reconciled, Answers for the tax return are missing.');
  assert.equal((await setPost('make', new URLSearchParams({ fiscal_year: '2026' }), CID, w)).ok, false);
  assert.equal(await setPost('other', F({}), CID, w), null);
});

test('a paper of their own, the firm and a letter: a refused form keeps what was typed (12.12, 12.24)', async () => {
  const s = list({ facts: [{ key: 'ACCOUNT:2500', kind: 'ACCOUNT', account: '2500', name: 'Synthetic <b>loan</b>', amount_minor: -1 }], firm: { firm: 'Synthetic CPA Firm', phone: '416 555 0100' }, letters: [{ code: 'T2_FILING', title: 'T2 filing and payment', paper: 'LETTER_T2', places: ['company', 'balance_due', 'table'], body: 'Synthetic {company}\n{table}', standard: true }, { code: 'NOTE_1', title: 'Note 1, basis of accounting', places: ['basis'], body: 'Own', version: 3 }] });
  let t = setHtml(ctx(), s);
  assert.ok(t.includes('value="Synthetic CPA Firm"') && t.includes('<details id="firm">') && !t.includes('<b>loan</b>') && t.includes('{balance_due}') && plain(t).includes('own text, version 3') && (t.match(/value="standard"/g) ?? []).length === 1);
  const w = wire({ ok: false, code: 'E-INPUT-TEXT', field: 'title' });
  let r = await setPost('free', F({ title: 'Synthetic / title', question: 'Synthetic question', reason: '' }, [['accounts', '2500'], ['accounts', '2600']]), CID, w);
  assert.deepEqual(w.sent.pop(), ['paper_choose', { ...year, kind: 'FREE', state: 'NEEDED', title: 'Synthetic / title', question: 'Synthetic question', accounts: ['2500', '2600'], reason: 'Added in the CPA area' }]);
  assert.deepEqual([r.ok, r.view, r.typed.form, r.typed.accounts, r.typed.company_id], [false, '#free', 'free', ['2500', '2600'], undefined]);
  t = setHtml(ctx({ typed: r.typed, refusal: r.refusal }), s);
  assert.ok(t.includes('<details id="free" open>') && t.includes('value="Synthetic / title"') && t.includes('<option value="2500" translate="no" selected>'));
  r = await setPost('firm', F({ firm: 'Synthetic New Firm', cpa_name: '', address: '', phone: '1', email: '' }), CID, w);
  assert.deepEqual(w.sent.pop(), ['cpa_firm_set', { company_id: CID, firm: 'Synthetic New Firm', cpa_name: '', address: '', phone: '1', email: '' }]);
  assert.ok(setHtml(ctx({ typed: r.typed }), s).includes('value="Synthetic New Firm"'));
  w.set({ ok: false, code: 'E-LETTER-AMOUNT', field: 'body' });
  r = await setPost('letter', F({ code: 'T2_FILING', body: ' Pay 1,000.00 \n{table}', do: 'save' }), CID, w);
  assert.deepEqual(w.sent.pop(), ['letter_text_set', { company_id: CID, code: 'T2_FILING', body: 'Pay 1,000.00 \n{table}' }]);
  assert.match(r.text, /^Not done: the text of a letter holds no amount and no date/);
  assert.ok(setHtml(ctx({ typed: r.typed }), s).includes('Pay 1,000.00'));
  w.set({ ok: true, standard: true });
  assert.equal((await setPost('letter', F({ code: 'NOTE_1', body: 'Own', do: 'standard' }), CID, w)).text, 'The standard text is in use.');
  assert.equal(w.sent.pop()[1].body, '');
});

test('an account without a CRA code stands first; only changed codes are sent, one after the other (12.13)', async () => {
  const s = list({ gate: [{ code: 'ACCOUNT_WITHOUT_CODE', accounts: ['5900', '7777'] }], chart: [{ account: '5900', name: 'Synthetic sundry', type: 'EXPENSE' }, { account: '1000', name: 'Synthetic bank', type: 'ASSET', gifi: '1002', basis: 'EXPORT' }, { account: '1200', name: 'Synthetic receivable', type: 'ASSET', gifi: '1060', basis: 'USER' }] });
  let t = codesHtml(ctx(), s);
  assert.ok(t.indexOf('aria-label="CRA code of 5900"') < t.indexOf('aria-label="CRA code of 1000"') && plain(t).includes('Accounts with a code (2)') && plain(t).includes('7777') && t.includes(`/app/c/${CID}/import`));
  assert.ok(plain(t).includes('Without a code') && plain(t).includes('From the chart of accounts') && plain(t).includes('Entered here'));
  assert.equal(codesHtml(ctx({ client: true }), s), '');
  const rows = (...x) => x.flatMap(([a, was, now]) => [['account', a], ['was', was], ['gifi', now]]);
  const w = wire((tool, p) => (p.gifi_code === '9999' ? { ok: false, code: 'E-NOT-FOUND', field: 'account' } : { ok: true }));
  let r = await setPost('codes', F({ reason: '' }, rows(['5900', '', '9270'], ['1000', '1002', '1002'], ['1200', '1060', ''])), CID, w);
  assert.deepEqual(w.sent.splice(0), [['coa_gifi_set', { company_id: CID, account_code: '5900', gifi_code: '9270', reason: 'Entered in the CPA area' }], ['coa_gifi_set', { company_id: CID, account_code: '1200', gifi_code: null, reason: 'Entered in the CPA area' }]]);
  assert.equal(r.text, 'Codes saved: 2.');
  r = await setPost('codes', F({ reason: 'Synthetic' }, rows(['5900', '', '9270'], ['1000', '1002', '10'], ['1200', '1060', '1061'])), CID, w);
  assert.deepEqual([w.sent.splice(0).length, r.ok, r.text], [1, false, 'Codes saved: 1. Not saved for the account 1000: a CRA code has four digits.']);
  t = codesHtml(ctx({ typed: r.typed }), s);
  assert.ok(t.includes('name="gifi" value="10"') && t.includes('name="gifi" value="1061"'), 'what was typed stays');
  assert.equal((await setPost('codes', F({}, rows(['5900', '', ''])), CID, w)).text, 'No code was changed.');
});

const ENTRY = (over = {}) => ({ adjustment_id: ADJ, no: 1, kind: 'BOOK', state: 'IDENTIFIED', ledger: { place: 'NOT_IN_LEDGER' }, entry_date: '2026-12-31', currency: 'CAD', description: 'Synthetic accrual', reference: 'AJE 1', lines: [{ account: '5200 Synthetic', side: 'DEBIT', amount: '1234.50' }, { account: '2100 Synthetic', side: 'CREDIT', amount: '1234.50' }], amount: '1234.50', created_at: AT, ...over });
test('an adjusting entry says whether it counts in the papers; the question of the ledger is answered by a person (12.20 to 12.22)', async () => {
  const s = list({ entries: [ENTRY(), ENTRY({ no: 2, ledger: { place: 'IN_LEDGER' }, state: 'VERIFIED_IN_LEDGER' }), ENTRY({ no: 3, ledger: { place: 'UNCLEAR', why: 'AMOUNT_DIFFERS', report_id: REP } }), ENTRY({ no: 4, kind: 'TAX_ONLY', lines: undefined, amount: '-500.00' }), ENTRY({ no: 5, state: 'WITHDRAWN', withdrawal: { reason: 'Synthetic withdrawal', at: AT } })] });
  let t = entriesHtml(ctx(), s);
  assert.ok(plain(entryOf(t, 1)).includes('Not in the ledger: added in the papers') && entryOf(t, 1).includes('1,234.50') && plain(entryOf(t, 2)).includes('In the ledger') && !entryOf(t, 2).includes('/app/cpa/place'));
  assert.ok(plain(entryOf(t, 3)).includes('To be clarified The ledger holds an entry with this reference and another amount.') && entryOf(t, 3).includes('action="/app/cpa/place"') && entryOf(t, 3).includes(REP));
  assert.ok(plain(entryOf(t, 4)).includes('For the tax return only') && entryOf(t, 4).includes('-500.00') && !entryOf(t, 5).includes('<form') && plain(entryOf(t, 5)).includes('Synthetic withdrawal'));
  assert.ok(t.includes('1 entry has to be clarified before the papers can be made.'));
  assert.ok(!entriesHtml(ctx({ client: true }), s).includes('<form'));
  assert.ok(/<button name="place" value="IN_LEDGER" disabled>/.test(entriesHtml(ctx({ closed: true, open: false }), s)));
  const w = wire();
  await setPost('place', F({ adjustment_id: ADJ, report_id: REP, place: 'IN_LEDGER', reason: 'Synthetic' }), CID, w);
  assert.deepEqual(w.sent.pop(), ['adjustment_place_set', { company_id: CID, adjustment_id: ADJ, report_id: REP, place: 'IN_LEDGER', reason: 'Synthetic' }]);
  w.set({ ok: false, code: 'E-VER-STALE', field: 'report_id' });
  assert.match((await setPost('place', F({ adjustment_id: ADJ, report_id: REP, place: 'IN_LEDGER', reason: 'Synthetic' }), CID, w)).text, /a newer report of the ledger came in/);
  w.sent.length = 0;
  // 13.6: an entry typed in, with the notice as its reference; empty lines are left out
  const typed = [['account', '5200'], ['debit', '1,234.50'], ['credit', ''], ['account', '2100'], ['debit', ''], ['credit', '1 234.50'], ['account', ''], ['debit', ''], ['credit', '']];
  w.set({ ok: false, code: 'E-INPUT', rule: 'BALANCED', field: 'lines', difference: 100 });
  const r = await setPost('entry', F({ kind: 'BOOK', entry_date: '2026-12-31', reference: 'Synthetic notice', description: 'Synthetic', evidence_source_id: DOC, amount: '9', reason_code: 'CRA_NOTICE' }, typed), CID, w);
  assert.deepEqual(w.sent.pop(), ['cpa_adjustment_record', { company_id: CID, action: 'ENTER', kind: 'BOOK', entry_date: '2026-12-31', reference: 'Synthetic notice', description: 'Synthetic', lines: [{ account: '5200', debit: '1234.50' }, { account: '2100', credit: '1234.50' }], evidence_source_id: DOC, reason_code: 'CRA_NOTICE' }]);
  assert.deepEqual([r.view, r.text], ['#new-entry', 'Not done: debits and credits differ by 1.00.']);
  t = entriesHtml(ctx({ typed: r.typed, refusal: r.refusal }), s, { filed: true, sources: [DOC] });
  assert.ok(t.includes('<details id="new-entry" open>') && t.includes('name="debit" value="1,234.50"') && t.includes('value="Synthetic notice"') && t.includes(`<option value="${DOC}" selected>`));
  await setPost('entry', F({ kind: 'TAX_ONLY', entry_date: '2026-12-31', reference: 'Synthetic', description: 'Synthetic', amount: '-1,000.00' }, typed), CID, w);
  assert.deepEqual([w.sent.at(-1)[1].amount, 'lines' in w.sent.at(-1)[1]], ['-1000.00', false]);
});

const point = { code: 'LINE_NEEDS_ANSWER', line_id: LINE, day: '2026-05-20', name: 'Synthetic Bank', amount_minor: -5000, currency: 'CAD', count: 1 };
const reviewed = (over = {}) => ({ ok: true, stage: 'OPEN', filed: false, missing: [], missing_counts: [], old_rates: [], history: [], ...over });
test('Reviewed: each open point leads to its place, old rates are listed, and the press is sent for the year of the page (13.1, 13.4, 13.9, 13.10)', async () => {
  let t = reviewHtml(ctx(), reviewed({ missing: [point, { code: 'NOT_RECONCILED', reason: 'OUT_OF_DATE' }], missing_counts: [{ code: 'LINE_NEEDS_ANSWER', count: 1 }, { code: 'NOT_RECONCILED', count: 1 }], old_rates: [{ line_id: LINE, text: 'Synthetic payment', day: '2026-05-20', currency: 'USD', amount_minor: 10000, value_minor: 13600, rate_date: '2026-05-08' }] }));
  assert.ok(t.includes(`/app/c/${CID}/bookkeeping?line=${LINE}`) && plain(t).includes('something changed after the last reconciliation') && plain(t).includes('Amounts at an old exchange rate (1)') && t.includes('2026-05-08') && t.includes('136.00'));
  t = reviewHtml(ctx(), reviewed({ stage: 'REVIEWED', review: { at: AT, by: 'Synthetic CPA', note: 'Synthetic note' }, history: [{ act: 'REVIEWED', at: AT, by: 'Synthetic CPA' }] }));
  assert.ok(t.includes('This year is reviewed.') && t.includes('Synthetic CPA') && t.includes('value="WITHDRAWN"') && !t.includes('value="REVIEWED"'));
  t = reviewHtml(ctx(), reviewed({ review: { at: AT, out_of_date: true } }));
  assert.ok(t.includes('The records of the year changed after the review.') && t.includes('value="REVIEWED"') && t.includes('Nothing is open.'));
  assert.ok(reviewHtml(ctx(), reviewed({ missing: Array.from({ length: 25 }, () => point), missing_counts: [{ code: 'LINE_NEEDS_ANSWER', count: 140 }] })).includes('All points (140)'));
  const w = wire();
  assert.equal((await yearPost('review', F({ act: 'REVIEWED', note: '' }), CID, w)).text, 'The year is marked as reviewed.');
  assert.deepEqual(w.sent.pop(), ['year_review_set', { ...year, act: 'REVIEWED' }]);
  w.set({ ok: false, code: 'E-REVIEW-OPEN', items: [{ code: 'LINES_UNCONFIRMED' }, { code: 'NOT_RECONCILED' }] });
  assert.match((await yearPost('review', F({ act: 'REVIEWED', note: 'Synthetic' }), CID, w)).text, /^Not done: these points come first: Bank and card lines wait for the confirmation, The year is not reconciled\.$/);
  assert.equal(await yearPost('other', F({}), CID, w), null);
});

const cmp = (over = {}) => ({ form: 'T2', code: '300', label: 'Net income or loss for income tax purposes', state: 'DIFFERENT', stated_minor: 80000000, calculated_minor: 79000000, difference_minor: 1000000, ...over });
const compared = (lines, over = {}) => ({ ok: true, compared: { ready: false, lines, counts: { equal: 1, rounding: 0, explained: 0, unexplained: 1, system: 0, not_calculated: 0, not_filed: 0, filed: 2 } }, papers: [{ output_id: OUT, name: 'P04 T2 return with T183 2026 v1' }], notice: { stated: 0, lines: [] }, findings: null, ...over });
test('the filed return beside the draft: a line that differs takes a reason of the list with the paper that shows it (12.4, 12.24)', async () => {
  let t = comparedHtml(ctx(), compared([cmp(), cmp({ code: '360', state: 'EQUAL', difference_minor: 0 }), cmp({ code: '999', label: 'Line 999', state: 'NOT_CALCULATED', calculated_minor: undefined, difference_minor: undefined })]));
  assert.ok(!t.includes('Trial balance used'));
  const used = comparedHtml(ctx(), compared([cmp()], { trial_balance: { source_id: DOC, day: '2026-12-31', name: 'synthetic <b>balance</b>.csv' } }));
  assert.ok(plain(used).includes('Trial balance used : synthetic &lt;b&gt;balance&lt;/b&gt;.csv 2026-12-31') && !used.includes('<b>balance'));
  assert.deepEqual(untranslated(used), []);
  assert.ok(t.includes('name="line" value="T2 300"') && !t.includes('value="T2 360"') && t.includes('800,000.00') && t.includes('10,000.00') && plain(t).includes('Different, without a reason') && plain(t).includes('Lines not worked out here') && plain(t).includes('Lines that agree (1)'));
  assert.ok(t.includes(`<option value="${OUT}" translate="no">`) && t.includes('An adjusting entry of the CPA is missing here') && !t.includes('undefined'));
  t = comparedHtml(ctx(), compared([cmp({ reason: 'ERROR_SYSTEM', by: 'Synthetic CPA', at: AT, paper: { output_id: OUT, name: 'P04' } })], { compared: { ready: false, lines: [cmp({ reason: 'ERROR_SYSTEM', by: 'Synthetic CPA', at: AT, paper: { output_id: OUT, name: 'P04' } })], counts: { equal: 0, rounding: 0, explained: 1, unexplained: 0, system: 1, not_calculated: 0, not_filed: 0, filed: 1 } } }));
  assert.ok(plain(t).includes('It stays open until the error is corrected.') && t.includes('value="withdraw"') && !plain(t).includes('or its difference has a reason.'));
  assert.ok(!comparedHtml(ctx({ client: true }), compared([cmp()])).includes('<form') && !comparedHtml(ctx(), compared([cmp()], { papers: [] })).includes('/app/cpa/reason'));
  const w = wire();
  await yearPost('reason', F({ do: 'explain', reason: 'ERROR_FILED', output_id: OUT }, [['line', 'T2 300'], ['line', 'x y z']]), CID, w);
  assert.deepEqual(w.sent.pop(), ['tax_difference_explain', { ...year, lines: ['T2 300'], reason: 'ERROR_FILED', output_id: OUT }]);
  await yearPost('reason', F({ do: 'withdraw', reason: '', output_id: '' }, [['line', 'T2 300']]), CID, w);
  assert.deepEqual(w.sent.pop(), ['tax_difference_explain', { ...year, lines: ['T2 300'], reason: '' }]);
  for (const [o, more] of [[{ do: 'explain', reason: 'constructor', output_id: OUT }, [['line', 'T2 300']]], [{ do: 'explain', reason: 'ERROR_FILED', output_id: '' }, [['line', 'T2 300']]], [{ do: 'explain', reason: 'ERROR_FILED', output_id: OUT }, []]]) assert.equal((await yearPost('reason', F(o, more), CID, w)).ok, false);
  assert.equal(w.sent.length, 0);
});

test('open questions of the tax stand above the comparison, and each line they can change says so; a paper read once is named (12.25, 12.26, 7.25)', () => {
  const questions = [{ code: 'NEED_ASSOCIATED', says: 'Is the company associated with another corporation?', open: true }, { code: 'CCA_PROCEEDS', says: 'The proceeds of the disposal are missing. No claim is worked out for the class.', name: 'Synthetic <b>van</b>', amount: 120000, day: '2026-05-20', open: true }, { code: 'SETTLED', says: 'Synthetic settled point' }];
  const t = comparedHtml(ctx(), compared([cmp({ open: true }), cmp({ code: '360', state: 'EQUAL', difference_minor: 0, open: true }), cmp({ code: '400' })], { tax: { state: 'QUESTIONS_OPEN', questions }, waits: [{ source_id: DOC, record_id: LINE, kind: 'TAX_RETURN', name: 'synthetic <i>return</i>.pdf' }] }));
  assert.equal((t.match(/>Open question</g) ?? []).length, 2);
  assert.ok(plain(t).includes('Calculated, questions open.') && t.includes('Is the company associated') && t.includes('Synthetic &lt;b&gt;van&lt;/b&gt;') && t.includes('1,200.00') && !t.includes('Synthetic settled point'));
  assert.ok(t.includes(`/app/c/${CID}/registers?new=TAX_YEAR#form`), 'the question leads to its answer');
  assert.ok(plain(t).includes('The comparison waits for the second reading of these documents:') && t.includes(`href="/app/c/${CID}/confirm/${LINE}"`) && t.includes('synthetic &lt;i&gt;return&lt;/i&gt;.pdf'));
  assert.ok(!t.includes('undefined'));
  assert.deepEqual(untranslated(t), []);
  const none = comparedHtml(ctx(), compared([cmp()], { tax: { state: 'CALCULATED', questions: [questions[2]] } }));
  assert.ok(!none.includes('Open question') && !none.includes('<th>Question</th>') && !none.includes('waits for the second reading'));
});

test('an entry can bring an account that the trial balance does not hold: its kind and its CRA code go with its lines (12.27, 12.28)', async () => {
  const bare = list({ entries: [], chart: [{ account: 'Office supplies', name: '' }] });
  const t = entriesHtml(ctx(), bare);
  assert.equal((t.match(/name="new_account"/g) ?? []).length, 4);
  assert.ok(!t.includes('<details id="new-accounts" open') && ['ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'].every((k) => t.includes(`<option value="${k}">`)));
  assert.ok(!entriesHtml(ctx(), list({ chart: [{ account: '5200', name: 'Office', type: 'EXPENSE' }] })).includes('new_account'), 'an imported chart is changed in the ledger');
  assert.deepEqual(untranslated(t), []);
  const w = wire({ ok: false, code: 'E-INPUT-MISSING', field: 'gifi_code', row: 1 });
  const typed = (code) => [['account', 'Accrued audit fees'], ['debit', ''], ['credit', '900.00'], ['account', 'Office supplies'], ['debit', '900.00'], ['credit', ''], ['new_account', ' accrued AUDIT fees '], ['new_group', 'LIABILITY'], ['new_code', code], ['new_account', ''], ['new_group', ''], ['new_code', '']];
  const entry = { kind: 'BOOK', entry_date: '2026-12-31', reference: 'Synthetic', description: 'Synthetic' };
  let r = await setPost('entry', F(entry, typed('')), CID, w);
  assert.deepEqual(w.sent.pop()[1].lines, [{ account: 'Accrued audit fees', credit: '900.00', group: 'LIABILITY' }, { account: 'Office supplies', debit: '900.00' }]);
  assert.equal(r.text, 'Not done: line 1: the books do not have this account; enter its kind and its CRA code under New accounts.');
  assert.ok(entriesHtml(ctx({ typed: r.typed, refusal: r.refusal }), bare).includes('<details id="new-accounts" open'), 'the form opens where something is missing and keeps what was typed');
  const says = [r.text];
  for (const [x, want] of [[{ code: 'E-INPUT', field: 'gifi_code', rule: 'GROUP', row: 1 }, 'the CRA code does not fit the kind'], [{ code: 'E-INPUT', field: 'group', row: 2 }, 'line 2: choose the kind'], [{ code: 'E-INPUT', field: 'account', max: 60, row: 1 }, 'at most 60 letters']]) {
    w.set({ ok: false, ...x });
    r = await setPost('entry', F(entry, typed('2620')), CID, w);
    assert.ok(r.text.includes(want), r.text);
    says.push(r.text);
  }
  assert.deepEqual(w.sent.pop()[1].lines[0], { account: 'Accrued audit fees', credit: '900.00', group: 'LIABILITY', gifi_code: '2620' });
  const zh = makeTranslator(ZH);
  for (const x of says) assert.ok(zh(x) && !/[a-z]{3}/.test(zh(x)), `${x} -> ${zh(x)}`);
});

test('after a notice of the CRA the lines that differ and the three ways stand there; findings leave the filed figures alone (12.6, 13.6)', () => {
  let t = noticeHtml(ctx(), { stated: 2, equal: 1, lines: [{ form: 'T2', code: '300', filed_minor: 80000000, assessed_minor: 81000000, difference_minor: 1000000, source_id: DOC }] });
  for (const x of ['Accept', 'Object', 'Adjust', 'href="#new-entry"', '810,000.00', '10,000.00', 'The system changes no figure by itself.']) assert.ok(t.includes(x), x);
  assert.ok(noticeHtml(ctx(), { stated: 1, equal: 1, lines: [] }).includes('agrees with the filed return') && noticeHtml(ctx(), { stated: 0, lines: [] }).includes('No line of a notice'));
  const found = { key: `DOC:${DOC}`, source: 'INVOICES', group: 'DOCUMENTS_ONLY', code: 'NOT_IN_LEDGER', state: 'OPEN', text: 'Synthetic Supplies', number: 'S-1', amount: 11300, docs: [{ type: 'DOC', id: DOC, source_id: DOC, side: 'EXPENSE', day: '2026-05-20', text: 'Synthetic Supplies', number: 'S-1', amount: 11300 }], rows: [] };
  t = findingsHtml(ctx(), { run_id: OUT, run_at: AT, current: false, items: [found] });
  assert.ok(plain(t).includes('The filed figures stay as they are') && t.includes('Synthetic Supplies') && t.includes('Something changed after that.') && !t.includes('<form'));
  assert.equal(findingsHtml(ctx(), null), '');
});

test('names of others cannot become part of the page, and every text has its Chinese', () => {
  const x = '"><script>1</script>';
  const bad = [setHtml(ctx(), list({ gate: [{ code: x, reason: x }, { code: 'RATE_MISSING', name: x, day: x, text: x, from: x, to: x, account: x }], blocked: x, papers: [paper({ kind: 'FREE', code: x, number: 'P40', title: x, question: x, accounts: [x], source: 'AI', reason: x, fact: `ACCOUNT:${x}`, at: AT, fixed: undefined, output: out({ version: x, state: x, files: [{ file_id: x, format: x }, { file_id: 'abc', format: x }] }) })], schedules: [{ code: x, title: x, state: x, source: 'RULE', why: x }], uncovered: [{ account: x, name: x, group: x, amount_minor: 1, paper: x }], answered: [{ account: x, reason: x, by: x, at: AT }], facts: [{ kind: 'ACCOUNT', account: x, name: x }], firm: { firm: x }, letters: [{ code: x, title: x, places: [x], body: `</textarea>${x}`, version: x }] })),
    codesHtml(ctx(), list({ gate: [{ code: 'ACCOUNT_WITHOUT_CODE', accounts: [x] }], chart: [{ account: x, name: x, type: x, gifi: x, basis: x }] })), entriesHtml(ctx(), list({ entries: [ENTRY({ no: x, reference: x, description: x, entry_date: x, ledger: { place: x }, lines: [{ account: x, side: 'DEBIT', amount: x }] }), ENTRY({ ledger: { place: 'UNCLEAR', why: x, report_id: x }, adjustment_id: x })], chart: [{ account: x, name: x }] }), { filed: true, sources: [x] }),
    reviewHtml(ctx(), reviewed({ missing: [{ code: 'LINE_NEEDS_ANSWER', line_id: x, name: x }], old_rates: [{ line_id: x, text: x, day: x, currency: x, amount_minor: 1, value_minor: 1, rate_date: x }], review: { by: x, at: AT, note: x }, history: [{ act: x, by: x, at: AT, note: x }] })), comparedHtml(ctx(), compared([cmp({ form: x, code: x, label: x, reason: x, by: x, at: AT, paper: { name: x } })], { papers: [{ output_id: x, name: x }] })),
    noticeHtml(ctx(), { stated: 1, lines: [{ form: x, code: x, filed_minor: 1, assessed_minor: 2, difference_minor: 1 }] })];
  for (const t of bad) assert.ok(!t.includes('<script') && !t.includes('undefined') && !t.includes('[object'), t.slice(Math.max(0, t.search(/<script|undefined|\[object/) - 200)).slice(0, 400));
  const full = list({ stage: 'FILED', gate: [{ code: 'NOT_RECONCILED', reason: 'NO_RUN' }, { code: 'ACCOUNT_WITHOUT_CODE', count: 2, accounts: ['5900'] }, { code: 'YEAR_RUNNING', day: '2026-12-31' }], ai: { at: AT, current: false }, uncovered: [{ account: '2500', name: 'Synthetic loan', group: 'Long-term debt', amount_minor: -1, paper: 'PAPER_LOANS' }], answered: [{ account: '1900', reason: 'Synthetic', by: 'Synthetic CPA', at: AT }], facts: [{ kind: 'ACCOUNT', account: '2500', name: 'Synthetic loan' }], chart: [{ account: '5900', name: 'Synthetic sundry', type: 'EXPENSE' }, { account: '1000', name: 'Synthetic bank', type: 'ASSET', gifi: '1002', basis: 'USER' }],
    letters: [{ code: 'T2_FILING', title: 'T2 filing and payment', places: ['company', 'firm', 'cpa', 'year_start', 'year_end', 'bn', 'tax_account', 'hst_account', 'table', 'filing_due', 'balance_due', 'balance', 'next_start', 'next_end', 'finding', 'net_tax', 'basis_end', 'yearly', 'part', 'basis'], body: 'Synthetic', standard: true }, { code: 'NOTE_1', title: 'Note 1, basis of accounting', places: [], body: 'Synthetic', version: 2 }],
    papers: [...PAPERS, paper({ code: 'T2_RETURN', number: 'P04', title: 'T2 return with T183', output: out({ state: 'FAILED', code: 'E-OUTPUT-PDF', out_of_date: true }), waits: [{ code: 'TAX_NOT_CALCULATED', count: 2 }, { code: 'NOT_RECONCILED' }] }), paper({ kind: 'FREE', code: 'FREE-1', number: 'P40', title: 'Synthetic paper', question: 'Synthetic question', accounts: ['2500'], source: 'PERSON', by: 'Synthetic CPA', reason: 'Synthetic', at: AT, fixed: undefined, output: out({ state: 'REQUESTED', files: [] }) })],
    entries: [ENTRY(), ENTRY({ no: 2, ledger: { place: 'UNCLEAR', why: 'PART', report_id: REP } }), ENTRY({ no: 3, ledger: { place: 'UNCLEAR', why: 'OTHER_DAY', report_id: REP } }), ENTRY({ no: 4, state: 'WITHDRAWN', withdrawal: { reason: 'Synthetic', at: AT } })] });
  const lines = [cmp({ label: undefined }), cmp({ form: 'GIFI', code: '2599', label: 'Total assets', reason: 'OTHER_ANSWER', by: 'Synthetic CPA', at: AT, paper: { name: 'P04 Synthetic' } }), cmp({ code: '360', label: undefined, state: 'EQUAL' }), cmp({ form: 'S500', code: '110', label: 'Line 110', state: 'NOT_CALCULATED' }), cmp({ form: 'S7', code: '092', label: 'Aggregate investment income', state: 'NOT_FILED' })];
  const c = { ...compared(lines), notice: { stated: 1, equal: 0, lines: [{ form: 'T2', code: '300', filed_minor: 1, assessed_minor: 2, difference_minor: 1, source_id: DOC }] }, findings: { run_at: AT, current: false, items: [] } };
  const rest = { tax: { ok: true, years: [{ period_end: '2026-12-31' }], fiscal_year: 2026, period_end: '2026-12-31', state: 'CPA_CONFIRMATION_REQUIRED', year_state: 'OPEN', missing: [], questions: [], trial_balance: { state: 'OK', debit: 100, credit: 100, day: '2026-12-31' }, totals: { assets: 100, net: 100 }, returns: [], packages: [] }, out: { ok: true, reports: [], versions: [] }, check: { ok: true, checks: [], items: [] }, lock: { ok: true, years: [] } };
  const parts = [setHtml(ctx(), full), setHtml(ctx({ open: false, closed: true }), list({ stage: 'CLOSED', ai: { at: AT, current: true }, blocked: 'E-OUTPUT-NO-AGENT' })), setHtml(ctx({ client: true, open: false }), list({ stage: 'REVIEWED', chart: undefined, facts: undefined, letters: undefined })), codesHtml(ctx(), full), codesHtml(ctx(), list()), entriesHtml(ctx({ refusal: { ok: false, code: 'E-REASON-MISSING', filed: [] }, typed: { form: 'entry' } }), full, { filed: true, sources: [DOC] }), entriesHtml(ctx(), list()),
    reviewHtml(ctx(), reviewed({ missing: [point, { code: 'INVOICES_NOT_CHECKED', side: 'INCOME' }, { code: 'RATE_PROVISIONAL', name: 'USD', from: '2026-01-02', to: '2026-01-05' }], old_rates: [{ document_id: DOC, side: 'EXPENSE', text: 'Synthetic', day: '2026-05-20', currency: 'USD', amount_minor: 1, value_minor: 1, rate_date: '2026-05-08' }], review: { at: AT, by: 'Synthetic CPA', out_of_date: true }, history: [{ act: 'REVIEWED', at: AT }, { act: 'WITHDRAWN', at: AT, note: 'Synthetic' }] })), reviewHtml(ctx(), reviewed({ review: { at: AT, by: 'Synthetic CPA' } })),
    comparedHtml(ctx(), c), comparedHtml(ctx(), compared([], { compared: { ready: true, lines: [], counts: { equal: 3, rounding: 1, explained: 0, unexplained: 0, system: 0, not_calculated: 0, not_filed: 0, filed: 4 } } })), comparedHtml(ctx(), { compared: { lines: [], counts: {} } }), comparedHtml(ctx(), compared([cmp({ label: undefined })], { papers: [] })), noticeHtml(ctx(), c.notice), noticeHtml(ctx(), { stated: 0 }), noticeHtml(ctx(), { stated: 1, lines: [] }), findingsHtml(ctx(), c.findings),
    papersHtml({ ...rest, set: full, compare: c, review: reviewed({ filed: true, stage: 'FILED' }) }, '', 't', CID, { owner: true, y: Y }).body, papersHtml({ ...rest, set: { ok: false, code: 'E-OUTPUT-YEAR' }, compare: { ok: false, code: 'E-OUTPUT-YEAR' }, review: { ok: false, code: 'E-OUTPUT-YEAR' } }, '', 't', CID, { owner: false, y: Y }).body];
  for (const t of parts) assert.deepEqual(untranslated(t), []);
  const zh = makeTranslator(ZH);
  for (const r of [...['E-PAPER-FIXED', 'E-PAPER-REVIEWED', 'E-PAPER-NOT-LISTED', 'E-LETTER-PLACE', 'E-YEAR-LOCKED', 'E-CPA-DOES', 'E-OUTPUT-YEAR'].map((code) => ({ code })), { code: 'E-PAPER-WAITS', items: [{ code: 'TB_OTHER_DAY' }, { code: 'ACCOUNT_WITHOUT_PAPER' }] }, { code: 'E-INPUT', field: 'lines', row: 2 }, { code: 'E-INPUT', rule: 'BALANCED', difference: 123456 }, { code: 'E-INPUT-TEXT', field: 'evidence' }, { code: 'E-INPUT-MISSING', field: 'reference' }, { code: 'E-REASON-MISSING' }]) {
    const t = zh(`Not done: ${setRefusal(r)}.`);
    assert.ok(t && !/[a-z]{3}/.test(t), `${setRefusal(r)} -> ${t}`);
  }
  assert.equal(pointHtml(ctx(), { code: 'constructor-less' }), '');
  assert.ok(pointHtml(ctx(), { code: 'EARLY_ROWS', count: 2, year: '2025' }).includes(`/app/c/${CID}/import?year=2025#early`));
});
