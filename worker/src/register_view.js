// WP-15 (FU-64 to FU-72): the Registers page of the web application. It shows register_list of one company and fiscal year: the
// open questions, one part per register with its entries, the postings on the shareholder accounts, and the reports. A new entry or
// a change opens one form; its fields are the ones K3 names for the kind. K3 decides and calculates; the page only forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, words } from './look.js';
import { data, field, get, hidden, invoiceRefusal, minor, select, text } from './invoice_view.js';
import { yearFields, yearOf } from './years.js';

const KIND = { SHAREHOLDER: 'Shareholders and related persons', DIVIDEND: 'Dividends', LOAN: 'Loans and leases', ASSET: 'Fixed assets', DEFERRAL: 'Prepaid and accrued amounts', INVESTMENT: 'Investments', SLIP: 'Slips received', CRA: 'Accounts with the CRA', PAYEE: 'Suppliers and the T4A',
  TAX_YEAR: 'Tax year: answers of the CPA', TAX_BALANCE: 'Tax balances', CCA_CLASS: 'Capital cost allowance by class', ASSOCIATE: 'Associated and related corporations', TAX_LINE: 'Lines of the filed or assessed return', RETURN: 'Returns and what became of them' };  // the last six: WP-16 (FU-73)
const ONE = { SHAREHOLDER: 'New person', DIVIDEND: 'New dividend', LOAN: 'New loan or lease', ASSET: 'New asset', DEFERRAL: 'New prepaid or accrued amount', INVESTMENT: 'New investment', SLIP: 'New slip', CRA: 'New entry of a CRA account', PAYEE: 'New answer for a supplier',
  TAX_YEAR: 'Answer for a tax year', TAX_BALANCE: 'New tax balance', CCA_CLASS: 'New amounts of a class', ASSOCIATE: 'New corporation', TAX_LINE: 'New line of a return', RETURN: 'New outcome of a return' };
