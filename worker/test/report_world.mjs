// The answers of book_report for a synthetic company, as banking/sql/report_act.sql gives them: for worker/test/report.test.mjs and for the pages that a real browser
// opens (worker/test/step7_browser.mjs). The 15 reports with their titles and words are read from the program itself. Synthetic values only; whole cents.
import { readFileSync } from 'node:fs';
import { id } from './trade_world.mjs';
import { CARD, CHEQUING, DOLLARS, MAPLE, OFFICE, SALES } from './entry_world.mjs';

const zh = (a, b = a) => ({ 'zh-Hans': a, 'zh-Hant': b });
// an answer of the database has no empty keys; the empty places of a table stay
const clean = (x) => JSON.parse(JSON.stringify(x));
export const TODAY = '2026-07-10';
export const SQL = Object.fromEntries(['run', 'book', 'pay', 'act'].map((k) => [k, readFileSync(new URL(`../../banking/sql/report_${k}.sql`, import.meta.url), 'utf8')]));
export const KINDS = [...SQL.act.matchAll(/^ {4}\((\d+), '([A-Z_]+)', '([^']+)', '([A-Z]+)', '([A-Z]+)', (true|false), (true|false), '([^']+)', '([^']+)'\)/gm)]
  .map(([, n, report, title, group, what, tags, short, says, rule]) => ({ n: Number(n), report, title, group, what, tags: tags === 'true', short: short === 'true', says, rule }));
export const YEARS = [{ name: '2025', year: 2025, start: '2025-01-01', end: '2025-12-31', status: 'OPEN' }, { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31', status: 'OPEN' }];
export const BIRCH = 'Synthetic Birch Studio';
export const COMPANY = 'Synthetic Company Inc. <b>';

// ------ the list
const listed = (over = () => ({})) => KINDS.map(({ n, tags, short, rule, ...x }) => ({ ...x, ...over(x) }));
export const listAnswer = (over = {}) => clean({ ok: true, today: TODAY, view: 'LIST', books: 'OWN', year: { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31' }, reports: listed(), ...over });
// a year that is kept in Wave: of a balance sheet only the day is known
export const waveList = () => listAnswer({ books: 'WAVE', year: { fiscal_year: 2025, from: '2025-01-01', to: '2025-12-31' }, reports: listed((x) => (x.report === 'PROFIT_LOSS' ? { wave: { from: '2025-01-01', to: '2025-12-31' } } : x.report === 'BALANCE_SHEET' ? { wave: { to: '2025-12-31' } } : {})) });

// ------ the accounts
export const AT = { CHEQUING: id(601), DOLLARS: id(602), OWED_US: id(603), CARD: id(604), SALES: id(605), OFFICE: id(606), FEE: id(607), HST: id(608) };
const choice = (key, name, grp, code, names, currency) => ({ id: AT[key], name, names, grp, code, currency });
export const CHOICES = clean([choice('CHEQUING', CHEQUING, 'ASSET', '1002'), choice('OWED_US', 'Customers owe us', 'ASSET', '1060', zh('应收账款', '應收帳款')), choice('DOLLARS', DOLLARS, 'ASSET', undefined, undefined, 'USD'), choice('HST', 'HST', 'LIABILITY', '2680'), choice('CARD', CARD, 'LIABILITY', '2707'),
  choice('SALES', SALES, 'INCOME', '8000'), choice('FEE', 'Bank fees and interest', 'EXPENSE', '8710', zh('银行手续费和利息', '銀行手續費和利息')), choice('OFFICE', OFFICE, 'EXPENSE', '8810', zh('办公费', '辦公費'))]);
const named = (key) => { const a = CHOICES.find((x) => x.id === AT[key]); return { a, more: { d: true, ...(a.names ? { n: a.names } : {}) } }; };

// ------ one report: the question, the words of the report, and its table
const PARTS = { YEAR: ['2026-01-01', '2026-12-31'], Q1: ['2026-01-01', '2026-03-31'], Q2: ['2026-04-01', '2026-06-30'], M06: ['2026-06-01', '2026-06-30'] };
export function answerOf(report, asked = {}, over = {}) {
  const k = KINDS.find((x) => x.report === report);
  const span = asked.span ?? 'YEAR';
  const [from, to] = PARTS[span] ?? [asked.from, asked.to];
  const form = { report, span, from, to: k.what === 'DAY' && span === 'YEAR' ? TODAY : to, basis: 'INVOICE', compare: 'NONE', view: 'ALL', fiscal_year: 2026, year_from: '2026-01-01', year_to: '2026-12-31',
    ...(k.tags ? { tags: ['Synthetic project', 'Synthetic shop'] } : {}), ...(report === 'GL_DETAIL' ? { choices: CHOICES } : {}), ...(k.what === 'PAY' ? { paydays: ['2026-06-30', '2026-05-29'] } : {}), ...asked };
  const { title, group, what, says, tags, short } = k;
  return clean({ ok: true, today: TODAY, view: 'REPORT', books: what === 'PAY' ? 'PAY' : 'OWN', title, group, what, says, tags, short, form, faults: [], ...over });
}
const check = (says, one, a, other, b = a) => ({ says, ok: a === b, one, a, other, b });
function tableOf(r, sheets, over = {}) {
  const f = r.form;
  return { report: f.report, title: r.title, group: r.group, what: r.what, ...(r.what === 'DAY' ? {} : { from: f.from }), to: f.to, ...(r.what === 'PAY' ? {} : { basis: f.basis }), ...(r.short ? { view: f.view } : {}), ...(f.tag ? { tag: f.tag } : {}), made: TODAY, company: COMPANY, head: [], notes: [], checks: [], sheets, ...over };
}
const text = (title) => ({ title, type: 'TEXT' });
const date = (title) => ({ title, type: 'DATE' });
const money = (title, col, more = {}) => ({ title, type: 'MONEY', col, ...more });

// 17.17, 17.25: the second quarter beside the first: 2,200.00 less 12.00 is 2,188.00; 1,000.00 less 300.00 is 700.00
const THEN = '2026-01-01 to 2026-03-31';
const PROFIT = [text('CRA code'), text('Account'), money('Amount', 'v'), money(THEN, 'v', { then: true }), money('Net change', 'v', { diff: true }), { title: 'Percent of income', type: 'DECIMAL', col: 'v', pct: 'INCOME' }];
const sum = (m, k, says, a, b, pct) => ({ m, k, s: 1, c: [null, says, a, b, a - b, pct] });
const head = (says, n = 4) => ({ m: 'H', s: 1, c: [null, says, ...Array(n).fill(null)] });
const line = (key, a, b, pct) => { const x = named(key); return { k: `A:${AT[key]}`, s: 1, ...x.more, c: [x.a.code, x.a.name, a, b, a - b, pct] }; };
const PROFIT_ROWS = [head('Income'), line('SALES', 220000, 100000, '100.0'), sum('S', 'INCOME', 'Income', 220000, 100000, '100.0'), sum('S', 'SOLD', 'Cost of sales', 0, 0, '0.0'), sum('S', 'GROSS', 'Gross profit', 220000, 100000, '100.0'),
  head('Costs'), line('FEE', 1200, 0, '0.5'), line('OFFICE', 0, 30000, '0.0'), sum('S', 'COSTS', 'Costs', 1200, 30000, '0.5'), sum('T', 'PROFIT', 'Profit', 218800, 70000, '99.5')];
export const PROFIT_SAYS = 'The profit equals the change of the balance sheet.';
export function profitAnswer(asked = {}, over = {}, more = {}) {
  const r = answerOf('PROFIT_LOSS', { span: 'Q2', compare: 'BEFORE', ...asked });
  const rows = r.form.view === 'SHORT' ? PROFIT_ROWS.filter((x) => ['S', 'T'].includes(x.m)) : PROFIT_ROWS;
  return clean({ ...r, table: tableOf(r, [{ name: 'Profit and loss', columns: PROFIT, rows }], { then_from: '2026-01-01', then_to: '2026-03-31', then_says: THEN, checks: [check(PROFIT_SAYS, 'Profit', 218800, 'Change of assets less debts and equity')], ...over }), ...more });
}
// without a comparison
export function plainAnswer(asked = {}, over = {}, more = {}) {
  const r = answerOf('PROFIT_LOSS', { span: 'Q2', ...asked });
  return clean({ ...r, table: tableOf(r, [{ name: 'Profit and loss', columns: [PROFIT[0], PROFIT[1], PROFIT[2], PROFIT[5]], rows: PROFIT_ROWS.map((x) => ({ ...x, c: [x.c[0], x.c[1], x.c[2], x.c[5]] })) }], { checks: [check(PROFIT_SAYS, 'Profit', 218800, 'Change of assets less debts and equity')], ...over }), ...more });
}

// 17.26: a balance sheet whose sides differ by 50.00, and a balance that nobody told the books
export const UNKNOWN = 'The opening balance of these accounts is not known.';
export function sheetAnswer(asked = {}, over = {}) {
  const r = answerOf('BALANCE_SHEET', asked);
  const own = (key, a) => { const x = named(key); return { k: `A:${AT[key]}`, s: 1, ...x.more, c: [x.a.code ?? null, x.a.name, a] }; };
  const row = (m, k, says, a) => ({ ...(m ? { m } : {}), ...(k ? { k } : {}), s: 1, c: [null, says, a ?? null] });
  const rows = [row('H', null, 'Assets'), own('CHEQUING', 1110250), row('S', 'CASH', 'Cash and bank', 1110250), own('OWED_US', 50000), row(null, `R:${AT.HST}`, 'HST refund due', 20000), row('S', 'CURRENT', 'Other current assets', 70000), row('T', 'ASSETS', 'Assets', 1180250),
    row('H', null, 'Liabilities'), own('CARD', 5650), row('S', 'SOON', 'Current liabilities', 5650), row('S', 'DEBTS', 'Liabilities', 5650), row('H', null, 'Equity'), row(null, 'YEAR', 'Profit of the year', 1169600), row('S', 'EQUITY', 'Equity', 1169600), row('T', 'BOTH', 'Liabilities and equity', 1175250)];
  return clean({ ...r, table: tableOf(r, [{ name: 'Balance sheet', columns: [text('CRA code'), text('Account'), money('Amount', 'v')], rows }], { checks: [check('Both sides are equal.', 'Assets', 1180250, 'Liabilities and equity', 1175250), { says: UNKNOWN, ok: false, names: `${DOLLARS} <b>` }], ...over }) });
}

// 17.23: what customers owe on 30 June, with its days under each name
const BUCKETS = [money('Not due', 'b0'), money('1 to 30 days', 'b1'), money('31 to 60 days', 'b2'), money('61 to 90 days', 'b3'), money('Over 90 days', 'b4'), money('Total', 'all')];
export function agedAnswer(asked = {}, over = {}) {
  const r = answerOf('AR_AGING', { span: 'Q2', ...asked });
  const rows = [{ m: 'S', k: `P:${id(611)}`, s: 1, d: true, c: [BIRCH, null, null, null, 10000, 20000, 0, 0, 0, 30000] }, { k: 'D:41', s: 1, d: true, c: [BIRCH, 'S-101', '2026-05-30', '2026-06-29', null, 20000, null, null, null, 20000] }, { k: 'D:44', s: 1, d: true, c: [BIRCH, 'S-104', '2026-05-31', '2026-06-30', 10000, null, null, null, null, 10000] },
    { m: 'T', k: 'ALL', s: 1, c: ['Total', null, null, null, 10000, 20000, 0, 0, 0, 30000] }];
  return clean({ ...r, table: tableOf(r, [{ name: 'Aged receivables', columns: [text('Customer'), text('Number'), date('Day'), date('Due'), ...BUCKETS], rows }], { checks: [check('The total equals the balance of the account.', 'Aged receivables', 30000, 'Customers owe us')], ...over }) });
}

// an account in another currency has its balance a second time in that currency
export function balancesAnswer() {
  const r = answerOf('ACCOUNT_BALANCES');
  const cols = [text('CRA code'), text('Account'), money('At the beginning', 'open'), money('Debit', 'debit'), money('Credit', 'credit'), money('Net change', 'change'), money('At the end', 'close'), text('Currency'), money('At the end in that currency', 'foreign')];
  const own = (key, ...f) => { const x = named(key); return { k: `A:${AT[key]}`, s: 1, ...x.more, c: [x.a.code ?? null, x.a.name, ...f] }; };
  const rows = [own('CHEQUING', 0, 1000000, 200000, 800000, 800000, null, null), own('DOLLARS', 0, 854200, 164200, 690000, 690000, 'USD', 500000), { m: 'T', k: 'ALL', c: [null, 'Total', null, 1854200, 1854200, null, null, null, null] }];
  return clean({ ...r, table: tableOf(r, [{ name: 'Account balances', columns: cols, rows }], { checks: [check('Debits equal credits.', 'Debit', 1854200, 'Credit')] }) });
}

// account transactions: the opening balance, each entry with the balance after it, the sum
export const ORIGINALS = { [id(621)]: { file_id: 'synthetic_file_0621', name: 'synthetic entry of the CPA.pdf' } };
export function movesAnswer(asked = {}, over = {}) {
  const r = answerOf('GL_DETAIL', { span: 'Q2', accounts: [AT.OFFICE], ...asked });
  const cols = [date('Day'), { title: 'Number', type: 'INT' }, text('Account'), text('Description'), text('Name'), money('Debit', 'debit'), money('Credit', 'credit'), money('Balance', 'close')];
  const x = named('OFFICE');
  const of = (more, ...c) => ({ ...x.more, ...more, c });
  const k = `A:${AT.OFFICE}`;
  const rows = [of({ m: 'H', k, at: 'open', s: 1 }, null, null, OFFICE, null, null, null, null, 5000), of({ e: 412 }, '2026-04-20', 412, OFFICE, 'Synthetic paper <b>', MAPLE, 30000, null, 35000),
    of({ ref: { adjustment_id: id(622), source_id: id(621) } }, '2026-06-30', null, OFFICE, 'Synthetic entry of the CPA', null, null, 1000, 34000), of({ m: 'S', k, s: 1 }, null, null, OFFICE, null, null, 30000, 1000, 34000)];
  return clean({ ...r, table: tableOf(r, [{ name: 'Account transactions', columns: cols, rows }], { accounts: [OFFICE], entries: 2, count: 4, originals: ORIGINALS, checks: [check('The closing balances equal the trial balance.', 'Accounts that stand on the debit side', 34000, 'The same accounts in the trial balance')], ...over }) });
}

// the wages of two paydays; the employee stands with the last three digits only
export const EMPLOYEE = id(631);
export const PAY_RUN = id(632);
export function payAnswer(asked = {}, over = {}) {
  const r = answerOf('PAYROLL', { span: 'Q2', ...asked });
  const cols = [text('Item'), text('T4 box'), money('Amount', 'v')];
  const rows = (of) => [{ k: `${of}:REGULAR`, c: ['Regular pay', null, 400000] }, { m: 'S', k: `${of}:GROSS`, c: ['Gross pay', '14', 400000] }, { m: 'S', k: `${of}:TAX`, c: ['Income tax', '22', 60000] }, { k: `${of}:CPP`, c: ['CPP contributions', '16', 20000] }, { k: `${of}:EI`, c: ['EI premiums', '18', 6520] },
    { m: 'S', k: `${of}:HELD`, c: ['Deductions', null, 86520] }, { m: 'S', k: `${of}:NET`, c: ['Net pay', null, 313480] }, { k: `${of}:ECPP`, c: ['CPP contributions of the employer', '27', 20000] }, { k: `${of}:EEI`, c: ['EI premiums of the employer', '19', 9128] }, { m: 'T', k: `${of}:OWED`, c: ['Total tax liability', '80', 115648] }];
  const sheets = [{ name: 'Summary', columns: cols, rows: rows('SUM') }, { name: 'Employees', columns: cols, rows: [{ m: 'H', d: true, c: ['E001 Synthetic Person', '*** *** 286', null] }, ...rows(`E${EMPLOYEE}`), { m: 'H', c: ['All employees', null, null] }, ...rows('SUM')] }];
  return clean({ ...r, table: tableOf(r, sheets, { head: [['Payroll account number', '123456782RP0001'], ['Paydays', '2026-05-29, 2026-06-30']], notes: ['Wages count on the day they are paid. The report is the same by invoice and by payment.', 'Employer Health Tax and WSIB premiums are not in the total tax liability.'],
    checks: [check('The employees add up to the summary, line by line.', 'Gross pay', 400000, 'Sum of the employees'), check('Gross pay less benefits and deductions is the net pay.', 'Gross pay less benefits and deductions', 313480, 'Net pay')], ...over }) });
}

// ------ the files of a report (tfai_output_json)
export const madeOf = (state, over = {}) => ({ output_id: id(641), report: 'BOOK_PROFIT_LOSS', fiscal_year: 2026, year_name: '2026', period_end: '2026-12-31', version: 1, name: 'Profit and loss 2026-04-01 to 2026-06-30 by invoice v1', folder: '50-Corp-Reports/2026', state, requested_at: '2026-07-10T15:00:00Z', released: false,
  ...(state === 'WRITTEN' ? { closed_at: '2026-07-10T15:02:00Z', files: [{ format: 'PDF', file_id: 'synthetic_file_0641' }, { format: 'CSV', file_id: 'synthetic_file_0642' }] } : { files: [] }), ...over });

// ------ the entries behind a figure
export function figureAnswer(of, figure) {
  const { table, made, ...r } = of;
  return clean({ ...r, figure });
}
const ROWS = [{ day: '2026-05-20', says: 'Invoice S-102', party: BIRCH, entry_no: 418, amount: 200000 }, { day: '2026-06-01', says: 'Invoice S-103', party: 'Synthetic Cedar <b>', entry_no: 420, amount: 20000 }];
export const SALES_FIGURE = (over = {}) => ({ line: `A:${AT.SALES}`, col: 'v', when: 'NOW', sheet: 'Profit and loss', title: 'Amount', type: 'MONEY', figure: 220000, d: true, texts: ['8000', SALES], count: 2, sum: 220000, rows: ROWS, ...over });
// the change since the earlier period holds the entries of both
export const CHANGE_FIGURE = () => SALES_FIGURE({ when: 'CHANGE', title: 'Net change', figure: 120000, sum: 120000, count: 3, rows: [...ROWS, { day: '2026-03-10', says: 'Invoice S-101', party: MAPLE, entry_no: 411, was: true, amount: -100000 }] });
// every other kind of place behind a figure: the opening balance, an entry of the CPA with its paper and one without, a row of Wave, a pay run and the wages before it
export const PLACES_FIGURE = () => ({ line: `A:${AT.OWED_US}`, col: 'close', when: 'NOW', sheet: 'Account balances', title: 'At the end', type: 'MONEY', figure: 36000, d: true, names: zh('应收账款', '應收帳款'), texts: ['1060', 'Customers owe us'], count: 4, sum: 36000, originals: { ...ORIGINALS, [id(623)]: { file_id: 'synthetic_file_0623', name: 'synthetic ledger.csv' } },
  rows: [{ day: '2025-12-31', says: 'Brought forward: Customers owe us', amount: 5000 }, { day: '2026-02-01', says: 'Synthetic row of Wave', ref: { report_id: id(624), source_id: id(623), row: 7 }, amount: 30000 }, { day: '2026-06-30', says: 'Synthetic entry of the CPA', ref: { adjustment_id: id(622), source_id: id(621) }, amount: -1000 },
    { day: '2026-06-30', says: 'Synthetic second entry', ref: { adjustment_id: id(625) }, amount: 2000 }] });
export const PAY_FIGURE = () => ({ line: 'SUM:GROSS', col: 'v', when: 'NOW', sheet: 'Summary', title: 'Amount', type: 'MONEY', figure: 500000, texts: ['Gross pay', '14'], count: 2, sum: 500000,
  rows: [{ day: '2026-03-31', says: 'Figures before the payroll was kept here, until 2026-03-31', party: 'Synthetic Person', ref: { employee_id: EMPLOYEE }, amount: 100000 }, { day: '2026-05-29', says: 'Pay run 2026-05-01 to 2026-05-31', party: 'Synthetic Person', ref: { employee_id: EMPLOYEE, period_id: PAY_RUN }, amount: 400000 }] });

// ------ a year that is kept in Wave
export const WAVE = { PL: id(651), PAID: id(652), QUARTER: id(653), SOURCE: id(654) };
const OTHERS = [{ report_id: WAVE.PAID, from: '2025-01-01', to: '2025-12-31', basis: 'CASH', read_at: '2026-01-05T15:00:00Z' }, { report_id: WAVE.QUARTER, from: '2025-10-01', to: '2025-12-31', basis: 'ACCRUAL', read_at: '2026-01-05T15:00:00Z' }];
const LAST = { from: '2025-01-01', to: '2025-12-31', fiscal_year: 2025, year_from: '2025-01-01', year_to: '2025-12-31' };
export const waveAnswer = (over = {}, report = 'PROFIT_LOSS', asked = {}) => clean({ ...answerOf(report, { ...LAST, ...asked }), books: 'WAVE', wave: { state: 'READ', exact: true, columns: null, count: 4, originals: { [WAVE.SOURCE]: { file_id: 'synthetic_file_0654', name: 'synthetic profit and loss.pdf' } }, others: OTHERS,
  file: { report_id: WAVE.PL, source_id: WAVE.SOURCE, name: 'synthetic profit and loss <b>.pdf', kind: report, medium: 'PDF', from: '2025-01-01', to: '2025-12-31', basis: 'ACCRUAL', currency: 'CAD', state: 'KEPT', read_at: '2026-01-05T15:00:00Z' },
  rows: [['Synthetic Income', ''], ['Synthetic consulting', '$25,000.00'], ['Synthetic office', '($300.00)'], ['Synthetic Net Profit', '24,700.00']], ...over } });
export const waveMissing = (others = []) => clean({ ...answerOf('CASH_FLOW', LAST), books: 'WAVE', wave: { state: 'MISSING', others } });
