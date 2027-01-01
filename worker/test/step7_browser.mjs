// Writes one page to be opened in a real browser (tests/test_step7_browser.py): the pages of step 7 in windows of 1,440, 1,100, 390 and 360 pixels and in the three
// languages, and forms with their script, on which a person's steps are played: a wrong value, its correction, Save with a fault, Save without a connection, a large
// logo; the lines of an invoice are added, moved and copied, and its figures come back from an invented database; a payment is spread over the open invoices while its
// amount is typed; a bill and a transaction are divided, and a part asks for the first day of use; a journal is brought to an even sum; an account takes over the group and
// the code of the account above; the question of a report says when its days stand in the wrong order; the plan of a dividend says what is wrong with the months and the shares. What was seen stands in the element "result".
// Synthetic values only.
import { formsScript, localize } from '../src/lang.js';
import { frame, lookAsset } from '../src/look.js';
import { formScript } from '../src/form_script.js';
import { tradeHtml } from '../src/trade_view.js';
import { saleFile, saleHtml, salePreview } from '../src/sale_view.js';
import { accountHtml, settleHtml, settleLive } from '../src/settle_view.js';
import { billHtml, billLive } from '../src/bill_view.js';
import { entryHtml, entryLive } from '../src/entry_view.js';
import { accountsHtml, accountsLive } from '../src/accounts_view.js';
import { compareHtml } from '../src/compare_view.js';
import { changeHtml } from '../src/change_view.js';
import { periodHtml } from '../src/payroll_view.js';
import { codesHtml, entriesHtml } from '../src/cpa_papers_view.js';
import { bookkeepingHtml } from '../src/bookkeeping_view.js';
import { reportHtml } from '../src/report_view.js';
import { packHtml } from '../src/pack_view.js';
import { dividendHtml } from '../src/dividend_view.js';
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