const PROBLEM = {
  LOAN_LATE: 'Owed to the company, and the day to repay it has passed', LOAN_DUE: 'Owed to the company; to be repaid by the day shown', LOAN_SERIES: 'Taken again soon after a repayment: ask the CPA whether it is one series of loans',
  DEEMED_INTEREST: 'Money was owed to the company in this year: the CPA looks at the interest benefit', OPENING_UNKNOWN: 'The balance at the start is not known: enter it in the entry of this person', LEDGER_MISSING: 'No ledger export yet, so there are no postings to show',
  MOVEMENT_OPEN: 'Postings on the shareholder account without an answer', DIVIDEND_RESOLUTION: 'Dividend without a resolution', DIVIDEND_CLASS: 'Dividend without a class of shares', DIVIDEND_DESIGNATION: 'Dividend: eligible or not?',
  SLIP_FILE: 'A tax form was received, but there is no entry for it', CRA_FILE: 'A letter of the CRA without an entry', ASSET_NOT_REGISTERED: 'An asset on an invoice that is not in the register', ASSET_NO_EVIDENCE: 'Asset without a document',
  ASSET_NO_METHOD: 'Asset without a depreciation method', ACCOUNT_DIFFERS: 'The register and the ledger account differ', INVESTMENT_NO_EVIDENCE: 'Investment without a document', INVESTMENT_NO_CAD: 'Investment without its value in Canadian dollars',
  INVESTMENT_OLD_VALUE: 'The value of this investment is old', INVESTMENT_MATURES: 'This investment matures soon', INVESTMENT_MATURED: 'This investment has matured: say what became of it', INVESTMENT_ON_CASH: 'This investment is on a bank account of the ledger',
  INVESTMENT_ACCRUED: 'Interest earned and not received yet: for the CPA', INCOME_NO_SLIP: 'Income on the bank statements, but no slip', SLIP_NO_INCOME: 'A slip, but no such income on the bank statements', INCOME_DIFFERS: 'The slips and the income in the ledger differ',
  PAYEE_OPEN: 'More than $500 paid to this supplier: does it need a T4A?', CRA_DIFFERS: 'The CRA states another balance',
};
// the words of a value that a list offers; every value K3 allows has its entry (a Node test checks it)
const WORD = {
  COMPUTER: 'Computer', EQUIPMENT: 'Equipment', FURNITURE: 'Furniture', VEHICLE: 'Motor vehicle', SOFTWARE: 'Software', LEASEHOLD: 'Improvement of a rented place', OTHER: 'Other', PURCHASE: 'Bought by the company', OWNER_PAID: 'Paid by the owner', CONTRIBUTION: 'Brought in by the owner',
  RELATED_PARTY: 'From a related person or company', STRAIGHT_LINE: 'Straight line', DECLINING: 'Declining balance', NONE: 'None', SOLD: 'Sold', SCRAPPED: 'Scrapped', LOST: 'Lost', TO_OWNER: 'Taken over by the owner', PREPAID: 'Paid in advance', ACCRUED_COST: 'Cost not billed yet',
  DEFERRED_INCOME: 'Income received in advance', ACCRUED_INCOME: 'Income not billed yet', DAYS: 'By days', MONTHS: 'The same share for every month', GIC: 'GIC', TERM_DEPOSIT: 'Term deposit', SAVINGS: 'Savings account', SHARES: 'Shares', FUND: 'Fund', BOND: 'Bond', LINKED_NOTE: 'Linked note', AT_MATURITY: 'At maturity', YEARLY: 'Yearly',
  HALF_YEARLY: 'Half-yearly', MONTHLY: 'Monthly', LOAN: 'Loan', LEASE: 'Lease', CREDIT_LINE: 'Credit line', LENT: 'Money lent by the company', MONTH: 'Each month', QUARTER: 'Each quarter', YEAR: 'Each year', SHAREHOLDER: 'Shareholder', SPOUSE: 'Spouse', RELATED_PERSON: 'Related person',
  RELATED_COMPANY: 'Related company', SALARY: 'Salary', DIVIDEND: 'Dividend', LOAN_ADVANCE: 'Loan to the person', LOAN_REPAYMENT: 'Repayment by the person', EXPENSE_REIMBURSEMENT: 'Expenses paid back', EXPENSE_PAID_BY_OWNER: 'Expenses paid by the person',
  CAPITAL_CONTRIBUTION: 'Capital brought in', UNRESOLVED: 'Not answered', ELIGIBLE: 'Eligible', NOT_ELIGIBLE: 'Not eligible', OPEN: 'Not decided yet', YES: 'Yes', NO: 'No', INCOME_TAX: 'Corporate income tax', PAYROLL: 'Payroll', ASSESSMENT: 'Assessment', REASSESSMENT: 'Reassessment',
  INSTALMENT: 'Instalment', PAYMENT: 'Payment', REFUND: 'Refund', INTEREST: 'Interest', PENALTY: 'Penalty', ADJUSTMENT: 'Adjustment', BALANCE: 'Balance the CRA states', T5: 'T5', T3: 'T3', T5008: 'T5008',
  ONTARIO: 'All in Ontario', MAXIMUM: 'The largest amount', GRIP: 'GRIP, general rate income pool', LRIP: 'LRIP, low rate income pool', ERDTOH: 'Eligible refundable tax (RDTOH)', NERDTOH: 'Non-eligible refundable tax (RDTOH)', CDA: 'CDA, capital dividend account',
  NON_CAPITAL_LOSS: 'Non-capital loss', NET_CAPITAL_LOSS: 'Net capital loss', DONATIONS: 'Donations not used yet', CONFIRMED_BY_CPA: 'Confirmed by the CPA', FROM_FILED_RETURN: 'From the filed return', NOT_CONFIRMED: 'An estimate, not confirmed', FILED_RETURN: 'The filed return', CPA: 'The CPA', ESTIMATE: 'An estimate',
  GIFI: 'GIFI code', T2: 'T2', S1: 'Schedule 1', S2: 'Schedule 2', S3: 'Schedule 3', S4: 'Schedule 4', S5: 'Schedule 5', S6: 'Schedule 6', S7: 'Schedule 7', S8: 'Schedule 8', S50: 'Schedule 50', S53: 'Schedule 53', S55: 'Schedule 55', S500: 'Schedule 500', FILED: 'Filed', ASSESSED: 'Assessed',
  ASSOCIATED: 'Associated', RELATED: 'Related only', T4: 'T4', T4A: 'T4A', T4A_NR: 'T4A-NR', NR4: 'NR4', GST_HST: 'GST/HST', NOT_NEEDED: 'Not needed', PREPARED: 'Prepared', FILED_BY_CPA: 'Filed by the CPA', ACCEPTED: 'Accepted', REJECTED: 'Rejected', AMENDED: 'Amended',
};
const LABEL = {
  name: 'Name', category: 'Category', how: 'How it came to the company', acquired: 'Acquired on', cost: 'Cost', supplier: 'Supplier', currency: 'Currency', original: 'Amount in that currency', in_service: 'In use since', location: 'Location', serial: 'Serial number', account: 'Ledger account',
  tax_class: 'CCA class', method: 'Depreciation in the books', life_months: 'Months of use', rate: 'Rate, percent', residual: 'Value at the end', taken: 'Depreciation already taken', taken_day: 'Taken up to', disposed: 'Given away on', disposal: 'What became of it', proceeds: 'Proceeds', note: 'Note',
  type: 'Type', party: 'Other side', amount: 'Amount', from: 'First day', to: 'Last day', booked: 'Booked on', split: 'How it is split', institution: 'Institution', holding: 'Account or certificate, last digits only', bought: 'Bought on', quantity: 'Quantity', cost_cad: 'Cost in Canadian dollars', tax_cost: 'Tax cost',
  interest: 'Interest is paid', matures: 'Matures on', value: 'Value on the statement', value_day: 'Day of that value', sold: 'Sold or matured on', proceeds_cad: 'Proceeds in Canadian dollars', principal: 'Amount of the loan or the limit', start: 'Start date', payment: 'Regular payment', every: 'How often',
  first_payment: 'First payment', payments: 'Number of payments', balance: 'Balance on the statement', balance_day: 'Day of that balance', relation: 'Relation', percent: 'Share of the company, percent', shares: 'Shares', opening: 'Balance at the start', opening_day: 'Day of that balance',
  lead_days: 'Days of the warning', window: 'Days that make a series', key: 'Posting', class: 'What it is', declared: 'Declared on', recipient: 'Paid to', paid: 'Paid on', designation: 'Kind of dividend', t4a: 'Needs a T4A', what: 'What it is', day: 'Day', period_end: 'Year or period to',
  issuer: 'Issuer', tax_year: 'Calendar year', boxes: 'Boxes', source_id: 'Document', reason: 'Reason', entries: 'entries', item_id: 'entry', kind: 'kind', values: 'values', withdraw: 'entry',
  year_end: 'Fiscal year to', ccpc: 'Canadian-controlled private corporation all year', associated: 'Associated with another corporation', psb: 'Personal services business', establishments: 'Where the establishments are', business_limit: 'Business limit of the company', taxable_capital: 'Taxable capital of the year before',
  aaii: 'Passive income of the year before', active_income: 'Active business income', compliance: 'All returns and payments were on time', loss_applied: 'Loss of other years to use', capital_loss_applied: 'Net capital loss of other years to use', donations_claimed: 'Donations to claim', cca: 'Capital cost allowance',
  next_tax: 'Tax expected for the next year', loss_back_1: 'Loss carried back to the first year before', loss_back_2: 'Loss carried back to the second year before', loss_back_3: 'Loss carried back to the third year before', status: 'Where it comes from', origin: 'Year of the loss or donation', claim: 'Capital cost allowance claimed', basis: 'Where it comes from', form: 'Form or schedule', code: 'Line or GIFI code', number: 'Business number', limit: 'Business limit allocated to it',
  year: 'Year', state: 'Outcome', filed: 'Filed on', confirmation: 'Confirmation number',
};
// where a field of one kind is called something else
const LABEL_OF = { 'CCA_CLASS.class': 'CCA class', 'CCA_CLASS.opening': 'Undepreciated capital cost at the start', 'TAX_LINE.basis': 'Which return', 'TAX_LINE.amount': 'Amount on the return' };
export const labelOf = (kind, f) => LABEL_OF[`${kind}.${f}`] ?? LABEL[f];
const HINT = {
  'ASSET.cost': 'In Canadian dollars, without the GST/HST that is claimed back', 'ASSET.tax_class': 'For the CPA, for example 50 for computers', 'ASSET.life_months': 'For the straight line', 'ASSET.rate': 'For the declining balance', 'INVESTMENT.rate': 'Of the interest', 'LOAN.payment': 'Principal and interest together',
  'INVESTMENT.holding': 'Never the full number', 'SHAREHOLDER.account': 'Each person has an account of their own', 'SHAREHOLDER.opening': 'A plus is owed to the person, a minus to the company', 'SHAREHOLDER.lead_days': 'Empty: 90, 30, 7', 'SHAREHOLDER.window': 'Empty: 30. A loan this soon after a repayment is asked about',
  'CRA.amount': 'A balance owed by the company is a plus. The tax of an assessment is its whole amount for the year', 'CRA.period_end': 'For an assessment or reassessment', 'PAYEE.t4a': 'Yes for services, no for goods. The CPA decides in doubt', 'DEFERRAL.booked': 'The day the ledger has it', 'DEFERRAL.split': 'Empty: by days',
  'TAX_YEAR.establishments': 'Other: one of them is in another province or country', 'TAX_YEAR.business_limit': 'Needed with an associated corporation. Empty: 500,000', 'TAX_YEAR.taxable_capital': 'Of the company and its associated corporations. Empty: below 10 million',
  'TAX_YEAR.aaii': 'Of the company and its associated corporations; 0 when there was none', 'TAX_YEAR.active_income': 'Only when the CPA gives it. Empty: worked out', 'TAX_YEAR.compliance': 'Of the last twelve months, all accounts. For quarterly instalments', 'TAX_YEAR.cca': 'Empty: the largest amount, shown as a proposal',
  'TAX_YEAR.next_tax': 'For the instalments of the next year', 'TAX_YEAR.loss_back_1': 'Of the non-capital loss of this year. The return of that year is changed with it', 'TAX_BALANCE.status': 'An estimate is shown and never used', 'TAX_BALANCE.origin': 'For a loss or a donation', 'CCA_CLASS.opening': 'From Schedule 8 of the year before', 'CCA_CLASS.claim': 'Only when the CPA gives it',
  'CCA_CLASS.basis': 'An estimate is shown and never used', 'TAX_LINE.code': 'Three digits; a GIFI code has four', 'TAX_LINE.amount': 'With its sign on the return', 'ASSOCIATE.number': 'Nine digits, then RC and four digits', 'RETURN.year': 'For the T2 and the GST/HST return the year in which the fiscal year starts, for slips the calendar year', 'RETURN.year_end': 'Only for the T2 and the GST/HST return',
};
const RULE = {
  BEFORE_ACQUIRED: 'this day is before the asset was acquired', DISPOSAL_PAIR: 'the day and what became of it belong together', METHOD_NEEDS: 'the depreciation method needs this value', ABOVE_COST: 'this is more than the cost', PAIR: 'the amount and its day belong together',
  CURRENCY_PAIR: 'the currency and the amount in it belong together', END_BEFORE_START: 'this day is too early', SAME_CURRENCY: 'the amount is in Canadian dollars already and cannot have another value', PAYMENT_NEEDS: 'payment, how often and the first day belong together',
  PAYMENT_TOO_SMALL: 'this payment does not even cover the interest', ACCOUNT_USED: 'another person has this ledger account', ABOVE_100: 'the shares of all persons are more than 100 percent', PERIOD_NEEDED: 'an assessment needs the end of its year',
  REMITTANCE_ELSEWHERE: 'payroll remittances are recorded on the page Payroll', NOT_NEGATIVE: 'this amount is above zero', YEAR_NOT_ENDED: 'this calendar year has not begun yet',
  NOT_A_YEAR_END: 'the settings have no fiscal year that ends on this day', CCA_NEEDS: 'give the amount at the start or the amount claimed', ABOVE_LIMIT: 'the business limit is at most 500,000', CODE_FORM: 'a line has three digits, a GIFI code four', ALREADY_THERE: 'there is an entry for this already: change that one',
};
const CODES = { 'E-REGISTER-FIELD': 'this value is needed', 'E-INPUT': 'this entry is not right', 'E-INPUT-AMOUNT': 'this amount is not right', 'E-INPUT-TEXT': 'this text is missing or too long', 'E-NOT-FOUND': 'this is not there', NOTHING: 'choose at least one answer',
  'E-OUTPUT-REPORT': 'there is no such report', 'E-OUTPUT-YEAR': 'the settings have no such fiscal year' };
