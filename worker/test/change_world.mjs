// The answers of change_over_get for a synthetic company that changes from another program to books kept here, as banking/sql/change_run.sql gives them: for
// worker/test/change.test.mjs and for the pages that a real browser opens (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';
import { CARD, CHEQUING, COMPUTERS, DOLLARS, MAPLE, OFFICE, SALES } from './entry_world.mjs';

const zh = (a, b = a) => ({ 'zh-Hans': a, 'zh-Hant': b });
// an answer of the database has no empty keys
const clean = (x) => JSON.parse(JSON.stringify(x));
export const DAY = '2026-01-01';
export const LAST = '2025-12-31';
export const SEEN = 'cd'.repeat(32);
export const OWNER = 'Synthetic Owner';
// the fiscal years as the pages know them, and as the change sees them
export const YEARS = [{ name: '2025', year: 2025, start: '2025-01-01', end: LAST, status: 'OPEN' }, { name: '2026', year: 2026, start: DAY, end: '2026-12-31', status: 'OPEN' }, { name: '2027', year: 2027, start: '2027-01-01', end: '2027-12-31', status: 'OPEN' }];
const year = (fiscal_year, why) => ({ fiscal_year, from: `${fiscal_year}-01-01`, to: `${fiscal_year}-12-31`, why });
const FREE = [year(2024, 'CLOSED'), year(2025, 'WAVE'), year(2026), year(2027)];

// the accounts here
const here = (n, name, group, gifi_code, names) => ({ account_id: id(n), name, names, group, gifi_code });
export const AT = { CHEQUING: id(341), CARD: id(342), DOLLARS: id(343), OWED_US: id(344), WE_OWE: id(345), COMPUTERS: id(346), CLARIFY: id(347), HST: id(348), SHARES: id(349), KEPT: id(350), SALES: id(351), OFFICE: id(352) };
const ACCOUNTS = [here(341, CHEQUING, 'ASSET', '1002'), here(343, DOLLARS, 'ASSET', '1002'), here(344, 'Customers owe us', 'ASSET', '1060', zh('应收账款', '應收帳款')), here(346, COMPUTERS, 'ASSET', '1774'), here(347, 'To be clarified', 'ASSET', undefined, zh('待查明')),
  here(342, CARD, 'LIABILITY', '2707'), here(345, 'We owe suppliers', 'LIABILITY', '2620', zh('应付账款', '應付帳款')), here(348, 'HST', 'LIABILITY', '2680'), here(349, 'Common shares', 'EQUITY', '3500', zh('普通股')), here(350, 'Retained earnings', 'EQUITY', '3600', zh('留存收益')),
  here(351, SALES, 'INCOME', '8000'), here(352, OFFICE, 'EXPENSE', '8810', zh('办公费', '辦公費'))];

// 15.37: the trial balance of the last day before, 28,200.00 on both sides; every account has its place here
const row = (n, code, name, minor, to, basis) => { const a = ACCOUNTS.find((x) => x.account_id === to); return { n, key: code, code, source: code, name, ledger_minor: minor, amount_minor: minor, ref: to, value: to, basis, group: a.group, guess: a.group, own: a.name, title: name, names: a.names, gifi: a.gifi_code }; };
export const ROWS = [row(1, '1010', 'Synthetic chequing old', 1000000, AT.CHEQUING, 'BANK'), row(2, '1200', 'Synthetic receivable', 565000, AT.OWED_US, 'PURPOSE'), row(3, '1500', 'Synthetic computer equipment', 300000, AT.COMPUTERS, 'CODE'), row(4, '1990', 'Synthetic suspense', 7500, AT.CLARIFY, 'PURPOSE'),
  row(5, '2000', 'Synthetic payable', -113000, AT.WE_OWE, 'PURPOSE'), row(6, '2100', 'Synthetic card old', -45000, AT.CARD, 'BANK'), row(7, '2210', 'Synthetic GST/HST', -52000, AT.HST, 'PURPOSE'), row(8, '3500', 'Synthetic common shares', -10000, AT.SHARES, 'WORDS'), row(9, '3800', 'Synthetic retained earnings', -600000, AT.KEPT, 'WORDS'),
  row(10, '4000', 'Synthetic consulting <b>', -2000000, AT.SALES, 'MATCH'), row(11, '5200', 'Synthetic office supplies', 947500, AT.OFFICE, 'CODE')];
