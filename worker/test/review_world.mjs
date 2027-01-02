// The invented answers of the database for three pages that step 7 changed: the lines of the bank and card statements (bookkeeping_view.js), the review of the
// invoices that came as files (invoice_review_view.js) and the list of them (mark_view.js). step7_all.mjs opens them with the other pages. Synthetic data only.
import { OFFER } from './settle_world.mjs';
import { Y, id } from './match_world.mjs';

export const ACCOUNT = id(700), STATEMENT = id(701), FAILED = id(702), LINE = id(711);
const FILES = { [id(720)]: { file_id: 'Synthetic-july', name: 'synthetic july.pdf' }, [id(721)]: { file_id: 'Synthetic-august', name: 'synthetic august.pdf' }, [id(722)]: { file_id: 'Synthetic-bill', name: 'synthetic bill.pdf' } };
const STATED = { statement_id: STATEMENT, account_id: ACCOUNT, source_id: id(720), from: '2025-07-01', to: '2025-07-31', currency: 'CAD', opening_minor: 100, closing_minor: 541100, in_minor: 545000, out_minor: 4000, lines: 5, waiting: 4, others: 2, others_waiting: 1 };
const line = (i, over = {}) => ({ line_id: id(710 + i), statement_id: STATEMENT, line_no: i, date: `2025-07-0${i}`, description: `SYNTHETIC <b>${i}</b>`, out_minor: 1000 * i, currency: 'CAD', class: 'OPERATING_EXPENSE', mark: `${i}.1.1`, ...over });
const ACCOUNTS = [{ account_id: ACCOUNT, account: 'Synthetic chequing', kind: 'BANK', currency: 'CAD' }];
export const NOTHING = { line: '', statement: '', account: '', month: '', all: false, question: false };
// the page with lines that wait: one with its note and paper, one that pays an invoice, one that fits several, one without a use, one that was confirmed; and everything that stays out of the list
export const waiting = (long) => ({ ok: true, accounts: ACCOUNTS, waiting: [{ account_id: ACCOUNT, account: 'Synthetic chequing', kind: 'BANK', currency: 'CAD', statements: 1, lines: 4, in_minor: 545000, out_minor: 3000, to_clarify: 1 }], statements: [STATED],
  lines: [line(1, { description: long }), line(2, { in_minor: 40000, out_minor: null, class: 'REVENUE_RECEIPT' }), line(3, { in_minor: 505000, out_minor: null, class: 'REVENUE_RECEIPT', corrected: true }), line(4, { out_minor: 2000, class: 'UNRESOLVED' }), line(5, { out_minor: 1000, confirmation: { basis: 'PERSON', by: 'Synthetic CPA', at: '2026-01-01T00:00:00Z' } })],
  offers: { [id(712)]: OFFER.INVOICE, [id(713)]: { several: 2 } },
  failed: [{ statement_id: FAILED, account_id: ACCOUNT, source_id: id(721), from: '2025-08-01', to: '2025-08-31', reason: 'BALANCE_MISMATCH', currency: 'CAD', opening_minor: 0, closing_minor: 1100, difference_minor: 100 }],
  missing: [{ account_id: ACCOUNT, account: 'Synthetic chequing', from: '2025-09-01', to: '2025-09-30' }], originals: FILES,
  notes: [{ line_id: LINE, note: 'Synthetic chairs', source_id: id(722) }], papers: [{ line_id: id(714), source_id: id(722), party: 'Synthetic Supply', number: 'S-1', side: 'EXPENSE' }],
  readings: [{ record_id: id(730), source_id: id(721), kind: 'BANK_STATEMENT', reasons: ['READINGS_DIFFER'] }], repeated: [{ source_id: id(720), name: 'synthetic july (1).pdf' }] });
export const PAPERS = [{ source_id: id(722), party: 'Synthetic Supply', number: 'S-1', issue: '2025-07-01', total_minor: 1000, currency: 'CAD' }];
// one statement beside its original, and one line with everything it said
export const BESIDE = { ok: true, accounts: ACCOUNTS, statements: [], failed: [{ ...STATED, reason: 'BALANCE_MISMATCH', difference_minor: 100 }], lines: [line(1), line(2, { in_minor: 40000, out_minor: null })], originals: FILES };
export const EMPTY = { ok: true, accounts: ACCOUNTS, waiting: [], statements: [], lines: [], failed: [], originals: [] };
export const PAST = { ok: true, statement_id: STATEMENT, source_id: id(720), line_no: 1, originals: FILES,
  versions: [{ version_no: 1, date: '2025-07-01', amount_minor: 1000, currency: 'CAD', description: 'SYNTHETIC 1', confirmation: { basis: 'PERSON', by: 'Synthetic CPA', at: '2026-01-01T00:00:00Z' }, replaced_at: '2026-01-02T00:00:00Z', reason: 'Wrong amount' }, { version_no: 2, date: '2025-07-01', amount_minor: 1100, currency: 'CAD', description: 'SYNTHETIC 1' }],
  classes: [{ class: 'OPERATING_EXPENSE', basis: 'RULE', reason: 'SYNTHETIC', at: '2026-01-01T00:00:00Z' }], notes: [{ note: 'Synthetic chairs', source_id: id(722), by: 'Synthetic Owner', at: '2026-01-01T00:00:00Z' }] };

