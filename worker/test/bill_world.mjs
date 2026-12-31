// The answers of bill_list for a synthetic company, as banking/sql/bill_run.sql gives them: for worker/test/bill.test.mjs and for the pages that a real browser opens
// (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';

export const MAPLE = 'Synthetic Maple & Co <b>';
export const OFFICE = 'Synthetic office costs';
export const RENT = 'Synthetic insurance';
export const COMPUTERS = 'Synthetic computers';
const head = (view, over) => ({ ok: true, view, side: 'EXPENSE', today: '2026-07-10', may: true, own_books: true, ...over });
const zh = (a, b = a) => ({ 'zh-Hans': a, 'zh-Hant': b });
const ACCOUNTS = [{ id: id(51), name: OFFICE, names: zh('办公费', '辦公費'), group: 'EXPENSE' }, { id: id(52), name: RENT, group: 'EXPENSE' }, { id: id(53), name: COMPUTERS, group: 'ASSET', asset: { category: 'COMPUTER', class: '50', needs_class: true } },
  { id: id(54), name: 'Synthetic machines', group: 'ASSET', asset: { category: 'EQUIPMENT', class: '8', needs_class: true } }, { id: id(55), name: 'Synthetic land', group: 'ASSET', asset: { category: 'OTHER', needs_class: false } }];
