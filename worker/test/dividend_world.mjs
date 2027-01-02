// The answers of dividend_get for a synthetic company, as banking/sql/dividend_act.sql gives them: for worker/test/dividend.test.mjs and for the pages that a real browser opens
// (worker/test/step7_browser.mjs). Synthetic values only; whole cents; the sums are worked out by hand.
import { readFileSync } from 'node:fs';
import { id } from './trade_world.mjs';
import { BIRCH, CARD } from './entry_world.mjs';
import { AT, TODAY } from './report_world.mjs';

const clean = (x) => JSON.parse(JSON.stringify(x));
export const DIVIDEND_SQL = ['run', 'act'].map((x) => readFileSync(new URL(`../../banking/sql/dividend_${x}.sql`, import.meta.url), 'utf8'));
export const ROBIN = 'Synthetic Robin <b>';
export const KIM = 'Synthetic Kim';
export const PERSONS = [{ item: id(711), name: ROBIN, number: '60' }, { item: id(712), name: KIM, number: '40' }];
export const PLAN = id(701);
export const LINES = [id(715), id(716)];

// ------ what is known to go out up to 2026-10-10; tax and GST/HST whatever their day. Two groups of two or three rows each have their sum in the limit
const out = (kind, day, minor, more = {}) => ({ day, late: false, side: 'OUT', kind, minor, est: false, ...more });
export const ITEMS = [
  out('OTHER_TAX', TODAY, 2000, { late: true, party: 'Other taxes on sales owed', ref: id(677) }), out('STAFF', TODAY, 4000, { late: true }), out('WAGES', TODAY, 210000, { late: true }),
  out('BILL', '2026-07-17', 300000, { late: true, party: BIRCH, entry_no: 431, ref: 'PP-31' }), out('DIVIDEND', '2026-07-20', 60000, { party: KIM, ref: id(709) }),
  { day: '2026-07-24', late: true, side: 'IN', kind: 'INVOICE', party: BIRCH, minor: 113000, entry_no: 421, ref: 'S-121', est: false }, out('CARD', '2026-07-24', 45000, { party: CARD, ref: AT.CARD, est: true }),
  out('HST', '2026-07-31', 113000, { ref: '2026-06-30' }), out('WAGES', '2026-07-31', 210000, { ref: id(671), est: true }), out('LOAN', '2026-08-01', 50000, { party: 'Synthetic Bank', ref: id(678) }), out('RECURRING', '2026-08-05', 3200, { party: 'Synthetic rental', est: true }),
  out('BILL', '2026-08-09', 90000, { party: BIRCH, entry_no: 428, ref: 'PP-28' }), out('REMITTANCE', '2026-08-17', 90000, { ref: '2026-07-01', est: true }), out('LOAN', '2026-09-01', 50000, { party: 'Synthetic Bank', ref: id(678) }),
  out('RECURRING', '2026-09-05', 3200, { party: 'Synthetic rental', est: true }), out('LOAN', '2026-10-01', 50000, { party: 'Synthetic Bank', ref: id(678) }), out('RECURRING', '2026-10-05', 3200, { party: 'Synthetic rental', est: true }),
  out('TAX', '2027-03-31', 140000, { ref: '2026-12-31', est: true }),
];

// ------ the three limits of today: 28,600.00, 34,000.00 and 6,764.00; the lowest counts. The assets of 45,000.00 less debts of 9,500.00 are an equity of 35,500.00:
// 20,000.00 + 12,000.00 − 2,000.00 + 100.00 and a contributed surplus of 5,400.00, which is neither earned nor share capital
const part = (says, minor, more = {}) => ({ says, minor, ...more });
const KINDS = [['BILL', 'Open bills', 390000], ['CARD', 'Credit cards', 45000], ['WAGES', 'Wages', 420000], ['STAFF', 'Owed to employees', 4000], ['REMITTANCE', 'Payroll deductions', 90000], ['HST', 'GST/HST', 113000], ['TAX', 'Income tax', 140000], ['OTHER_TAX', 'Other taxes', 2000],
  ['LOAN', 'Loan payments', 150000], ['RECURRING', 'Recurring costs', 9600], ['DIVIDEND', 'Dividends declared and not paid', 60000]];
