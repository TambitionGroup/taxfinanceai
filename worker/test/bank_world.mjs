// Invented answers of the database for the second block of the full pass (criteria 5.37, 5.38 and 22.14): Banking, Import the year, Ledger and comparison with the
// reconciliation, and Confirmation with its to-dos and exceptions. Every state that a page can show. The field names are those of the SQL functions (tfai_banking_list,
// tfai_year_import_list, tfai_ledger_papers, tfai_reconcile_list, tfai_extraction_json, tfai_exception_list, tfai_todo_list). Synthetic values only.
import { FILES, LONG } from './files_world.mjs';
import { REJECT_REASON } from '../src/review_view.js';
import { id } from './trade_world.mjs';

const AT = '2026-12-18T15:00:00Z';
const SHA = 'a'.repeat(64);
const copy = (n) => `Synthetic-Copy-${n}`;
export const Y = { year: 2026, name: '2026', start: '2026-01-01', end: '2026-12-31' };
export const FILED = [{ ...Y, filed: true, closed: false }];

// ---- Banking
const st = (n, from, to, over = {}) => ({ statement_id: id(400 + n), source_id: id(430 + n), file_id: copy(n), name: `synthetic statement ${n}.pdf`, from, to, opening_minor: 1000000, closing_minor: 2505000, lines: 12, ...over });
const acct = (n, kind, name, over = {}) => ({ account_id: id(460 + n), name, kind, institution: 'Synthetic Bank', currency: 'CAD', identifier: '\u2022\u20224321', status: 'ACTIVE', statements: [], missing: [], ...over });
const last = (day, minor) => ({ last: { day, balance_minor: minor } });
export const ACCOUNTS = [
  acct(1, 'BANK', LONG, { ...last('2026-03-31', 2505000), statements: [st(1, '2026-03-01', '2026-03-31'), st(2, '2026-02-01', '2026-02-28', { waiting: 1, others_waiting: 2 }), st(3, '2026-01-01', '2026-01-31', { waiting: 24 })], missing: Array.from({ length: 9 }, (_, i) => ({ from: `2025-0${i + 1}-01`, to: `2025-0${i + 1}-28` })) }),
  acct(2, 'BANK', 'Synthetic savings', { currency: 'USD', status: 'CLOSED', identifier: null }),
  acct(3, 'CARD', 'Synthetic card', { ...last('2026-01-31', -125050), statements: [st(4, '2026-01-01', '2026-01-31', { closing_minor: -125050, others_waiting: 1, file_id: null, problem: 'CONTINUITY_GAP' })] }),
  acct(4, 'OTHER_ASSET', 'Synthetic brokerage', { ...last('2026-01-31', 10500000), statements: Array.from({ length: 14 }, (_, i) => st(10 + i, '2026-01-01', '2026-01-31')) })];
const AREA_FILES = ['READ', 'TO_READ', 'WAITING', 'REJECTED', 'CORRECTION', 'TAKING'].map((state, i) => ({ file_id: i === 1 ? null : copy(60 + i), name: i ? `synthetic paper ${i}.pdf` : `${LONG}.pdf`, year: 2026, day: i % 2 ? '2026-04-30' : null, got: '2026-05-06', state, ...(state === 'REJECTED' ? { reason: 'Synthetic reason' } : {}), ...(i > 1 ? { inbox: true } : {}) }));
export const bankingAnswer = (over = {}) => ({ ok: true, accounts: ACCOUNTS, files: AREA_FILES, ...over });

