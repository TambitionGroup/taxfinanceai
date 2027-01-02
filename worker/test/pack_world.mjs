// The answers of internal_report for a synthetic company, as banking/sql/pack_run.sql gives them: for worker/test/pack.test.mjs and for the pages that a real browser opens
// (worker/test/step7_browser.mjs). The nine parts with their titles and words are read from the program itself. Synthetic values only; whole cents; the sums are worked out by hand.
import { readFileSync } from 'node:fs';
import { id } from './trade_world.mjs';
import { MAPLE } from './entry_world.mjs';
import { AT, BIRCH, CHOICES, TODAY, madeOf } from './report_world.mjs';

const clean = (x) => JSON.parse(JSON.stringify(x));
export const PACK_SQL = readFileSync(new URL('../../banking/sql/pack_run.sql', import.meta.url), 'utf8');
export const PARTS = [...PACK_SQL.matchAll(/^ {4}\((\d), '([A-Z]+)', '((?:[^']|'')+)', '((?:[^']|'')+)', '((?:[^']|'')+)'\)/gm)].map(([, n, part, ...x]) => ({ n: Number(n), part, ...Object.fromEntries(['title', 'says', 'rule'].map((k, i) => [k, x[i].replaceAll("''", "'")])) }));
export const OWES = 'Synthetic loan of the owner';
export const PAPER = 'Synthetic Paper Ltd. <b>';

// ------ the questions behind the figures: the year runs, so they name the days
export const days = (report, from, to) => ({ report, span: 'DAYS', from, to });
const YEAR = ['2026-01-01', TODAY];
const ENDS = ['01-31', '02-28', '03-31', '04-30', '05-31', '06-30', '07-10'];
const MONTHS = ENDS.map((d, n) => [`2026-${d.slice(0, 2)}-01`, `2026-${d}`, n]);
export const fig = (a, k, w, c = 'v') => ({ a, k, c, ...(w ? { w } : {}) });
const text = (title, d) => ({ title, type: 'TEXT', ...(d ? { d } : {}) });
const date = (title) => ({ title, type: 'DATE' });
const int = (title) => ({ title, type: 'INT' });
const money = (title) => ({ title, type: 'MONEY' });
const percent = (title) => ({ title, type: 'DECIMAL' });
const named = (key) => { const a = CHOICES.find((x) => x.id === AT[key]); return { code: a.code ?? null, name: a.name, more: { d: true, ...(a.names ? { n: a.names } : {}) } }; };
const check = (says, one, a, other, b = a) => ({ says, ok: a === b, one, a, other, b });
export const THEN = '2025-01-01 to 2025-07-10';

// ------ 1. the year on one page: 3,000.00 less 1,000.00 is 2,000.00; 1,200.00 less 1,300.00 is a loss of 100.00
const year = () => {
  const row = (m, says, a, b, ask, k) => ({ ...(m ? { m } : {}), c: [says, a, b, a - b], l: [null, fig(ask, k), fig(ask, k, 'THEN'), fig(ask, k, 'CHANGE')] });
  return { lead: { says: 'Profit before income tax', type: 'MONEY', value: 200000 }, asks: { P: { ...days('PROFIT_LOSS', ...YEAR), compare: 'YEAR' }, B: { ...days('BALANCE_SHEET', ...YEAR), compare: 'YEAR' } },
    checks: [check('Both sides of the balance sheet are equal.', 'Assets', 842000, 'Liabilities and equity')],
    sheets: [{ name: 'The year on one page', columns: [text('Figure'), money('Amount'), money(THEN), money('Net change')], rows: [row('', 'Income', 300000, 120000, 'P', 'INCOME'), row('', 'Costs', 100000, 130000, 'P', 'COSTS'),
      row('S', 'Profit before income tax', 200000, -10000, 'P', 'PROFIT'), row('', 'Cash and bank at the end', 542000, 400000, 'B', 'CASH'), { c: ['Tax to set aside', 30000, 0, 30000], l: [null, { t: 'TAX' }, null, null] }] }] };
};