const INCOME = [{ id: id(56), name: 'Synthetic consulting income', group: 'INCOME' }];
const PERSONS = [{ key: 'OWNER', name: 'The owner' }, { key: 'EMPLOYEE:7', name: 'Synthetic Person' }];
export const SUPPLIERS = [{ id: id(5), name: MAPLE, account: id(51) }, { id: id(6), name: 'Synthetic Oak Inc', account: id(52), currency: 'USD' }];
const WHOSE = { customer: MAPLE, customer_id: id(5) };
const BY = { origin: 'PAPER', by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z', version_no: 1 };
const FILE = { [id(201)]: { file_id: 'synthetic_bill_0001', name: 'synthetic bill 1.pdf' }, [id(203)]: { file_id: 'synthetic_bill_0003', name: 'synthetic bill 3.pdf' } };

// criterion 16.43: a bill of 339.00 with three lines, 300.00 before 39.00 of HST
export const LINES = [{ n: 1, account: id(51), account_name: OFFICE, account_names: zh('办公费', '辦公費'), amount: '150.00', money: '150.00', note: 'Synthetic paper', tag: 'Synthetic project' }, { n: 2, account: id(52), account_name: RENT, amount: '100.00', money: '100.00' }, { n: 3, account: id(51), account_name: OFFICE, account_names: zh('办公费', '辦公費'), amount: '50.00', money: '50.00', hst: 'NO' }];
const SUMS = { currency: 'CAD', total: '339.00', net: '300.00', gst: '39.00', hst: '39.00' };
const ROW = {
  PAPER: { id: id(101), side: 'EXPENSE', kind: 'BILL', no: 7, ref: 'B-0007', number: 'SM-1007', state: 'OPEN', ...BY, ...WHOSE, date: '2026-06-20', end: '2026-07-20', open: '339.00', source_id: id(201), account: { name: OFFICE }, lines_all: 3, entry_no: 21, ...SUMS },
  // criterion 16.44: a bill of 226.00 whose paper follows
  HAND: { id: id(102), side: 'EXPENSE', kind: 'BILL', no: 8, ref: 'B-0008', state: 'OPEN', ...BY, origin: 'PERSON', ...WHOSE, date: '2026-07-01', end: '2026-07-31', open: '226.00', missing: true, account: { name: OFFICE }, lines_all: 1, entry_no: 22, currency: 'CAD', total: '226.00', net: '200.00', gst: '26.00', hst: '26.00', hst_waits: true },
  // criterion 16.47: a credit note of 56.50 for a bill of 113.00
  CREDIT: { id: id(103), side: 'EXPENSE', kind: 'CREDIT', no: 9, ref: 'B-0009', number: 'SM-C12', state: 'CREDIT', ...BY, ...WHOSE, date: '2026-07-05', source_id: id(203), account: { name: OFFICE }, lines_all: 1, entry_no: 23, currency: 'CAD', total: '56.50', net: '50.00', gst: '6.50', hst: '6.50' },
  INCOME: { id: id(104), side: 'INCOME', kind: 'BILL', no: 10, ref: 'B-0010', number: 'OLD-55', state: 'OVERDUE', ...BY, customer: 'Synthetic Birch & Co <b>', customer_id: id(1), date: '2026-05-01', end: '2026-05-31', open: '500.00', source_id: id(204), account: { name: 'Synthetic consulting income' }, lines_all: 1, entry_no: 24, currency: 'CAD', total: '565.00', net: '500.00', gst: '65.00', hst: '65.00', paid: '65.00' },
};
export const rowOf = (kind, over = {}) => ({ ...ROW[kind], ...over });

const COUNT = { OPEN: (x) => x.open && x.open !== '0.00', OVERDUE: (x) => x.state === 'OVERDUE', PAID: (x) => ['PAID', 'CREDITED', 'WRITTEN_OFF'].includes(x.state), CREDIT: (x) => x.state === 'CREDIT', MISSING: (x) => x.missing, VOID: (x) => x.state === 'VOID' };
export const listAnswer = (rows, over = {}) => head('LIST', { state: 'ALL', offset: 0, count: rows.length, all: rows.length, rows, originals: FILE, states: Object.fromEntries(Object.entries(COUNT).map(([k, f]) => [k, rows.filter(f).length]).filter(([, n]) => n)),
  sums: { open: '565.00', overdue: '0.00', soon: '339.00', missing: rows.filter((x) => x.missing).length, waits: 0 }, ...over });

// criterion 16.45: six open bills over four weeks. The weeks begin on Monday
const DUE = [[111, '2026-07-06', '100.00', true], [112, '2026-07-14', '200.00'], [113, '2026-07-16', '50.50'], [114, '2026-07-21', '300.00'], [115, '2026-07-28', '75.25'], [116, '2026-08-05', '1000.00']];
const monday = (day) => { const d = new Date(`${day}T00:00:00Z`); d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7)); return d.toISOString().slice(0, 10); };
const later = (day, n) => new Date(Date.parse(`${day}T00:00:00Z`) + n * 86400000).toISOString().slice(0, 10);
export const payAnswer = (over = {}) => {
  const rows = DUE.map(([n, day, open, late], i) => ({ ...ROW.PAPER, id: id(n), no: n, ref: `B-0${n}`, number: `SM-2${n}`, end: day, by_day: day, open, total: open, state: late ? 'OVERDUE' : 'OPEN', ...(late ? {} : { week: monday(day) }), ...(i === 5 ? { currency: 'USD', cad: '1,370.00', rate: '1.3700', rate_date: '2026-06-19' } : {}) }));
  const weeks = [{ late: true, count: 1, sum: '100.00' }, { from: '2026-07-13', to: later('2026-07-13', 6), count: 2, sum: '250.50' }, { from: '2026-07-20', to: later('2026-07-20', 6), count: 1, sum: '300.00' }, { from: '2026-07-27', to: later('2026-07-27', 6), count: 1, sum: '75.25' }, { from: '2026-08-03', to: later('2026-08-03', 6), count: 1, sum: '1,370.00' }];
  return head('TOPAY', { offset: 0, count: 6, all: 6, sum: '2,095.75', weeks, balances: [{ name: 'Chequing', special: 'BANK', balance: '4,250.00', minor: 425000 }, { name: 'Cash', names: zh('现金', '現金'), special: 'CASH', balance: '20.00', minor: 2000 }, { name: 'Synthetic card', special: 'CARD', balance: '-310.40', minor: -31040 }], recorded: { count: 1, sum: '113.00' }, rows, ...over });
};

export const WAITS = [
  { source_id: id(201), record_id: id(301), side: 'EXPENSE', kind: 'BILL', state: 'WAIT', why: 'ASSET', customer: MAPLE, number: 'SM-1008', date: '2026-06-25', currency: 'CAD', total: '2,260.00', asks: [{ category: 'COMPUTER', class: '50', needs_class: true, line: 1, account: COMPUTERS, account_id: id(53), amount: '2,000.00', currency: 'CAD' }] },
  { source_id: id(202), record_id: id(302), side: 'EXPENSE', kind: 'BILL', state: 'WAIT', why: 'RATE', customer: 'Synthetic Oak Inc', number: 'SO-7', date: '2026-07-09', currency: 'USD', total: '80.00' },
  { source_id: id(203), record_id: id(303), side: 'EXPENSE', kind: 'CREDIT', state: 'READY', customer: MAPLE, number: 'SM-C12', date: '2026-07-05', currency: 'CAD', total: '56.50' },
];
export const waitsAnswer = (rows = WAITS, over = {}) => head('WAITS', { offset: 0, count: rows.length, all: rows.length, ready: rows.filter((x) => x.state === 'READY').length, rows, originals: FILE, ...over });