// an invoice with a doubt beside several fields, the invoices of the year, and those without a question
const INVOICE = (party) => ({ source_id: id(1), record_id: id(501), side: 'EXPENSE', kind: 'BILL', state: 'WAITING', currency: 'USD', name: 'synthetic one.pdf', copy_file_id: 'Synthetic-Copy-1', fiscal_year: 2025, period_end: Y.end,
  values: { supplier: { value: party, page: 1 }, document_number: { value: 'S-1' }, issue_date: { value: '2025-07-01' }, subtotal: { value: '100.00' }, tax_amount: { value: '13.00' }, total: { value: '114.00', page: 2 }, 'line.1.amount': { value: '100.00' }, 'line.1.description': { value: 'Synthetic paper' } },
  findings: [{ code: 'BAD_ARITHMETIC', weight: 'HARD' }, { code: 'DUPLICATE', weight: 'REASON', twin: { source_id: id(2), party: 'Synthetic Supply', number: 'S-1', issue: '2025-07-02', total: '114.00', currency: 'USD', state: 'ACCEPTED' } }, { code: 'NO_TERMS', weight: 'NOTE' }],
  difference: { total: '1.00' }, cost: 'COMPANY', rate: { state: 'MISSING' }, numbers: [], reviews: [{ actor: 'AI', result: 'QUESTION', current: true, points: [{ field: 'buyer', reason: 'Synthetic doubt' }], account: '5000', at: '2026-12-27T01:00:00Z' }] });
const ROWS = (party) => [{ source_id: id(1), side: 'EXPENSE', party, number: 'S-1', issue: '2025-07-01', currency: 'USD', total: '114.00', state: 'WAITING', ai: 'QUESTION', question: true },
  { source_id: id(2), side: 'INCOME', party: 'Synthetic Client', number: '1042', issue: '2025-08-01', currency: 'CAD', total: '10.00', state: 'ACCEPTED', ai: 'OK', question: false, given: 'Tam-Y25-0001' }];
const YEAR = (party, over) => ({ ok: true, documents: [], fiscal_year: 2025, review: { filter: 'ALL', rows: ROWS(party), series: { EXPENSE: { prefix: 'T', used: true }, INCOME: { prefix: 'Tam', used: false } }, accounts: [{ account: '5000', name: 'Office' }, { account: '5100', name: 'Travel' }],
  void: [{ number: 'T-Y25-0002', reason: 'Moved to the next year', source_id: id(1) }], other_kinds: [{ source_id: id(3), document_kind: 'CRA_REPORT', name: 'synthetic letter.pdf' }], ...over } });
export const inHand = (party) => YEAR(party, { invoice: INVOICE(party) });
export const inOrder = (party) => YEAR(party, { filter: 'CLEAR', clear: [1, 2].map((n) => ({ source_id: id(n), record_id: id(n + 500), side: 'EXPENSE', party: n === 1 ? party : 'Synthetic Supply', number: `S-${n}`, issue: '2025-07-01', currency: 'CAD', total: '113.00', account: '5000', copy_file_id: `Synthetic-Copy-${n}` })) });
// the invoices that came as files, with one that was made here
export const fromFiles = (party) => ({ ok: true, documents: [{ source_id: id(1), side: 'EXPENSE', party, number: 'S-1', issue: '2025-07-01', total_minor: 11400, currency: 'USD', mark: 'WAITING', name: 'synthetic one.pdf', copy_file_id: 'Synthetic-Copy-1' },
  { source_id: id(2), side: 'INCOME', party: 'Synthetic Client', number: '1042', given: 'Tam-Y25-0001', issue: '2025-08-01', total_minor: 1000, currency: 'CAD', mark: 'ACCEPTED', name: 'synthetic two.pdf', copy_file_id: 'Synthetic-Copy-2', changed: {} },
  { source_id: id(3), side: 'INCOME', party: 'Synthetic Client', given: 'Tam-Y25-0002', issue: '2025-09-01', total_minor: 11300, currency: 'CAD', mark: 'ACCEPTED', made: true }] });