// ---- Import the year
const PASS = [1, 2, 3, 4, 5].map((no) => ({ no, result: 'PASS' }));
const FAIL = [{ no: 1, result: 'FAIL', found: [{ rule: 'COMPANY', found: LONG }, { rule: 'PERIOD', from: '2025-01-01', to: '2025-12-31' }] }, { no: 2, result: 'FAIL', found: [{ rule: 'PAGE_ROWS', page: 3, expected: 16, found: 15 }] },
  { no: 3, result: 'FAIL', found: [{ rule: 'BALANCE', page: 4, account: 'Synthetic office', row: 12, expected: 12345, found: 12354 }] }, { no: 4, result: 'FAIL', found: [{ rule: 'DAY', day: '2026-07-01', expected: 100, found: 200 }] }, { no: 5, result: 'NONE' }, { no: 0, result: 'FAIL', found: [{ rule: 'E-YEAR-LOCKED' }] }];
export const report = (n, over = {}) => ({ report_id: id(500 + n), name: `synthetic ledger ${n}.pdf`, copy_file_id: copy(80 + n), medium: 'PDF', kind: 'GL_DETAIL', title: 'Account Transactions', company: LONG, from: '2026-01-01', to: '2026-12-31', basis: 'ACCRUAL', currency: 'CAD', state: 'USED',
  rows: 1304, pages: 85, content_sha256: SHA, ledger_report_id: id(540 + n), read_at: AT, checks: PASS, second: { state: 'NONE' }, ...over });
const kept = { state: 'KEPT', second: undefined };
const REPORTS = [report(1, { name: `${LONG}.pdf`, changes: { added: 1, missing: 1, changed: 1, rows: [{ what: 'ADDED', day: '2026-07-01', account: 'Synthetic office', text: LONG, after: 500 }, { what: 'MISSING', day: '2026-07-02', account: 'Synthetic office', text: 'Synthetic', before: 700 }, { what: 'CHANGED', account: 'Synthetic cash', before: 100, after: 200 }] } }),
  report(2, { second: { state: 'DIFFERS', day: '2026-12-31', accounts: [{ account: 'Synthetic cash', ledger: 100, trial: 200 }] }, left_out: { parts: [{ from: '2025-06-10', to: '2025-12-31', rows: 3 }] } }), report(3, { second: { state: 'SAME', day: '2026-12-31', accounts: [], absent: [{ account: 'Synthetic old', trial: 100 }] }, changes: { added: 0, missing: 0, changed: 0, rows: [] } }),
  report(4, { state: 'STOPPED', ledger_report_id: undefined, second: undefined, checks: FAIL }), report(5, { state: 'WAITING', medium: 'AI', ledger_report_id: undefined, second: undefined }), report(6, { state: 'WAITING', medium: 'AI', ledger_report_id: undefined, second: undefined, unread: true, checks: [], rows: undefined }), report(7, { state: 'SAME', ledger_report_id: undefined, second: undefined }),
  report(8, { kind: 'PROFIT_LOSS', ...kept, compare: { state: 'DIFFERS', accounts: [{ account: 'Synthetic sales', report: 100, ledger: 200 }] } }), report(9, { kind: 'BALANCE_SHEET', from: undefined, ...kept, compare: { state: 'SAME' } }), report(10, { kind: 'CASH_FLOW', ...kept, compare: { state: 'NO_PERIOD' } })];