// ------ 2. the months: 400 − 100, 0 − 150, 600 − 150, 1,000 − 100, 500 − 300, 500 − 180, 0 − 20
const INCOME = [40000, 0, 60000, 100000, 50000, 50000, 0];
const COSTS = [10000, 15000, 15000, 10000, 30000, 18000, 2000];
const PROFIT = [30000, -15000, 45000, 90000, 20000, 32000, -2000];
const months = () => ({ lead: { says: 'Month with the highest profit', type: 'MONEY', value: 90000, name: '2026-04' }, asks: { P: days('PROFIT_LOSS', ...YEAR), ...Object.fromEntries(MONTHS.map(([a, b, n]) => [`M${n}`, days('PROFIT_LOSS', a, b)])) },
  sheets: [{ name: 'Months', columns: [text('Month'), money('Income'), money('Costs'), money('Profit before income tax')],
    rows: [...MONTHS.map(([a, , n]) => ({ c: [a.slice(0, 7), INCOME[n], COSTS[n], PROFIT[n]], l: [null, ...['INCOME', 'COSTS', 'PROFIT'].map((k) => fig(`M${n}`, k))] })), { m: 'T', c: ['Total', 300000, 100000, 200000], l: [null, ...['INCOME', 'COSTS', 'PROFIT'].map((k) => fig('P', k))] }] }] });

// ------ 3. the costs: the largest change first
const costs = () => {
  const row = (key, a, b, pct) => { const x = named(key); const k = `A:${AT[key]}`; return { ...x.more, c: [x.code, x.name, a, b, a - b, pct], l: [null, null, fig('P', k), fig('P', k, 'THEN'), fig('P', k, 'CHANGE'), null] }; };
  return { lead: { says: 'Largest change', type: 'MONEY', value: -50000, name: 'Synthetic insurance', d: true }, notes: ['Income tax is not among these costs.'], asks: { P: { ...days('PROFIT_LOSS', ...YEAR), compare: 'YEAR' } },
    sheets: [{ name: 'Costs', columns: [text('CRA code'), text('Cost'), money('Amount'), money(THEN), money('Net change'), percent('Share in percent')],
      rows: [{ d: true, c: ['8690', 'Synthetic insurance', 30000, 80000, -50000, '30.0'], l: [null, null, fig('P', `A:${id(675)}`), fig('P', `A:${id(675)}`, 'THEN'), fig('P', `A:${id(675)}`, 'CHANGE'), null] }, row('OFFICE', 50000, 20000, '50.0'), row('FEE', 20000, 30000, '20.0'),
        { m: 'S', c: [null, 'Costs', 100000, 130000, -30000, '100.0'], l: [null, null, fig('P', 'COSTS'), fig('P', 'COSTS', 'THEN'), fig('P', 'COSTS', 'CHANGE'), null] }] }] };
};

// ------ 4. the customers
const customers = () => ({ lead: { says: 'Largest share of the income', type: 'DECIMAL', value: '60.0', name: MAPLE, d: true }, asks: { I: days('INCOME_BY_CUSTOMER', ...YEAR) },
  sheets: [{ name: 'Customers', columns: [text('Customer'), money('Income'), percent('Share in percent')], rows: [{ d: true, c: [MAPLE, 180000, '60.0'], l: [null, fig('I', `P:${id(612)}`), null] }, { d: true, c: [BIRCH, 90000, '30.0'], l: [null, fig('I', `P:${id(611)}`), null] },
    { c: ['Without a customer', 30000, '10.0'], l: [null, fig('I', 'NONE'), null] }, { m: 'T', c: ['Total', 300000, '100.0'], l: [null, fig('I', 'ALL'), null] }] }] });

