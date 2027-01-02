// Every page of step 7 as the Worker makes it from invented answers of the database: step7_browser.mjs opens them in a real browser, standard.test.mjs compares
// their buttons, fields, links and figures with the list of the standard. Synthetic values only.
import { tradeHtml } from '../src/trade_view.js';
import { saleHtml } from '../src/sale_view.js';
import { accountHtml, settleHtml } from '../src/settle_view.js';
import { billHtml } from '../src/bill_view.js';
import { entryHtml } from '../src/entry_view.js';
import { accountsHtml } from '../src/accounts_view.js';
import { compareHtml } from '../src/compare_view.js';
import { changeHtml } from '../src/change_view.js';
import { periodHtml } from '../src/payroll_view.js';
import { codesHtml, entriesHtml } from '../src/cpa_papers_view.js';
import { bookkeepingHtml } from '../src/bookkeeping_view.js';
import { reportHtml } from '../src/report_view.js';
import { packHtml } from '../src/pack_view.js';
import { dividendHtml } from '../src/dividend_view.js';
import { matchHtml, matchPanel } from '../src/match_view.js';
import { processedPage } from '../src/files_view.js';
import { outlookCard } from '../src/outlook_view.js';
import { reviewHtml } from '../src/invoice_review_view.js';
import { marksHtml } from '../src/mark_view.js';
import { decisionsHtml } from '../src/decision_view.js';
import { CID, FILE, VALUES, formAnswer, id, listAnswer, recordOf } from './trade_world.mjs';
import * as sold from './sale_world.mjs';
import * as paid from './settle_world.mjs';
import * as due from './bill_world.mjs';
import * as done from './entry_world.mjs';
import * as kept from './accounts_world.mjs';
import * as ends from './yearend_world.mjs';
import * as over from './change_world.mjs';
import * as told from './report_world.mjs';
import * as inside from './pack_world.mjs';
import * as gave from './dividend_world.mjs';
import * as press from './match_world.mjs';
import * as looked from './review_world.mjs';