const KINDS = [{ kind: 'BANKING', found: 3, processed: 1, waiting: 1, refused: 1, names: [{ name: `${LONG}.pdf`, state: 'WAITING' }, { name: 'synthetic b.pdf', state: 'REFUSED', reason: 'Synthetic reason' }, { name: 'synthetic c.pdf', state: 'PROCESSED' }] }, { kind: 'OTHER', found: 1, processed: 0, waiting: 1, refused: 0, names: [{ name: 'synthetic d.pdf', state: 'WAITING' }] }];
const EARLY = [1, 2, 3].map((n) => ({ key: `early-${n}`, day: `2025-12-0${n}`, account: 'Synthetic office', text: n === 1 ? LONG : 'Synthetic', debit: n === 3 ? 0 : 10000, credit: n === 3 ? 10000 : 0, ...(n === 3 ? { answer: 'YEAR' } : {}) }));
export const importAnswer = (over = {}) => ({ ok: true, fiscal_year: 2026, period_end: '2026-12-31', locked: false, files: KINDS, reports: REPORTS, not_known: [{ name: `${LONG}.csv`, copy_file_id: copy(99) }], early: EARLY, early_open: { rows: 2, fiscal_year: 2026, period_end: '2026-12-31' }, reading: { files: 2, since: AT }, ...over });
const GL = [{ n: 1, page: 1, date: '2026-07-01', account: 'Synthetic cash', text: LONG, dr: 50000, cr: 0, bal: 50000 }, { n: 2, page: 1, date: '2026-07-02', account: 'Synthetic cash', text: 'Synthetic', dr: 0, cr: 10000, bal: 40000 }];
export const READING = { ok: true, report: report(5, { state: 'WAITING', medium: 'AI', ledger_report_id: undefined, second: undefined }), accounts: [{ key: 'Synthetic cash', name: 'Synthetic cash', open: 0, dr: 50000, cr: 10000, end: 40000 }], lines: GL, next: null };
export const READING_FIRST = { ...READING, next: 500 };  // the button to confirm stands under the last lines
export const TRIAL = { ok: true, report: report(4, { kind: 'TRIAL_BALANCE', from: undefined, state: 'STOPPED', checks: FAIL }), accounts: [], lines: [{ account: '1010', name: LONG, dr: 50000, cr: 0 }, { account: '4000', name: 'Synthetic sales', dr: 0, cr: 50000 }] };
export const CELLS = { ok: true, report: report(10, { kind: 'CASH_FLOW' }), accounts: [], lines: [{ cells: ['Synthetic sales', '', '1,000.00'] }, { cells: ['Synthetic costs', '(400.00)'] }] };

// ---- Ledger and comparison
const paper = (n, over = {}) => ({ report_id: id(600 + n), kind: 'GL_DETAIL', name: `synthetic ledger ${n}.csv`, copy_file_id: copy(120 + n), from_day: '2026-01-01', to_day: '2026-12-31', rows: 41, imported_at: AT, newer: false, lines: [{ day: '2026-05-20', account: '5200', name: LONG, debit: 10000, credit: 0, balance: 10000 }], ...over });
export const PAPERS = { ok: true, not_imported: [{ name: `${LONG}.csv`, copy_file_id: copy(119) }], reports: [paper(1, { mark: 'CORRECT', marked_at: AT, note: 'Synthetic note' }), paper(2, { kind: 'TRIAL_BALANCE', as_of: '2026-12-31', from_day: undefined, rows: 1, mark: 'ACCEPTED', marked_at: AT }), paper(3, { kind: 'AR_AGING', as_of: '2026-12-31', from_day: undefined, rows: 1, lines: [{ day: '2026-11-20', name: LONG, account: 'S-1', due: '2026-12-20', balance: 11300 }] }),
  paper(4, { kind: 'JOURNAL_LINES', account_code: '5200', name: `${LONG}.csv` }), paper(5, { newer: true, lines: undefined })] };