// ------ 5. the money: 4,000.00 at the beginning and 5,420.00 today; then 13 weeks with one payment of every kind
const MOVED = [[30000, 0, 0], [-15000, 0, 0], [45000, -50000, 0], [90000, 0, 0], [20000, 0, 0], [32000, 0, -8000], [-2000, 0, 0]];
const CLOSED = [430000, 415000, 410000, 500000, 520000, 544000, 542000];
const WEEKS = ['2026-07-10 to 2026-07-16', '2026-07-17 to 2026-07-23', '2026-07-24 to 2026-07-30', '2026-07-31 to 2026-08-06', '2026-08-07 to 2026-08-13', '2026-08-14 to 2026-08-20', '2026-08-21 to 2026-08-27', '2026-08-28 to 2026-09-03', '2026-09-04 to 2026-09-10',
  '2026-09-11 to 2026-09-17', '2026-09-18 to 2026-09-24', '2026-09-25 to 2026-10-01', '2026-10-02 to 2026-10-08'];
// week, day, what, name, in, out, state, where it leads
export const AHEAD = [
  [0, '2026-07-10', 'Other taxes', 'Synthetic tax of the province', null, 2000, 'Overdue', { a: 'B', k: `A:${id(677)}`, c: 'v' }], [0, '2026-07-10', 'Owed to employees', null, null, 4000, 'Overdue', { kind: 'STAFF' }],
  [0, '2026-07-10', 'Income tax', null, null, 10000, 'Overdue', { kind: 'TAX', ref: '2025-12-31' }], [0, '2026-07-15', 'Bill', `${PAPER} PP-31`, null, 30000, 'Known', { e: 431 }],
  [1, '2026-07-17', 'Bill', `${PAPER} PP-28`, null, 6000, 'Overdue', { e: 428 }],
  [2, '2026-07-24', 'Invoice', `${MAPLE} S-121`, 113000, null, 'Overdue', { e: 421 }], [2, '2026-07-24', 'Credit card', 'Synthetic card', null, 5000, 'Estimate', { a: 'B', k: `A:${AT.CARD}`, c: 'v' }],
  [3, '2026-07-31', 'GST/HST', null, null, 11300, 'Known', { kind: 'HST', ref: '2026-06-30' }], [3, '2026-07-31', 'Wages', null, null, 420000, 'Estimate', { kind: 'WAGES', ref: id(671) }],
  [3, '2026-08-01', 'Recurring invoice', BIRCH, 20000, null, 'Estimate', { kind: 'PLAN', ref: id(672) }], [3, '2026-08-01', 'Loan payment', 'Synthetic Bank', null, 50000, 'Known', { kind: 'LOAN', ref: id(678) }],
  [4, '2026-08-10', 'Dividend', 'Synthetic Robin', null, 60000, 'Known', { kind: 'DIVIDEND', ref: id(673) }], [5, '2026-08-17', 'Payroll deductions', null, null, 90000, 'Estimate', { kind: 'REMITTANCE', ref: '2026-07-31' }],
  [6, '2026-08-25', 'Invoice', `${BIRCH} S-122`, 56500, null, 'Known', { e: 422 }], [7, '2026-09-01', 'Recurring cost', 'Synthetic telephone', null, 3200, 'Estimate', { kind: 'RECURRING' }]];
// what comes, what goes and what is left at the end of each week; 542,000 cents today
export const LEFT = [[0, 46000, 496000], [0, 6000, 490000], [113000, 5000, 598000], [20000, 481300, 136700], [0, 60000, 76700], [0, 90000, -13300], [56500, 0, 43200], [0, 3200, 40000], [0, 0, 40000], [0, 0, 40000], [0, 0, 40000], [0, 0, 40000], [0, 0, 40000]];
const MOVES_AT = [0, 1, 2, 3, 4, 5, 6, 7, 7, 7, 7, 7, 7];  // the newest week that moved the balance
const OVERDUE = 'An invoice that is overdue is taken to come in within 14 days, a bill that is overdue to be paid within 7. What nobody knows today is not in this outlook.';
const SAME = 'The cash flow counts money when it moves. It is the same by invoice and by payment.';
const byMonth = () => ({ name: 'Cash by month', columns: [text('Month'), money('Operating activities'), money('Investing activities'), money('Financing activities'), money('Net change'), money('Cash and bank at the end')],
  rows: [{ m: 'S', c: ['Cash and bank at the beginning', null, null, null, null, 400000], l: [null, null, null, null, null, fig('C', 'OPEN')] },
    ...MONTHS.map(([a, , n]) => ({ c: [a.slice(0, 7), ...MOVED[n], MOVED[n].reduce((x, y) => x + y, 0), CLOSED[n]], l: [null, ...['DAILY', 'INVEST', 'FINANCE', 'CHANGE', 'CLOSE'].map((k) => fig(`C${n}`, k))] }))] });