const TAX = part('Income tax that is not in the books', -140000);
export const TESTS = [
  { key: 'EARNED', minor: 2860000, parts: [part('Retained earnings', 2000000, { line: `A:${id(703)}` }), part('Profit of the year to date', 1200000, { line: 'YEAR' }), part('Dividends declared', -200000, { line: '' }), TAX] },
  { key: 'SOLVENT', minor: 3400000, parts: [part('Assets', 4500000, { line: 'ASSETS' }), part('Debts', -950000, { line: 'DEBTS' }), TAX, part('Share capital', -10000, { line: `A:${id(704)}` })] },
  { key: 'CASH', minor: 676400, parts: [part('Bank and cash', 2100000, { line: 'CASH' }), ...KINDS.map(([kind, says, v]) => part(says, -v, { kind }))] },
];
export const NOTES = ['Opening balances that are not known and count as nil: Synthetic dollars', 'The last confirmed statement is more than 35 days old: Synthetic chequing 2026-05-31', 'No statement is confirmed yet: Synthetic card', 'Bills that are not in the books yet: 2', 'Transactions that still have to be clarified: 3',
  'No tax rate is known for the fiscal year 2028. Its income tax is not taken off.', 'Debts without a known day of payment, not taken off the free cash: Synthetic loan 2,500.00'];
export const limits = (over = {}) => ({ day: TODAY, months: 3, to: '2026-10-10', tests: TESTS, possible: 676400, failed: [], assets: 4500000, tax: [], items: ITEMS, notes: [], ...over });
// the shares of a declared dividend that are not paid stand in the books as a debt already, so they are added again
const again = (own) => limits({ tests: TESTS.map((x) => ({ ...x, parts: [...x.parts, part('This dividend, counted again', own)], minor: x.minor + own })), possible: 676400 + own });
// nothing was earned, and the payments ahead are more than the money in the bank
export const NOTHING = limits({ possible: 0, failed: ['EARNED', 'CASH'], tests: [{ key: 'EARNED', minor: -140000, parts: [part('Retained earnings', 0), part('Profit of the year to date', 0), part('Dividends declared', 0), TAX] }, TESTS[1], { key: 'CASH', minor: -323600, parts: [part('Bank and cash', 1100000, { line: 'CASH' }), ...TESTS[2].parts.slice(1)] }] });

// ------ the page itself
const short = (n, no, stage, minor, pay, more = {}) => ({ id: id(n), no, version_no: 1, stage, minor, pay_day: pay, by: 'Synthetic Robin', at: '2026-07-10T14:00:00Z', shares: [], ...more });
export const PLANS = [short(701, 7, 'OFFERED', 600000, '2026-07-24'), short(705, 6, 'PROPOSED', 100000, '2026-07-31'), short(709, 5, 'DECLARED', 60000, '2026-07-20', { declared_on: '2026-07-06', open: 60000 }), short(706, 4, 'PAYABLE', 50000, '2026-07-08', { declared_on: '2026-06-30', open: 50000 }),
  short(707, 3, 'PAID', 70000, '2026-05-15', { declared_on: '2026-05-04', open: 0 }), short(708, 2, 'VERIFIED', 80000, '2026-03-16', { declared_on: '2026-03-02', open: 0 }), short(710, 1, 'WITHDRAWN', 90000, '2026-02-16', { reason: 'Synthetic reason' })];
export const startAnswer = (over = {}) => clean({ ok: true, today: TODAY, holder: true, limits: limits(), grip: 0, faults: [], form: { amount: '6764.00', pay_day: '2026-07-24', months: 3, class: 'Common shares', designation: 'NOT_ELIGIBLE' }, people: PERSONS, plans: PLANS,
  others: [{ name: ROBIN, declared_on: '2025-06-30', paid_on: '2025-07-15', minor: 30000 }, { name: KIM, declared_on: '2025-12-31', minor: 20000 }], ...over });
export const stopAnswer = (stop, over = {}) => { const { limits: l, grip, faults, form, people, ...r } = startAnswer(over); return { ...r, stop }; };

