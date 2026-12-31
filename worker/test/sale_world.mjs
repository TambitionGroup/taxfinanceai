// The answers of sale_list and sale_count for a synthetic company, as banking/sql/sale_act.sql gives them: for worker/test/sale.test.mjs and for the pages that a
// real browser opens (worker/test/step7_browser.mjs). Synthetic values only.
import { TAXES, id } from './trade_world.mjs';

export const MAIN = { id: id(60), name: 'Sales and services', names: { 'zh-Hans': '销售和服务', 'zh-Hant': '銷售和服務' }, main: true };
const RENT = { id: id(61), name: 'Synthetic rent income', names: { 'zh-Hans': '租金收入', 'zh-Hant': '租金收入' } };
export const CHOICES = {
  customers: [{ id: id(1), name: 'Synthetic Birch & Co <b>', currency: 'CAD', terms: 30, language: 'EN', taxes: ['HST_ON'] }, { id: id(2), name: 'Synthetic Cedar Inc', currency: 'USD', terms: 0, language: 'ZH', taxes: ['GST_ZERO'], account: RENT.id }],
  products: [{ id: id(11), name: 'Synthetic hour', description: 'Synthetic work\nby the hour', unit: 'hour', price: '80.00', currency: 'CAD', taxes: ['HST_ON', 'T1'], account: RENT.id }, { id: id(12), name: 'Synthetic abroad', price: '55.50', currency: 'USD', taxes: ['GST_ZERO'] }],
  currencies: ['CAD', 'USD', 'CNY'], accounts: [MAIN, RENT], taxes: TAXES, notes: 'Synthetic: pay to the account below', footer: 'Synthetic last line', tags: ['synthetic north', 'synthetic south'],
  files: [{ id: id(21), name: 'synthetic order.pdf' }, { id: id(22), name: 'synthetic yes.pdf' }] };

// criterion 16.19: 100.00 and 50.00 with 13 % and a discount of 10 %
export const FIGURES = { currency: 'CAD', lines: [{ amount: '100.00', discount: '10.00' }, { amount: '50.00', discount: '5.00' }], subtotal: '150.00', discount: '15.00', taxes: [{ code: 'HST_ON', short: 'HST', rate: '13', base: '135.00', tax: '17.55' }], tax: '17.55', total: '152.55' };
export const ABROAD = { currency: 'USD', lines: [{ amount: '1,000.00' }], subtotal: '1,000.00', taxes: [{ code: 'GST_ZERO', short: '0 %', rate: '0', base: '1,000.00', tax: '0.00' }], tax: '0.00', total: '1,000.00', cad: { state: 'OK', rate: '1.4000', rate_date: '2026-07-10', source: 'Bank of Canada', total: '1,400.00', tax: '0.00' } };
const LINES = [{ product: id(11), name: 'Synthetic hour', description: 'Synthetic work\nby the hour', quantity: '1.25', unit: 'hour', price: '80.00', taxes: ['HST_ON'], account: RENT.id, tag: 'synthetic north' }, { description: 'Synthetic <i>report</i>', quantity: '1', price: '50.00', taxes: ['HST_ON'] }];
const WORDS = { title: 'Synthetic bill', subheading: 'Synthetic subheading', reference: 'SYN-77', currency: 'CAD', language: 'EN', customer: id(1), notes: 'Synthetic note', footer: 'Synthetic last line', discount_kind: 'PERCENT', discount: '10', lines: LINES };
export const VALUES = {
  INVOICE: { ...WORDS, date: '2026-07-10', terms: '30', due: '2026-08-09', files: [id(21)] },
  QUOTE: { ...WORDS, title: 'Synthetic offer', date: '2026-07-10', until: '2026-08-09', deposit: '40.00', files: [id(21)] },
  PLAN: { ...WORDS, terms: '15', every: '1', unit: 'MONTH', first: '2026-07-31', end_kind: 'COUNT', end_count: '12', files: [] },
};

// the paper as the customer gets it; kind INVOICE, QUOTE, CREDIT_NOTE or PLAN
export const paperOf = (kind, sale = {}) => ({ layout: 'SALE', title: `Synthetic ${kind}`, lines: [], notes: [], sheets: [], trace: [], sale: {
  kind, number: kind === 'QUOTE' ? 'Q-Y26-0001' : 'Syn-Y26-0001', language: 'EN', layout: 'CLEAR', colour: '1F4E79', currency: 'CAD', company: { name: 'Synthetic Seller', legal: 'CO-A Synthetic Seller Inc', lines: ['100 Synthetic Street', 'Toronto, Ontario M5V 1A1'], email: 'books@synthetic.example', phone: '416-555-0100', gst: '123456782 RT0001' },
  customer: { name: 'Synthetic Birch & Co <b>', contact: 'Synthetic Person', lines: ['1 Synthetic Lane', 'Synthetic City'] }, date: 'July 10, 2026', ...(kind === 'QUOTE' ? { until: 'August 9, 2026' } : kind === 'CREDIT_NOTE' ? { of: { number: 'Syn-Y26-0001', date: 'July 10, 2026' }, reason: 'Synthetic reason' } : { due: 'August 9, 2026', terms: 30 }),
  reference: 'SYN-77', hide: [], columns: {}, lines: [{ name: 'Synthetic hour', description: 'Synthetic work\nby the hour', quantity: '1.25', unit: 'hour', price: '80.00', taxes: 'HST', amount: '100.00' }, { description: 'Synthetic <i>report</i>', quantity: '1', price: '50.00', taxes: 'HST', amount: '50.00' }],
  sums: [{ key: 'SUBTOTAL', value: '150.00' }, { key: 'DISCOUNT', percent: '10', value: '-15.00' }, { key: 'TAX', name: 'HST', rate: '13', value: '17.55' }, { key: 'TOTAL', value: '152.55' }], notes: 'Synthetic note', footer: 'Synthetic last line', ...sale } });