const cash = () => ({ lead: { says: 'Lowest balance of the next 90 days', type: 'MONEY', value: -13300, name: WEEKS[5] }, notes: [SAME, OVERDUE], checks: [check('The closing balance equals the bank and cash accounts.', 'Closing balance', 542000, 'Bank and cash accounts')],
  asks: { C: days('CASH_FLOW', ...YEAR), B: days('BALANCE_SHEET', ...YEAR), ...Object.fromEntries(MONTHS.map(([a, b, n]) => [`C${n}`, days('CASH_FLOW', a, b)])) }, counts: [90, 13],
  sheets: [byMonth(), { name: 'Next 90 days by week', columns: [text('Week'), money('In'), money('Out'), money('Balance')], rows: [{ m: 'S', c: ['Cash and bank today', null, null, 542000], l: [null, null, null, fig('B', 'CASH')] },
    ...WEEKS.map((w, n) => { const to = LEFT[n][0] || LEFT[n][1] ? { h: `w${n}` } : null; return { c: [w, ...LEFT[n]], l: [null, to, to, { h: `w${MOVES_AT[n]}` }] }; })] },
  { name: 'Next 90 days', columns: [date('Day'), text('What'), text('Name', true), money('In'), money('Out'), text('State')],
    rows: WEEKS.flatMap((w, n) => { const own = AHEAD.filter((x) => x[0] === n); return own.length ? [{ m: 'H', h: `w${n}`, c: [null, w, null, null, null, null], l: Array(6).fill(null) }, ...own.map(([, day, what, name, a, b, state, to]) => ({ c: [day, what, name, a, b, state], l: [null, null, null, a === null ? null : to, b === null ? null : to, null] }))] : []; }) }] });
const pastCash = () => ({ ...cash(), lead: { says: 'Cash and bank at the end', type: 'MONEY', value: 542000 }, notes: [SAME, 'The next 90 days stand in the report of the part of the fiscal year that is running.'], counts: [], sheets: [byMonth()] });

// ------ 6. what is open, by age
const AGES = [money('Not due'), money('1 to 30 days'), money('31 to 60 days'), money('61 to 90 days'), money('Over 90 days'), money('Total')];
const open = () => {
  const aged = (ask, name, who, rows, total) => ({ name, columns: [text(who), ...AGES], rows: [...rows.map(([k, says, ...v]) => ({ d: true, c: [says, ...v], l: [null, ...v.map((x, i) => fig(ask, k, '', i === 5 ? 'all' : `b${i}`))] })), { m: 'T', c: ['Total', ...total], l: [null, ...total.map((x, i) => fig(ask, 'ALL', '', i === 5 ? 'all' : `b${i}`))] }] });
  return { lead: { says: 'Customers owe the company', type: 'MONEY', value: 169500 }, asks: { R: { ...days('AR_AGING', ...YEAR), view: 'SHORT' }, V: { ...days('AP_AGING', ...YEAR), view: 'SHORT' } },
    checks: [check('The total equals the balance of the account.', 'Aged receivables', 169500, 'Customers owe us'), check('The total equals the balance of the account.', 'Aged payables', 36000, 'We owe suppliers')],
    sheets: [aged('R', 'Aged receivables', 'Customer', [[`P:${id(611)}`, BIRCH, 56500, 0, 0, 0, 0, 56500], [`P:${id(612)}`, MAPLE, 0, 0, 113000, 0, 0, 113000]], [56500, 0, 113000, 0, 0, 169500]),
      aged('V', 'Aged payables', 'Supplier', [[`P:${id(613)}`, PAPER, 30000, 6000, 0, 0, 0, 36000]], [30000, 6000, 0, 0, 0, 36000])] };
};