const GAP = { RESOLUTION: 'Resolution missing', CLASS: 'Class of shares missing', DESIGNATION: 'Eligible or not is open' };
const BASIS = { STATED: 'as entered', LEDGER: 'from the ledger', UNKNOWN: 'not known' };
export const REPORT = [['SHAREHOLDER_ACCOUNTS', '05 Shareholder accounts'], ['DIVIDENDS', '07 Dividends declared and paid'], ['OWNER_PAID', '06 Expenses paid by the owner'], ['LOANS', '04 Loans and leases'], ['FIXED_ASSETS', '01 Fixed asset register'], ['DEFERRALS', '02 Prepaid and accrued amounts'],
  ['INVESTMENTS', '03 Investments and slips received'], ['PARTIES', '10 Customers and suppliers'], ['RECURRING_PAYMENTS', '11 Recurring payments'], ['CRA_ACCOUNTS', '13 Accounts with the CRA'], ['RECONCILIATION_SUMMARY', '16 Bank and card reconciliation'], ['FOREIGN_CURRENCY', '18 Foreign currency'],
  ['MONTHLY_RESULTS', '19 Monthly results'], ['CASH_FORECAST', '20 Cash forecast 13 weeks']];

export function registerRefusal(r) {
  const c = r?.code === 'E-REGISTER-RULE' ? RULE[r.rule] ?? 'this entry is not right' : CODES[r?.code];
  return c ? `${c}${LABEL[r.field] ? `: ${labelOf(r.kind, r.field)}` : ''}${r.box ? ` (box ${r.box})` : ''}${r.row > 1 ? ` (line ${r.row})` : ''}` : invoiceRefusal(r);
}
// every fixed text the page chooses by a code, for the test of the Chinese page
export const registerLabels = () => [KIND, ONE, PROBLEM, WORD, LABEL, LABEL_OF, HINT, RULE, CODES, GAP, BASIS, Object.fromEntries(REPORT)].flatMap((x) => Object.values(x));
export const registerWords = () => WORD;
export const registerFields = () => LABEL;