export const LOGO = { version_no: 2, sha256: 'ab'.repeat(32), type: 'image/png', width: 600, height: 200 };

const ROW = { INVOICE: { number: 'Syn-Y26-0001', state: 'ISSUED', date: '2026-07-10', end: '2026-08-09', open: '152.55' }, CREDIT_NOTE: { number: 'Syn-Y26-0002', state: 'ISSUED', date: '2026-07-11', total: '-152.55' }, QUOTE: { number: 'Q-Y26-0001', state: 'OPEN', date: '2026-07-10', end: '2026-08-09' },
  PLAN: { state: 'ACTIVE', next_day: '2026-08-31', every: '1', unit: 'MONTH' } };
export const rowOf = (kind, over = {}) => ({ id: id(5), kind, no: 1, version_no: 2, customer: 'Synthetic Birch & Co <b>', customer_id: id(1), title: 'Synthetic bill', currency: 'CAD', total: '152.55', origin: 'PERSON', ...ROW[kind], ...over });
export const draftOf = (kind, over = {}) => { const { number, open, ...row } = rowOf(kind); return { ...row, state: 'DRAFT', no: 3, ...over }; };
const head = (kind, view, over) => ({ ok: true, kind, view, today: '2026-07-10', may: true, own_books: true, ...over });
const EVENTS = { INVOICE: 'ISSUED', CREDIT_NOTE: 'ISSUED', QUOTE: 'OPENED', PLAN: 'STARTED' };
const mail = (what) => ({ to: 'books@synthetic.example', subject: `Synthetic ${what}`, body: `Synthetic text of the ${what}\nSynthetic Seller` });
// one draft or an empty form, as view FORM answers it
export const formAnswer = (kind, row, over = {}) => head(kind, 'FORM', { choices: CHOICES, ...(row ? { record: { ...row, values: VALUES[kind] }, figures: FIGURES, versions: [{ version_no: row.version_no, total: row.total, currency: 'CAD', origin: 'PERSON', by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' }], events: [], files: [{ id: id(21), name: 'synthetic order.pdf' }],
  related: [], faults: [], missing: [], at: [1, 2], seal: 'cd'.repeat(32), paper: paperOf(kind) } : {}), ...over });
// a paper that has its number (or a plan that was started)
export const shownAnswer = (kind, over = {}, row = {}) => head(kind === 'CREDIT_NOTE' ? 'INVOICE' : kind, 'FORM', { record: { ...rowOf(kind, row), values: { ...(VALUES[kind] ?? { ...VALUES.INVOICE, reason: 'Synthetic reason' }) } }, figures: FIGURES,
  versions: [{ version_no: 2, total: '152.55', currency: 'CAD', origin: 'PERSON', by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z', paper: true }, { version_no: 1, total: '113.00', currency: 'CAD', origin: 'AI', by: 'Synthetic Owner', at: '2026-07-09T15:00:00Z' }],
  events: [{ event: EVENTS[kind], number: ROW[kind].number, day: '2026-07-10', version_no: 2, by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' }], files: [], related: [], paper: paperOf(kind), ...(['QUOTE', 'PLAN'].includes(kind) && !['CONVERTED', 'ENDED'].includes(row.state) ? { choices: CHOICES } : {}),
  ...(kind === 'PLAN' ? {} : { output: { state: 'WRITTEN', files: [{ format: 'PDF', file_id: 'synthetic_pdf_0001', name: 'Syn-Y26-0001.pdf' }] }, mail: mail('paper'), ...(kind === 'QUOTE' ? {} : { entry_no: 7 }), ...(kind === 'INVOICE' ? { left: '152.55', remind: { mail: mail('reminder') } } : {}) }), ...over });
export const listAnswer = (kind, rows, over = {}) => head(kind, 'LIST', { state: 'ALL', offset: 0, count: rows.length, all: rows.length, states: rows.reduce((n, r) => { const s = r.kind === 'CREDIT_NOTE' ? 'CREDIT_NOTE' : r.state; return { ...n, [s]: (n[s] ?? 0) + 1 }; }, {}), sums: kind === 'INVOICE' ? { unpaid: '305.10', overdue: '152.55', due_soon: '152.55', gst: '35.10' } : null, rows, ...over });
export const countAnswer = (kind, over = {}) => ({ ok: true, kind, values: VALUES[kind], at: [1, 2], figures: FIGURES, faults: [], missing: [], paper: paperOf(kind), ...(kind === 'PLAN' ? { days: ['2026-07-31', '2026-08-31', '2026-09-30'] } : {}), ...over });