// ------ 7. the taxes: 113.00 and 233.92 less 46.92 is 300.00; 2,000.00 at 11.70 percent, counted with the whole rate
const tax = () => ({ lead: { says: 'To set aside', type: 'MONEY', value: 30000 }, notes: ['The income tax of a running year is an estimate from the profit to date. The CPA works out the tax of the return.'],
  asks: { B: days('BALANCE_SHEET', ...YEAR), 'Y2026-12-31': days('PROFIT_LOSS', ...YEAR) },
  sheets: [{ name: 'To set aside', columns: [text('Tax'), text('State'), date('Due'), money('Amount')], rows: [{ c: ['HST', 'In the books', null, 11300], l: [null, null, null, fig('B', `A:${AT.HST}`)] },
    { c: ['Income tax of the fiscal year 2026', 'Not in the books yet', '2027-03-31', 23392], l: [null, null, null, { h: 'y2026-12-31' }] }, { c: ['Income tax paid in advance', 'In the books', null, -4692], l: [null, null, null, fig('B', `R:${id(674)}`)] },
    { m: 'T', c: ['To set aside', null, null, 30000], l: [null, null, null, null] }, { n: { 'zh-Hans': '应付工资代扣款', 'zh-Hant': '應付工資代扣款' }, c: ['Payroll deductions owed', 'In favour of the company, not taken off', null, 1000], l: [null, null, null, fig('B', `R:${id(680)}`)] }] },
  { name: 'Income tax by fiscal year', columns: [text('Fiscal year'), date('Up to'), money('Profit before income tax'), percent('Rate in percent'), text('How it is counted'), money('Income tax'), money('In the books'), money('Not in the books yet'), date('Due')],
    rows: [{ h: 'y2026-12-31', c: ['2026', TODAY, 200000, '11.70', 'Estimate, small business rate', 23392, 0, 23392, '2027-03-31'], l: [null, null, fig('Y2026-12-31', 'PROFIT'), null, null, null, null, null, null] }] }] });

// ------ 8. the owners: 1,000.00 taken and 400.00 paid back
const owner = () => ({ lead: { says: 'The owners owe the company', type: 'MONEY', value: 60000 }, asks: { A: days('ACCOUNT_BALANCES', ...YEAR) }, checks: [check('Debits equal credits.', 'Debit', 1854200, 'Credit')],
  notes: ['Money that a person owes has a day to repay: one year after the end of the tax year of the advance (Income Tax Act, subsection 15(2.6)). The oldest amount counts as repaid first. The CPA confirms the order, the exceptions and what is included in income; this report concludes nothing.'],
  sheets: [{ name: 'Accounts of the owners', columns: [text('CRA code'), text('Account'), money('At the beginning'), money('Debit'), money('Credit'), money('Net change'), money('At the end')],
    rows: [{ d: true, c: ['1300', OWES, 0, 100000, 40000, 60000, 60000], l: [null, null, ...['open', 'debit', 'credit', 'change', 'close'].map((c) => fig('A', `A:${id(681)}`, '', c))] }] },
  { name: 'Movements', columns: [date('Day'), int('Number'), text('Account', true), text('Description', true), text('Name', true), money('Debit'), money('Credit'), money('Balance')],
    rows: [{ c: ['2026-03-02', 403, OWES, 'Synthetic money taken', 'Synthetic Robin', 100000, null, 100000], l: [null, { e: 403 }, null, null, null, { e: 403 }, null, null] }, { c: ['2026-06-30', null, OWES, 'Synthetic entry of the CPA', null, null, 40000, 60000], l: [null, { a: 'A' }, null, null, null, null, { a: 'A' }, null] }] },
  { name: 'Open advances', columns: [text('Name', true), date('Advanced on'), money('Amount'), money('Open'), date('To be repaid by')], rows: [{ d: true, c: ['Synthetic Robin', '2026-03-02', 100000, 60000, '2027-12-31'], l: Array(5).fill(null) }] }] });