export const PAPER = { ok: true, report: paper(1), lines: PAPERS.reports[0].lines, next: 20 };
export const DAY = { ok: true, day: '2026-05-20', entries: [{ no: 1, day: '2026-05-20', account: '5200', name: LONG, debit: 10000, credit: 0 }, { no: 2, day: '2026-05-20', account: '1010', name: 'Synthetic', debit: 0, credit: 10000, entry: 'A-1', origin: 'CPA' }, { no: 3, day: '2026-05-20', account: '1010', name: 'Synthetic', debit: 0, credit: 10000, entry: 'E-1', origin: 'OWN' }] };
const SAID = { kind: 'EXPLAIN', reason_code: 'OTHER', reason: 'Synthetic words', by: 'Synthetic Person', at: AT };
const doc = (over = {}) => ({ type: 'DOC', id: id(21), source_id: id(21), side: 'EXPENSE', day: '2026-05-20', text: 'Synthetic Supplies', number: 'S-1', amount: 11300, ...over });
const row = (n, over = {}) => ({ key: `r${n}`, account: '5200', day: '2026-05-20', text: 'Synthetic office', amount: 13100, entry: 'JE-1', ...over });
const item = (n, over = {}) => ({ key: `DOC:${id(640 + n)}`, source: 'INVOICES', group: 'DIFFERS', code: 'AMOUNT', state: 'OPEN', text: 'Synthetic Supplies', number: `S-${n}`, amount: 11300, ledger: 13100, difference: 1800, diffs: ['AMOUNT'], docs: [doc()], rows: [row(n)], ...over });
const ENTRY = { id: id(650), no: 1, day: '2026-12-31', text: LONG, amount: 5000 };
const balance = { source: 'BALANCE', text: 'Synthetic Bank', number: undefined, diffs: undefined, docs: [{ type: 'STATEMENT', id: id(401), account_id: id(461), day: '2026-12-31', text: 'Synthetic Bank', amount: 1050000 }], rows: [row(9, { account: '1010', amount: 1050000, day: '2026-12-31', text: '' })] };
const ITEMS = [item(1, { mark: 'NEW', text: LONG, parts: [{ source: 'BANK', code: 'AMOUNT', text: 'Synthetic', difference: 1800 }], taxes: { paper: 1300, ledger: 1500 } }), item(2, { state: 'PROPOSED', said: { ...SAID, kind: 'PROPOSE', reason_code: 'OTHER' } }), item(3, { ...balance, code: 'BALANCE', amount: 1050000, ledger: 950000, difference: -100000, adjusted: -100000, rest: -100000, entries: [ENTRY], back: true }),
  item(4, { group: 'DOCUMENTS_ONLY', code: 'NOT_IN_LEDGER', ledger: undefined, difference: undefined, diffs: undefined, rows: [], payer: 'OWNER' }), item(5, { source: 'BANK', group: 'LEDGER_ONLY', code: 'NO_DOCUMENT', amount: undefined, docs: [], diffs: undefined, rows: Array.from({ length: 8 }, (_, i) => row(20 + i)) }),
  item(6, { group: 'OTHER_RATE', code: 'OTHER_RATE', cur: 'USD', famt: 100000, rates: { paper: '1.4000', ledger: '1.4200' }, amount: 140000, ledger: 142000, difference: 2000, diffs: undefined }), item(7, { group: 'EXPLAINED', state: 'EXPLAINED', said: SAID }), item(8, { ...balance, group: 'EXPLAINED', state: 'EXPLAINED', code: 'ADJUSTING_ENTRY', amount: 1050000, ledger: 1050000, difference: 0, entries: [ENTRY] })];
const BANK = [{ account_id: id(461), name: 'Synthetic Bank', kind: 'BANK', currency: 'CAD', linked: false }, { account_id: id(463), name: LONG, kind: 'CARD', currency: 'CAD', ledger: '2100', linked: true }];
export const recAnswer = (over = {}) => ({ ok: true, fiscal_year: 2026, year_name: '2026', period_from: '2026-01-01', period_end: '2026-12-31', stage: 'OPEN', currency: 'CAD', open: [], open_count: 0, runs: [], items: [], total: 0, start: 0, left: 0, proposed: 0, groups: {}, counts: {}, gaps: [], accounts: [], choices: [], entries: [], ...over });
const RUN = { run_id: id(660), run_at: '2027-03-10T15:00:00Z', by: 'Synthetic Person', latest: true, current: false };
export const ranAnswer = (over = {}) => recAnswer({ run: RUN, left: 6, proposed: 1, total: 150, next: 100, items: ITEMS, groups: { AGREES: 43, DIFFERS: 3, DOCUMENTS_ONLY: 1, LEDGER_ONLY: 1, OTHER_RATE: 1, EXPLAINED: 2 }, counts: { INVOICES: { n: 12, agrees: 6, open: 5, explained: 1 }, BANK: { n: 40, agrees: 37, open: 1, explained: 2 } },
  since: { run_at: '2027-03-09T15:00:00Z', new: 1, changed: 0, settled: [{ source: 'INVOICES', group: 'DIFFERS', code: 'AMOUNT', text: 'Synthetic Supplies', difference: 1800 }] }, runs: [{ run_id: RUN.run_id, run_at: RUN.run_at, found: 6 }, { run_id: id(661), run_at: '2027-03-09T15:00:00Z', found: 2 }],
  gaps: [{ code: 'LEDGER_DAYS', from: '2026-11-01', to: '2026-12-31' }, { code: 'BALANCE_NOT_COMPARED', name: 'Synthetic Bank', to: '2026-12-31', why: 'OPENING_OPEN' }, { code: 'RATE_MISSING', name: 'USD', count: 2 }], accounts: BANK, choices: [{ account: '1010', name: 'Synthetic cash' }], entries: [ENTRY], ...over });