// the same account before a person decided, and one that is taken over under its own name
export const OPEN = (x) => { const y = { ...x }; for (const k of ['ref', 'value', 'basis', 'group', 'own', 'names', 'gifi']) delete y[k]; return y; };
export const FRESH = (x, group) => ({ ...OPEN(x), ref: `NEW:${x.key}`, value: `NEW:${group}`, basis: 'NEW', group, own: x.title });
const TRIAL = { state: 'READ', report_id: id(371), source_id: id(372), rows: 11, debit_minor: 2820000, credit_minor: 2820000, difference_minor: 0 };
export const trialOf = (state, over = {}) => (['READ', 'UNEQUAL'].includes(state) ? { ...TRIAL, state, ...over } : state === 'MISSING' ? { state, ...over } : { state, source_id: id(372), ...over });

// the open invoices and bills of that day
const paper = (n, party, number, day, due, amount, minor, over = {}) => ({ n, party, number, day, due, currency: 'CAD', amount, amount_minor: minor, cad_minor: minor, ...over });
export const INVOICES = [paper(1, MAPLE, 'S-101', '2025-11-20', '2025-12-20', '3390.00', 339000, { source_id: id(375), gst_minor: 39000 }), paper(2, 'Synthetic Birch Studio', 'S-102', '2025-12-15', '2026-01-14', '2260.00', 226000)];
export const BILLS = [paper(1, 'Synthetic Cedar Paper', 'B-77', '2025-12-10', '2026-01-09', '1130.00', 113000)];
export const listOf = (rows, account_minor, over = {}) => ({ from: 'AGING', source_id: id(rows === BILLS ? 374 : 373), rows, faults: [], missing: 0, sum_minor: rows.reduce((a, x) => a + (x.cad_minor ?? 0), 0), account_minor, ...over });
// an invoice in US dollars at the rate of its day, a credit, and a line on which the day is missing
export const ABROAD = [...INVOICES, paper(3, 'Synthetic Lake LLC', 'S-103', '2025-12-01', undefined, '1000.00', 100000, { currency: 'USD', cad: '1400.00', cad_minor: 140000, rated: true }), paper(4, MAPLE, 'CR-9', '2025-12-29', undefined, '-50.00', -5000), paper(5, 'Synthetic Oak Inc', undefined, undefined, undefined, '200.00', 20000, { missing: ['day'] })];

// the bank accounts and cards on the first day
const bank = (n, chart, name, kind, over = {}) => ({ account_id: id(n), chart_id: chart, name, kind, currency: 'CAD', state: 'OK', ...over });
export const BANKS = [bank(361, AT.CARD, CARD, 'CARD', { books_minor: 45000, statement_minor: 45000, from: DAY, to: '2026-01-31', source_id: id(376) }), bank(362, AT.CHEQUING, CHEQUING, 'BANK', { books_minor: 1000000, statement_minor: 1000000, from: DAY, to: '2026-01-31', source_id: id(378) })];
export const WHYS = [
  bank(362, AT.CHEQUING, CHEQUING, 'BANK', { books_minor: 1000000, statement_minor: 999000, difference_minor: 1000, state: 'STOP', why: 'DIFFERENCE', from: DAY, to: '2026-01-31', source_id: id(378) }),
  bank(363, AT.DOLLARS, DOLLARS, 'BANK', { currency: 'USD', cad_minor: 140000, state: 'STOP', why: 'FOREIGN_MISSING' }),
  bank(364, id(353), 'Synthetic euro <b>', 'BANK', { currency: 'EUR', books_minor: 20000, cad_minor: -30000, statement_minor: 20000, state: 'STOP', why: 'FOREIGN_VALUE', typed: '200.00' }),
  bank(365, id(354), 'Synthetic savings', 'BANK', { books_minor: 0, state: 'NOTE', why: 'NO_STATEMENT' }),
  bank(361, AT.CARD, CARD, 'CARD', { books_minor: 45000, statement_minor: 60000, state: 'NOTE', why: 'LATER', from: '2026-03-01', to: '2026-03-31' }),
  { name: 'Synthetic loose account', currency: 'CAD', state: 'NOTE', why: 'NOT_LINKED', books_minor: 7700 },
];