// ------ 9. what deserves a second look
const odd = () => ({ lead: { says: 'Entries and accounts to look at', type: 'INT', value: 4 }, asks: { A: days('ACCOUNT_BALANCES', ...YEAR) }, counts: [3, 4],
  sheets: [{ name: 'Unusual entries', columns: [text('Rule'), date('Day'), int('Number'), int('Other entry'), text('Description', true), text('Name', true), money('Amount')],
    rows: [['A journal entry of a person on a Saturday or Sunday', '2026-06-20', 412, null, 'Synthetic correction', null, 200000], ['Full thousands entered by hand, without a bank line and without an invoice or receipt', '2026-06-20', 412, null, 'Synthetic correction', null, 200000],
      ['Two entries of the same kind with the same name and the same amount within ten days', '2026-06-12', 410, 408, 'Synthetic paper', PAPER, 11300]].map((c) => ({ c, l: [null, null, { e: c[2] }, c[3] ? { e: c[3] } : null, null, null, { e: c[2] }] })) },
  { name: 'Accounts with an unusual sign', columns: [text('Rule'), text('CRA code'), text('Account', true), money('Balance')], rows: [{ ...named('FEE').more, d: undefined, c: ['The balance stands on the unusual side', '8710', named('FEE').name, -1200], l: [null, null, null, fig('A', `A:${AT.FEE}`, '', 'close')] }] }] });
const BUILD = { YEAR: year, MONTHS: months, COSTS: costs, CUSTOMERS: customers, CASH: cash, OPEN: open, TAX: tax, OWNER: owner, ODD: odd };

// ------ the sentences of a part
export const SAYS = ['The synthetic income of 3,000.00 is higher than in the year before.', 'Synthetic costs fell by 300.00 <b>.'];
export const textOf = (state, over = {}) => ({ version_no: 2, state, origin: 'AI', by: 'Synthetic Robin', at: '2026-07-10T14:00:00Z', sentences: SAYS.map((says) => ({ says })), ...over });
export const NO_TEXT = { version_no: 0, sentences: [] };

// ------ the answer: the running year up to today, or the second quarter that has ended
const SPANS = { YEAR: ['2026-01-01', TODAY, '2026-12-31', true], Q2: ['2026-04-01', '2026-06-30', '2026-06-30', false], Q3: ['2026-07-01', TODAY, '2026-09-30', true] };
export function packAnswer(part = 'YEAR', { span = 'YEAR', report = {}, text: own = NO_TEXT, ...over } = {}) {
  const [from, to, end, running] = SPANS[span];
  const { n, rule, ...k } = PARTS.find((x) => x.part === part);
  return clean({ ok: true, today: TODAY, form: { span, part, fiscal_year: 2026, year_from: '2026-01-01', year_to: '2026-12-31', from, to, end, running }, faults: [], parts: PARTS.map((x) => ({ part: x.part, title: x.title, says: x.says, ...(x.part === part && own.state ? { text: own.state } : x.part === 'COSTS' ? { text: 'RELEASED' } : {}) })),
    report: { ...k, notes: [], checks: [], asks: {}, ...BUILD[part](), ...report, seal: '0'.repeat(64), text: own }, ...over });
}
export const pastAnswer = () => { const { lead, notes, counts, sheets } = pastCash(); return packAnswer('CASH', { span: 'Q2', report: { lead, notes, counts, sheets } }); };
export const emptyAnswer = (part) => { const r = packAnswer(part); delete r.report.lead; r.report.sheets = r.report.sheets.map((s) => ({ ...s, rows: [] })); return r; };
const bare = (over) => { const { report, ...r } = packAnswer(); return { ...r, ...over }; };
export const waveStop = () => bare({ stop: 'The books of this year are kept in Wave. The internal reports need books that are kept here.' });
export const notBegun = () => bare({ faults: [{ field: 'span', rule: 'F-512', says: 'This part of the fiscal year has not begun.' }] });
export const packMade = (state, over = {}) => { const m = madeOf(state, { output_id: id(661), report: 'INTERNAL_REPORTS', name: 'Internal reports 2026-01-01 to 2026-12-31 v1', ...over }); return { ...m, files: m.files.slice(0, 1) }; };