const word = (v) => WORD[v] ?? words(v);
const money = (n, cur = 'CAD') => `${minor(n)}${cur === 'CAD' ? '' : ` ${data(cur)}`}`;  // the registers keep every amount in hundredths
const table = (heads, rows) => `<table><tr>${heads.map((h) => (h.startsWith('#') ? `<th class="num">${e(h.slice(1))}</th>` : `<th>${e(h)}</th>`)).join('')}</tr>${rows.join('')}</table>`;
const td = (x) => `<td>${x}</td>`;
const num = (n, cur) => `<td class="num">${n === undefined || n === null ? '' : money(n, cur)}</td>`;
const link = (ctx, more, label, ic = 'link') => `<a class="button quiet" href="/app/c/${ctx.id}/registers${more.replace(/^&/, '?')}#form">${icon(ic)}${e(label)}</a>`;

// ------------------------------------------------------------------------------------------------------ questions
// where a question is answered: a new entry, the entry it is about, or a part of the page
function answer(ctx, p) {
  if (p.code === 'SLIP_FILE') return link(ctx, `&new=SLIP&file=${e(p.source_id)}`, 'Enter it');
  if (p.code === 'CRA_FILE') return link(ctx, `&new=CRA&file=${e(p.source_id)}`, 'Enter it');
  if (p.code === 'ASSET_NOT_REGISTERED') return p.source_id ? link(ctx, `&new=ASSET&file=${e(p.source_id)}`, 'Enter it') : '';
  if (p.code === 'MOVEMENT_OPEN') return '<a href="#movements">Answer</a>';
  if (p.code === 'PAYEE_OPEN') return '<a href="#payees">Answer</a>';
  if (p.code === 'INCOME_NO_SLIP') return link(ctx, '&new=SLIP', 'Enter it');
  if (/^(LOAN_|DEEMED)/.test(p.code) || p.code === 'LEDGER_MISSING') return '';
  return p.item_id ? link(ctx, `&item=${e(p.item_id)}`, 'Change') : '';
}
function about(p) {
  const out = [];
  if (p.day) out.push(`<span>${e(p.day)}</span>`);
  if (p.due) out.push(`<span>to be repaid by ${e(p.due)}</span>`);
  if (p.year) out.push(`<span>calendar year ${e(p.year)}</span>`);
  if (p.n) out.push(`<span>${e(p.n)} postings</span>`);
  if (p.other !== undefined) out.push(p.code === 'INCOME_DIFFERS' ? `<span>slips</span> ${minor(p.amount)}, <span>ledger</span> ${minor(p.other)}` : p.code === 'CRA_DIFFERS' ? `<span>worked out</span> ${minor(p.amount)}, <span>CRA</span> ${minor(p.other)}` : `<span>register</span> ${minor(p.amount)}, <span>ledger</span> ${minor(p.other)}`);
  else if (p.amount !== undefined) out.push(minor(p.amount));
  return out.join(', ');
}
function questions(ctx, st) {
  const list = st.problems ?? [];
  const groups = new Map();
  for (const p of list) groups.set(p.code, [...(groups.get(p.code) ?? []), p]);
  const what = (p) => (p.code === 'CRA_DIFFERS' || !p.name ? (p.kind ? `<span>${e(word(p.kind))}</span>` : '') : data(p.name));
  const text1 = (code) => `<span>${e(PROBLEM[code] ?? words(code))}</span>`;
  const [few, many] = [[], []];
  for (const g of groups) (g[1].length > 6 ? many : few).push(g);  // a long group is one line that opens
  return `<section class="panel"><h2>Open questions</h2>${list.length ? '' : '<p>No open question.</p>'}`
    + (few.length ? table(['Question', 'What', 'Details', ''], few.flatMap(([code, all]) => all.map((p) => `<tr>${td(text1(code))}${td(what(p))}${td(about(p))}${td(answer(ctx, p))}</tr>`))) : '')
    + many.map(([code, all]) => `<details><summary>${text1(code)} (${all.length})</summary>${table(['What', 'Details', ''], all.slice(0, 200).map((p) => `<tr>${td(what(p))}${td(about(p))}${td(answer(ctx, p))}</tr>`))}</details>`).join('')
    + '<p>The registers change nothing in the ledger. They feed the reports and the working papers for the CPA.</p></section>';
}

