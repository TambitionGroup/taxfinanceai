// The check of one kind of record over a whole fiscal year (Owner order of 2026-12-25): invoices, the reports of the ledger,
// payroll, and the results of the CPA and the CRA. One button on the page of that kind; the result lists only what does not
// agree. Every result is kept with its day. K3 compares; the page only forwards and shows.
import { escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { yearName } from './years.js';
import { PROBLEM, SIDE, data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { addForm } from './todo_view.js';

export const KINDS = {
  invoices: { what: 'INVOICES', view: 'invoices', title: 'Check of the invoices', button: 'Check the invoices', none: 'Every invoice agrees with the statements and the ledger.',
    says: 'Compares every invoice of the fiscal year with the bank and card statements and with the ledger reports from Wave.' },
  ledger: { what: 'LEDGER', view: 'ledger', title: 'Check of the ledger reports', button: 'Check the reports', none: 'The ledger agrees with the statements and the invoices.',
    says: 'Compares the ledger reports of the fiscal year with the bank and card statements, the invoices and the other records. An error is corrected in Wave: export the report again and put it into the Inbox.' },
  payroll: { what: 'PAYROLL', view: 'payroll', title: 'Check of the payroll', button: 'Check the payroll', none: 'Every pay agrees with its timesheet.',
    says: 'Compares every pay of the fiscal year with the original timesheets.' },
  cra: { what: 'CRA', view: 'cpa', title: 'Review of the CPA and CRA results', button: 'Read the letters and compare', none: 'The results of the CPA and the CRA agree with the figures here.',
    says: 'Reads the filed return of the CPA and the notices of the CRA, and compares them line by line with the figures here. Letters that were not read yet are given to the AI assistant of the CPA first; compare again after that.' },
};
const TEXT = {
  // the ledger against the statements
  BANK_ONLY: 'On the statement, but not in the ledger', LEDGER_ONLY: 'In the ledger, but not on the statement', MATCH_DIFFERENCE: 'Another amount in the ledger', TIMING_DIFFERENCE: 'Booked in another period',
  // payroll against the timesheets
  PAY_NO_TIMESHEET: 'Pay without an accepted timesheet', PAY_HOURS: 'Other hours than on the timesheet', PAY_AMOUNT: 'Another amount than the timesheet gives', TIMESHEET_NO_PAY: 'Accepted timesheet without a pay',
  // the results of the CPA and the CRA
  TAX_FILED_DIFFERS: 'The filed return differs', TAX_ASSESSED_DIFFERS: 'The assessment of the CRA differs', GST_ASSESSED_DIFFERS: 'The GST/HST assessment differs from the return',
};
const INVOICE_ONLY = { LEDGER_ONLY: 'Ledger entry without an invoice' };
const GAP = {
  NO_STATEMENT: 'No statement for this month', ACCOUNT_NO_STATEMENT: 'No statement of this account is read yet, so it is not compared', LEDGER_FILE_NOT_IMPORTED: 'This ledger report is not read into the database yet', NO_TRIAL_BALANCE: 'No trial balance of the last day of the year', NO_SECOND_REPORT: 'Checked without a second report', SECOND_REPORT_DIFFERS: 'The general ledger does not agree with the trial balance', WAVE_REPORT_STOPPED: 'A check stopped the import of this report', INVOICE_UNCONFIRMED: 'Invoices wait for confirmation of their reading',
  TIMESHEET_NOT_ACCEPTED: 'The timesheet is not accepted yet', LETTER_NOT_READ: 'This letter of the CRA is not read yet', CPA_PAPER_NOT_READ: 'This paper of the CPA is not read yet', TAX_LINE_NOT_CALCULATED: 'This line is not calculated here', TAX_LINE_NOT_STATED: 'This line is calculated here and not recorded from the filed return',
  NO_FILED_RETURN: 'No filed return is recorded', NO_ASSESSMENT: 'No notice of assessment is recorded', 'E-SNAPSHOT-NONE': 'No ledger report covers this time', 'E-SNAPSHOT-PERIOD': 'No ledger report covers the whole time', 'E-SNAPSHOT-ASOF': 'The ledger report is of another day',
  'E-RECON-NONE': 'There is nothing to compare', 'E-RECON-STALE': 'The records changed during the comparison; check again', 'E-ACCOUNT-UNMAPPED': 'The account is not linked to a ledger account', 'E-ACCOUNT-AMBIGUOUS': 'More than one ledger account fits',
  'E-LEDGER-UNDESIGNATED': 'The ledger of the company is not chosen yet', 'E-LEDGER-PENDING': 'The choice of the ledger waits for confirmation', 'E-LEDGER-BALANCE': 'The balances of the ledger report do not add up', 'E-CURRENCY': 'The currency differs', 'E-CURRENCY-MIX': 'Several currencies in one account',
};
const HOURS = { regular: 'Regular hours', overtime: 'Overtime', holiday: 'Public holiday', vacation: 'Vacation', unpaid: 'Unpaid', gross: 'Gross pay', cpp: 'CPP', cpp2: 'CPP2', ei: 'EI', tax: 'Income tax', net: 'Net pay' };
export const FORM = { GIFI: 'GIFI code', T2: 'T2', S1: 'Schedule 1', S5: 'Schedule 5', S8: 'Schedule 8', GST34: 'GST/HST return' };
const CODES = { 'E-LEDGER-CORRECTION': 'a ledger report of this year waits for its correction', 'E-NOT-FOUND': 'this result does not exist', 'E-AUTH-ROLE': 'only the CPA can do this' };
export const checkRefusal = (r) => CODES[r?.code] ?? invoiceRefusal(r);
export const checkLabels = () => [TEXT, INVOICE_ONLY, GAP, HOURS, FORM, CODES, ...Object.values(KINDS).map(({ title, button, none, says }) => ({ title, button, none, says }))].flatMap((x) => Object.values(x));

const amount = (n, cur) => (n === undefined || n === null ? '' : `${minor(n, cur ?? 'CAD')}${cur && cur !== 'CAD' ? ` ${e(cur)}` : ''}`);
// one difference: what it is, whom it is about, when, and the two values side by side
function parts(x) {
  const hours = x.code === 'PAY_HOURS';
  const pair = 'statement' in x || 'ledger' in x ? [amount(x.statement, x.cur), amount(x.ledger, x.cur)] : hours ? [e(x.timesheet), e(x.recorded)]
    : 'calculated' in x || 'stated' in x ? [amount(x.calculated, x.cur), amount(x.recorded ?? x.stated, x.cur)] : ['', amount(x.recorded ?? x.amount, x.cur)];
  const who = [x.side ? `<span>${SIDE[x.side] ?? ''}</span>` : '', x.account ? data(x.account) : '', x.employee ? data(x.employee) : '', x.form ? `<span>${FORM[x.form] ?? e(x.form)}</span>${x.line ? ` ${data(x.line)}` : ''}` : '', x.kind ? `<span>${HOURS[x.kind] ?? e(words(x.kind))}</span>` : '',
    x.party ? data(x.party) : '', x.number ? data(x.number) : '', x.name ? data(x.name) : ''].filter(Boolean).join(', ');
  return { who, day: x.day ?? x.month ?? x.year ?? '', pair, off: 'statement' in x || 'ledger' in x || 'stated' in x || ('calculated' in x && !hours) ? amount(x.amount, x.cur) : '' };
}
const HEADS = { INVOICES: ['', 'Amount'], LEDGER: ['Statement', 'Ledger'], PAYROLL: ['Timesheet', 'Recorded'], CRA: ['Calculated here', 'On the return or notice'] };
const label = (what, code) => (what === 'INVOICES' ? INVOICE_ONLY[code] ?? PROBLEM[code] : TEXT[code] ?? PROBLEM[code]) ?? words(code);

function resultHtml(k, c) {
  const [a, b] = HEADS[c.what];
  const table = (items) => `<table><tr><th>About</th><th>Date</th>${a ? `<th class="num">${a}</th>` : ''}<th class="num">${b}</th>${c.what === 'INVOICES' ? '' : '<th class="num">Difference</th>'}</tr>${items.map(parts).map((p) => `<tr><td>${p.who}</td><td>${e(p.day)}</td>${a ? `<td class="num">${p.pair[0]}</td>` : ''}<td class="num">${p.pair[1]}</td>`
    + `${c.what === 'INVOICES' ? '' : `<td class="num">${p.off}</td>`}</tr>`).join('')}</table>`;
  const items = [...Map.groupBy(c.items.slice(0, 1000), (x) => x.code)].map(([code, all]) => `<details class="group"${all.length <= 20 ? ' open' : ''}><summary><b>${e(label(c.what, code))}</b><span>${all.length}</span></summary>${table(all)}</details>`).join('');
  const gaps = c.gaps.map((g) => { const p = parts({ ...g, stated: undefined, amount: undefined }); return `<li><span>${e(GAP[g.code] ?? PROBLEM[g.code] ?? checkRefusal(g))}</span>${g.count ? ` (${e(g.count)})` : ''}${p.who ? `: ${p.who}` : ''}${p.day ? ` ${e(p.day)}` : ''}</li>`; });
  return `<p><span>Checked ${e(when(c.run_at))}.</span> <span>Records compared: ${e(c.compared)}. Differences: ${e(c.open)}.</span></p>${c.open ? items : c.compared ? (gaps.length ? '<p class="notice warn">What could be compared agrees. The parts below were not compared.</p>' : `<p class="notice ok">${k.none}</p>`) : ''}`
    + `${c.items.length > 1000 ? '<p>The first 1000 differences are shown.</p>' : ''}${gaps.length ? `<details${c.open ? '' : ' open'}><summary>Not compared (${gaps.length})</summary><ul>${gaps.slice(0, 300).join('')}</ul></details>` : ''}`;
}

// The section of a check on its page. r: check_list; y: the fiscal year of the page { name, year, end }
export function checkHtml(name, r, csrf, cid, { y, owner = true }) {
  const k = KINDS[name];
  if (!r?.ok || !y) return '';
  const c = r.check;
  const at = `/app/c/${e(cid)}/${k.view}`;
  const older = r.checks.filter((x) => x.check_id !== c?.check_id);
  return `<section class="panel check"><h2 id="check">${k.title}</h2><p>${k.says}</p><form method="post" action="/app/check/${name}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('fiscal_year', y.year)}${hidden('period_end', y.end)}`
    + `<p><button>${icon('play')}${k.button}</button> ${yearName(y)}</p></form>${c ? resultHtml(k, c) : '<p>Not checked yet for this year.</p>'}`
    + `${older.length ? `<details><summary>Other results (${older.length})</summary><ul>${older.map((x) => `<li><a href="${at}?check=${e(x.check_id)}#check">${e(when(x.run_at))}</a>: <span>Records compared: ${e(x.compared)}. Differences: ${e(x.open)}.</span></li>`).join('')}</ul></details>` : ''}`
    + `${owner && c?.open ? `<details><summary>Give the client a to-do</summary>${addForm(csrf, cid, k.view)}</details>` : ''}</section>`;
}
// what a page asks for its check, besides the fiscal year: the last one, or the one named in the address
export function checkQuery(name, url) {
  const id = url.searchParams.get('check') ?? '';
  return { what: KINDS[name].what, ...(/^[1-9][0-9]{0,14}$/.test(id) ? { check_id: Number(id) } : {}) };
}

// deps: { call(tool, input) } -> { view, page, text, ok }
export async function checkPost(name, form, cid, { call }) {
  const k = Object.hasOwn(KINDS, name) ? KINDS[name] : null;
  if (!k) return null;
  const year = get(form, 'fiscal_year');
  const end = get(form, 'period_end');
  if (!/^2[01][0-9]{2}$/.test(year)) return { page: k.view, view: '', ok: false, text: `Not done: ${checkRefusal({ code: 'E-OUTPUT-YEAR' })}.` };
  const view = '#check';
  const r = await call('year_check', { company_id: cid, what: k.what, fiscal_year: Number(year), ...(/^2[01][0-9]{2}-[01][0-9]-[0-3][0-9]$/.test(end) ? { period_end: end } : {}) });
  return r.ok ? { page: k.view, view, ok: true, text: `Check completed. Records compared: ${r.compared}. Differences: ${r.open}.` } : { page: k.view, view, ok: false, text: `Not done: ${checkRefusal(r)}.` };
}