// ------ one dividend of 6,000.00 in each of its states; 60 and 40 shares give 3,600.00 and 2,400.00
const CONTENT = { months: 3, class: 'Common shares', designation: 'NOT_ELIGIBLE', sure: 'YES' };
const SHARES = [{ n: 1, name: ROBIN, number: '60', minor: 360000 }, { n: 2, name: KIM, number: '40', minor: 240000 }];
const happened = (version_no, state, at, more = {}) => ({ version_no, state, minor: 600000, pay_day: '2026-07-24', by: 'Synthetic Robin', at, ...more });
const OFFERED = happened(1, 'OFFERED', '2026-07-09T13:30:00Z', { by: 'Synthetic Alex' });
const PROPOSED = happened(2, 'PROPOSED', '2026-07-09T18:00:00Z');
const DECLARED = happened(3, 'DECLARED', '2026-07-10T14:00:00Z', { declared_on: '2026-07-10' });
export const DOCUMENTS = [{ source_id: id(717), name: 'synthetic resolution.pdf', day: '2026-07-10' }, { source_id: id(718), name: 'synthetic letter <b>.pdf', day: '2026-07-01' }];
export const ORIGINALS = { [id(717)]: { file_id: 'synthetic_file_0717', name: 'synthetic resolution.pdf' } };
export const paperOf = (state, over = {}) => ({ output_id: id(719), report: 'DIVIDEND_RESOLUTION', fiscal_year: 2026, year_name: '2026', version: 1, name: 'Dividend resolution draft plan 7 v1', folder: '50-Corp-Reports/2026', state, requested_at: '2026-07-09T18:00:00Z', released: false,
  files: state === 'WRITTEN' ? [{ format: 'PDF', file_id: 'synthetic_file_0719' }] : [], ...over });
// over.record changes the record, everything else the answer around it
export function recordAnswer(stage, { record = {}, ...over } = {}) {
  const plan = stage === 'OFFERED' || stage === 'PROPOSED';
  const signed = ['DECLARED', 'PAYABLE', 'PAID', 'VERIFIED'].includes(stage);
  const { items, ...then } = limits();
  const base = { id: PLAN, no: 7, version_no: { OFFERED: 1, PROPOSED: 2 }[stage] ?? 3, stage, minor: 600000, pay_day: '2026-07-24', by: 'Synthetic Robin', at: '2026-07-10T14:00:00Z', shares: SHARES, content: CONTENT, items: PERSONS.map(({ item, number }) => ({ item, number })), limits: then };
  const line = (n, more = {}) => ({ ...SHARES[n], line: LINES[n], bank_says: `E-TRANSFER ${['ROBIN', 'KIM'][n]}`, paid_on: '2026-07-24', paid_entry_no: 451 + n, names: true, in_time: true, agrees: true, ...more });
  const facts = {
    OFFERED: () => ({ now: { ...limits(), enough: true }, history: [OFFERED] }),
    PROPOSED: () => ({ now: { ...limits(), enough: true }, paper: paperOf('WRITTEN'), history: [PROPOSED, OFFERED] }),
    DECLARED: () => ({ open: 600000, now: { ...again(600000), enough: true } }),
    PAYABLE: () => ({ open: 240000, now: { ...again(240000), enough: true }, shares: [line(0), SHARES[1]] }),
    PAID: () => ({ open: 0, shares: [line(0), line(1, { bank_says: 'CHEQUE 0031', names: false, in_time: false, agrees: false })] }),
    VERIFIED: () => ({ open: 0, version_no: 4, shares: [line(0), line(1, { bank_says: 'CHEQUE 0031', names: false, checked: { by: 'Synthetic Robin', at: '2026-07-27T15:00:00Z' } })] }),
    WITHDRAWN: () => ({ reason: 'Synthetic reason', paper: paperOf('WRITTEN'), history: [happened(3, 'WITHDRAWN', '2026-07-10T14:00:00Z', { reason: 'Synthetic reason' }), PROPOSED, OFFERED] }),
  }[stage]();
  return clean({ ok: true, today: stage === 'PAYABLE' ? '2026-07-25' : TODAY, holder: true, grip: 0, ...(plan ? { people: PERSONS } : {}), ...(stage === 'PROPOSED' ? { documents: DOCUMENTS } : {}), ...(signed ? { originals: ORIGINALS } : {}),
    record: { ...base, ...(signed ? { declared_on: '2026-07-10', entry_no: 441, source: { source_id: id(717), name: 'synthetic resolution.pdf' }, paper: paperOf('WRITTEN'), history: [DECLARED, PROPOSED, OFFERED] } : {}), ...facts, ...record }, ...over });
}
// the matters of the overview, as tfai_dividend_waits gives them
export const WAITS = [{ what: 'PAYABLE', id: id(706), no: 4, name: KIM, minor: 50000, day: '2026-07-08' }, { what: 'OFFERED', id: PLAN, no: 7, minor: 600000, day: '2026-07-24' }, { what: 'CHECK', id: id(707), no: 3, name: ROBIN, minor: 70000, day: '2026-05-15' }];