// ------------------------------------------------------------------------------------------------------ entries
const file = (x) => (x.file ? data(x.file) : '<span>No document</span>');
// a closed year shows its entries as they stood when it was closed; one that was changed since is changed in the present year only
// R-274: units and average cost of securities come from the confirmed lines of the investment accounts; an entry by hand for the same units is counted once
const change = (ctx, x) => td(x.counted ? `<span>Counted from the bank lines</span> <a href="/app/c/${ctx.id}/reconcile#securities">Securities</a>` : x.absorbed ? `<span>Counted with the bank lines</span> ${link(ctx, `&item=${e(x.item_id)}`, 'Change', 'save')}` : x.later ? '<span>Changed after the year was closed</span>' : link(ctx, `&item=${e(x.item_id)}`, 'Change', 'save'));
const v = (x) => x.values;
const VIEW = {
  SHAREHOLDER: [['Name', 'Relation', 'Ledger account', '#Share, percent', '#Balance', ''], (ctx, x) => `${td(data(v(x).name))}${td(`<span>${e(word(v(x).relation))}</span>`)}${td(data(v(x).account))}<td class="num">${e(v(x).percent ?? '')}</td>${num(x.worked?.basis === 'UNKNOWN' ? null : x.worked?.balance)}`],
  DIVIDEND: [['Paid to', 'Declared on', 'Paid on', '#Amount', 'State', ''], (ctx, x) => `${td(data(v(x).recipient))}${td(e(v(x).declared))}${td(e(v(x).paid ?? ''))}${num(v(x).amount)}${td((x.worked?.gaps ?? []).map((g) => `<span>${e(GAP[g] ?? words(g))}</span>`).join(', ') || '<span>Complete</span>')}`],
  LOAN: [['Other side', 'Type', 'Start date', '#Amount', '#Balance now', ''], (ctx, x) => `${td(data(v(x).party))}${td(`<span>${e(word(v(x).type))}</span>`)}${td(e(v(x).start))}${num(v(x).principal, v(x).currency)}${num(x.worked?.balance, v(x).currency)}`],
  ASSET: [['Name', 'Category', 'Acquired on', '#Cost', '#Depreciation of the year', '#Book value at the end', 'Document', ''], (ctx, x) => `${td(data(v(x).name))}${td(`<span>${e(word(v(x).category))}</span>${v(x).disposed ? `, <span>${e(word(v(x).disposal))}</span> ${e(v(x).disposed)}` : ''}`)}${td(e(v(x).acquired))}${num(v(x).cost)}${num(x.worked?.taken_year)}${num(x.worked?.book_close)}${td(file(x))}`],
  DEFERRAL: [['Other side', 'Type', 'First day', 'Last day', '#Amount', '#Of this year', '#Later than this year', ''], (ctx, x) => `${td(data(v(x).party))}${td(`<span>${e(word(v(x).type))}</span>`)}${td(e(v(x).from))}${td(e(v(x).to))}${num(v(x).amount)}${num(x.worked?.year)}${num(x.worked?.later)}`],
  INVESTMENT: [['Name', 'Type', 'Bought on', 'Matures or sold on', '#Cost', '#Interest not received', 'Document', ''], (ctx, x) => `${td(data(x.name))}${td(`<span>${e(word(v(x).type))}</span>`)}${td(e(v(x).bought))}${td(e(v(x).sold ?? v(x).matures ?? ''))}${num(v(x).cost, v(x).currency)}${num(x.worked?.amount, v(x).currency)}${td(file(x))}`],
  SLIP: [['Slip', 'Issuer', 'Calendar year', 'Boxes', 'Document', ''], (ctx, x) => `${td(e(word(v(x).type)))}${td(data(v(x).issuer))}${td(e(v(x).tax_year))}${td(data(Object.entries(v(x).boxes).map(([b, n]) => `${b}: ${typeof n === 'number' ? minor(n) : n}`).join('; ')))}${td(file(x))}`],
  CRA: [['Account', 'What it is', 'Day', '#Amount', 'Document', ''], (ctx, x) => `${td(`<span>${e(word(v(x).account))}</span>`)}${td(`<span>${e(word(v(x).what))}</span>${v(x).period_end ? ` <span>to ${e(v(x).period_end)}</span>` : ''}`)}${td(e(v(x).day))}${num(v(x).amount)}${td(file(x))}`],
  PAYEE: [['Supplier', 'Needs a T4A', ''], (ctx, x) => `${td(data(v(x).name))}${td(`<span>${e(word(v(x).t4a))}</span>`)}`],
  TAX_YEAR: [['Fiscal year to', 'Answers', ''], (ctx, x) => `${td(e(v(x).year_end))}${td(Object.entries(v(x)).filter(([k]) => !['year_end', 'note'].includes(k)).map(([k, y]) => `<span>${e(labelOf('TAX_YEAR', k))}</span>: ${typeof y === 'number' ? minor(y) : `<span>${e(word(y))}</span>`}`).join('<br>'))}`],
  TAX_BALANCE: [['Type', 'Day', '#Amount', 'Where it comes from', 'Document', ''], (ctx, x) => `${td(`<span>${e(word(v(x).type))}</span>${v(x).origin ? ` ${e(v(x).origin)}` : ''}`)}${td(e(v(x).day))}${num(v(x).amount)}${td(`<span>${e(word(v(x).status))}</span>`)}${td(file(x))}`],
  CCA_CLASS: [['CCA class', 'Fiscal year to', '#At the start', '#Claimed', 'Where it comes from', ''], (ctx, x) => `${td(e(v(x).class))}${td(e(v(x).year_end))}${num(v(x).opening)}${num(v(x).claim)}${td(`<span>${e(word(v(x).basis))}</span>`)}`],
  ASSOCIATE: [['Name', 'Relation', 'Business number', '#Business limit allocated to it', ''], (ctx, x) => `${td(data(v(x).name))}${td(`<span>${e(word(v(x).relation))}</span>`)}${td(data(v(x).number ?? ''))}${num(v(x).limit)}`],
  TAX_LINE: [['Fiscal year to', 'Which return', 'Form or schedule', 'Line or GIFI code', '#Amount', ''], (ctx, x) => `${td(e(v(x).year_end))}${td(`<span>${e(word(v(x).basis))}</span>`)}${td(`<span>${e(word(v(x).form))}</span>`)}${td(e(v(x).code))}${num(v(x).amount)}`],
  RETURN: [['Return', 'Year', 'Outcome', 'Filed on', 'Document', ''], (ctx, x) => `${td(`<span>${e(word(v(x).type))}</span>`)}${td(e(v(x).year))}${td(`<span>${e(word(v(x).state))}</span>`)}${td(e(v(x).filed ?? ''))}${td(file(x))}`],
};
const options = (list, value, empty = '') => `${empty ? `<option value="">${e(empty)}</option>` : ''}${list.map((k) => `<option value="${e(k)}"${k === value ? ' selected' : ''}>${e(word(k))}</option>`).join('')}`;