// 15.39: an entry of the CPA for the year before that the trial balance does not have
const entryOf = (n, place, over = {}) => ({ id: id(n), day: LAST, text: 'Synthetic depreciation <b>', reference: 'AJE 1', source_id: id(377), place, taken: false, lines: [{ account: 'Synthetic depreciation', debit_minor: 20000 }, { account: 'Synthetic computer equipment', credit_minor: 20000 }], ...over });
export const CPA = { MISSING: entryOf(381, 'NOT_IN_LEDGER'), TAKEN: entryOf(382, 'NOT_IN_LEDGER', { taken: true, text: 'Synthetic second entry' }), ASK: entryOf(383, 'UNCLEAR', { text: 'Synthetic third entry' }), LEFT: entryOf(384, 'UNCLEAR', { left: true, text: 'Synthetic fourth entry' }), BARE: entryOf(385, 'NOT_IN_LEDGER', { text: undefined, reference: undefined, source_id: undefined }) };

// the checks in the order of the database
export const CHECKS = {
  TRIAL: { ...TRIAL, code: 'TRIAL', state: 'OK', why: 'READ' }, ACCOUNTS: { code: 'ACCOUNTS', state: 'OK', open: 0, lines: 9 }, INVOICES: { code: 'INVOICES', state: 'OK', papers_minor: 565000, account_minor: 565000, difference_minor: 0, missing: 0 },
  BILLS: { code: 'BILLS', state: 'OK', papers_minor: 113000, account_minor: 113000, difference_minor: 0, missing: 0 }, BANK: { code: 'BANK', state: 'OK', items: BANKS }, PRIOR: { code: 'PRIOR', state: 'OK', items: [] }, CLARIFY: { code: 'CLARIFY', state: 'NOTE', amount_minor: 7500 }, CODES: { code: 'CODES', state: 'OK', names: [] },
};
const PRIOR = [{ name: COMPUTERS, here_minor: 300000, prior_minor: 280000, difference_minor: 20000 }, { name: 'Synthetic depreciation', here_minor: 0, prior_minor: 20000, difference_minor: -20000 }];
export const STOPS = {
  YEAR: { code: 'YEAR', state: 'STOP', why: 'CLOSED', next_day: '2027-01-01' }, TRIAL: { ...TRIAL, code: 'TRIAL', state: 'STOP', why: 'UNEQUAL', credit_minor: 2810000, difference_minor: 10000 }, ACCOUNTS: { code: 'ACCOUNTS', state: 'STOP', open: 2, lines: 7 },
  INVOICES: { code: 'INVOICES', state: 'STOP', papers_minor: 565000, account_minor: 560000, difference_minor: 5000, missing: 1 }, BILLS: { code: 'BILLS', state: 'STOP', papers_minor: 0, account_minor: 113000, difference_minor: -113000, missing: 0 }, BANK: { code: 'BANK', state: 'STOP', items: WHYS },
  PRIOR: { code: 'PRIOR', state: 'STOP', items: PRIOR, cpa: 1, ask: 1 }, CLARIFY: CHECKS.CLARIFY, CODES: { code: 'CODES', state: 'NOTE', names: ['Synthetic old account', 'Synthetic tools <b>'] },
};
export const checksOf = (over = {}, drop = []) => Object.entries({ ...CHECKS, ...over }).filter(([k]) => !drop.includes(k)).map(([, x]) => x);