export const EARLIER = { run: { ...RUN, run_id: id(661), latest: false } };
const OPEN = [{ code: 'LINES_UNCONFIRMED', statement_id: id(402), account_id: id(461), name: LONG, from: '2026-02-01', to: '2026-02-28', count: 2 }, { code: 'INVOICES_WAITING', count: 1 }, { code: 'BANK_ACCOUNT_NOT_LINKED', account_id: id(461), name: 'Synthetic Bank' }, { code: 'EARLY_ROWS', count: 2, year: '2025' }];
export const WAITS = { open: OPEN, open_count: 4, accounts: BANK, choices: [{ account: '1010', name: 'Synthetic cash' }] };
export const INTERIM = { ...WAITS, interim: true, items: [item(1, { group: 'WAITING', code: 'NOT_REVIEWED', open: true, ledger: undefined, difference: undefined, diffs: undefined, rows: [] })], total: 1, groups: { WAITING: 1 } };

// ---- Confirmation: the list with the to-dos and the exceptions, and one reading beside its document
const record = (n, over = {}) => ({ record_id: id(700 + n), source_name: `synthetic paper ${n}.pdf`, kind: 'BANK_STATEMENT', pending: 3, created_at: AT, method: 'AI:CLAUDE', ...over });
export const LIST = { ok: true, records: [record(1, { source_name: `${LONG}.pdf` }), record(2, { source_name: null, kind: 'INVOICE', method: 'OCR' })] };
const problem = (n, over = {}) => ({ exception_id: id(710 + n), code: 'BALANCE_MISMATCH', risk: 'HIGH', subject_type: 'SOURCE', subject_label: 'synthetic paper 1.pdf', raised_at: AT, next_review_on: '2027-01-15', status: 'OPEN', ...over });
export const PROBLEMS = { ok: true, exceptions: [problem(1, { subject_label: `${LONG}.pdf`, overdue: true }), problem(2, { code: 'DOCUMENT_TOTAL_MISMATCH', risk: 'LOW', next_review_on: null, subject_label: null })] };
export const KNOWN = { ok: true, exceptions: [problem(3, { status: 'DISPOSITIONED', disposition: { disposition: 'SOURCE_DEFECT', note: 'Synthetic note' } })] };
export const NONE = { ok: true, exceptions: [] };
export const WORK = { settings: { pending_version_no: 2, unresolved: ['a', 'b'] }, work_tasks: [{ state: 'WAITING_OPERATOR', unknown_operations: 0 }] };
const todo = (n, over = {}) => ({ todo_id: n, kind: 'MANUAL', title: 'Synthetic request', created_at: AT, state: 'OPEN', ...over });
export const TODOS = { ok: true, client: true, mail: { state: 'SENT', at: AT }, open: [todo(1, { title: LONG, detail: 'Synthetic detail' }), todo(2, { kind: 'INBOX', title: `Correct the file in the Inbox: ${LONG}.pdf`, file_id: FILES[0].file_id, back_note: 'Synthetic words' }), todo(3, { state: 'ANSWERED', answer: 'DONE', answered_at: AT, note: 'Synthetic answer' }), todo(4, { kind: 'PAPER', title: 'Statement missing: Synthetic Bank 2026-04-01', answer: 'LATER', answered_at: AT, later_on: '2027-01-20' })],
  closed: [todo(5, { state: 'CLOSED', answer: 'DONE', closed_at: AT, note: 'Synthetic' })] };