function movementsHtml(ctx, st) {
  const list = st.movements ?? [];
  if (!list.length) return '';
  const open = list.filter((m) => m.class === 'UNRESOLVED').slice(0, 100);
  const classes = (st.fields.MOVEMENT.find((f) => f.field === 'class').spec.split(':')[1]).split(',').filter((k) => k !== 'UNRESOLVED');
  const known = list.filter((m) => m.class !== 'UNRESOLVED');
  return `<h3 id="movements">Postings on the accounts of these persons</h3><p>A plus is owed to the person, a minus to the company. The proposal comes from the words of the posting only.</p>`
    + (open.length ? ctx.form('movements', table(['Date', 'Who', 'Posting', '#Amount', '#Balance', 'What it is'], open.map((m) => `<tr>${td(e(m.day))}${td(data(m.name))}${td(data(m.text))}${num(m.amount)}${num(m.balance)}<td>${hidden('key', m.key)}<select name="class" aria-label="What it is">`
      + `${options(classes, m.hint, 'Not answered')}</select></td></tr>`)), 'Save these answers') : '<p>Every posting of the year has its answer.</p>')
    + (known.length ? `<details><summary>Answered postings (${known.length})</summary>${table(['Date', 'Who', 'Posting', '#Amount', '#Balance', 'What it is'], known.map((m) => `<tr>${td(e(m.day))}${td(data(m.name))}${td(data(m.text))}${num(m.amount)}${num(m.balance)}${td(`<span>${e(word(m.class))}</span>`)}</tr>`))}`
      + `${ctx.form('movements', `<div class="fields">${select('key', 'Posting', known.map((m) => `<option translate="no" value="${e(m.key)}">${e(`${m.day} ${m.name}: ${m.text}`)}</option>`).join(''))}${select('class', 'What it is', options(classes, ''))}</div>`, 'Change this answer', 'save', true)}</details>` : '');
}
function owedHtml(x) {
  const w = x.worked ?? {};
  return `<p><strong translate="no">${e(v(x).name)}</strong>: <span>balance at the start</span> ${w.basis === 'UNKNOWN' ? '' : `${minor(w.opening)} `}(<span>${e(BASIS[w.basis] ?? words(w.basis))}</span>)</p>`
    + ((w.owed ?? []).length ? table(['Taken on', '#Amount', '#Still open', 'To be repaid by', 'Repaid on'], w.owed.map((l) => `<tr>${td(e(l.advanced))}${num(l.amount)}${num(l.open)}${td(e(l.due))}${td(e(l.repaid ?? ''))}</tr>`)) : '');
}
function payeesHtml(ctx, st) {
  const open = [...new Map((st.problems ?? []).filter((p) => p.code === 'PAYEE_OPEN').map((p) => [p.name, p])).values()].slice(0, 100);
  return open.length ? `<h3 id="payees">Suppliers without an answer</h3><p>Fees for services of more than $500 in a calendar year are reported on a T4A, without the GST/HST. Goods are not.</p>${ctx.form('payees', table(['Supplier', 'Calendar year', '#Paid without GST/HST', 'Needs a T4A'],
    open.map((p) => `<tr>${td(data(p.name))}${td(e(p.year))}${num(p.amount)}<td>${hidden('name', p.name)}<select name="t4a" aria-label="Needs a T4A">${options(['YES', 'NO'], '', 'Not answered')}</select></td></tr>`)), 'Save these answers')}` : '';
}
function parts(ctx, st) {
  return Object.keys(KIND).map((kind) => {
    const list = st.entries.filter((x) => x.kind === kind);
    const [heads, row] = VIEW[kind];
    return `<h2 id="${kind.toLowerCase()}">${e(KIND[kind])}</h2>${list.length ? table(heads, list.map((x) => `<tr>${row(ctx, x)}${change(ctx, x)}</tr>`)) : '<p>No entry.</p>'}`
      + (kind === 'SHAREHOLDER' ? list.map(owedHtml).join('') + movementsHtml(ctx, st) : kind === 'PAYEE' ? payeesHtml(ctx, st) : '')
      + `<p>${kind === 'SLIP' ? ['T5', 'T3', 'T5008', 'OTHER'].map((t) => link(ctx, `&new=SLIP&type=${t}`, `${ONE.SLIP}: ${word(t)}`, 'play')).join(' ') : link(ctx, `&new=${kind}`, ONE[kind], 'play')}</p>`;
  }).join('');
}
function reportsHtml(ctx) {
  return `<h2 id="reports">Reports</h2><p>Each one is written to 50-Corp-Reports in the company folder in Google Drive, as PDF and Excel. An unchanged report is not written again.</p>${ctx.form('report', `<div class="fields">${select('report', 'Report', `<option value="ALL">All of them</option>${REPORT.map(([k, t]) => `<option value="${k}">${e(t)}</option>`).join('')}`)}</div>`, 'Prepare it', 'play')}`;
}

// ------------------------------------------------------------------------------------------------------ the form of one entry
const plain = (n) => (typeof n === 'number' ? `${n < 0 ? '-' : ''}${Math.floor(Math.abs(n) / 100)}.${String(Math.abs(n) % 100).padStart(2, '0')}` : String(n ?? ''));
// a value as K3 keeps it, as the field shows it
const shown = (spec, x) => (x === undefined ? '' : spec.startsWith('MONEY') ? plain(x) : Array.isArray(x) ? x.join(', ') : String(x));
const day = (name, label, value, optional, hint) => field(label, (id) => `<input type="date" id="${id}" name="${name}" value="${e(value)}"${optional ? '' : ' required'}>`, hint, optional);