// ---- the form
const choices = (over = {}) => ({ accounts: ACCOUNTS, ...over });
const CANDIDATE = { id: id(102), ref: 'B-0008', day: '2026-07-01', currency: 'CAD', total: '226.00', customer: MAPLE };
const FORM = {
  // an accepted invoice that waits: one line on the account of its review
  PAPER: { paper: true, source_id: id(201), doc: { source_id: id(201), record_id: id(301) }, kind: 'BILL', state: 'BOOK', number: 'SM-1007', customer: MAPLE, customer_id: id(5), date: '2026-06-20', end: '2026-07-20', left: '0.00', values: { payer: 'OPEN', auto: 'YES' },
    lines: [{ n: 1, account: id(51), account_name: OFFICE, account_names: zh('办公费', '辦公費'), amount: '300.00', money: '300.00' }], figures: SUMS, paper_lines: [{ note: 'Synthetic paper', amount: '150.00' }, { note: 'Synthetic insurance for a year', amount: '100.00' }, { note: 'Synthetic pens', amount: '50.00' }], choices: choices({ persons: PERSONS }) },
  // the same one after three lines were entered (16.43)
  LINES: { paper: true, source_id: id(201), doc: { source_id: id(201), record_id: id(301) }, kind: 'BILL', state: 'BOOK', number: 'SM-1007', customer: MAPLE, customer_id: id(5), date: '2026-06-20', end: '2026-07-20', left: '0.00', values: { payer: 'OPEN' }, lines: LINES, figures: SUMS, choices: choices({ persons: PERSONS }) },
  // a computer of 2,000.00 without its first day of use (16.46)
  ASSET: { paper: true, source_id: id(201), doc: { source_id: id(201), record_id: id(301) }, kind: 'BILL', state: 'WAIT', why: 'ASSET', number: 'SM-1008', customer: MAPLE, customer_id: id(5), date: '2026-06-25', left: '0.00', values: { payer: 'OPEN', auto: 'YES' },
    lines: [{ n: 1, account: id(53), account_name: COMPUTERS, amount: '2,000.00', asks: { category: 'COMPUTER', class: '50', needs_class: true } }], figures: { currency: 'CAD', total: '2,260.00', net: '2,000.00', gst: '260.00' }, choices: choices({ persons: PERSONS }) },
  // the paper says 236.00, the bill by hand says 226.00 (16.44)
  JOIN: { paper: true, source_id: id(201), doc: { source_id: id(201), record_id: id(301) }, kind: 'BILL', state: 'WAIT', why: 'JOIN', number: 'SM-1009', customer: MAPLE, customer_id: id(5), date: '2026-07-01', left: '0.00', values: { payer: 'OPEN', auto: 'YES' }, candidates: [CANDIDATE],
    lines: [{ n: 1, account: id(51), account_name: OFFICE, amount: '208.85', money: '208.85' }], figures: { currency: 'CAD', total: '236.00', net: '208.85', gst: '27.15', hst: '27.15' }, choices: choices({ persons: PERSONS }) },
  CREDIT: { paper: true, source_id: id(203), doc: { source_id: id(203), record_id: id(303) }, kind: 'CREDIT', state: 'BOOK', number: 'SM-C12', customer: MAPLE, customer_id: id(5), date: '2026-07-05', left: '0.00', values: { payer: 'OPEN', auto: 'YES', from: id(105) }, lines: [{ n: 1, account: id(51), account_name: OFFICE, amount: '50.00', money: '50.00' }],
    figures: { currency: 'CAD', total: '56.50', net: '50.00', gst: '6.50', hst: '6.50' }, choices: choices({ persons: PERSONS, bills: [{ id: id(105), number: 'SM-1005', day: '2026-06-01', currency: 'CAD', open: '113.00' }] }) },
  // a bill by hand, filled in (16.44)
  HAND: { paper: false, kind: 'BILL', state: 'BOOK', customer: MAPLE, customer_id: id(5), date: '2026-07-01', end: '2026-07-31', left: '0.00', values: { supplier: id(5), day: '2026-07-01', amount: '226.00', tax: '26.00', currency: 'CAD', note: 'Synthetic note' },
    lines: [{ n: 1, account: id(51), account_name: OFFICE, account_names: zh('办公费', '辦公費'), amount: '200.00', money: '200.00' }], figures: { currency: 'CAD', total: '226.00', net: '200.00', gst: '26.00', hst: '26.00', hst_waits: true }, choices: choices({ suppliers: SUPPLIERS, currencies: ['CAD', 'USD', 'CNY'] }) },
  EMPTY: { paper: false, kind: 'BILL', state: 'FAULT', values: { currency: 'CAD' }, lines: [{ n: 1 }], figures: { currency: 'CAD' }, choices: choices({ suppliers: SUPPLIERS, currencies: ['CAD', 'USD', 'CNY'] }) },
  INCOME: { side: 'INCOME', paper: true, source_id: id(204), doc: { source_id: id(204), record_id: id(304) }, kind: 'BILL', state: 'BOOK', number: 'OLD-55', customer: 'Synthetic Birch & Co <b>', customer_id: id(1), date: '2026-05-01', left: '0.00', values: { payer: 'OPEN', auto: 'YES' }, lines: [{ n: 1, account: 'SALES', amount: '500.00', money: '500.00' }],
    figures: { currency: 'CAD', total: '565.00', net: '500.00', gst: '65.00', hst: '65.00' }, choices: { accounts: INCOME, persons: PERSONS } },
};
export const formAnswer = (kind, over = {}) => head('FORM', { originals: FILE, ...FORM[kind], ...over });
// a stored bill that is changed
export const changeAnswer = (kind, over = {}) => { const x = ROW[kind === 'HAND' ? 'HAND' : 'PAPER']; return formAnswer(kind, { id: x.id, version_no: x.version_no, booked: true, ref: x.ref, ...over }); };