const file = (n, name) => ({ file_id: `synthetic_file_0${n}`, name });
export const ORIGINALS = { [id(372)]: file(372, 'synthetic trial balance.csv'), [id(373)]: file(373, 'synthetic aged receivables.csv'), [id(374)]: file(374, 'synthetic aged payables.pdf'), [id(375)]: file(375, 'synthetic invoice 101.pdf'), [id(376)]: file(376, 'synthetic card january.pdf'), [id(377)]: file(377, 'synthetic cpa letter.pdf'), [id(378)]: file(378, 'synthetic january.csv') };
const answer = (state, over) => clean({ ok: true, state, today: '2026-07-10', may: true, next_day: DAY, next_known: true, years: FREE, originals: ORIGINALS, ...over });
// nothing has begun
export const noneAnswer = (over = {}) => answer('NONE', { books: 'WAVE', ...over });
export const UNDONE = { undone: { by: OWNER, at: '2026-07-09T15:00:00Z', reason: 'Synthetic wrong year <b>' }, version_no: 4 };
// the five steps, everything in order; 75.00 stay as a question
export const planOf = (over = {}) => { const checks = over.checks ?? checksOf(); return { first_day: DAY, last_day: LAST, end_day: '2026-12-31', year: 2026, kind: 'WAVE', trial: TRIAL, cpa: [], rows: ROWS, papers: { INCOME: listOf(INVOICES, 565000), EXPENSE: listOf(BILLS, 113000) }, banks: BANKS, total_minor: 1872500, seen: SEEN, ...over, checks, ready: checks.every((k) => k.state !== 'STOP') }; };
const CURRENCIES = ['CAD', 'USD', 'CNY', 'EUR', 'JPY'];
export const draftAnswer = (plan = {}, over = {}) => answer('DRAFT', { version_no: 3, plan: planOf(plan), series: { EXPENSE: { prefix: 'C', used: false }, INCOME: { prefix: 'Coc', used: false } }, currencies: CURRENCIES, accounts: ACCOUNTS, ...over });
// every check has something to say: two accounts are open, the invoices differ by 50.00, the bills are not here, a bank balance differs by 10.00, entries of the CPA are missing or not clear
export const STOPPED = { rows: ROWS.map((x) => (['1500', '5200'].includes(x.key) ? OPEN(x) : x)), papers: { INCOME: listOf([...INVOICES, { n: 3, party: 'Synthetic Oak Inc', currency: 'CAD', missing: ['day', 'amount'] }], 560000, { missing: 1 }), EXPENSE: { from: 'NONE', rows: [], faults: [], missing: 0, sum_minor: 0, account_minor: 113000 } }, banks: WHYS,
  cpa: [CPA.MISSING, CPA.ASK, CPA.LEFT, CPA.TAKEN], checks: checksOf({ ACCOUNTS: STOPS.ACCOUNTS, INVOICES: STOPS.INVOICES, BILLS: STOPS.BILLS, BANK: STOPS.BANK, PRIOR: STOPS.PRIOR, CODES: STOPS.CODES }) };
// 15.41: a company without earlier books is asked for its bank accounts, its shares and the beginning of its invoice numbers
export const NEW = { kind: 'NEW', trial: undefined, cpa: [], rows: [], papers: {}, shares_minor: 10000, series: { expense: 'C', income: 'Coc' }, total_minor: 10000, banks: [bank(362, AT.CHEQUING, CHEQUING, 'BANK', { books_minor: 0, state: 'NOTE', why: 'NO_STATEMENT' })] };
export const newAnswer = (plan = {}, over = {}) => { const p = { ...NEW, ...plan }; return draftAnswer({ ...p, checks: p.checks ?? [{ code: 'BANK', state: 'NOTE', items: p.banks }] }, over); };
// the books are open
export const takenAnswer = (taken = {}, over = {}) => answer('TAKEN', { version_no: 9, next_day: undefined, next_known: false, years: FREE.map((y) => ({ ...y, why: 'OWN' })), taken: { first_day: DAY, kind: 'WAVE', entry_no: 1, total_minor: 1872500, by: OWNER, at: '2026-07-10T15:00:00Z', invoices: 2, bills: 1, later: 0, later_nos: [], ...taken }, ...over });
export const ownAnswer = () => answer('OWN', { next_day: undefined, next_known: false, years: FREE.map((y) => ({ ...y, why: 'OWN' })), taken: { first_day: '2025-01-01' } });