function input(ctx, st, kind, f, value) {
  const [t, a] = [f.spec.split(':')[0], f.spec.slice(f.spec.indexOf(':') + 1)];
  const [name, label, hint, optional] = [`v_${f.field}`, labelOf(kind, f.field) ?? words(f.field), HINT[`${kind}.${f.field}`] ?? '', !f.required];
  if (t === 'ENUM') return select(name, label, options(a.split(','), value, optional ? 'Not said' : value ? '' : 'Choose'), hint, optional);
  if (t === 'CUR') return field(label, (id) => `<input type="text" id="${id}" name="${name}" value="${e(value || (optional ? '' : 'CAD'))}" maxlength="3" pattern="[A-Z]{3}" autocomplete="off"${optional ? '' : ' required'}>`, hint, optional);
  if (t === 'DATE') return day(name, label, value, optional, hint);
  if (t === 'ACCOUNT') return select(name, label, `<option value="">${optional ? 'Not said' : 'Choose'}</option>${(st.accounts ?? []).map((x) => `<option translate="no" value="${e(x.account)}"${x.account.toLowerCase() === value.toLowerCase() ? ' selected' : ''}>${e(`${x.account} ${x.name ?? ''}`.trim())}</option>`).join('')}`
    + `${value && !(st.accounts ?? []).some((x) => x.account.toLowerCase() === value.toLowerCase()) ? `<option translate="no" value="${e(value)}" selected>${e(value)}</option>` : ''}`, hint, optional);
  const pattern = { MONEY: a === 'MINUS' ? '-?[0-9,]+(\\.[0-9]{1,2})?' : '[0-9,]+(\\.[0-9]{1,2})?', RATE: '[0-9]{1,3}(\\.[0-9]{1,4})?', NUM: '[0-9]{1,12}(\\.[0-9]{1,6})?', INT: '[0-9]{1,4}', CLASS: '[0-9]{1,2}(\\.[0-9])?', CODE: '[0-9]{3,4}', BN: '[0-9]{9} ?[Rr][Cc] ?[0-9]{4}' }[t] ?? '';
  return text(name, label, { hint, optional, value, pattern, max: t === 'TEXT' || t === 'SERIAL' ? Number(a) : t === 'DAYS' ? 40 : 20 });
}
function boxes(st, type, value) {
  const list = (st.boxes ?? []).filter((b) => b.slip === type);
  if (type === 'OTHER') return text('v_boxes', 'Boxes', { value: Object.entries(value).map(([k, x]) => `${k}: ${plain(x)}`).join('; '), hint: 'As on the slip, for example 13: 150.00; 14: 20.00' });
  const more = type === 'T5008' ? [['14', 'Date of the sale'], ['15', 'Type of security'], ['16', 'Quantity'], ['17', 'Name of the security']] : [];
  return [...more.map(([k, t]) => text(`b_${k}`, `Box ${k}: ${t}`, { optional: true, max: 60, value: String(value[k] ?? '') })),
    ...list.map((b) => text(`b_${b.box}`, `Box ${b.box}: ${b.title}`, { optional: true, max: 20, pattern: b.box === '42' ? '-?[0-9,]+(\\.[0-9]{1,2})?' : '[0-9,]+(\\.[0-9]{1,2})?', value: value[b.box] === undefined ? '' : plain(value[b.box]) }))].join('');
}

// what the form starts with: the entry, what was just typed, or what the file or the invoice says
function formHtml(ctx, st, q, typed) {
  // one entry of answers per fiscal year: the page CPA asks for a new one, and gets the one that is there
  const old = q.item ? st.entries.find((x) => x.item_id === q.item) : q.new === 'TAX_YEAR' ? st.entries.find((x) => x.kind === 'TAX_YEAR' && x.values.year_end === st.to) : null;
  if (q.item && !old) return '<section class="panel" id="form"><p>This entry is not there any more.</p></section>';
  if (old?.counted) return `<section class="panel" id="form"><p>This entry is counted from the confirmed lines of the investment accounts. Correct the line of the statement to change it.</p><p><a href="/app/c/${ctx.id}/bookkeeping">Bank lines</a></p></section>`;
  if (old?.later) return '<section class="panel" id="form"><p>The entry is shown as it stood when the year was closed. It was changed after that. Choose a later fiscal year to change it.</p></section>';
  const kind = old?.kind ?? q.new;
  if (!Object.hasOwn(KIND, kind ?? '') || !st.fields?.[kind]) return '';
  const from = kind === 'ASSET' ? (st.problems ?? []).find((p) => p.code === 'ASSET_NOT_REGISTERED' && p.source_id === q.file) : null;
  const start = old?.values ?? (from ? { supplier: from.name, acquired: from.day, cost: from.amount, how: 'PURCHASE' } : ['TAX_YEAR', 'CCA_CLASS', 'TAX_LINE'].includes(kind) ? { year_end: st.to } : kind === 'RETURN' ? { type: q.type ?? undefined, year: q.of, ...(['T2', 'GST_HST'].includes(q.type) ? { year_end: st.to } : {}) } : {});
  const type = kind === 'SLIP' ? (['T5', 'T3', 'T5008', 'OTHER'].includes(q.type) ? q.type : old?.values.type ?? 'T5') : null;
  const source = typed?.get('source_id') ?? q.file ?? old?.source_id ?? '';
  const files = [...(st.documents ?? [])].sort((a, b) => Number(b.folder === (kind === 'SLIP' ? 'TAX_SLIP' : 'CRA_REPORT')) - Number(a.folder === (kind === 'SLIP' ? 'TAX_SLIP' : 'CRA_REPORT')));
  const list = st.fields[kind].map((f) => {
    if (kind === 'SLIP' && f.field === 'type') return hidden('v_type', type) + field('Slip', (id) => `<output id="${id}">${e(word(type))}</output>`);
    if (f.field === 'boxes') return boxes(st, type, typed ? Object.fromEntries([...typed].filter(([k, x]) => k.startsWith('b_') && x).map(([k, x]) => [k.slice(2), x])) : type === old?.values.type ? start.boxes : {});
    return input(ctx, st, kind, f, typed?.get(`v_${f.field}`) ?? shown(f.spec, start[f.field]));
  });
  const document = select('source_id', 'Document', `<option value="">None yet</option>${files.map((f) => `<option translate="no" value="${e(f.source_id)}"${f.source_id === source ? ' selected' : ''}>${e(`${f.name} (${f.day})`)}</option>`).join('')}`, 'A file that is already in the system', true);
  const back = `<a class="button quiet" href="/app/c/${ctx.id}/registers#${kind.toLowerCase()}">${icon('back')}Back</a>`;
  return `<section class="panel" id="form"><h2>${e(old ? KIND[kind] : ONE[kind])}</h2>${old ? `<p translate="no">${e(old.name)}</p>` : ''}`
    + ctx.form('save', `${hidden('kind', kind)}${old ? hidden('item_id', old.item_id) : ''}<div class="fields">${list.join('')}${document}${old ? text('reason', 'Reason', { value: typed?.get('reason') ?? '', hint: 'Why it changes. The earlier version is kept' }) : ''}</div>`, old ? 'Save the change' : 'Save the entry')
    + (old ? `<details><summary>This entry is wrong</summary><p>It is taken out of the registers and stays in their history. An asset that was sold, or a deposit that ended, is not wrong: change it and give the day.</p>${ctx.form('withdraw', `${hidden('item_id', old.item_id)}<div class="fields">${text('reason', 'Reason')}</div>`, 'Take it out', 'no', true)}</details>` : '')
    + `<p>${back}</p></section>`;
}

