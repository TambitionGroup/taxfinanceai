// The answers of settle_list and customer_statement for a synthetic company, as banking/sql/settle_act.sql gives them: for worker/test/settle.test.mjs and for the
// pages that a real browser opens (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';
import { MAPLE, rowOf as billOf } from './bill_world.mjs';

export const BIRCH = 'Synthetic Birch & Co <b>';
const head = (view, over) => ({ ok: true, view, today: '2026-07-10', may: true, own_books: true, ...over });
const ACCOUNTS = [{ id: id(70), name: 'Chequing', currency: 'CAD', special: 'BANK' }, { id: id(71), name: 'US account', currency: 'USD', special: 'BANK' }, { id: id(72), name: 'Cash', names: { 'zh-Hans': '现金', 'zh-Hant': '現金' }, currency: 'CAD', special: 'CASH' }];
export const CHOICES = { customers: [{ id: id(1), name: BIRCH }, { id: id(2), name: 'Synthetic Cedar Inc' }], accounts: ACCOUNTS };
const BY = { by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z', origin: 'PERSON', version_no: 1 };
const WHOSE = { customer: BIRCH, customer_id: id(1) };
export const LINE = { id: id(90), day: '2026-07-06', says: 'SYNTHETIC E-TRANSFER <7>' };
const ROW = {
  // criterion 16.33: 600.00 for 400.00 and 300.00
  PAYMENT: { id: id(80), no: 1, kind: 'PAYMENT', state: 'POSTED', ...BY, ...WHOSE, day: '2026-07-05', account: 'Chequing', account_id: id(70), method: 'ETRANSFER', note: 'Synthetic note', proved: false, entry_no: 12, currency: 'CAD', amount: '600.00', share_currency: 'CAD',
    shares: [{ invoice: id(31), number: 'Syn-Y26-0001', amount: '400.00' }, { invoice: id(32), number: 'Syn-Y26-0002', amount: '200.00' }] },
  CREDIT_USE: { id: id(81), no: 2, kind: 'CREDIT_USE', state: 'POSTED', ...BY, ...WHOSE, day: '2026-07-06', entry_no: 13, currency: 'CAD', amount: '35.00', share_currency: 'CAD', shares: [{ invoice: id(32), number: 'Syn-Y26-0002', amount: '35.00' }] },
  REFUND: { id: id(82), no: 3, kind: 'REFUND', state: 'POSTED', ...BY, ...WHOSE, day: '2026-07-07', account: 'Chequing', account_id: id(70), method: 'CHEQUE', proved: false, entry_no: 14, currency: 'CAD', amount: '113.00', credit: '113.00', credit_currency: 'CAD', credit_note: 'Syn-Y26-0009' },
  // criterion 16.41: 565.00 of 1,130.00 are not paid; 65.00 of them are HST
  WRITE_OFF: { id: id(83), no: 4, kind: 'WRITE_OFF', state: 'POSTED', ...BY, ...WHOSE, day: '2026-07-08', why: 'Synthetic closure', entry_no: 15, currency: 'CAD', amount: '565.00', hst: '65.00', hst_day: '2026-07-08', cost: '500.00', possible: '65.00', gst_method: 'REGULAR', number: 'Syn-Y26-0003', invoice: id(33) },
};
export const rowOf = (kind, over = {}) => ({ ...ROW[kind], ...over });
export const PROVED = { proved: true, line: LINE, version_no: 2 };

const STATE = (r) => (r.state === 'VOID' ? 'VOID' : r.kind);
export const listAnswer = (rows, over = {}) => head('LIST', { state: 'ALL', offset: 0, count: rows.length, all: rows.length, rows,
  states: { ...rows.reduce((n, r) => ({ ...n, [STATE(r)]: (n[STATE(r)] ?? 0) + 1 }), {}), ...(rows.some((r) => r.proved === false && r.state === 'POSTED') ? { UNPROVED: rows.filter((r) => r.proved === false && r.state === 'POSTED').length } : {}) }, sums: { received: '600.00', credit: '35.00', unproved: 1, lines: 0 }, ...over });

export const OFFER = { INVOICE: { code: 'I7', kind: 'INVOICE', id: id(31), no: 7, number: 'Syn-Y26-0001', customer: BIRCH, day: '2026-06-01' }, PAYMENT: { code: 'P1', kind: 'PAYMENT', id: id(80), no: 1, customer: BIRCH, day: '2026-07-05' }, REFUND: { code: 'P3', kind: 'REFUND', id: id(82), no: 3, customer: BIRCH, day: '2026-07-07' } };
export const waitOf = (over = {}) => ({ id: id(90), day: '2026-07-06', account: 'Chequing', says: 'SYNTHETIC E-TRANSFER <7>', amount: '400.00', currency: 'CAD', incoming: true, ...over });
export const linesAnswer = (rows, over = {}) => head('LINES', { offset: 0, count: rows.length, all: rows.length, rows, ...over });

export const OPEN = [{ id: id(31), number: 'Syn-Y26-0001', date: '2026-05-01', due: '2026-05-31', currency: 'CAD', total: '400.00', left: '400.00', back: false, share: '400.00' }, { id: id(32), number: 'Syn-Y26-0002', date: '2026-06-01', due: '2026-07-01', currency: 'CAD', total: '300.00', left: '300.00', back: false, share: '200.00' }];
const FORM = {
  PAYMENT: { values: { customer: id(1), day: '2026-07-05', account: id(70), amount: '600.00', method: 'ETRANSFER', note: 'Synthetic note' }, figures: { currency: 'CAD', amount: '600.00', share_currency: 'CAD', shares: ROW.PAYMENT.shares }, proposed: true, invoices: OPEN, credits: [] },
  CREDIT_USE: { values: { customer: id(1), day: '2026-07-06', currency: 'CAD' }, figures: { currency: 'CAD', amount: '35.00', free: '35.00', share_currency: 'CAD' }, proposed: true, invoices: [{ ...OPEN[1], left: '100.00', share: '35.00' }], credits: [{ currency: 'CAD', amount: '35.00' }] },
  REFUND: { values: { customer: id(1), day: '2026-07-07', account: id(70), amount: '113.00', method: 'CHEQUE', currency: 'CAD', credit_note: id(39) }, figures: { currency: 'CAD', amount: '113.00', credit: '113.00', credit_currency: 'CAD', free: '113.00', credit_note: 'Syn-Y26-0009' }, invoices: [], credits: [{ currency: 'CAD', amount: '113.00' }] },
  WRITE_OFF: { values: { invoice: id(33), day: '2026-07-08', reported: 'YES', arms_length: 'YES', uncollectable: 'YES', why: 'Synthetic closure' }, figures: { currency: 'CAD', amount: '565.00', possible: '65.00', hst: '65.00', hst_day: '2026-07-08', cost: '500.00', gst_method: 'REGULAR', number: 'Syn-Y26-0003', invoice: id(33) } },
};
export const FIELDS = { PAYMENT: FORM.PAYMENT.values, CREDIT_USE: FORM.CREDIT_USE.values, REFUND: FORM.REFUND.values, WRITE_OFF: FORM.WRITE_OFF.values };
// the form of one kind, filled; with values, the form as the database answers to them
export const formAnswer = (kind, over = {}) => head('FORM', { kind, faults: [], offers: [], fits: [], ...(kind === 'WRITE_OFF' ? {} : { choices: CHOICES }), ...FORM[kind], ...over });
export const emptyAnswer = (kind, over = {}) => head('FORM', { kind, values: { day: '2026-07-10' }, figures: {}, offers: [], fits: [], ...(kind === 'WRITE_OFF' ? {} : { choices: CHOICES, invoices: [], credits: [] }),
  faults: kind === 'WRITE_OFF' ? [{ field: 'invoice', rule: 'F-499', says: 'Choose the invoice.' }] : [{ field: 'customer', rule: 'F-479', says: 'Choose a customer.' }, { field: 'account', rule: 'F-498', says: 'Choose the account of the money.' }, { field: 'amount', rule: 'F-497', says: 'Enter an amount above 0.00.' }], ...over });
// a stored payment that is changed; the bank can have proved it already
export const changeAnswer = (kind, row = {}, over = {}) => { const x = rowOf(kind, row); return formAnswer(kind, { id: x.id, version_no: x.version_no, proved: !!x.proved, record: x, proposed: false, ...over }); };

const mail = (what) => ({ to: 'books@synthetic.example', subject: `Synthetic ${what}`, body: `Synthetic text of the ${what}\nSynthetic Seller` });
export const PDF = { state: 'WRITTEN', files: [{ format: 'PDF', file_id: 'synthetic_pdf_0002', name: 'Receipt-0001.pdf' }] };
export const shownAnswer = (kind, row = {}, over = {}) => { const x = rowOf(kind, row); return head('FORM', { record: x, fits: [],
  history: [{ version_no: 2, state: x.state, day: x.day, account: x.account, currency: x.currency, amount: x.amount, shares: x.shares, reason: 'Synthetic correction', by: 'Synthetic Owner', at: '2026-07-10T16:00:00Z' }, { version_no: 1, state: 'POSTED', day: x.day, account: x.account, currency: x.currency, amount: x.amount, by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' }],
  ...(kind === 'PAYMENT' && x.state === 'POSTED' ? { output: PDF, mail: mail('receipt') } : {}), ...over }); };

const PAPER = { currency: 'CAD', customer: BIRCH, customer_id: id(1), version_no: 2, origin: 'PERSON' };
export const customerAnswer = (over = {}) => head('CUSTOMER', { customer: { id: id(1), name: BIRCH, state: 'ACTIVE', email: 'books@synthetic.example' }, sums: [{ currency: 'CAD', open: '100.00', overdue: '100.00', paid: '600.00', credit: '35.00' }],
  papers: [{ ...PAPER, id: id(32), kind: 'INVOICE', number: 'Syn-Y26-0002', state: 'OVERDUE', date: '2026-06-01', total: '300.00', open: '100.00' }, { ...PAPER, id: id(39), kind: 'CREDIT_NOTE', number: 'Syn-Y26-0009', state: 'ISSUED', date: '2026-06-20', total: '-113.00' }, { ...PAPER, id: id(40), kind: 'QUOTE', number: 'Q-Y26-0001', state: 'OPEN', date: '2026-06-21', total: '80.00' }],
  papers_all: 3, rows: [rowOf('PAYMENT')], rows_all: 1, ...over });

// criterion 16.40: an invoice, a payment, a credit note, a refund. Opening balance, movements and closing balance add up
export const statementAnswer = (view, over = {}) => head(undefined, { customer: { id: id(1), name: BIRCH }, view, currency: 'CAD', currencies: ['CAD'], from: '2026-01-01', to: '2026-07-10', output: null, files: [], mail: mail('statement'), ...(view === 'OPEN'
  ? { closing: '65.00', open: '100.00', credit: '35.00', ages: [{ key: 'D30', value: '100.00' }],
    rows: [{ id: id(32), number: 'Syn-Y26-0002', date: '2026-06-01', due: '2026-07-01', late: 9, total: '300.00', open: '100.00' }] }
  : { opening: '20.00', closing: '65.00', rows: [{ day: '2026-06-01', kind: 'INVOICE', id: id(32), number: 'Syn-Y26-0002', amount: '300.00', balance: '320.00' }, { day: '2026-06-20', kind: 'CREDIT_NOTE', id: id(39), number: 'Syn-Y26-0009', amount: '-113.00', balance: '207.00' },
    { day: '2026-07-05', kind: 'RECEIVED', id: id(80), number: '0001', amount: '-255.00', balance: '-48.00' }, { day: '2026-07-07', kind: 'REFUND', id: id(82), number: '0003', amount: '113.00', balance: '65.00' }] }), ...over });
// the two papers, as tfai_settle_receipt and tfai_settle_statement write them
const PLACE = { currency: 'CAD', layout: 'CLEAR', language: 'EN', colour: '1F4E79', company: { name: 'Synthetic Seller', legal: 'CO-A Synthetic Seller Inc', lines: ['100 Synthetic Street'], email: 'books@synthetic.example', gst: '123456782 RT0001' }, customer: { name: BIRCH, lines: ['1 Synthetic Lane'] } };
const columns = (...keys) => keys.map((key) => (['invoice', 'date', 'due', 'what'].includes(key) ? { key } : { key, right: true }));
const spec = (title, sale) => ({ layout: 'SALE', title, lines: [], notes: [], sheets: [], trace: [], sale: { ...PLACE, ...sale } });
export const receiptOf = (over = {}) => spec('Receipt 0001', { kind: 'RECEIPT', number: '0001', date: 'July 5, 2026', method: 'ETRANSFER', table: { columns: columns('invoice', 'date', 'TOTAL', 'paid', 'left'), rows: [['Syn-Y26-0001', '2026-05-01', '400.00', '400.00', '0.00'], ['Syn-Y26-0002', '2026-06-01', '300.00', '200.00', '100.00']] },
  sums: [{ key: 'RECEIVED', value: '635.00' }, { key: 'REST', value: '35.00' }], ...over });
export const accountPaper = (view, over = {}) => spec('Statement of account', { kind: 'STATEMENT', ...(view === 'OPEN' ? { date: 'July 10, 2026', table: { columns: columns('invoice', 'date', 'due', 'TOTAL', 'left'), rows: [['Syn-Y26-0002', '2026-06-01', '2026-07-01', '300.00', '100.00']] }, sums: [{ key: 'D30', value: '100.00' }, { key: 'CREDIT', value: '-35.00' }, { key: 'BALANCE', value: '65.00' }] }
  : { period: 'June 1, 2026 - July 10, 2026', table: { columns: columns('date', 'what', 'amount', 'balance'), rows: [['2026-06-01', { key: 'OPENING' }, '', '20.00'], ['2026-06-01', { key: 'INVOICE', text: 'Syn-Y26-0002' }, '300.00', '320.00'], ['2026-06-20', { key: 'CREDIT_NOTE', text: 'Syn-Y26-0009' }, '-113.00', '207.00'], ['2026-07-05', { key: 'RECEIVED', text: '0001' }, '-255.00', '-48.00'], ['2026-07-07', { key: 'REFUND', text: '0003' }, '113.00', '65.00']] },
    sums: [{ key: 'CLOSING', value: '65.00' }] }), ...over });

// ---- the other side: what the company has paid to a supplier (R-262). The same tools with side EXPENSE
const TO = { side: 'EXPENSE', customer: MAPLE, customer_id: id(5) };
export const SM = [{ id: id(101), number: 'SM-1007', date: '2026-06-20', due: '2026-07-20', currency: 'CAD', total: '339.00', left: '339.00', back: false, share: '339.00' }, { id: id(105), number: 'SM-1005', date: '2026-06-01', currency: 'CAD', total: '113.00', left: '56.50', back: false }];
const PAID = {
  PAYMENT: { ...ROW.PAYMENT, ...TO, id: id(180), no: 5, method: 'CHEQUE', amount: '339.00', shares: [{ invoice: id(101), number: 'SM-1007', amount: '339.00' }] },
  CREDIT_USE: { ...ROW.CREDIT_USE, ...TO, id: id(181), no: 6, amount: '56.50', shares: [{ invoice: id(105), number: 'SM-1005', amount: '56.50' }] },
  REFUND: { ...ROW.REFUND, ...TO, id: id(182), no: 7, amount: '20.00', credit: '20.00', credit_note: undefined },
};
export const paidOf = (kind, over = {}) => ({ ...PAID[kind], ...over });
const out = (r) => ({ ...r, side: 'EXPENSE', ...(r.choices ? { choices: { customers: [{ id: id(5), name: MAPLE }, { id: id(6), name: 'Synthetic Oak Inc' }], accounts: ACCOUNTS } } : {}) });
const PAID_FORM = {
  PAYMENT: { values: { customer: id(5), day: '2026-07-05', account: id(70), amount: '339.00', method: 'CHEQUE' }, figures: { currency: 'CAD', amount: '339.00' }, proposed: true, invoices: SM },
  CREDIT_USE: { values: { customer: id(5), day: '2026-07-06', currency: 'CAD' }, figures: { currency: 'CAD', amount: '56.50', free: '56.50' }, proposed: true, invoices: [{ ...SM[1], share: '56.50' }], credits: [{ currency: 'CAD', amount: '56.50' }] },
  REFUND: { values: { customer: id(5), day: '2026-07-07', account: id(70), amount: '20.00', currency: 'CAD' }, figures: { currency: 'CAD', amount: '20.00', credit: '20.00', credit_currency: 'CAD', free: '56.50' }, invoices: [], credits: [{ currency: 'CAD', amount: '56.50' }] },
};
export const PAID_FIELDS = Object.fromEntries(Object.entries(PAID_FORM).map(([k, v]) => [k, v.values]));
export const paidForm = (kind, over = {}) => out(formAnswer(kind, { ...PAID_FORM[kind], ...over }));
export const paidEmpty = (kind, over = {}) => out(emptyAnswer(kind, { faults: [{ field: 'customer', rule: 'F-479', says: 'Choose a supplier.' }], ...over }));
export const paidChange = (kind, row = {}, over = {}) => { const x = paidOf(kind, row); return paidForm(kind, { id: x.id, version_no: x.version_no, proved: !!x.proved, record: x, proposed: false, ...over }); };
export const paidList = (rows, over = {}) => out(listAnswer(rows, { sums: { received: '339.00', credit: '56.50', unproved: 1, lines: 0 }, ...over }));
export const paidShown = (kind, row = {}, over = {}) => { const { output, mail: text, ...r } = shownAnswer(kind); const x = paidOf(kind, row); return out({ ...r, record: x, history: r.history.map((y) => ({ ...y, state: 'POSTED', amount: x.amount, shares: x.shares })), ...over }); };
export const BILLS = { BILL: { code: 'B7', kind: 'BILL', id: id(101), no: 7, number: 'SM-1007', customer: MAPLE, day: '2026-06-20' }, PAYMENT: { code: 'P5', kind: 'PAYMENT', id: id(180), no: 5, customer: MAPLE, day: '2026-07-05' }, REFUND: { code: 'P7', kind: 'REFUND', id: id(182), no: 7, customer: MAPLE, day: '2026-07-07' } };
export const paidLines = (rows, over = {}) => out(linesAnswer(rows, over));
export const supplierAnswer = (over = {}) => out(head('CUSTOMER', { customer: { id: id(5), name: MAPLE, state: 'ACTIVE' }, sums: [{ currency: 'CAD', open: '565.00', overdue: '0.00', paid: '339.00', credit: '56.50' }], papers: [billOf('PAPER'), billOf('HAND'), billOf('CREDIT')], papers_all: 3, rows: [paidOf('PAYMENT')], rows_all: 1, ...over }));