const LONG = 'Synthetic Company With A Very Long Name That Goes On For Quite A While Incorporated';
const records = (k) => Array.from({ length: 9 }, (_, i) => recordOf(k, { id: id(i + 1), no: i + 1, name: i === 2 ? LONG : `${VALUES[k].name} ${i + 1}` }));
const trade = (kind, k, open, over = {}) => (lang) => tradeHtml({ trade: listAnswer(k, records(k)), ...(open === undefined ? {} : { record: formAnswer(k, open || undefined, over) }) }, 'c', CID, { kind, ...(open ? { id: open.id } : open === null ? { fresh: true } : {}) }, { lang }).body;
// quotes, invoices and recurring invoices: the lists, a new one, a draft, and one that has its number
const papers = (kind, states) => Array.from({ length: 9 }, (_, i) => sold.rowOf(kind, { id: id(i + 5), no: i + 1, customer: i === 2 ? LONG : `Synthetic Birch ${i + 1}`, total: `${i + 1},152.55`, ...(states[i] ? { state: states[i] } : {}), ...(i === 1 ? { number: undefined, state: 'DRAFT' } : {}) }));
const LISTS = { invoices: ['INVOICE', papers('INVOICE', ['OVERDUE', '', 'ISSUED', 'CREDITED'])], quotes: ['QUOTE', papers('QUOTE', ['ACCEPTED', '', 'EXPIRED', 'CONVERTED'])], plans: ['PLAN', papers('PLAN', ['PAUSED', '', 'ENDED'])] };
const sale = (kind, record, q = {}) => (lang) => saleHtml({ sale: sold.listAnswer(...LISTS[kind]), ...(record ? { record } : {}) }, 'c', CID, { kind, ...q }, { lang }).body;
// payments, credits, refunds, write-offs, the bank lines that wait and the statement of account
const KINDS = ['PAYMENT', 'CREDIT_USE', 'REFUND', 'WRITE_OFF'];
const PAYMENTS = Array.from({ length: 9 }, (_, i) => paid.rowOf(KINDS[i % 4], { id: id(i + 80), no: i + 1, ...(i === 4 ? { customer: LONG } : {}), ...(i === 8 ? { state: 'VOID' } : {}) }));
const pays = (q, got) => (lang) => settleHtml(got, 'c', CID, q, { lang }).body;
const pay = (fresh, over = {}) => pays({ fresh }, { record: paid.formAnswer({ payment: 'PAYMENT', credit: 'CREDIT_USE', refund: 'REFUND', writeoff: 'WRITE_OFF' }[fresh], over) });
// bills of suppliers, what is to be paid, the papers that wait, and the payments made
const bill = (q, got) => (lang) => billHtml(got, 'c', CID, q, { lang }).body;
const BILLS = Array.from({ length: 9 }, (_, i) => due.rowOf(['PAPER', 'HAND', 'CREDIT'][i % 3], { id: id(i + 401), no: i + 1, ...(i === 4 ? { customer: LONG } : {}), ...(i === 6 ? { state: 'PAID', open: '0.00' } : {}), ...(i === 7 ? { state: 'VOID', missing: false } : {}) }));
const bills = { bills: due.listAnswer(BILLS) };
const OFFICE = { n: 1, account: id(51), account_name: due.OFFICE, amount: '200.00', money: '200.00' };
const TWO = { left: '0.00', lines: [{ ...OFFICE, amount: '50.00', money: '50.00' }, { n: 2, amount: '150.00' }] };
const USED = { state: 'WAIT', why: 'ASSET', left: '0.00', lines: [TWO.lines[0], { n: 2, account: id(53), account_name: due.COMPUTERS, amount: '150.00', money: '150.00', asks: { category: 'COMPUTER', class: '50', needs_class: true } }] };
const OVER = { ask: 'DIFFERENCE', proposed: false, invoices: [paid.OPEN[0], { ...paid.OPEN[1], share: '215.00' }], values: { ...paid.FIELDS.PAYMENT, note: 'Synthetic other' }, figures: { currency: 'CAD', amount: '600.00', share_currency: 'CAD', over: '15.00' } };
// all transactions, one of them, a bank line that waits, one change for many, and the forms of those that a person enters
const book = (q, got) => (lang) => entryHtml(got, 'c', CID, q, { lang }).body;
const ENTRIES = { entries: done.listAnswer([...done.ALL, 'VOID'].map((k) => done.rowOf(k, k === 'IN' ? { party: LONG } : {}))) };
const write = (fresh, kind, over = {}) => book(fresh === 'line' ? { line: done.LINE.SHOP } : { fresh }, { record: done.formAnswer(kind, over) });
const chart = (q, got) => (lang) => accountsHtml(got, 'c', CID, q, { lang }).body;
const CHART = { accounts: kept.listAnswer([...kept.ALL.map((k) => kept.rowOf(k)), kept.rowOf('INK', { id: id(67), name: LONG })]) };
const OTHER = { field: 'code', rule: 'F-508', says: '1002 is an asset code. The group is Costs.' };
const MANY = { open_count: 240, old_count: 2, waits_count: 240, confirmed_count: 9, stopped: 2, waits: kept.comparedOf('CARD').waits, opening: { day: '2026-01-01', statement_minor: 1, books_minor: 2, difference_minor: 1 } };
const agreed = (rows, over) => (lang) => compareHtml(kept.compareAnswer(rows, over), CID, { lang }).body;
// the year-end entries after a change and with everything that can be missing, a pay run with its entry, and the entries of the CPA in own books
const ended = (plan, over, stage) => (lang) => compareHtml(ends.yearAnswer(plan, over, stage), CID, { csrf: 'c', lang }).body;
const SET = ends.planOf([{ ...ends.BOOKED[0], label: LONG, state: 'CHANGED' }, ...ends.BOOKED.slice(1), ends.GONE], { ...ends.PRESSED, carried: ends.CARRIED });
const OWN = { own: true, entries: [{ ...ends.ENTRIES[0], description: LONG }], chart: [...ends.CHART, { id: id(67), account: LONG, name: '' }], gate: [] };
const AREA = { at: `/app/c/${CID}`, head: '', y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' }, client: false, open: true, closed: false };
const banked = (files) => (lang) => bookkeepingHtml(kept.linesAnswer(files), 'c', CID, { line: '', statement: '', account: '', month: '', all: false, question: false }, { y: { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' }, lang }).body;
// the change to own books: nothing has begun, every check has something to say, everything in order, the two lists that a person corrects, a new company, and the books are open
const change = (r, q = {}) => (lang) => changeHtml(r, CID, q, { csrf: 'c', lang, years: over.YEARS }).body;
const CHECKED = { ...over.STOPPED, rows: over.STOPPED.rows.map((x) => (x.key === '5200' ? { ...x, name: LONG, title: LONG } : x)), banks: over.WHYS, cpa: over.STOPPED.cpa.map((x, i) => (i === 1 ? { ...x, text: LONG } : x)) };
const WRONG = over.listOf(over.ABROAD.map((x, i) => (i === 1 ? { ...x, party: LONG } : x)), 565000, { missing: 1, faults: [{ field: 'rows_1_due', rule: 'F-511', says: 'The due date is before the day of the invoice.' }, { field: 'rows_3_cad', rule: 'F-511', says: 'Both amounts have a minus, or none of them.' }] });
// the 15 reports: the list, one with a comparison and its files, one with a failed check, one with many columns, the entries of an account, a question with a fault, the entries behind a figure, a year on Wave, the files
const report = (r, q = {}, more = {}, outputs = undefined) => (lang) => reportHtml({ report: r, outputs }, q, { csrf: 'c', cid: CID, lang, years: told.YEARS, y: told.YEARS[1], ...more }).body;
const longer = (r, name, ...more) => ({ ...r, ...more[0], table: { ...r.table, company: LONG, sheets: r.table.sheets.map((x) => ({ ...x, rows: x.rows.map((l) => ({ ...l, c: l.c.map((v) => (v === name ? LONG : v)) })) })) } });
const MADE = ['REQUESTED', 'WRITTEN', 'WRITTEN'].map((state, i) => told.madeOf(state, { output_id: id(i + 641), name: `${['Profit and loss', 'Purchases by supplier', 'Balance sheet'][i]} 2026-04-01 to 2026-06-30 by invoice v1` }));
// the nine internal reports with their charts: each one with a long name where it has names; a year of twelve months; a draft of the comment, a released one, one whose figures changed, a refused one and the files
const pack = (part, over = {}, more = {}) => (lang) => packHtml(named(inside.packAnswer(part, over)), { inside: true, of: part }, { csrf: 'c', cid: CID, lang, client: false, store: false, company: LONG, ...more }).body;
const named = (r) => ({ ...r, report: { ...r.report, sheets: r.report.sheets.map((x) => ({ ...x, rows: x.rows.map((l) => ({ ...l, c: l.c.map((v) => ([done.MAPLE, inside.PAPER, inside.OWES, 'Synthetic insurance'].includes(v) ? LONG : v)) })) })) } });
const TWELVE = { sheets: [{ ...inside.packAnswer('MONTHS').report.sheets[0], rows: Array.from({ length: 12 }, (_, i) => ({ c: [`2026-${String(i + 1).padStart(2, '0')}`, 1234567890 - i * 1e7, 987654321 + i * 1e7, 246913569 - i * 2e7], l: [null, null, null, null] })) }] };
const REFUSED = { form: 'comment', values: { sentences_1: [inside.SAYS[0]], sentences_2: ['Synthetic costs of 999.00.'] }, faults: [{ field: 'sentences_2', rule: 'F-521', says: 'The number 999.00 is in no figure of this part.' }] };
// the dividends: the count with every note, a plan that was refused, nothing possible, the list, a proposal of the AI, an accepted plan, one that waits for a look at its payment
const gives = (r, q = {}, more = {}) => (lang) => dividendHtml(r, CID, q, { csrf: 'c', lang, ...more }).body;
const WHO = [{ ...gave.PERSONS[0], name: LONG }, gave.PERSONS[1]];
const PLANNED = { form: 'plan', values: { amount: ['9,000.00'], pay_day: ['2026-07-01'], class: ['Common shares'], designation: ['NOT_ELIGIBLE'], shares_1_number: ['x'], shares_2_number: ['40'] }, faults: [['amount', 'F-514', 'At most 6,764.00 is possible today.'], ['pay_day', 'F-524', 'The day of payment cannot lie in the past.'],
  ['shares_1_number', 'F-525', 'Enter a number with at most 4 decimals.'], ['sure', 'F-526', 'Confirm that the assets could be sold for at least this value.']].map(([field, rule, says]) => ({ field, rule, says })) };
const PAID = gave.recordAnswer('PAID');
const PAGES = {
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
  'bank files': banked([...kept.REASONS.map((x) => kept.fileOf(x, { name: `${LONG}.qfx` })), kept.TAKEN, kept.REPEATED, kept.ASIDE]),
};
const attr = (t) => t.replaceAll('&', '&amp;').replaceAll('"', '&quot;');
const PAPER = {};
for (const kind of Object.keys(LISTS)) PAPER[kind] = (await saleFile(new URL(`https://app.invalid/app/x?kind=${kind}`), CID, id(5), async () => sold.shownAnswer(LISTS[kind][0]))).html;
// what the invented database answers to the form that asks for its paper (salePreview), by the keys of the lines in the form
const answer = async (kind, lang, keys, count) => {
  const form = new FormData();
  form.set('kind', kind);
  for (const k of keys) form.append('line', k);
  return (await salePreview(form, CID, { call: async () => count, lang })).html;
};
const MORE = { ...sold.FIGURES, lines: ['120.00', '50.00'], subtotal: '170.00', discount: '17.00', taxes: [{ code: 'HST_ON', short: 'HST', rate: '13', base: '153.00', tax: '19.89' }], tax: '19.89', total: '172.89' };
const answers = async (name, lang) => (name === 'plan draft' ? { first: await answer('plans', lang, ['k1', 'k2'], sold.countAnswer('PLAN')) } : {
  first: await answer('invoices', lang, ['k1', 'k2'], sold.countAnswer('INVOICE', { figures: MORE })),
  second: await answer('invoices', lang, ['k1', 'k2', 'k3', 'k4'], sold.countAnswer('INVOICE', { faults: [{ field: 'lines_4_price', rule: 'F-486', says: 'The price of this product is in USD. Enter the price in CAD.' }] })),
  refused: await answer('invoices', lang, ['k1'], { ok: false, code: 'E-COMPANY-FROZEN' }), none: '' });
// there is no server: the form that asks for its paper gets the answer that the steps have chosen
const server = async (name, lang) => `<script>window.asked = []; window.answer = 'first'; window.answers = ${JSON.stringify(await answers(name, lang)).replaceAll('<', '\\u003c')};
HTMLFormElement.prototype.submit = function () { window.asked.push(this.getAttribute('action')); document.getElementsByName(this.getAttribute('target'))[0].srcdoc = window.answers[window.answer]; };</script>`;
// the same for the form of a payment: its script asks with fetch and gets the whole form back (settleLive). "hold" keeps an answer back, "gone" is a lost connection
const spread = async (lang, over) => localize((await settleLive('payment', new FormData(), CID, 'c', { call: async () => paid.formAnswer('PAYMENT', over), lang })).html, lang);
const desk = async (lang) => `<script>window.asked = []; window.answer = 'more'; window.hold = null; window.answers = ${JSON.stringify({
  more: await spread(lang, { values: { ...paid.FIELDS.PAYMENT, amount: '650.00' }, figures: { currency: 'CAD', amount: '650.00', share_currency: 'CAD' }, invoices: [paid.OPEN[0], { ...paid.OPEN[1], share: '250.00' }] }),
  over: await spread(lang, OVER), fee: await spread(lang, { ...OVER, values: { ...OVER.values, difference: 'FEE' }, figures: { ...OVER.figures, fee: '15.00' } }) }).replaceAll('<', '\\u003c')};
window.fetch = async (path, sent) => { window.asked.push([path, String(sent.body)]); const now = window.answer; await window.hold; if (now === 'gone') throw new TypeError('no connection'); return { ok: now !== 'refused', text: async () => window.answers[now] }; };</script>`;
// the form of a bill by hand: its script gets the whole form back as well (billLive), here with what the steps below have typed and pressed
const typed = async (lang, given, over) => {
  const form = new FormData();
  for (const [k, v] of Object.entries({ new_id: id(9), supplier: id(5), day: '2026-07-01', amount: '226.00', tax: '26.00', currency: 'CAD', 'k1.account': id(51), ...given })) for (const x of [v].flat()) form.append(k, x);
  return localize((await billLive('hand', form, CID, 'c', { call: async () => due.formAnswer('HAND', over), lang })).html, lang);
};
const counter = async (lang) => `<script>window.asked = []; window.answer = 'filled'; window.answers = ${JSON.stringify({ filled: await typed(lang, { line: 'k1' }, {}), two: await typed(lang, { line: 'k1', add: '1' }, { left: '0.00', lines: [OFFICE, { n: 2 }] }),
  parts: await typed(lang, { line: ['k1', 'k2'], 'k2.account': '', 'k2.amount': '150.00' }, TWO), computer: await typed(lang, { line: ['k1', 'k2'], 'k2.account': id(53), 'k2.amount': '150.00' }, USED) }).replaceAll('<', '\\u003c')};
window.fetch = async (path, sent) => { window.asked.push([path, String(sent.body)]); return { ok: true, text: async () => window.answers[window.answer] }; };</script>`;
// the same for a transaction: it is divided, it buys a computer, the bank statement shows its amount already; and a journal whose two sides are not equal at first
const entered = async (lang, kind, given, over, answer) => {
  const form = new FormData();
  for (const [k, v] of Object.entries({ new_id: id(9), paper_on: '1', files_on: '1', ...given })) for (const x of [v].flat()) form.append(k, x);
  return localize((await entryLive(kind, form, CID, 'c', { call: async () => done.formAnswer(answer ?? kind.toUpperCase(), over), lang })).html, lang);
};
const PAPERS = { day: '2026-07-06', account: id(61), amount: '113.00', what: 'Synthetic paper', 'k1.account': id(51), 'k1.tax': '13' };
const PART = { n: 1, account: id(51), account_name: done.OFFICE, tax: '13', net: '100.00', hst: '13.00', gross: '113.00' };
const [REST, HALF] = [{ ...PART, net: '55.75', hst: '7.25', gross: '63.00' }, { n: 2, amount: '50.00', net: '50.00', gross: '50.00' }];
const LINES = { day: '2026-06-30', what: 'Synthetic correction', 'k1.account': id(51), 'k1.debit': '100.10', 'k2.account': id(52), 'k2.credit': '100.10' };
const [DEBIT, CREDIT] = [{ account: id(51), debit: '100.10' }, { account: id(52), credit: '100.10' }];
const EVEN = { debit: '100.10', credit: '100.10', difference: '0.00', higher: undefined };
const keeper = async (lang) => `<script>window.asked = []; window.answer = 'filled'; window.answers = ${JSON.stringify({ filled: await entered(lang, 'out', { ...PAPERS, line: 'k1' }, { items: [PART] }), two: await entered(lang, 'out', { ...PAPERS, line: 'k1', add: '1' }, { items: [PART, { n: 2 }] }),
  parts: await entered(lang, 'out', { ...PAPERS, line: ['k1', 'k2'], 'k2.amount': '50.00' }, { items: [REST, HALF] }),
  computer: await entered(lang, 'out', { ...PAPERS, line: ['k1', 'k2'], 'k2.amount': '50.00', 'k2.account': id(53) }, { items: [REST, { ...HALF, account: id(53), account_name: done.COMPUTERS, asks: { category: 'COMPUTER', class: '50', needs_class: true } }] }),
  fits: await entered(lang, 'out', { ...PAPERS, line: 'k1', amount: '100.00' }, { items: [PART], fits: [{ line: done.LINE.SHOP, day: '2026-07-08', says: 'SYNTHETIC SHOP', amount: '100.00', account: done.CHEQUING }] }),
  taken: await entered(lang, 'out', { ...PAPERS, line: 'k1', take: done.LINE.SHOP }, { items: [{ ...PART, net: '88.50', hst: '11.50', gross: '100.00' }] }, 'LINE'),
  even: await entered(lang, 'journal', { ...LINES, line: ['k1', 'k2'] }, { ...EVEN, items: [DEBIT, CREDIT] }), third: await entered(lang, 'journal', { ...LINES, line: ['k1', 'k2'], add: '1' }, { ...EVEN, items: [DEBIT, CREDIT, {}] }),
  dollars: await entered(lang, 'journal', { ...LINES, line: ['k1', 'k2', 'k3'], 'k3.account': id(62) }, { ...EVEN, items: [DEBIT, CREDIT, { account: id(62) }] }) }).replaceAll('<', '\\u003c')};
window.fetch = async (path, sent) => { window.asked.push([path, String(sent.body)]); return { ok: true, text: async () => window.answers[window.answer] }; };</script>`;
// an account of the books: below another one it takes over group and code, a code of another group is refused, and a change of the code asks for its reason
const placed = async (lang, given, form, over = {}) => {
  const typed = new FormData();
  for (const [k, v] of Object.entries({ new_id: id(9), name: 'Synthetic paper', ...given })) typed.append(k, v);
  return localize((await accountsLive(typed, CID, 'c', { call: async () => (given.id ? kept.changeAnswer('INK', form, over) : kept.formAnswer(form, over)), lang })).html, lang);
};
const INK = { id: kept.ACCOUNT.INK, version_no: '2', parent: kept.ACCOUNT.OFFICE };
const BELOW = { parent: kept.ACCOUNT.OFFICE, group: 'EXPENSE', code: '8810' };
const planner = async (lang) => `<script>window.asked = []; window.answer = 'below'; window.answers = ${JSON.stringify({ below: await placed(lang, { parent: BELOW.parent }, BELOW), other: await placed(lang, { parent: BELOW.parent, code: '1002' }, { ...BELOW, code: '1002' }, { faults: [OTHER] }),
  asks: await placed(lang, { ...INK, code: '8910' }, { ...BELOW, code: '8910' }, { asks: true, faults: [{ field: 'reason', rule: 'F-507', says: 'Enter the reason, at least 3 characters.' }] }) }).replaceAll('<', '\\u003c')};
window.fetch = async (path, sent) => { window.asked.push([path, String(sent.body)]); return { ok: true, text: async () => window.answers[window.answer] }; };</script>`;
const css = await lookAsset('/app/assets/look.css').text();
async function whole(name, lang, width, live) {
  const sales = !live ? '' : ['invoice draft', 'plan draft'].includes(name) ? await server(name, lang) : name === 'payment new' ? await desk(lang) : name === 'bill empty' ? await counter(lang) : ['transaction empty', 'journal new'].includes(name) ? await keeper(lang) : name.startsWith('account ') ? await planner(lang) : '';
  const page = localize(frame('Synthetic page', PAGES[name](lang), { csrf: 'c', lang, view: 'invoices', part: 'INCOME', here: '/app/', look: '1', company: { id: CID, name: 'CO-A Synthetic', code: 'COA' } }), lang)
    .replace(/<link rel="stylesheet"[^>]*>/, () => `<style>${css}${width < 700 ? 'html{scrollbar-width:none}' : ''}</style>`)
    .replace(/<script[^>]*src="([^"]*)"[^>]*><\/script>/g, (_, src) => (!live ? '' : src.endsWith('/form.js') ? `<script type="module">${formScript()}</script>` : /\/zht?\.js$/.test(src) ? `<script type="module">${formsScript(lang)}</script>` : ''))
    .replace(/(<iframe title="[^"]*") src="[^"]*paper\/[^"?]*\?kind=([a-z]+)[^"]*"/g, (_, x, kind) => `${x} srcdoc="${attr(PAPER[kind])}"`).replace('</head>', () => `${sales}</head>`)
    .replaceAll('/app/assets/icon-192.png', 'data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==');
  return { name, lang, width, live, page };
}
const windows = [];
for (const name of Object.keys(PAGES)) for (const lang of ['en', 'zh', 'zht']) for (const width of [1440, 1100, 390, 360]) if (lang !== 'zht' || width === 390) windows.push(await whole(name, lang, width, false));
for (const [name, lang, width] of [['customer new', 'en', 1100], ['customer new', 'zh', 1100], ['product open', 'en', 390], ['look', 'en', 1100], ['invoice draft', 'en', 1440], ['invoice draft', 'zh', 1440], ['plan draft', 'en', 390], ['payment new', 'en', 1100], ['payment new', 'zh', 390], ['bill empty', 'en', 1100], ['bill empty', 'zh', 390],
  ['transaction empty', 'en', 1100], ['transaction empty', 'zh', 390], ['journal new', 'en', 390], ['account new', 'en', 1100], ['account new', 'zh', 390], ['account below', 'en', 390],
  ['report of a period', 'en', 1100], ['report of a period', 'zh', 390], ['dividends', 'en', 1100], ['dividends', 'zh', 390]]) windows.push(await whole(name, lang, width, true));

// what one window shows without any step of a person
function measure(f) {
  const doc = f.contentDocument;
  const root = doc.documentElement;
  const shown = (x) => x.checkVisibility();  // false also for what stands in a part that is shut
  const sideways = root.scrollWidth - root.clientWidth;
  const over = sideways > 0 ? [...doc.body.querySelectorAll('*')].filter((x) => x.getBoundingClientRect().right > root.clientWidth + 1).slice(0, 8).map((x) => `${x.tagName}.${x.className?.baseVal ?? x.className} ${Math.round(x.getBoundingClientRect().right)}`) : [];
  const size = (x) => parseFloat(f.contentWindow.getComputedStyle(x).fontSize);
  const small = [...doc.querySelectorAll('.record :is(.field,.share) :is(input,select,textarea)')].filter((x) => shown(x) && size(x) < 16).map((x) => x.name);
  const list = doc.querySelector('.split>.list');
  const record = doc.querySelector('.split>.record');
  const save = [...doc.querySelectorAll('.record .save button')].find(shown);
  const form = save?.closest('form').getBoundingClientRect();
  if (form?.top > f.contentWindow.innerHeight / 2) f.contentWindow.scrollBy({ top: form.top - 100, behavior: 'instant' });  // the account of a customer stands above the form: the button belongs to the form in view
  const at = save?.getBoundingClientRect();
  const bar = [...doc.querySelectorAll('.tabs')].find(shown)?.getBoundingClientRect();
  const [write, aside] = [':is(.sale,.settle)>.write', ':is(.sale,.settle)>.beside'].map((x) => doc.querySelector(x)?.getBoundingClientRect());
  // two fields that lie over one another
  const boxes = [...doc.querySelectorAll('.record .field')].filter(shown).map((x) => [x.querySelector('label,b')?.textContent, x.getBoundingClientRect()]);
  const twice = boxes.flatMap(([a, r], i) => boxes.slice(i + 1).filter(([, s]) => r.left < s.right - 1 && s.left < r.right - 1 && r.top < s.bottom - 1 && s.top < r.bottom - 1).map(([b]) => `${a} / ${b}`));
  // the charts of a page: how many marks the axis below has, the ones that lie over one another or leave the chart, and the groups or lines that are drawn
  const charts = [...doc.querySelectorAll('.chart')].filter(shown).map((x) => {
    const box = x.getBoundingClientRect();
    const draw = x.querySelector('.draw');
    const marks = [...x.querySelectorAll('.draw text')].filter(shown).map((t) => [t.textContent, t.getBoundingClientRect()]);
    const near = marks.flatMap(([a, r], i) => marks.slice(i + 1).filter(([, s]) => Math.abs(r.top - s.top) < 2 && r.left < s.right + 2 && s.left < r.right + 2).map(([b]) => `${a} / ${b}`));
    const out = [...x.querySelectorAll('text,.bars svg,.who,.sum')].filter(shown).map((t) => [t.textContent, t.getBoundingClientRect()]).filter(([, r]) => r.left < box.left || r.right > box.right + 1).map(([t]) => t);
    return { title: x.querySelector('figcaption b').textContent, marks: marks.length, near, out, drawn: draw ? x.querySelectorAll('.hit').length : x.querySelectorAll('.bars li').length, wide: Math.round((draw ?? x.querySelector('.bars li svg')).getBoundingClientRect().width) };
  });
  return { name: f.dataset.name, lang: f.dataset.lang, width: Number(f.width), sideways, over, small, twice, charts, beside: list && record ? { list: shown(list), left: list.getBoundingClientRect().right <= record.getBoundingClientRect().left } : null,
    paper: write && aside ? { beside: write.right <= aside.left, below: write.bottom <= aside.top } : null, save: at ? { top: at.top, bottom: at.bottom, wide: at.width, bar: bar?.top ?? null } : null };
}
// the steps of a person in the forms with their script
async function play(frames) {
  // the browser runs on a clock of its own that leaps over idle time; pictures are read beside it, so the page keeps busy until they are there
  const soon = () => new Promise((go) => { let x = 0; for (let i = 0; i < 3e6; i += 1) x += Math.sqrt(i); setTimeout(() => go(x), 10); });
  const wait = async (p) => { let r; p.then((v) => { r = { v }; }, (no) => { r = { no }; }); for (let i = 0; i < 400 && !r; i += 1) await soon(); if (!r || r.no) throw r?.no ?? new Error('too slow'); return r.v; };
  const out = {};
  const tools = (f) => {
    const [win, doc] = [f.contentWindow, f.contentDocument];
    const el = (n) => doc.getElementById(`t-${n}`);
    const form = doc.querySelector('form[data-form]');
    const sent = [];
    win.addEventListener('submit', (ev) => { sent.push(!ev.defaultPrevented); ev.preventDefault(); });  // the last to hear of it: the page never leaves
    return { win, doc, el, form, sent, msg: (n) => el(n).closest('.field').querySelector('.msg')?.textContent ?? '', bad: (n) => el(n).closest('.field').classList.contains('bad') && el(n).getAttribute('aria-invalid') === 'true',
      put: (n, v, ...events) => { el(n).value = v; for (const k of events) el(n).dispatchEvent(new win.Event(k, { bubbles: true })); }, press: () => { form.requestSubmit(form.querySelector('.save button')); return sent.at(-1); } };
  };
  const [c, z, p, l, s, h, r, m, n, b, y, g, w, j, added, other, below, q, v, d, e] = frames.map(tools);
  c.put('email', 'name@', 'input'); out.while_typing = c.msg('email');
  c.put('email', 'name@', 'change'); out.after = [c.msg('email'), c.bad('email')];
  c.put('email', 'name@company.ca', 'input'); out.corrected = [c.msg('email'), c.el('email').closest('.field').classList.contains('bad')];
  c.put('bill_postal', 'M5V', 'change'); out.postal = c.msg('bill_postal');
  c.put('bill_country', 'US', 'change'); out.postal_us = c.msg('bill_postal');
  out.no_name = [c.press(), c.msg('name'), c.doc.activeElement.name];
  c.put('name', 'Synthetic Birch', 'input');
  c.put('contacts_2_phone', '12', 'input');
  const shut = c.el('contacts_2_phone').closest('details');
  shut.open = false;
  out.shut = [c.press(), shut.open, c.doc.activeElement.name];
  c.put('contacts_2_phone', '416 555 0100', 'input');
  Object.defineProperty(c.win.navigator, 'onLine', { value: false, configurable: true });
  out.offline = [c.press(), c.doc.querySelector('[data-offline]').hidden, c.el('name').value];
  Object.defineProperty(c.win.navigator, 'onLine', { value: true, configurable: true });
  out.right = [c.press(), c.doc.querySelector('[data-offline]').hidden];
  z.put('email', 'name@', 'change'); await soon(); out.chinese = z.msg('email');
  p.put('price', '1.23456', 'change'); out.price = p.msg('price');
  p.put('price', '', 'change'); out.no_price = [p.msg('price'), p.press()];
  p.put('price', '1,250.50', 'input', 'change'); out.price_right = [p.msg('price'), p.press()];
  l.put('colour', '#ffff00', 'input', 'change'); out.colour = l.msg('colour');
  // a picture of 3,000 by 1,500 pixels that is no plain area, so that it is larger than 0.5 MB
  const logo = l.doc.getElementById('logo');
  const say = () => logo.closest('.field').querySelector('.msg')?.textContent ?? '';
  const choose = async (file) => {
    const list = new l.win.DataTransfer();
    list.items.add(file);
    logo.files = list.files;
    logo.dispatchEvent(new l.win.Event('change', { bubbles: true }));
    for (let i = 0; i < 400; i += 1) { await soon(); if (!logo.form.querySelector('button').disabled) break; }
    const now = logo.files[0];
    if (!now) return { says: say() };
    const size = await wait(l.win.createImageBitmap(now));
    return { says: say(), type: now.type, bytes: now.size, width: size.width, height: size.height };
  };
  const canvas = l.doc.createElement('canvas');
  canvas.width = 3000; canvas.height = 1500;
  const pen = canvas.getContext('2d');
  for (let i = 0; i < 9000; i += 1) { pen.fillStyle = `rgb(${(i * 73) % 256},${(i * 151) % 256},${(i * 211) % 256})`; pen.fillRect((i * 37) % 3000, (i * 91) % 1500, 60, 40); }
  const large = await wait(new Promise((go) => { canvas.toBlob(go, 'image/png'); }));
  out.large = { before: large.size, ...(await choose(new l.win.File([large], 'large.png', { type: 'image/png' }))) };
  canvas.width = 300; canvas.height = 100;
  const small = await wait(new Promise((go) => { canvas.toBlob(go, 'image/png'); }));
  out.small = { before: small.size, ...(await choose(new l.win.File([small], 'small.png', { type: 'image/png' }))) };
  out.no_picture = await choose(new l.win.File(['synthetic'], 'x.gif', { type: 'image/gif' }));
  out.broken = await choose(new l.win.File(['synthetic'], 'x.png', { type: 'image/png' }));

  // the form of an invoice: its figures and its paper come from the server while the person types, and its lines are added, moved, copied and taken away
  const until = async (is) => { for (let i = 0; i < 400; i += 1) { if (is()) return true; await soon(); } return false; };
  const one = (x, sel) => x.doc.querySelector(sel);
  const says = (x, sel) => one(x, sel)?.textContent ?? null;
  const texts = (x, sel) => [...x.doc.querySelectorAll(sel)].map((y) => y.textContent);
  const values = (name) => new s.win.FormData(s.form).getAll(name).join('|');
  const line = (k) => Object.fromEntries(['product', 'description', 'quantity', 'unit', 'price', 'taxes', 'account'].map((n) => [n, values(`${k}.${n}`).replaceAll('\r\n', '\n')]));
  const press = (k, what) => one(s, `[data-line="${k}"] [data-line-do="${what}"]`).click();
  const start = () => [one(s, '[data-saved]').disabled, one(s, '[data-unsaved]').hidden];
  const holder = one(s, '[data-paper]');
  const sale = { ready: start(), tools: texts(s, '[data-line="k1"] [data-line-do]').length && [...s.doc.querySelectorAll('[data-line="k1"] [data-line-do]')].every((b) => !b.hidden) };
  out.sale = sale;
  s.put('k1.quantity', '1.5', 'input', 'change');
  sale.typed = start();
  sale.counted = [await until(() => says(s, '[data-total]') === 'CAD 172.89'), says(s, '[data-tax]'), says(s, '[data-amount="k1"]'), texts(s, '[data-sums]>*'), s.win.asked.at(-1), s.form.getAttribute('action'), s.form.hasAttribute('target')];
  sale.paper = [holder.querySelectorAll('iframe').length, holder.querySelector('iframe').contentDocument.body.textContent.includes('Syn-Y26-0001'), holder.clientHeight > 300, Math.abs(holder.querySelector('iframe').getBoundingClientRect().width - holder.clientWidth) < 2];
  s.win.answer = 'second';
  s.el('add_product').value = s.el('add_product').options[1].value; one(s, 'button[name="add"]').click();
  sale.added = [values('line'), line('k3'), says(s, '[data-line="k3"] [data-name]'), s.doc.activeElement.name, s.el('add_product').value];
  s.el('add_product').value = s.el('add_product').options[2].value; one(s, 'button[name="add"]').click();
  sale.abroad = [line('k4').price, await until(() => s.msg('k4.price') !== ''), s.msg('k4.price')];
  s.put('k4.price', '-5', 'input', 'change');
  sale.below = [s.press(), s.msg('k4.price'), s.doc.activeElement.name];
  s.put('k4.price', '55.50', 'input', 'change');
  press('k4', 'up'); sale.up = values('line');
  press('k3', 'copy'); sale.copied = [values('line'), JSON.stringify(line('k5')) === JSON.stringify(line('k3')), s.doc.activeElement.name];
  press('k4', 'drop'); sale.dropped = [values('line'), s.doc.activeElement.name];
  s.el('k2.taxes').value = '';
  s.put('customer', s.el('customer').options[2].value, 'input', 'change');
  sale.buyer = [line('k1').taxes, line('k2').taxes, line('k2').account === s.el('customer').selectedOptions[0].dataset.account];
  sale.saved = s.press();
  s.win.answer = 'none';
  s.put('title', 'Synthetic other', 'input', 'change');
  sale.away = [await until(() => !one(s, '[data-away]').hidden), says(s, '[data-away]'), s.el('title').value, holder.querySelectorAll('iframe:not(.next)').length];
  s.win.answer = 'refused';
  s.put('title', 'Synthetic third', 'input', 'change');
  sale.refused = [await until(() => says(s, '[data-away]').includes(':')), says(s, '[data-away]')];
  s.win.answer = 'first';
  s.put('title', 'Synthetic fourth', 'input', 'change');
  sale.back = await until(() => one(s, '[data-away]').hidden);
  h.put('k1.quantity', '2', 'input', 'change');
  await until(() => says(h, '[data-total]') === 'CAD 172.89');
  h.put('k1.quantity', '0', 'change'); await soon();
  sale.chinese = [texts(h, '[data-sums]>dt'), h.msg('k1.quantity')];
  sale.days = [await until(() => !one(r, '[data-days-box]').hidden), says(r, '[data-days]')];
  sale.end = ['NEVER', 'DAY', 'COUNT'].map((v) => { r.put('end_kind', v, 'change'); return ['end_day', 'end_count'].map((k) => !r.el(k).closest('.field').hidden); });

  // the form of a payment: the open invoices and the figures follow what is typed, and the cursor stays where the person is
  const some = async () => { for (let i = 0; i < 40; i += 1) await soon(); };
  const pay = {};
  out.pay = pay;
  const parts = (x) => [...x.doc.querySelectorAll('.share input')];
  const shares = () => parts(m).map((x) => x.value).join('|');
  const wrote = (x, v, ...events) => { x.value = v; for (const k of events) x.dispatchEvent(new m.win.Event(k, { bubbles: true })); };
  const heard = (x) => x.closest('.share').querySelector('.msg')?.textContent ?? '';
  pay.ready = [m.form.parentElement.classList.contains('live'), one(m, '[data-count]').checkVisibility(), shares(), m.win.asked.length];
  const amount = m.el('amount');
  amount.focus();
  m.put('amount', '650.00', 'input', 'change');
  pay.more = [await until(() => shares() === '400.00|250.00'), m.el('amount') === amount && m.doc.activeElement === amount, amount.value, texts(m, '.beside .sums>*'), one(m, '.beside').hasAttribute('aria-busy')];
  const asked = new m.win.URLSearchParams(m.win.asked[0][1]);
  pay.asked = [m.win.asked[0][0], ...['live', 'amount', 'was_customer', 'csrf'].map((k) => asked.get(k)), m.win.asked.length];
  m.put('note', 'Synthetic other', 'input', 'change'); await some();
  pay.quiet = m.win.asked.length;
  m.win.answer = 'over';
  const second = parts(m)[1];
  second.focus();
  wrote(second, '215.00', 'input', 'change');
  pay.over = [await until(() => one(m, '#difference') !== null), says(m, '#difference b'), m.el('note').value, shares(), m.doc.activeElement === second && second === parts(m)[1]];
  m.win.answer = 'fee';
  one(m, '#difference input[value="FEE"]').click();
  pay.fee = [await until(() => texts(m, '.beside .sums>dt').includes('Bank fee')), one(m, '#difference input[value="FEE"]').checked, texts(m, '.beside .sums>dd').at(-1)];
  // an answer to what was typed before is not taken while the person goes on typing
  let go;
  m.win.hold = new Promise((y) => { go = y; });
  m.win.answer = 'more';
  const before = m.win.asked.length;
  m.put('amount', '650.00', 'input', 'change');
  pay.held = [await until(() => m.win.asked.length > before), one(m, '.beside').getAttribute('aria-busy')];
  m.put('note', 'Synthetic third', 'input');
  go(); await some();
  pay.late = [shares(), m.el('note').value, m.win.asked.length - before];
  m.win.hold = null;
  m.put('note', 'Synthetic third', 'change');
  pay.after = [await until(() => shares() === '400.00|250.00'), m.win.asked.length - before];
  // without an answer the form stays as it is
  pay.stays = [];
  for (const how of ['refused', 'gone']) {
    m.win.answer = how;
    const at = m.win.asked.length;
    m.put('amount', '1.00', 'input', 'change');
    const came = await until(() => m.win.asked.length > at);
    await some();
    pay.stays.push([came, m.el('amount').value, shares(), one(m, '.beside').hasAttribute('aria-busy')]);
  }
  wrote(parts(m)[0], 'ten', 'input', 'change');
  pay.share = [heard(parts(m)[0]), m.press(), m.doc.activeElement === parts(m)[0]];
  wrote(parts(m)[0], '10', 'input');
  pay.share_right = [heard(parts(m)[0]), parts(m)[0].closest('.share').classList.contains('bad')];
  pay.nothing = ['0.00', ''].map((v) => { m.put('amount', v, 'input', 'change'); return [m.press(), m.msg('amount'), m.doc.activeElement.name]; });
  m.put('amount', '10.00', 'input', 'change');
  pay.right = [m.press(), m.msg('amount')];
  n.win.answer = 'over';
  n.put('amount', '600.00', 'input', 'change');
  await until(() => one(n, '#difference') !== null);
  n.win.answer = 'gone';
  n.put('amount', '0', 'change'); await some();
  pay.chinese = [says(n, '#difference h3'), n.msg('amount'), ...texts(n, '#difference label')];

  // the form of a bill by hand: its figures follow, it is divided into lines, and a line on an account of things that are used for years asks for the first day of use
  const own = {};
  out.bill = own;
  const lines = () => [...b.form.querySelectorAll('fieldset.line')].map((x) => x.id);
  const now = () => b.doc.activeElement.name;
  const button = (name) => b.form.querySelector(`button[data-live][name="${name}"]`);
  own.empty = [b.press(), b.msg('supplier'), now(), lines(), b.win.asked.length];
  b.put('supplier', b.el('supplier').options[1].value, 'input'); b.put('day', '2026-07-01', 'input'); b.put('tax', '26.00', 'input'); b.put('amount', '0', 'input', 'change');
  own.nothing = [b.press(), b.msg('amount'), now()];
  b.put('amount', '226.00', 'input', 'change');
  own.filled = [await until(() => texts(b, '.beside .sums>dd').includes('CAD 226.00')), b.el('k1.account').value === b.el('k1.account').options[1].value, b.msg('supplier'), b.win.asked.at(-1)[0], b.press()];
  b.win.answer = 'two';
  button('add').click();
  own.two = [await until(() => lines().length === 2), lines(), now(), new b.win.URLSearchParams(b.win.asked.at(-1)[1]).get('add')];
  b.win.answer = 'parts';
  b.put('k2.amount', 'ten', 'change');
  own.part = b.msg('k2.amount');
  b.put('k2.amount', '150.00', 'input', 'change');
  own.parts = [await until(() => texts(b, '.beside .sums>dd').includes('CAD 50.00')), b.el('k1.amount').placeholder, b.press(), b.msg('k2.account'), now()];
  b.win.answer = 'computer';
  b.el('k2.account').focus();
  b.put('k2.account', b.el('k2.account').options[3].value, 'input', 'change');
  own.computer = [await until(() => one(b, '#asset-k2') !== null), now(), b.el('k2.class').value, b.press(), b.msg('k2.in_service'), now()];
  b.put('k2.class', 'x', 'input'); b.put('k2.in_service', '2026-07-01', 'input');
  own.class = [b.press(), b.msg('k2.class'), now()];
  b.put('k2.class', '50', 'input'); own.right = b.press();
  b.win.answer = 'filled';
  b.form.querySelector('button[name="drop"][value="k2"]').click();
  own.dropped = [await until(() => lines().length === 1), lines(), one(b, '#asset-k2') === null, new b.win.URLSearchParams(b.win.asked.at(-1)[1]).get('drop')];
  y.win.answer = 'none';
  y.press(); y.put('tax', 'ten', 'change'); await soon();
  own.chinese = [y.msg('supplier'), y.msg('tax')];

  // money out by hand: its figures follow, it is divided into two parts, one part buys a computer, and a bank line that shows the amount is taken
  const out_ = {};
  out.entry = out_;
  const rows = (x) => [...x.form.querySelectorAll('fieldset.line')].map((v) => v.id);
  const at = (x) => x.doc.activeElement.name;
  const sums = (x) => texts(x, '.beside .sums>dd');
  const live = (x, name, value = '') => x.form.querySelector(`button[data-live][name="${name}"]${value && `[value="${value}"]`}`);
  const told = (x, name) => new x.win.URLSearchParams(x.win.asked.at(-1)[1]).get(name);
  out_.empty = [g.press(), g.msg('account'), at(g), rows(g), g.win.asked.length];
  g.put('day', '2026-07-06', 'input'); g.put('account', g.el('account').options[1].value, 'input'); g.put('k1.account', g.el('k1.account').options[1].value, 'input'); g.put('k1.tax', '13', 'input'); g.put('amount', '0', 'input', 'change');
  out_.nothing = [g.press(), g.msg('amount'), at(g)];
  g.put('amount', '113.00', 'input', 'change');
  out_.filled = [await until(() => sums(g).includes('CAD 113.00')), sums(g), g.msg('account'), g.win.asked.at(-1)[0], g.press()];
  const heard_ = g.win.asked.length;
  g.put('what', 'Synthetic paper', 'input', 'change'); await some();
  out_.quiet = g.win.asked.length - heard_;
  g.win.answer = 'two';
  live(g, 'add').click();
  out_.two = [await until(() => rows(g).length === 2), at(g), told(g, 'add'), g.el('what').value];
  g.win.answer = 'parts';
  g.put('k2.amount', 'ten', 'change');
  out_.part = g.msg('k2.amount');
  g.put('k2.amount', '50.00', 'input', 'change');
  out_.parts = [await until(() => sums(g).includes('CAD 55.75')), g.el('k1.amount').placeholder, g.press(), g.msg('k2.account'), at(g)];
  g.win.answer = 'computer';
  g.el('k2.account').focus();
  g.put('k2.account', g.el('k2.account').options[3].value, 'input', 'change');
  out_.computer = [await until(() => one(g, '#asset-k2') !== null), at(g), g.el('k2.class').value, g.press(), g.msg('k2.in_service'), at(g)];
  g.put('k2.in_service', '2026-07-06', 'input'); out_.right = g.press();
  g.win.answer = 'filled';
  live(g, 'drop', 'k2').click();
  out_.dropped = [await until(() => rows(g).length === 1), told(g, 'drop'), one(g, '#asset-k2') === null, g.form.querySelector('[name="k1.amount"]') === null];
  g.win.answer = 'fits';
  g.put('amount', '100.00', 'input', 'change');
  out_.fits = await until(() => one(g, '#entry-same') !== null);
  const bank = live(g, 'take').value;
  g.win.answer = 'taken';
  live(g, 'take').click();
  out_.taken = [await until(() => one(g, '#from-bank') !== null), told(g, 'take') === bank, new g.win.FormData(g.form).get('bank') === bank, ['day', 'account', 'amount'].map((k) => g.el(k) === null), one(g, '#entry-same') === null, g.el('what').value, g.press()];
  w.win.answer = 'none';
  w.press(); w.put('k1.tax', '13', 'input'); await soon();
  out_.chinese = [w.msg('account'), w.msg('amount'), w.msg('k1.account')];
  // a journal: its two sides are counted while the person types, a line comes, and an account in dollars asks for the amount in dollars
  const day = {};
  out.journal = day;
  day.first = [sums(j), one(j, 'button[name="drop"]') === null];
  j.win.answer = 'even';
  j.put('k2.credit', '100.10', 'input', 'change');
  day.even = [await until(() => sums(j).at(-1) === 'CAD 0.00'), sums(j), j.win.asked.at(-1)[0], j.press()];
  j.win.answer = 'third';
  live(j, 'add').click();
  day.third = [await until(() => rows(j).length === 3), at(j), j.form.querySelectorAll('button[name="drop"]').length, j.press(), j.msg('k3.account')];
  j.win.answer = 'dollars';
  j.put('k3.account', [...j.el('k3.account').options].find((x) => x.text.includes('USD')).value, 'input', 'change');
  day.dollars = [await until(() => one(j, '#foreign-k3').open), j.el('k3.currency').value];
  // an account of the books: the group goes when an account above is chosen, whose code stands in the empty field; the figure beside it follows
  const book = {};
  out.account = book;
  book.empty = [added.press(), added.msg('name'), added.msg('group'), at(added), added.win.asked.length];
  added.put('name', 'Synthetic paper', 'input', 'change');
  added.el('parent').focus();
  added.put('parent', [...added.el('parent').options].find((x) => x.text.startsWith('8810')).value, 'input', 'change');
  book.below = [await until(() => added.el('group') === null), added.el('code').placeholder, added.el('code').value, sums(added), at(added), added.el('name').value, added.win.asked.length, added.win.asked.at(-1)?.[0], told(added, 'live'), added.press()];
  added.put('code', '88', 'change');
  book.short = [added.msg('code'), added.press(), at(added)];
  added.win.answer = 'other';
  added.put('code', '1002', 'input', 'change');
  book.other = [await until(() => added.msg('code').startsWith('1002')), added.msg('code'), told(added, 'code')];
  below.win.answer = 'asks';
  below.put('code', '8910', 'input', 'change');
  book.asks = [await until(() => below.el('reason') !== null), told(below, 'version_no'), below.press(), below.msg('reason'), at(below)];
  below.put('reason', 'Synthetic reason', 'input');
  book.right = [below.press(), new below.win.FormData(below.form).get('version_no')];
  other.press(); other.put('code', '88', 'change'); await soon();
  book.chinese = [other.msg('name'), other.msg('group'), other.msg('code')];
  // the question of a report: a day that is missing and two days in the wrong order stand beside their field. It keeps nobody on the page, other than a form in which something was entered
  const leaves = (f) => { const ev = new f.win.Event('beforeunload', { cancelable: true }); f.win.dispatchEvent(ev); return !ev.defaultPrevented; };
  const asks = {};
  out.report = asks;
  q.put('q-to', '', 'input', 'change');
  asks.none = [q.msg('q-to'), q.press(), at(q)];
  q.put('q-from', '2026-06-30', 'input', 'change'); q.put('q-to', '2026-06-01', 'input', 'change');
  asks.order = [q.msg('q-to'), q.press(), at(q)];
  q.put('q-from', '2026-05-20', 'input', 'change');
  other.put('name', 'Synthetic paper', 'input');
  asks.right = [q.msg('q-to'), leaves(q), leaves(other), q.press()];
  v.put('q-from', '2026-06-30', 'input', 'change'); v.put('q-to', '2026-06-01', 'input', 'change'); await soon();
  asks.chinese = v.msg('q-to');
  // the plan of a dividend: its months are asked for in a form above it; a number of shares that is no number, the same put right, and a day that is missing
  const plans = {};
  out.dividend = plans;
  const pressed = (f) => { const form = f.doc.querySelector('form[action$="/accept"]'); return () => { form.requestSubmit(form.querySelector('.save button')); return f.sent.at(-1); }; };
  const share = (f) => { const li = f.el('shares_1_number').closest('.share'); return [li.querySelector('.msg')?.textContent ?? '', li.classList.contains('bad')]; };
  d.put('q-months', '13', 'input', 'change');
  plans.months = d.msg('q-months');
  d.put('q-months', '6', 'input', 'change');
  plans.corrected = d.msg('q-months');
  const accept = pressed(d);
  d.put('shares_1_number', 'x', 'input', 'change');
  plans.share = [share(d), accept(), at(d)];
  d.put('shares_1_number', '0', 'input', 'change'); d.put('pay_day', '', 'input', 'change');
  plans.day = [share(d), d.msg('pay_day'), accept(), at(d)];
  d.put('pay_day', '2026-07-31', 'input', 'change');
  plans.right = [d.msg('pay_day'), accept()];
  e.put('shares_1_number', 'x', 'input', 'change'); await soon();
  [plans.chinese] = share(e);
  return out;
}
process.stdout.write(`<!doctype html><meta charset="utf-8"><pre id="result"></pre>${windows.map((w) => `<iframe width="${w.width}" height="900" data-name="${w.name}" data-lang="${w.lang}"${w.live ? ' data-live' : ''} srcdoc="${attr(w.page)}"></iframe>`).join('')}`
  + `<script>const measure = ${measure.toString()}; const play = ${play.toString()};
addEventListener('load', async () => {
  const all = [...document.querySelectorAll('iframe')];
  const out = { windows: all.map(measure) };
  document.getElementById('result').textContent = JSON.stringify(out);
  try { out.steps = await play(all.filter((f) => f.dataset.live !== undefined)); } catch (x) { out.failed = String(x?.stack ?? x); }
  document.getElementById('result').textContent = JSON.stringify(out);
});</script>`);