// y: the fiscal year of the page
export function registersHtml(st, csrf, cid, q = {}, typed = null, y = undefined) {
  if (!st.ok) return { status: 409, body: `<p>${e(registerRefusal(st))}</p>` };
  const ctx = { id: e(cid), form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/registers/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${yearFields(y)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  const form = q.new || q.item ? formHtml(ctx, st, q, typed) : '';
  return { status: 200, body: form + (form ? '' : questions(ctx, st) + parts(ctx, st) + reportsHtml(ctx)) };
}

// ------------------------------------------------------------------------------------------------------ actions
const YEAR_RE = /^2[01][0-9]{2}$/;
const amount = (x) => x.replaceAll(',', '').replace('$', '').trim();
const MONEY = new Set(['cost', 'original', 'residual', 'taken', 'proceeds', 'amount', 'cost_cad', 'tax_cost', 'value', 'proceeds_cad', 'principal', 'payment', 'balance', 'opening',
  'business_limit', 'taxable_capital', 'aaii', 'active_income', 'loss_applied', 'capital_loss_applied', 'donations_claimed', 'next_tax', 'loss_back_1', 'loss_back_2', 'loss_back_3', 'claim', 'limit']);
const done = (r) => { const x = r.entries.filter((z) => z.what !== 'UNCHANGED'); return x.length ? `Saved: ${x.length}.` : 'Nothing changed.'; };
const pairs = (f, a, b) => { const [x, y] = [a, b].map((k) => f.getAll(k).map(String)); return x.map((k, i) => [k, y[i] ?? '']).filter(([, z]) => z); };

const ACTIONS = {
  save: (f) => {
    const kind = get(f, 'kind');
    const values = {};
    for (const [k, x] of f) if (k.startsWith('v_') && typeof x === 'string') values[k.slice(2)] = MONEY.has(k.slice(2)) ? amount(x) : x.trim();
    if (kind === 'SLIP') {
      values.boxes = values.type === 'OTHER'
        ? Object.fromEntries(String(values.boxes ?? '').split(';').map((x) => x.split(':')).filter((x) => x[0].trim()).map(([k, ...x]) => [k.trim().toUpperCase(), amount(x.join(':'))]))
        : Object.fromEntries([...f].filter(([k, x]) => k.startsWith('b_') && String(x).trim()).map(([k, x]) => [k.slice(2), values.type === 'T5008' && Number(k.slice(2)) < 19 ? String(x).trim() : amount(String(x))]));
    }
    const item = get(f, 'item_id');
    if (!item) for (const k of Object.keys(values)) if (values[k] === '') delete values[k];  // a new entry has only what was filled in
    return { entries: [{ kind, ...(item ? { item_id: item } : {}), values, ...(get(f, 'source_id') ? { source_id: get(f, 'source_id') } : {}), ...(get(f, 'reason') ? { reason: get(f, 'reason') } : {}) }], again: item ? `&item=${item}` : `&new=${kind}${kind === 'SLIP' ? `&type=${values.type}` : ''}` };
  },
  withdraw: (f) => ({ entries: [{ item_id: get(f, 'item_id'), withdraw: true, reason: get(f, 'reason') }], again: `&item=${get(f, 'item_id')}` }),
  movements: (f) => ({ entries: pairs(f, 'key', 'class').map(([key, c]) => ({ kind: 'MOVEMENT', values: { key, class: c } })) }),
  payees: (f) => ({ entries: pairs(f, 'name', 't4a').map(([name, t4a]) => ({ kind: 'PAYEE', values: { name, t4a } })) }),
};

// One form of the page. deps: { call(tool, input) } -> { view, text, ok, typed }. After a refusal the form opens again with what was typed.
export async function registerPost(action, form, cid, { call }) {
  const view = '';
  if (action === 'report') {
    const one = get(form, 'report');
    const list = REPORT.map(([k]) => k).filter((k) => one === 'ALL' || k === one);
    if (!list.length) return { view, ok: false, text: `Not done: ${registerRefusal({ code: 'E-OUTPUT-REPORT' })}.` };
    let ordered = 0;
    for (const report of list) {
      const r = await call('output_request', { company_id: cid, report, ...yearOf(form) });
      if (!r.ok) return { view, ok: false, text: `Not done: ${registerRefusal(r)}.` };
      if (r.state !== 'NOT_APPLICABLE' && !r.unchanged) ordered += 1;
    }
    return { view, ok: true, text: ordered ? `Reports being written to Google Drive: ${ordered}. They are there in a few minutes.` : 'Nothing changed since the last reports.' };
  }
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  const bad = !a.entries.length ? { code: 'NOTHING' } : a.entries.some((x) => x.source_id !== undefined && !UUID_RE.test(x.source_id)) ? { code: 'E-INPUT', field: 'source_id' }
    : a.entries.some((x) => x.item_id !== undefined && !UUID_RE.test(x.item_id)) ? { code: 'E-NOT-FOUND', field: 'item_id' } : null;
  const r = bad ?? await call('register_set', { company_id: cid, entries: a.entries.slice(0, 100) });
  if (r.ok) return { view, ok: true, text: done(r) };
  return { view: a.again && /^[&=\w-]*$/.test(a.again) ? a.again.replace(/^&/, '?') : '', ok: false, text: `Not done: ${registerRefusal({ ...r, kind: a.entries[0]?.kind })}.`, typed: action === 'save' ? form : null };
}

// what the page asks for, besides the fiscal year: the entry whose form is open
export function registerQuery(url) {
  const p = url.searchParams;
  const uuid = (k) => (UUID_RE.test(p.get(k) ?? '') ? p.get(k) : null);
  const q = { new: Object.hasOwn(KIND, p.get('new') ?? '') ? p.get('new') : null, item: uuid('item'), file: uuid('file'), type: p.get('type'), of: YEAR_RE.test(p.get('of') ?? '') ? Number(p.get('of')) : undefined };
  return { q, input: q.new || q.item ? { documents: true } : {} };
}