export const NO_TODO = { ok: true, client: false, mail: null, open: [], closed: [] };

const value = (n, key, text, over = {}) => ({ value_id: id(720 + n), key, present: text !== null, value: text, value_sha256: SHA, state: 'VALIDATED', usable: false, locator: { page: 1, line: n, region: { x: 0.1, y: Math.min(0.05 * n, 0.9), w: 0.3, h: 0.04 } }, confidence: 0.98, ...over });
const VALUES = [value(1, 'opening_balance', '1,000.00'), value(2, 'closing_balance', '2,505.00'), value(3, 'line.1.description', LONG), value(4, 'line.1.amount', '1,505.00', { state: 'CONFIRMED', usable: true }), value(5, 'line.2.amount', '12.00', { state: 'REJECTED', rejected_reason: REJECT_REASON }), value(6, 'account_number', '****4321', { confidence: null, confidence_reason: 'Synthetic reason' }),
  value(7, 'line.3.amount', '40.00', { locator: { page: 2, line: 3 } }), value(8, 'line.4.amount', '45.00', { locator: { page: 2, line: 4 } }), value(9, 'due_date', null, { state: 'NOT_PRESENT' }), value(10, 'total', '45.00', { locator: { sheet: 'Synthetic', cell: 'B2' } })];
const one = (over = {}) => ({ ok: true, records: [{ record_id: id(701), source_id: id(21), source_name: `${LONG}.pdf`, kind: 'BANK_STATEMENT', copy_file_id: copy(1), copy_revision: 'rev-1', method: 'AI:CLAUDE', method_version: 'synthetic', binding: 'BOUND', currency: 'CAD', account_last4: '4321', limitations: ['Synthetic page is pale'], state: 'ACTIVE', review: 'NEEDS_CONFIRMATION', values: VALUES, ...over }] });
export const RECORD = one({ second_reading: { holds: false, reasons: ['READINGS_DIFFER', 'PREVIOUS_STATEMENT_MISSING', 'ACCOUNT_UNKNOWN'], differences: [{ key: 'line.1.amount', second: '1,505.10' }] } });
const settled = VALUES.slice(0, 4).map((v) => ({ ...v, state: 'VALIDATED', usable: true }));
export const ACCEPTED = one({ limitations: [], review: 'COMPLETE', values: settled, second_reading: { holds: true, accepted_at: AT } });
export const CHOOSE = one({ kind: 'ASSESSMENT_NOTICE', limitations: [], values: [value(1, 'amount', '1,000.00', { locator: { page: 2, line: 1 } }), value(2, 'issue_date', '2026-05-04')], second_reading: { holds: false, reasons: ['READINGS_DIFFER'], differences: [{ key: 'kind', difference: 'DIFFERENT', second: 'TAX_RETURN' }, { key: 'amount', difference: 'DIFFERENT', second: '1,100.00' }, { key: 'issue_date', difference: 'ONLY_IN_FIRST' }, { key: 'line.300', difference: 'ONLY_IN_SECOND', second: '5,000.00' }] } });
export const REPLACED = one({ binding: 'UNBOUND', state: 'SUPERSEDED', review: 'SUPERSEDED', copy_file_id: null, limitations: [], values: settled.map((v) => ({ ...v, usable: false })) });
