// The answers of book_account_list, book_check and of the files of line_confirm_list for a synthetic company, as banking/sql/books_run.sql, bankfile_run.sql and invest_run.sql
// give them: for worker/test/accounts.test.mjs and for the pages that a real browser opens (worker/test/step7_browser.mjs). Synthetic values only.
import { id } from './trade_world.mjs';
import { CARD, CHEQUING, COMPUTERS, DOLLARS, LOAN, MAPLE, OFFICE, RENT, SALES } from './entry_world.mjs';

export { CARD, CHEQUING, COMPUTERS, DOLLARS, LOAN, MAPLE, OFFICE, RENT, SALES };
export const INK = 'Synthetic paper & ink <b>';
export const BROKER = 'Synthetic broker account';
const zh = (a, b = a) => ({ 'zh-Hans': a, 'zh-Hant': b });
export const ACCOUNT = { OFFICE: id(51), RENT: id(52), COMPUTERS: id(53), SALES: id(56), LOAN: id(57), INK: id(58), CLARIFY: id(59), EQUITY: id(60), CHEQUING: id(61), DOLLARS: id(62), BROKER: id(63), CARD: id(64) };
const ROWS = {
  CHEQUING: { name: CHEQUING, group: 'ASSET', code: '1002', currency: 'CAD', special: 'BANK', balance_minor: 130000, entries: 12 },
  DOLLARS: { name: DOLLARS, group: 'ASSET', currency: 'USD', special: 'BANK', entries: 2 },
  CLARIFY: { name: 'To be clarified', names: zh('待澄清'), group: 'ASSET', special: 'CLARIFY', balance_minor: -11300, entries: 1 },
  CARD: { name: CARD, group: 'LIABILITY', code: '2707', currency: 'CAD', special: 'CARD', balance_minor: 45000, entries: 4 },
  EQUITY: { name: 'Synthetic common shares', group: 'EQUITY', code: '3500', balance_minor: 100, entries: 0 },
  SALES: { name: SALES, group: 'INCOME', code: '8000', balance_minor: 1250000, entries: 9 },
  OFFICE: { name: OFFICE, names: zh('办公费', '辦公費'), group: 'EXPENSE', code: '8810', balance_minor: 30000, whole_minor: 42000, entries: 3 },
  INK: { name: INK, group: 'EXPENSE', code: '8810', parent: ACCOUNT.OFFICE, depth: 1, balance_minor: 12000, entries: 1, origin: 'PERSON', version_no: 2 },
  RENT: { name: RENT, group: 'EXPENSE', code: '8910', balance_minor: 0, entries: 0 },
};
export const ALL = Object.keys(ROWS);
export const rowOf = (kind, over = {}) => ({ id: ACCOUNT[kind], depth: 0, state: 'ACTIVE', origin: 'STANDARD', version_no: 1, ...ROWS[kind], ...over });
const YEAR = { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31', own: true };
const head = (view, over) => ({ ok: true, view, today: '2026-07-10', may: true, own_books: true, year: YEAR, ...over });
const GROUP_SUM = [['ASSET', 3, 118700], ['LIABILITY', 1, 45000], ['EQUITY', 1, 100], ['INCOME', 1, 1250000], ['EXPENSE', 3, 42000]];

// ------------------------------------------------------------------------------------------------------ the accounts
export const listAnswer = (rows = ALL.map((k) => rowOf(k)), over = {}) => head('LIST', { state: 'ACTIVE', accounts: rows, groups: GROUP_SUM.map(([group, count, balance_minor]) => ({ group, count, balance_minor })), counts: { ACTIVE: 9, ARCHIVED: 1, NO_CODE: 1 }, outside: null, ...over });
const BY = { by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' };
const MORE = {
  OFFICE: { fixed: undefined, used: true, below: [{ id: ACCOUNT.INK, name: INK, code: '8810', state: 'ACTIVE' }, { id: id(66), name: 'Synthetic stamps', code: '8810', state: 'ARCHIVED' }], outside: ['Synthetic office costs <i>'], versions: [{ version_no: 1, name: OFFICE, code: '8810', group: 'EXPENSE', state: 'ACTIVE', at: BY.at }], kept: { reason: 'BELOW' } },
  INK: { parent: { id: ACCOUNT.OFFICE, name: OFFICE, names: zh('办公费', '辦公費'), code: '8810' }, kept: { reason: 'BALANCE', number: '120.00' }, versions: [{ version_no: 2, name: INK, code: '8810', group: 'EXPENSE', state: 'ACTIVE', reason: 'Name changed.', ...BY }, { version_no: 1, name: 'Synthetic paper', code: '8810', group: 'EXPENSE', state: 'ACTIVE', reason: 'Account added.', ...BY }] },
  CHEQUING: { bank: id(70), fixed: true, used: true, kept: { reason: 'NEEDED' } }, CLARIFY: { fixed: true, kept: { reason: 'NEEDED' } },
};
export const accountOf = (kind, over = {}) => { const { depth, whole_minor: whole, parent, ...x } = rowOf(kind); return { ...x, versions: [], ...MORE[kind], ...over }; };
export const recordAnswer = (kind, over = {}, more = {}) => head('RECORD', { account: accountOf(kind, over), ...more });
const CODES = [['1002', 'ASSET', 'Synthetic deposits', '银行存款', '銀行存款'], ['2707', 'LIABILITY', 'Synthetic card debt', '信用卡', '信用卡'], ['8000', 'INCOME', 'Synthetic sales', '销售', '銷售'], ['8810', 'EXPENSE', 'Synthetic office expenses', '办公费', '辦公費'], ['8910', 'EXPENSE', 'Synthetic rent paid', '租金', '租金']];
const CHOICES = { parents: ['COMPUTERS', 'SALES', 'OFFICE', 'RENT'].map((k) => ({ id: ACCOUNT[k], name: { COMPUTERS, SALES, OFFICE, RENT }[k], ...(k === 'OFFICE' ? { names: zh('办公费', '辦公費') } : {}), group: { COMPUTERS: 'ASSET', SALES: 'INCOME' }[k] ?? 'EXPENSE', code: { COMPUTERS: '1774', SALES: '8000', OFFICE: '8810', RENT: '8910' }[k] })),
  codes: CODES.map(([code, group, name, hans, hant]) => ({ code, group, name, names: zh(hans, hant) })) };
const empty = { name: null, group: null, parent: null, code: null };
export const formAnswer = (form = {}, over = {}) => head('FORM', { form: { ...empty, ...form }, asks: false, faults: [], ...CHOICES, ...over });
// an account below “Office” that is open to be changed
export const changeAnswer = (kind, form = {}, over = {}) => { const a = accountOf(kind); return formAnswer({ name: a.name, group: a.group, parent: a.parent?.id ?? null, code: a.code ?? null, ...form }, { account: a, ...over }); };

// ------------------------------------------------------------------------------------------------------ the reconciliation
const STATEMENT = { statement_id: id(100), statement_from: '2026-07-01', statement_to: '2026-07-31', source_id: id(200) };
const none = { open_count: 0, old_count: 0, waits_count: 0, confirmed_count: 0, open: [], odd: [], waits: [] };
// 15.28: the statement shows 1,300.00 and the books 1,250.00; one payment out of 50.00 is on no statement yet
const PAID = { entry_no: 41, day: '2026-07-30', kind: 'PAYMENT', says: 'Synthetic cheque 7', party: MAPLE, amount_minor: -5000, days: 1 };
const SUMS = { balance_minor: 130000, books_minor: 125000, open_minor: -5000, taken_minor: 5000, waits_minor: 0, expected_minor: 130000, difference_minor: 0, open_count: 1, open: [PAID] };
const COMPARED = {
  CHEQUING: { account_id: id(70), chart_id: ACCOUNT.CHEQUING, name: CHEQUING, kind: 'BANK', currency: 'CAD', institution: 'Synthetic Bank', last4: '4321', state: 'OK', day: '2026-07-31', ...STATEMENT, ...none, ...SUMS },
  CARD: { account_id: id(71), chart_id: ACCOUNT.CARD, name: CARD, kind: 'CARD', currency: 'CAD', last4: '5511', state: 'WAITS', day: '2026-07-31', ...STATEMENT, statement_id: id(101), ...none, balance_minor: 45000, books_minor: 40000, open_minor: 0, taken_minor: 0, waits_minor: 5000, expected_minor: 45000, difference_minor: 0, waits_count: 2, confirmed_count: 1,
    waits: [{ line_id: id(91), statement_id: id(101), line_no: 1, day: '2026-07-06', says: 'SYNTHETIC SHOP <7>', amount_minor: 3000, confirmed: false }, { line_id: id(92), statement_id: id(101), line_no: 2, day: '2026-07-07', says: 'SYNTHETIC HOTEL', amount_minor: 2000, confirmed: true }] },
  DOLLARS: { account_id: id(72), chart_id: ACCOUNT.DOLLARS, name: DOLLARS, kind: 'BANK', currency: 'USD', last4: '7777', state: 'OK', day: '2026-07-31', ...STATEMENT, statement_id: id(102), ...none, opening_from: 'STATEMENT', balance_minor: 20000, books_minor: 20000, open_minor: 0, taken_minor: 0, waits_minor: 0, expected_minor: 20000, difference_minor: 0 },
  LOAN: { account_id: id(73), chart_id: ACCOUNT.LOAN, name: LOAN, kind: 'OTHER_LIABILITY', currency: 'CAD', state: 'NO_STATEMENT', day: '2026-07-10', ...none, books_minor: 500000, open_minor: 0, taken_minor: 0, waits_minor: 0 },
  BROKER: { account_id: id(74), chart_id: ACCOUNT.BROKER, name: BROKER, kind: 'OTHER_ASSET', currency: 'CAD', last4: '8801', state: 'OPENING_OPEN', day: '2026-07-31', ...STATEMENT, statement_id: id(103), ...none, balance_minor: 90000, open_minor: 0, taken_minor: 0, waits_minor: 0 },
};
export const comparedOf = (kind, over = {}) => ({ ...COMPARED[kind], ...over });
// … and then one entry of 10.00 too much: an amount that is not the one of its line
export const TOO_MUCH = { state: 'DIFFERENCE', books_minor: 126000, expected_minor: 131000, difference_minor: 1000, odd: [{ entry_no: 33, day: '2026-07-06', kind: 'INCOME', says: 'Synthetic desk rent', why: 'AMOUNT', amount_minor: 11000, shown_minor: 10000 }, { entry_no: 39, day: '2026-07-09', kind: 'JOURNAL', says: 'Synthetic journal <b>', why: 'JOURNAL', amount_minor: 2500 }] };
const held = (name, over) => ({ name, currency: 'CAD', units: '100', cost_minor: 110000, average: '11.00', state: 'OK', stated: '100', ...over });
export const SECURITIES = [held('Synthetic Growth Fund <b>'), held('Synthetic Steel', { units: '40', stated: '35', state: 'DIFFERS' }), held('Synthetic Copper', { units: '0', cost_minor: 0, average: undefined, stated: undefined, state: 'SHORT', short_day: '2026-07-06' }), held('Synthetic Tin', { units: '0', cost_minor: 1, average: undefined, stated: undefined, state: 'LEFT' }),
  held('Synthetic Abroad Inc', { currency: 'USD', cost_minor: 120000, cost_cad_minor: 164400, average: '12.00', stated: undefined, state: 'OPEN' })];
export const compareAnswer = (accounts = Object.keys(COMPARED).map((k) => comparedOf(k)), over = {}) => ({ ok: true, today: '2026-07-10', may: true, own_books: true, year: { ...YEAR, stage: 'OPEN' }, accounts, clarify: 0, securities: [], ...over });

// ------------------------------------------------------------------------------------------------------ the files of the bank
export const SOURCE = id(210);
const CHOOSE = [{ id: id(70), name: CHEQUING, last4: '4321', currency: 'CAD' }, { id: id(75), name: 'Synthetic savings', last4: '4322', currency: 'CAD' }];
const WHY = {
  ACCOUNT_NONE: { state: 'WAITING', accounts: CHOOSE }, ACCOUNT_SEVERAL: { state: 'WAITING', accounts: CHOOSE }, CARD_BALANCE: { state: 'WAITING', kind: 'CARD', account_id: id(71), account: CARD, figures: { balance: 45000 } },
  FORMAT: { count: undefined, from: undefined, to: undefined }, INVESTMENT: {}, SEVERAL_ACCOUNTS: { figures: { number: 2 } }, TOO_MANY: { figures: { number: 5001 } }, NO_CURRENCY: { currency: undefined }, NO_BALANCE: {}, LINE: { figures: { line: 3 } }, EMPTY: { count: 0 },
  CURRENCY: { currency: 'USD', figures: { currency: 'USD', account_currency: 'CAD' }, accounts: [{ id: id(72), name: DOLLARS, last4: '7777', currency: 'USD' }] },
  INSIDE: { figures: { count: 12, rows: [{ day: '2026-07-06', says: 'SYNTHETIC SHOP <7>', minor: -3000 }, { day: '2026-07-07', says: 'SYNTHETIC HOTEL', minor: -2000 }] } }, AROUND: { figures: { between_from: '2026-07-01', between_to: '2026-07-15' } }, SAME_DAY: { figures: { day: '2026-07-31' } }, YEAR_CLOSED: { figures: { day: '2026-07-01' } }, BALANCE_DAY: { figures: { day: '2026-08-02' } },
  // 15.30: 1,000.00 and 250.00 of lines do not make 1,300.00
  BALANCE: { figures: { opening: 100000, opening_from: 'SETTINGS', sum: 25000, computed: 125000, closing: 130000, difference: 5000 } }, NEXT_BALANCE: { figures: { next: 120000, next_day: '2026-08-01', closing: 130000, difference: 10000 } }, REFUSED: { figures: { code: 'E-SYNTHETIC' } },
};
export const REASONS = Object.keys(WHY);
const FILE = { source_id: SOURCE, version_no: 1, account_id: id(70), account: CHEQUING, currency: 'CAD', last4: '4321', kind: 'BANK', from: '2026-07-01', to: '2026-07-31', count: 20, figures: {}, name: 'synthetic <july>.qbo', at: '2026-07-10T15:00:00Z', by: 'Synthetic Owner' };
export const fileOf = (reason, over = {}) => ({ ...FILE, state: 'STOPPED', reason, ...(['ACCOUNT_NONE', 'ACCOUNT_SEVERAL', 'CURRENCY', 'FORMAT'].includes(reason) ? { account_id: undefined, account: undefined } : {}), ...WHY[reason], ...over });
// 15.29: the second file overlaps by five lines
export const TAKEN = { ...FILE, source_id: id(211), state: 'TAKEN', statement_id: id(100), figures: { lines: 20, new: 15, repeated: 5 } };
export const REPEATED = { ...FILE, source_id: id(212), state: 'REPEATED', figures: { lines: 20, new: 0, repeated: 20 } };
export const ASIDE = { ...FILE, source_id: id(213), version_no: 3, state: 'SET_ASIDE', note: 'Synthetic note <b>' };
// what the page Bank lines asks for besides: nothing else is open there
export const linesAnswer = (files, over = {}) => ({ ok: true, accounts: [{ account_id: id(70), account: CHEQUING, kind: 'BANK', currency: 'CAD' }], waiting: [], statements: [], lines: [], offers: {}, files, ...over });