const entryOf = (no, day, lines) => ({ no, day, lines: lines.map(([account, debit, credit]) => ({ account, ...(debit ? { debit } : { credit }) })) });
const SHOWN = {
  PAPER: { lines: LINES, lines_by: 'PERSON', entry: entryOf(21, '2026-06-20', [[OFFICE, '200.00'], [RENT, '100.00'], ['HST', '39.00'], ['We owe suppliers', '', '339.00']]) },
  HAND: { lines: [{ n: 1, account: id(51), account_name: OFFICE, amount: '200.00', money: '200.00' }], entry: entryOf(22, '2026-07-01', [[OFFICE, '200.00'], ['HST', '26.00'], ['We owe suppliers', '', '226.00']]) },
  CREDIT: { lines: [{ n: 1, account: id(51), account_name: OFFICE, amount: '50.00', money: '50.00' }], entry: entryOf(23, '2026-07-05', [['We owe suppliers', '56.50'], [OFFICE, '', '50.00'], ['HST', '', '6.50']]) },
  INCOME: { lines: [{ n: 1, account: 'SALES', amount: '500.00', money: '500.00' }], entry: entryOf(24, '2026-05-01', [['Customers owe us', '565.00'], ['Sales and services', '', '500.00'], ['HST', '', '65.00']]) },
};
export const shownAnswer = (kind, row = {}, over = {}) => {
  const x = rowOf(kind, row);
  const { lines, lines_by, entry } = SHOWN[kind];
  return head('LIST', { side: x.side, record: { ...x, lines, ...(lines_by ? { lines_by } : {}), ...(x.source_id ? { record_id: id(301) } : {}) }, settled: { rows: [], credit: null, currency: x.currency }, credits: [], items: [], entry, originals: { ...FILE, [id(204)]: { file_id: 'synthetic_sale_0004', name: 'synthetic sale 4.pdf' } },
    history: [{ version_no: 1, state: 'POSTED', day: x.date, end: x.end, number: x.number, by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z', currency: x.currency, total: x.total }], ...over });
};