const LONG = 'Synthetic Company With A Very Long Name That Goes On For Quite A While Incorporated';
const records = (k) => Array.from({ length: 9 }, (_, i) => recordOf(k, { id: id(i + 1), no: i + 1, name: i === 2 ? LONG : `${VALUES[k].name} ${i + 1}` }));
const trade = (kind, k, open, over = {}) => (lang) => tradeHtml({ trade: listAnswer(k, records(k)), ...(open === undefined ? {} : { record: formAnswer(k, open || undefined, over) }) }, 'c', CID, { kind, ...(open ? { id: open.id } : open === null ? { fresh: true } : {}) }, { lang }).body;
// quotes, invoices and recurring invoices: the lists, a new one, a draft, and one that has its number
const papers = (kind, states) => Array.from({ length: 9 }, (_, i) => sold.rowOf(kind, { id: id(i + 5), no: i + 1, customer: i === 2 ? LONG : `Synthetic Birch ${i + 1}`, total: `${i + 1},152.55`, ...(states[i] ? { state: states[i] } : {}), ...(i === 1 ? { number: undefined, state: 'DRAFT' } : {}) }));
export const LISTS = { invoices: ['INVOICE', papers('INVOICE', ['OVERDUE', '', 'ISSUED', 'CREDITED'])], quotes: ['QUOTE', papers('QUOTE', ['ACCEPTED', '', 'EXPIRED', 'CONVERTED'])], plans: ['PLAN', papers('PLAN', ['PAUSED', '', 'ENDED'])] };
export const sale = (kind, record, q = {}) => (lang) => saleHtml({ sale: sold.listAnswer(...LISTS[kind]), ...(record ? { record } : {}) }, 'c', CID, { kind, ...q }, { lang }).body;
// payments, credits, refunds, write-offs, the bank lines that wait and the statement of account
const KINDS = ['PAYMENT', 'CREDIT_USE', 'REFUND', 'WRITE_OFF'];
const PAYMENTS = Array.from({ length: 9 }, (_, i) => paid.rowOf(KINDS[i % 4], { id: id(i + 80), no: i + 1, ...(i === 4 ? { customer: LONG } : {}), ...(i === 8 ? { state: 'VOID' } : {}) }));
const pays = (q, got) => (lang) => settleHtml(got, 'c', CID, q, { lang }).body;
export const pay = (fresh, over = {}) => pays({ fresh }, { record: paid.formAnswer({ payment: 'PAYMENT', credit: 'CREDIT_USE', refund: 'REFUND', writeoff: 'WRITE_OFF' }[fresh], over) });
// bills of suppliers, what is to be paid, the papers that wait, and the payments made
export const bill = (q, got) => (lang) => billHtml(got, 'c', CID, q, { lang }).body;
const BILLS = Array.from({ length: 9 }, (_, i) => due.rowOf(['PAPER', 'HAND', 'CREDIT'][i % 3], { id: id(i + 401), no: i + 1, ...(i === 4 ? { customer: LONG } : {}), ...(i === 6 ? { state: 'PAID', open: '0.00' } : {}), ...(i === 7 ? { state: 'VOID', missing: false } : {}) }));
const bills = { bills: due.listAnswer(BILLS) };
export const OFFICE = { n: 1, account: id(51), account_name: due.OFFICE, amount: '200.00', money: '200.00' };
export const TWO = { left: '0.00', lines: [{ ...OFFICE, amount: '50.00', money: '50.00' }, { n: 2, amount: '150.00' }] };
export const USED = { state: 'WAIT', why: 'ASSET', left: '0.00', lines: [TWO.lines[0], { n: 2, account: id(53), account_name: due.COMPUTERS, amount: '150.00', money: '150.00', asks: { category: 'COMPUTER', class: '50', needs_class: true } }] };
export const OVER = { ask: 'DIFFERENCE', proposed: false, invoices: [paid.OPEN[0], { ...paid.OPEN[1], share: '215.00' }], values: { ...paid.FIELDS.PAYMENT, note: 'Synthetic other' }, figures: { currency: 'CAD', amount: '600.00', share_currency: 'CAD', over: '15.00' } };
// all transactions, one of them, a bank line that waits, one change for many, and the forms of those that a person enters
export const book = (q, got) => (lang) => entryHtml(got, 'c', CID, q, { lang }).body;
const ENTRIES = { entries: done.listAnswer([...done.ALL, 'VOID'].map((k) => done.rowOf(k, k === 'IN' ? { party: LONG } : {}))) };
export const write = (fresh, kind, over = {}) => book(fresh === 'line' ? { line: done.LINE.SHOP } : { fresh }, { record: done.formAnswer(kind, over) });
export const chart = (q, got) => (lang) => accountsHtml(got, 'c', CID, q, { lang }).body;
const CHART = { accounts: kept.listAnswer([...kept.ALL.map((k) => kept.rowOf(k)), kept.rowOf('INK', { id: id(67), name: LONG })]) };
export const OTHER = { field: 'code', rule: 'F-508', says: '1002 is an asset code. The group is Costs.' };
const MANY = { open_count: 240, old_count: 2, waits_count: 240, confirmed_count: 9, stopped: 2, waits: kept.comparedOf('CARD').waits, opening: { day: '2026-01-01', statement_minor: 1, books_minor: 2, difference_minor: 1 } };
const agreed = (rows, over) => (lang) => compareHtml(kept.compareAnswer(rows, over), CID, { lang }).body;
// the year-end entries after a change and with everything that can be missing, a pay run with its entry, and the entries of the CPA in own books
const ended = (plan, over, stage) => (lang) => compareHtml(ends.yearAnswer(plan, over, stage), CID, { csrf: 'c', lang }).body;
const SET = ends.planOf([{ ...ends.BOOKED[0], label: LONG, state: 'CHANGED' }, ...ends.BOOKED.slice(1), ends.GONE], { ...ends.PRESSED, carried: ends.CARRIED });
const OWN = { own: true, entries: [{ ...ends.ENTRIES[0], description: LONG }], chart: [...ends.CHART, { id: id(67), account: LONG, name: '' }], gate: [] };
const AREA = { at: `/app/c/${CID}`, head: '', y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' }, client: false, open: true, closed: false };
const banked = (files) => (lang) => bookkeepingHtml(kept.linesAnswer(files), 'c', CID, { line: '', statement: '', account: '', month: '', all: false, question: false }, { y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' }, lang }).body;
// the change to own books: nothing has begun, every check has something to say, everything in order, the two lists that a person corrects, a new company, and the books are open
export const change = (r, q = {}) => (lang) => changeHtml(r, CID, q, { csrf: 'c', lang, years: over.YEARS }).body;
const CHECKED = { ...over.STOPPED, rows: over.STOPPED.rows.map((x) => (x.key === '5200' ? { ...x, name: LONG, title: LONG } : x)), banks: over.WHYS, cpa: over.STOPPED.cpa.map((x, i) => (i === 1 ? { ...x, text: LONG } : x)) };
const WRONG = over.listOf(over.ABROAD.map((x, i) => (i === 1 ? { ...x, party: LONG } : x)), 565000, { missing: 1, faults: [{ field: 'rows_1_due', rule: 'F-511', says: 'The due date is before the day of the invoice.' }, { field: 'rows_3_cad', rule: 'F-511', says: 'Both amounts have a minus, or none of them.' }] });
// the 15 reports: the list, one with a comparison and its files, one with a failed check, one with many columns, the entries of an account, a question with a fault, the entries behind a figure, a year on Wave, the files
export const report = (r, q = {}, more = {}, outputs = undefined) => (lang) => reportHtml({ report: r, outputs }, q, { csrf: 'c', cid: CID, lang, years: told.YEARS, y: told.YEARS[1], ...more }).body;
const longer = (r, name, ...more) => ({ ...r, ...more[0], table: { ...r.table, company: LONG, sheets: r.table.sheets.map((x) => ({ ...x, rows: x.rows.map((l) => ({ ...l, c: l.c.map((v) => (v === name ? LONG : v)) })) })) } });
const MADE = ['REQUESTED', 'WRITTEN', 'WRITTEN'].map((state, i) => told.madeOf(state, { output_id: id(i + 641), name: `${['Profit and loss', 'Purchases by supplier', 'Balance sheet'][i]} 2026-04-01 to 2026-06-30 by invoice v1` }));
// the nine internal reports with their charts: each one with a long name where it has names; a year of twelve months; a draft of the comment, a released one, one whose figures changed, a refused one and the files
const pack = (part, over = {}, more = {}) => (lang) => packHtml(named(inside.packAnswer(part, over)), { inside: true, of: part }, { csrf: 'c', cid: CID, lang, client: false, store: false, company: LONG, ...more }).body;
const named = (r) => ({ ...r, report: { ...r.report, sheets: r.report.sheets.map((x) => ({ ...x, rows: x.rows.map((l) => ({ ...l, c: l.c.map((v) => ([done.MAPLE, inside.PAPER, inside.OWES, 'Synthetic insurance'].includes(v) ? LONG : v)) })) })) } });
const ENDS = ['01-31', '02-28', '03-31', '04-30', '05-31', '06-30', '07-31', '08-31', '09-30', '10-31', '11-30', '12-31'];
const TWELVE = { asks: Object.fromEntries(ENDS.map((d, i) => [`M${i}`, inside.days('PROFIT_LOSS', `2026-${d.slice(0, 2)}-01`, `2026-${d}`)])), sheets: [{ ...inside.packAnswer('MONTHS').report.sheets[0],
  rows: ENDS.map((d, i) => ({ c: [`2026-${d.slice(0, 2)}`, 1234567890 - i * 1e7, 987654321 + i * 1e7, 246913569 - i * 2e7], l: [null, ...['INCOME', 'COSTS', 'PROFIT'].map((k) => inside.fig(`M${i}`, k))] })) }] };
const REFUSED = { form: 'comment', values: { sentences_1: [inside.SAYS[0]], sentences_2: ['Synthetic costs of 999.00.'] }, faults: [{ field: 'sentences_2', rule: 'F-521', says: 'The number 999.00 is in no figure of this part.' }] };
// the dividends: the count with every note, a plan that was refused, nothing possible, the list, a proposal of the AI, an accepted plan, one that waits for a look at its payment
const gives = (r, q = {}, more = {}) => (lang) => dividendHtml(r, CID, q, { csrf: 'c', lang, ...more }).body;
const WHO = [{ ...gave.PERSONS[0], name: LONG }, gave.PERSONS[1]];
const PLANNED = { form: 'plan', values: { amount: ['9,000.00'], pay_day: ['2026-07-01'], class: ['Common shares'], designation: ['NOT_ELIGIBLE'], shares_1_number: ['x'], shares_2_number: ['40'] }, faults: [['amount', 'F-514', 'At most 6,764.00 is possible today.'], ['pay_day', 'F-524', 'The day of payment cannot lie in the past.'],
  ['shares_1_number', 'F-525', 'Enter a number with at most 4 decimals.'], ['sure', 'F-526', 'Confirm that the assets could be sold for at least this value.']].map(([field, rule, says]) => ({ field, rule, says })) };
const PAID = gave.recordAnswer('PAID');
// the press for the invoices of the Inbox: its panel, the list with its five groups, the purchases without an invoice, the choice of a paper and of a bank line, the earlier files;
// the mailbox of the owner; the invoices with the same question; the decisions
const MARKED = { key: press.LINE.key, date: '2025-10-02', text: LONG, amount: '56.50', currency: 'CAD', bank_account: 'Synthetic Card', account: '5100', note: 'synthetic note', marked_by: 'Synthetic CPA', marked_at: '2025-12-01T10:00:00Z' };
const YES = { ok: true, fiscal_year: 2025, locked: false, can_confirm: true };
const pressed = (r, q = {}) => (lang) => matchHtml(r, 'c', CID, q, { y: press.Y, years: [], company: LONG, lang }).body;
const RENAMED = { ok: true, view: 'RENAME', count: 2, can_rename: true, files: [1, 2].map((n) => ({ source_id: press.id(n), copy_file_id: `Synthetic-Copy-${n}`, number: `T-Y25-000${n}`, name: `T-Y25-000${n}.pdf`, new_name: `T-Y25-000${n}_$113.00.pdf` })),
  kept: [{ copy_file_id: 'Synthetic-Copy-9', name: 'synthetic three in one.pdf', numbers: ['T-Y25-0301', 'T-Y25-0302', 'T-Y25-0303'] }] };
const MAILBOX = { ok: true, state: 'CONNECTED', account: 'owner@synthetic.invalid', connected_at: '2026-12-01T15:00:00Z', used_at: '2026-12-30T15:00:00Z', companies: [{ legal_name: LONG, folder: 'Invoice COA', looked_at: '2026-12-30T15:00:00Z', saved: 12 }, { legal_name: 'CO-B Synthetic', folder: 'Invoice COB', code: 'E-MAIL-LABEL', saved: 0 }] };
const DOUBT = (n, over) => ({ source_id: press.id(n), record_id: press.id(n + 500), side: 'EXPENSE', party: n === 1 ? LONG : 'Synthetic Supply', number: `S-${n}`, issue: '2025-07-01', currency: 'CAD', total: '113.00', account: '5000', copy_file_id: `Synthetic-Copy-${n}`, fits: true, others: [], said: [], ...over });
const ASKING = { ok: true, documents: [], fiscal_year: 2025, review: { filter: 'FINDING', finding: 'SMALL_DIFFERENCE', accept: true, reason: true, groups: [{ code: 'SMALL_DIFFERENCE', count: 2, weight: 'REASON' }, { code: 'BAD_ARITHMETIC', count: 1, weight: 'HARD' }],
  list: [DOUBT(1, { said: [{ field: 'total', reason: 'Synthetic doubt' }] }), DOUBT(2, { fits: false, others: ['WRONG_YEAR'] })], more: false, accounts: [{ account: '5000', name: 'Office' }], rows: [1, 2].map((n) => ({ ...DOUBT(n), state: 'WAITING', ai: 'QUESTION', question: true })) } };
// the lines of the bank and card statements, one statement beside its original, one line with its versions; an invoice in review, those in order, the list of those that came as files
const stated = (r, q = {}) => (lang) => bookkeepingHtml(r, 'c', CID, { ...looked.NOTHING, ...q }, { y: press.Y, years: [{ ...press.Y, filed: true }], docs: looked.PAPERS, lang }).body;
const reviewed = (r, q = {}) => () => reviewHtml(r, 'c', CID, { view: 'REVIEW', ...q }, press.Y).body;
const DECISION = (n, tool, input, over) => ({ decision_id: press.id(n), decision_sha256: 'ab'.repeat(32), tool, input, preview: {}, subject: {}, subject_current: 'UNCHANGED', proposed_at: '2026-12-26T00:00:00Z', proposed_via: 'MCP', ...over });
const LENT = (n, over) => DECISION(n, 'register_set', { entries: [{ kind: 'LOAN', values: { name: LONG, principal: '98765.43' } }] }, over);
export const PAGES = {
  'customers list': trade('customers', 'CUSTOMER'), 'customer open': trade('customers', 'CUSTOMER', recordOf('CUSTOMER', { name: LONG })), 'customer new': trade('customers', 'CUSTOMER', null), 'supplier open': trade('suppliers', 'SUPPLIER', recordOf('SUPPLIER')),
  'product open': trade('products', 'PRODUCT', recordOf('PRODUCT')), 'taxes list': trade('taxes', 'TAX'), 'tax open': trade('taxes', 'TAX', recordOf('TAX')),
  look: (lang) => tradeHtml({ trade: formAnswer('LOOK', recordOf('LOOK')) }, 'c', CID, { kind: 'look' }, { lang }).body,
  'csv file': (lang) => tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: FILE } }, 'c', CID, { kind: 'customers', file: FILE.id }, { lang }).body,
  'invoices list': sale('invoices'), 'invoice new': sale('invoices', sold.formAnswer('INVOICE'), { fresh: true }), 'invoice draft': sale('invoices', sold.formAnswer('INVOICE', sold.draftOf('INVOICE', { customer: LONG })), { id: id(5), edit: true }),
  'invoice issued': sale('invoices', sold.shownAnswer('INVOICE', {}, { customer: LONG }), { id: id(5) }), 'quote open': sale('quotes', sold.shownAnswer('QUOTE'), { id: id(5) }),
  'plan draft': sale('plans', sold.formAnswer('PLAN', sold.draftOf('PLAN')), { id: id(5), edit: true }), 'plan active': sale('plans', sold.shownAnswer('PLAN'), { id: id(5) }),
  'customer account': (lang) => tradeHtml({ trade: listAnswer('CUSTOMER', records('CUSTOMER')), record: formAnswer('CUSTOMER', recordOf('CUSTOMER')), account: accountHtml(paid.customerAnswer(), CID) }, 'c', CID, { kind: 'customers', id: id(1) }, { lang }).body,
  'payments list': pays({}, { settle: paid.listAnswer(PAYMENTS, { sums: { received: '600.00', credit: '35.00', unproved: 3, lines: 2 } }) }), 'payment new': pay('payment'),
  'payment asked': pay('payment', { ...OVER, offers: [{ id: id(80), no: 1, kind: 'PAYMENT', customer: LONG, day: '2026-07-05' }], faults: [{ field: 'difference', rule: 'F-497', says: 'The shares add up to 615.00, the payment is 600.00.' }, { field: `share.${id(32)}`, rule: 'F-497', says: 'Only 200.00 is open.' }] }),
  'payment open': pays({ id: id(80) }, { settle: paid.listAnswer(PAYMENTS), record: paid.shownAnswer('PAYMENT', { customer: LONG }) }), 'refund new': pay('refund'), 'write-off new': pay('writeoff'),
  'bank lines': pays({ lines: true }, { settle: paid.linesAnswer([paid.waitOf({ offer: paid.OFFER.INVOICE }), paid.waitOf({ id: id(91), says: LONG, several: [paid.OFFER.INVOICE, paid.OFFER.PAYMENT] }), paid.waitOf({ id: id(92), incoming: false, booked: 21 })]) }),
  'statement open': pays({ statement: true, customer: id(1), as: 'open' }, { statement: paid.statementAnswer('OPEN') }), 'statement period': pays({ statement: true, customer: id(1), as: 'period' }, { statement: paid.statementAnswer('PERIOD', { currencies: ['CAD', 'USD'] }) }),
  'bills list': bill({}, bills), 'to pay': bill({ view: 'pay' }, { bills: due.payAnswer() }), 'papers waiting': bill({ view: 'waits' }, { bills: due.waitsAnswer([...due.WAITS, { ...due.WAITS[1], customer: LONG }]) }),
  'bill empty': bill({ fresh: true }, { record: due.formAnswer('EMPTY') }), 'bill by hand': bill({ fresh: true }, { record: due.formAnswer('HAND') }), 'bill with lines': bill({ source: id(201) }, { record: due.formAnswer('LINES', { customer: LONG }) }),
  'bill of a computer': bill({ source: id(201) }, { record: due.formAnswer('ASSET', { faults: [{ field: 'lines_1_in_service', rule: 'F-520', says: 'Enter the first day of use.' }] }) }), 'bill twice': bill({ source: id(201) }, { record: due.formAnswer('JOIN') }),
  'bill open': bill({ id: id(401) }, { ...bills, record: due.shownAnswer('PAPER', { id: id(401), customer: LONG }) }),
  'payments made': pays({ side: 'EXPENSE' }, { settle: paid.paidList([paid.paidOf('PAYMENT'), paid.paidOf('CREDIT_USE', { customer: LONG }), paid.paidOf('REFUND')]) }), 'payment made new': pays({ side: 'EXPENSE', fresh: 'payment' }, { record: paid.paidForm('PAYMENT') }),
  'transactions list': book({}, ENTRIES), 'transactions many': book({ many: true }, { ...ENTRIES, choices: done.formAnswer('EMPTY') }), 'transaction open': book({ id: '33' }, { ...ENTRIES, record: done.shownAnswer('OUT', { party: LONG }) }),
  'bank line open': book({ id: '31' }, { ...ENTRIES, record: done.shownAnswer('SHOP', done.WAITING) }), 'transaction empty': write('out', 'EMPTY'), 'transaction in parts': write('line', 'SPLIT'),
  'transfer new': write('move', 'CHANGED'), 'asset bought': write('asset', 'ASSET', { faults: [{ field: 'parts_1_in_service', rule: 'F-520', says: 'Enter the first day of use.' }] }), 'journal new': write('journal', 'JOURNAL'),
  'transaction changed': book({ id: '33', edit: true }, { record: done.changeAnswer('OUT', { party: LONG }) }),
  'accounts list': chart({}, CHART), 'account open': chart({ id: kept.ACCOUNT.INK }, { ...CHART, record: kept.recordAnswer('INK', { name: LONG }) }), 'account new': chart({ fresh: true }, { record: kept.formAnswer() }),
  'account below': chart({ id: kept.ACCOUNT.INK, edit: true }, { record: kept.changeAnswer('INK') }), 'account changed': chart({ id: kept.ACCOUNT.INK, edit: true }, { record: kept.changeAnswer('INK', { code: '1002' }, { asks: true, faults: [OTHER] }) }),
  'reconcile': agreed([kept.comparedOf('CHEQUING', { ...kept.TOO_MUCH, ...MANY, name: LONG }), ...['CARD', 'DOLLARS', 'LOAN', 'BROKER'].map((k) => kept.comparedOf(k))], { securities: kept.SECURITIES, clarify: 3 }),
  'year-end entries': ended(SET, { rest: { lines: 3, pay_runs: 1 } }, 'REVIEWED'), 'year-end missing': ended(ends.planOf([ends.ROWS.BANK], { stops: ends.STOPS })),
  'change start': change(over.noneAnswer({ ...over.UNDONE, undone: { ...over.UNDONE.undone, reason: LONG } })), 'change stopped': change(over.draftAnswer(CHECKED)), 'change ready': change(over.draftAnswer()),
  'change accounts': change(over.draftAnswer(CHECKED), { edit: 'accounts' }), 'change invoices': change(over.draftAnswer({ papers: { INCOME: WRONG, EXPENSE: over.listOf(over.BILLS, 113000) } }), { edit: 'income' }),
  'change new': change(over.newAnswer()), 'change taken': change(over.takenAnswer({ later: 7, later_nos: [2, 3, 4, 5, 6] })),
  'pay run booked': () => periodHtml(ends.payAnswer({ entry_no: 12 }), 'c', CID).body, 'entries of the CPA': () => entriesHtml(AREA, OWN) + codesHtml(AREA, OWN),
  'reports list': report(told.listAnswer()), 'report of a period': report(longer(told.profitAnswer(), done.SALES, { made: told.madeOf('WRITTEN') }), { report: 'PROFIT_LOSS', span: 'Q2', compare: 'BEFORE' }),
  'report that fails': report(longer(told.sheetAnswer()), { report: 'BALANCE_SHEET' }), 'report of many columns': report(longer(told.agedAnswer(), told.BIRCH), { report: 'AR_AGING', span: 'Q2' }),
  'account transactions': report(longer(told.movesAnswer(), done.MAPLE), { report: 'GL_DETAIL', span: 'Q2', accounts: [told.AT.OFFICE] }), 'report of wages': report(longer(told.payAnswer()), { report: 'PAYROLL', span: 'Q2' }),
  'report not possible': report(told.answerOf('GL_DETAIL', { span: 'DAYS', from: '2026-06-30', to: '2026-06-01' }, { faults: [{ field: 'to', rule: 'F-512', says: 'The last day is before the first.' }, { field: 'accounts', rule: 'F-512', says: 'Choose an account of the list.' }] }), { report: 'GL_DETAIL' }),
  'figure of a report': report(told.figureAnswer(told.balancesAnswer(), { ...told.PLACES_FIGURE(), names: undefined, texts: ['1060', LONG] }), { report: 'ACCOUNT_BALANCES', line: `A:${told.AT.OWED_US}`, col: 'close' }),
  'report of Wave': report(told.waveAnswer({ exact: undefined, other_basis: true }), { report: 'PROFIT_LOSS' }), 'reports made': report(undefined, { made: true }, { release: true }, { ok: true, reports: [], versions: MADE }),
  'inside YEAR': pack('YEAR', { text: inside.textOf('DRAFT'), made: inside.packMade('REQUESTED') }), 'inside MONTHS': pack('MONTHS', { report: TWELVE, text: inside.textOf('RELEASED') }), 'inside COSTS': pack('COSTS', { text: inside.textOf('DRAFT', { stale: true, refused: 2, sentences: [{ says: inside.SAYS[0], fault: 'The number 3,000.00 is in no figure of this part.' }] }) }),
  'inside CUSTOMERS': pack('CUSTOMERS', {}, { typed: REFUSED }), 'inside CASH': pack('CASH'), 'inside OPEN': pack('OPEN', { made: inside.packMade('WRITTEN', { changed: true }) }), 'inside TAX': pack('TAX'), 'inside OWNER': pack('OWNER'), 'inside ODD': pack('ODD'),
  'dividends': gives(gave.startAnswer({ limits: gave.limits({ notes: gave.NOTES }), grip: 500000, people: WHO })), 'dividends refused': gives(gave.startAnswer({ people: WHO }), {}, { typed: PLANNED }), 'dividends stopped': gives(gave.startAnswer({ limits: gave.NOTHING, people: WHO })),
  'dividends declared': gives(gave.startAnswer({ others: [{ name: LONG, declared_on: '2025-06-30', paid_on: '2025-07-15', minor: 30000 }] }), { part: 'declared' }), 'dividend offered': gives(gave.recordAnswer('OFFERED', { people: WHO }), { id: gave.PLAN }), 'dividend proposed': gives(gave.recordAnswer('PROPOSED', { people: WHO }), { id: gave.PLAN }),
  'dividend paid': gives({ ...PAID, record: { ...PAID.record, shares: PAID.record.shares.map((x) => ({ ...x, name: x.n === 1 ? LONG : x.name })) } }, { id: gave.PLAN }),
  'match panel': () => matchPanel('c', CID, 'EXPENSE', press.Y, []), 'match list': pressed(press.answer({ groups: press.answer().groups.map((g) => ({ ...g, rows: g.rows.map((x, i) => (i ? x : { ...x, party: LONG })) })) })),
  'match without invoice': pressed({ ...YES, view: 'NO_INVOICE', no_invoice: { count: 1, sums: [{ currency: 'CAD', total: '56.50' }] }, rows: [MARKED] }, { view: 'NO_INVOICE' }),
  'match a paper': pressed({ ...YES, view: 'CHOOSE', key: press.LINE.key, line: press.LINE.lines[0], accounts: [{ account: '5000', name: 'Office' }], rows: [press.row(20, { total: '56.50', asks: ['AMOUNT_ONLY'] }), press.row(21, { party: LONG, total: '60.00', asks: ['DUPLICATE'] })] }, { view: 'CHOOSE', key: press.LINE.key }),
  'match a line': pressed({ ...YES, view: 'CHOOSE', key: press.PAID.key, side: 'EXPENSE', row: press.PAID, accounts: [], rows: [press.bank(901), press.bank(902, { text: LONG })] }, { view: 'CHOOSE', key: press.PAID.key, side: 'EXPENSE' }),
  'files to rename': () => processedPage(RENAMED, 'c', CID, { view: 'RENAME' }, { y: press.Y }).body, 'mailbox': () => outlookCard(MAILBOX, { ready: true, ends: '2028-12-29' }, { csrf: 'c', cid: CID, today: '2027-01-01' }),
  'same question': () => reviewHtml(ASKING, 'c', CID, { view: 'REVIEW', filter: 'FINDING' }, press.Y).body, 'decisions': () => decisionsHtml({ ok: true, decisions: [LENT(1), LENT(2), LENT(3, { subject_current: 'CHANGED' })] }, CID, 'c').body,
  'statements to confirm': stated(looked.waiting(LONG)), 'statement beside its original': stated(looked.BESIDE, { statement: looked.STATEMENT }), 'history of a bank line': stated(looked.PAST, { line: looked.LINE }),
  'invoice in review': reviewed(looked.inHand(LONG)), 'invoices in order': reviewed(looked.inOrder(LONG), { filter: 'CLEAR' }), 'invoices from files': () => marksHtml(looked.fromFiles(LONG), { from: 0 }, CID, 'EXPENSE'),
  'bank files': banked([...kept.REASONS.map((x, i) => kept.fileOf(x, { name: `${LONG}.qfx`, source_id: id(300 + i) })), kept.TAKEN, kept.REPEATED, kept.ASIDE]),
};
