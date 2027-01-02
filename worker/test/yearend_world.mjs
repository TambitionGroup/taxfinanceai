// The answers of book_check, payroll_status, gst_list and paper_list for a synthetic company that keeps its books here, as banking/sql/year_run.sql and owed_run.sql give them: for
// worker/test/yearend.test.mjs and for the pages that a real browser opens (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';
import { CHEQUING, DOLLARS, MAPLE, RENT, SALES } from './entry_world.mjs';
import { compareAnswer } from './accounts_world.mjs';

const zh = (a, b) => ({ 'zh-Hans': a, 'zh-Hant': b });
const PREPAID = { id: id(301), name: 'Prepaid expenses', names: zh('预付费用', '預付費用') };
const INSURANCE = { id: id(302), name: 'Insurance', names: zh('保险费', '保險費') };
const EXCHANGE = { id: id(303), name: 'Exchange differences', names: zh('汇兑差额', '匯兌差額') };
const OWED = { id: id(304), name: 'Customers owe us', names: zh('应收账款', '應收帳款') };
const OWE = { id: id(305), name: 'We owe suppliers', names: zh('应付账款', '應付帳款') };
const MONEY = { id: id(62), name: DOLLARS };
const both = (debit, credit, minor) => [{ account: debit, debit_minor: minor }, { account: credit, credit_minor: minor }];
// 15.36: twelve months of insurance from 1 March, 5,000.00 US dollars at 1.36 in the books and 1.38 on the last day; beside them an open invoice and an open bill
export const ITEM = id(310);
export const ROWS = {
  PREPAID: { key: `2026-12-31|DEFERRAL|${ITEM}`, day: '2026-12-31', what: 'PREPAID', label: 'Synthetic Granite <b>', amount_minor: 20000, basis: { item_id: ITEM, from: '2026-03-01', to: '2027-02-28', amount_minor: 120000, used_minor: 100000 }, says: 'Prepaid cost: Synthetic Granite <b>, 2026-03-01 to 2027-02-28', lines: both(PREPAID, INSURANCE, 20000), state: 'NEW', back: { day: '2027-01-01', state: 'WAITS' } },
  RECEIVABLE: { key: '2026-12-31|RECEIVABLE|USD', day: '2026-12-31', what: 'RECEIVABLE', label: 'USD', amount_minor: 2000, basis: { currency: 'USD', foreign_minor: 100000, rate: '1.38', rate_date: '2026-12-31', book_minor: 136000, value_minor: 138000 }, says: 'Open invoices at the year-end: USD 1,000.00 at 1.38', lines: both(OWED, EXCHANGE, 2000), state: 'NEW', back: { day: '2027-01-01', state: 'NEW' } },
  PAYABLE: { key: '2026-12-31|PAYABLE|USD', day: '2026-12-31', what: 'PAYABLE', label: 'USD', amount_minor: 1000, basis: { currency: 'USD', foreign_minor: -50000, rate: '1.38', rate_date: '2026-12-31', book_minor: -68000, value_minor: -69000 }, says: 'Open bills at the year-end: USD 500.00 at 1.38', lines: both(EXCHANGE, OWE, 1000), state: 'NEW', back: { day: '2027-01-01', state: 'NEW' } },
  BANK: { key: `2026-12-31|BANK|${id(62)}`, day: '2026-12-31', what: 'BANK', label: DOLLARS, amount_minor: 10000, basis: { account_id: id(62), currency: 'USD', foreign_minor: 500000, rate: '1.38', rate_date: '2026-12-31', book_minor: 680000, value_minor: 690000 }, says: 'Value at the year-end: USD 5,000.00 at 1.38', lines: both(MONEY, EXCHANGE, 10000), state: 'NEW' },
};
export const SHA = 'ab'.repeat(32);
export const planOf = (rows = Object.values(ROWS), over = {}) => ({ state: 'OPEN', until: '2026-12-31', rows, stops: [], carried: [], sha: SHA, ...over });
// the same rows after the press: each has its entry, and what is taken back has its own
export const BOOKED = Object.values(ROWS).map((x, i) => ({ ...x, state: 'SAME', entry_no: 51 + 2 * i, ...(x.back ? { back: { day: '2027-01-01', state: 'BOOKED', entry_no: 52 + 2 * i } } : {}) }));
export const PRESSED = { by: 'Synthetic Owner', at: '2027-02-10T15:00:00Z' };
export const STOPS = [{ code: 'ACCOUNT', item_id: ITEM, type: 'PREPAID', party: 'Synthetic Granite <b>', account: 'Synthetic old account' }, { code: 'ACCOUNT', item_id: id(311), type: 'ACCRUED_COST', party: 'Synthetic Auditor' }, { code: 'RATE', currency: 'EUR', day: '2026-12-31', state: 'MISSING' }, { code: 'RATE', currency: 'USD', day: '2026-12-31', state: 'FETCHING' }, { code: 'OPENING', account_id: id(62), name: DOLLARS }];
export const CARRIED = [{ item_id: id(312), type: 'PREPAID', party: 'Synthetic Begun <b>', from: '2025-07-01', to: '2026-06-30', amount_minor: 120000 }];
export const GONE = { key: `2026-12-31|DEFERRAL|${id(313)}`, day: '2026-12-31', what: 'DEFERRAL', label: 'Prepaid cost: Synthetic Gone, 2026-07-01 to 2027-06-30', amount_minor: 7000, lines: both(PREPAID, INSURANCE, 7000), state: 'GONE', entry_no: 59 };
export const yearAnswer = (year_end, over = {}, stage = 'OPEN') => compareAnswer([], { today: '2027-02-10', year: { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31', own: true, stage }, rest: { lines: 0, pay_runs: 0 }, year_end, ...over });

// ------------------------------------------------------------------------------------------------------ what is owed without a paper (R-266)
export const PERIOD = id(320);
export const OWED_OFFERS = { WAGES: { code: 'W12', kind: 'WAGES', id: PERIOD, no: 12, number: '2026-06-01 – 2026-06-30', day: '2026-06-30' }, REMITTANCE: { code: 'R20260601', kind: 'REMITTANCE', no: 20260601, number: '2026-06-01 – 2026-06-30', day: '2026-07-15' }, GST: { code: 'G20260630', kind: 'GST', no: 20260630, number: '2026-04-01 – 2026-06-30', day: '2026-07-09' } };
// one approved pay run with its entry
export const payAnswer = (over = {}) => ({ ok: true, today: '2026-07-10', fiscal_year: 2026, documents: [], papers: [], differences: [], periods: [{ period_id: PERIOD, start_date: '2026-06-01', end_date: '2026-06-30', pay_date: '2026-06-30', state: 'FINAL', own: true, timesheets: [], lines: [], amounts: [], files: [], proposals: [], approval: { state: 'APPROVED' },
  entry: [{ title: 'Wages and vacation expense', debit: '4160.00', credit: '0.00' }, { title: 'Payroll deductions owed to the CRA', debit: '0.00', credit: '1000.00' }, { title: 'Net pay (bank, or wages payable)', debit: '0.00', credit: '3160.00' }], ...over }] });
export const gstAnswer = (events) => ({ ok: true, state: 'READY', fiscal_year: 2026, registration: { number: '100000009RT0001', since: '2020-02-01', basis: 'QUARTERLY' }, problems: [], periods: [], bank_lines: [], methods: [], starts: ['2026-07-01'], letters: [], events,
  account: [...events].map((x) => ({ event_id: x.event_id, day: x.day, kind: x.kind, period_end: x.period_end, amount: x.amount_minor, balance: x.amount_minor })) });

// ------------------------------------------------------------------------------------------------------ the entries of the CPA in own books
export const ENTRIES = [{ adjustment_id: id(330), no: 1, kind: 'BOOK', state: 'IDENTIFIED', entry_date: '2026-12-31', reference: 'AJE 1', description: 'Synthetic depreciation <b>', lines: [{ account: 'Depreciation', side: 'DEBIT', amount: '500.00' }, { account: 'Computers, depreciation to date', side: 'CREDIT', amount: '500.00' }], ledger: { place: 'IN_BOOKS', basis: 'OWN_BOOKS' }, entry_no: 61 }];
export const CHART = [{ id: id(61), account: CHEQUING, name: '', gifi: '1002' }, { id: id(56), account: SALES, name: '', gifi: '8000' }, { id: id(52), account: RENT, name: '', gifi: '8910' }, { id: id(62), account: DOLLARS, name: '' }, { account: `${MAPLE} <b>`, name: '' }];
