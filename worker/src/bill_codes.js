// Why a step is refused that would change a bill in the books of the company or a transaction (R-262, R-264, R-266): the words that every page with an invoice needs, also the Inbox and the review. The
// module knows no other page, so that each of these pages can use it
import { escapeHtml as e } from './util.js';

export const OUT = {
  REVIEW: 'This invoice is not accepted yet. It is booked when it is accepted.', DOUBLE: 'This is a second copy of another invoice, so it is not booked.', NOTHING: 'This invoice changes nothing in the books.', BOOKS: 'The books of its day are not kept here.',
  PERSONAL: 'It is private and a person paid it, so it does not belong in the books of the company.',
};
const STATE = { VOID: 'the bill is taken out already', JOIN: 'the bill has its paper already', APART: 'the bill was not entered by hand', PAPER: 'a bill that has its paper is not taken out. Change the invoice itself', OPENING: 'it comes from the opening balances. Take the change to own books back to correct it', OTHER: 'this step does not fit its state' };
const KIND = { PAYMENT: 'payment', CREDIT_USE: 'use of a credit', REFUND: 'refund', WRITE_OFF: 'write-off', CREDIT: 'credit note' };
const ASSET = 'it holds something that is used for years; enter the first day of use';
const inner = (t) => `${t[0].toLowerCase()}${t.slice(1, -1)}`;
const SAYS = {
  'E-BILL-PAID': (r) => { const x = r.items?.[0]; return x ? `a ${KIND[x.kind] ?? KIND.PAYMENT} (${x.kind === 'CREDIT' ? x.no : String(x.no).padStart(4, '0')}, ${x.day}) stands on ${r.number}. Take that out first, or give it to another one` : `a payment stands on ${r.number}. Take that out first, or give it to another one`; },
  'E-BILL-STATE': (r) => (OUT[r.reason] ? inner(OUT[r.reason]) : r.state === 'VOID' ? STATE.VOID : r.reason === 'VOID' ? STATE.PAPER : STATE[r.reason] ?? STATE.OTHER),
  'E-BILL-ASSET': () => ASSET,
  'E-BOOKING-STATE': (r) => `${r.number} is taken out already`,
  'E-BOOKING-PROVED': (r) => `the bank statement shows ${r.number}. Part it from the bank line first`,
  'E-BOOKING-KIND': (r) => (r.reason === 'PARTS' ? `${r.number} has several parts. Change it on its own page` : `${r.number} has no single purpose. Change it on its own page`),
};
export const billSays = (r) => (Object.hasOwn(SAYS, String(r?.code)) ? SAYS[r.code](r) : undefined);
// Why the program itself changed a bill or a payment: these sentences are the database's own and have their Chinese; what a person wrote stays as it was written
const REASONS = new Set(['The invoice was changed.', 'The invoice is a double.', 'The invoice needs no entry.', 'The invoice is no longer accepted.', 'The invoice was accepted again.', 'The cost is private.', 'The books of this day are not kept here.', 'The paper arrived.', 'The paper belongs to another bill.',
  'The use of the bill was worked out again.', 'The mark No invoice ended.', 'The bank line is this payment.', 'Found on the bank statement.', 'The bank line was confirmed again.', 'The bank line was corrected.',
  'The purpose of the bank line is known.', 'The entry was changed.', 'The invoice arrived.', 'There is no invoice.', 'The step was undone.', 'The bank line pays an invoice.', 'This line stands twice on the statements.',
  'A purchase of securities.', 'A sale of securities.', 'The average cost or the rate changed.', 'The units of this line no longer fit.',
  'Account added.', 'Name changed.', 'Account changed.', 'Account archived.', 'Account in use again.',
  'The pay run was approved.', 'The return was filed.', 'The act was recorded again.', 'The payment was matched to the payroll deductions.', 'The payment was matched to the GST/HST return.', 'The payment was taken back.',
  'The bank line is something else.', 'The year-end entries were worked out again.', 'The year-end entry changed.', 'Entry of the CPA.']);
const OPENED = /^Change to own books from [0-9]{4}-[0-9]{2}-[0-9]{2}\.$/;  // the change itself (R-269)
export const reasonText = (x) => `<span${REASONS.has(x) || OPENED.test(x) ? '' : ' translate="no"'}>${e(x)}</span>`;
export const billSaysLabels = () => [...REASONS, 'Change to own books from 2026-01-01.', ...Object.values(OUT), ...Object.values(STATE), ASSET, ...Object.keys(OUT).map((reason) => billSays({ code: 'E-BILL-STATE', reason })), billSays({ code: 'E-BILL-PAID', number: 'B-0001' }),
  ...['E-BOOKING-STATE', 'E-BOOKING-PROVED', 'E-BOOKING-KIND'].map((code) => billSays({ code, number: 'T-0001' })), billSays({ code: 'E-BOOKING-KIND', number: 'T-0001', reason: 'PARTS' }),
  ...Object.keys(KIND).map((kind) => billSays({ code: 'E-BILL-PAID', number: 'B-0001', items: [{ kind, no: kind === 'CREDIT' ? 'C-77' : 3, day: '2026-05-01' }] }))];
