// WP-14 (FU-40 to FU-46): the Payroll pages of the web application. They show payroll_status of one company and offer one form
// for each payroll tool of the web channel; K3 decides and calculates, the page only forwards. An employee's social insurance
// number is typed here and nowhere else: it is encrypted before it leaves this Worker (sin.js) and never shown again, except its
// last three digits. The product pays nobody and sends nothing to the CRA: a person approves the pay run, the pay slips and the
// payment notice are then written, and the user makes the payments. A timesheet that is not the workbook of the system waits here
// for the confirmation of a person (TFAI-NVR-002: R-082, R-083, R-131, R-134, R-173, R-174).
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when, words } from './look.js';
import { driveFile, openLink } from './files_view.js';
import { yearName } from './years.js';

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
// what a person or the database wrote: never put into the language of the page
const data = (v) => `<span translate="no">${e(v)}</span>`;
const amount = (s) => String(s ?? '').replace(/^(-?)(\d+)(.*)$/, (all, sign, whole, part) => sign + whole.replace(/\B(?=(\d{3})+$)/g, ',') + part);
const MONEY = '[0-9]{1,9}(\\.[0-9]{1,2})?';
const NUMBER = '[0-9]{1,4}(\\.[0-9]{1,2})?';

const FIELD_TEXT = { name: 'name', rate: 'pay rate', sin: 'social insurance number', until: 'last pay date included', net: 'net pay', end_date: 'end date',
  start_date: 'start date', pay_date: 'pay date', effective_from: 'valid from', ei_reason: 'reason for the employment insurance answer',
  days: 'days of the timesheet', printed_total: 'total on the timesheet', approval: 'approval', employee_id: 'employee', cpp_reason: 'reason for the CPP answer', vacation_percent: 'vacation pay percent', td1_federal: 'federal TD1 total', td1_ontario: 'Ontario TD1 total' };
const field = (k) => FIELD_TEXT[k] ?? String(k).replace(/_/g, ' ');

const FINDING = { UNKNOWN_EMPLOYEE: 'the employee code is not the one of this timesheet', WRONG_PERIOD: 'a day outside the pay period', DOUBLE_DAY: 'a day twice',
  BAD_HOURS: 'hours that are not a number or are above 24 in a day', NOT_EMPLOYED: 'hours before the start or after the end of the employment', MISSING_DAY: 'a day is missing',
  NO_HOURS: 'no hours at all', OVERTIME: 'the overtime of a week does not follow the 44 hours rule', DUPLICATE: 'an accepted timesheet with other hours exists' };
const findings = (list) => `<ul>${[...new Map((list ?? []).map((f) => [f.code + (f.code === 'MISSING_DAY' ? '' : f.date ?? ''), f])).values()].map((f) => `<li><span>${e(FINDING[f.code] ?? words(f.code))}</span>`
  + `${f.date ? `, ${e(f.date)}` : ''}${f.detail ? ` <span>(${e(words(f.detail))})</span>` : ''}</li>`).join('')}</ul>`;

const CODES = {
  'E-SIN': 'this is not a valid social insurance number: nine digits with the right check digit',
  'E-SIN-KEY': 'the key for these numbers is not set in this installation (Worker secret SIN_KEY); nothing was stored',
  'E-INPUT-PRIVATE': 'a social insurance number belongs only in its own field on this page',
  'E-INPUT-MISSING': 'a needed field is empty', 'E-INPUT-DATE': 'a date is not right', 'E-INPUT-AMOUNT': 'an amount is not right; write it as 1250.00',
  'E-INPUT-NUMBER': 'a number is not in its range', 'E-INPUT-TEXT': 'a text is missing or too long', 'E-INPUT': 'an entry is not right',
  'E-EMPLOYEE-EI': 'whoever controls more than 40 percent of the voting shares is not insurable under employment insurance',
  'E-EMPLOYEE-CPA-QUESTION': 'for a relative of the owner, write the answer of the CPA as the reason, or leave the question open',
  'E-PAYROLL-PERIOD': 'the pay period does not fit the periods before it, its length or its pay date',
  'E-PAYROLL-NO-RATES': 'this version has no CRA rates for the pay date', 'E-PAYROLL-RATES-UNCONFIRMED': 'confirm the CRA rates first (see Rates)',
  'E-PAYROLL-TIMESHEET': 'a timesheet is not accepted yet', 'E-PAYROLL-OPENING': 'the figures of the year before this system are missing or do not add up',
  'E-PAYROLL-HOLIDAY-BASE': 'the wages of the four weeks before a public holiday are not in the system; enter the public holiday pay as an amount',
  'E-PAYROLL-NET': 'the deductions are more than the pay', 'E-PAYROLL-FINAL': 'a final pay slip stands on this; open the pay period again first',
  'E-PAYROLL-NOT-FINAL': 'an earlier pay period is not final yet', 'E-PAYROLL-PAYMENT': 'this bank line does not fit the remittance',
  'E-PAYROLL-SOURCE': 'the document is not in the folder for timesheets and payroll', 'E-TIMESHEET': 'the timesheet is not right',
  'E-STATE-TRANSITION': 'this step is not possible in the present state', 'E-CONFLICT': 'this was already done with other figures',
  'E-OUTPUT-YEAR': 'the settings have no fiscal year for this; complete the fiscal year on the page Settings first',
  'E-CONFIRM-PERSON': 'only the CPA or the owner can do this, on this page', 'E-VALUE-CHANGED': 'the figures changed after this page was opened; look at them again', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change',
  'E-NOT-FOUND': 'not found in this company', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
};
const RULES = {
  EARLIER: 'an earlier pay run of the same calendar year is not approved yet; approve it first', CALCULATE: 'calculate the pay first', NO_EMPLOYEE: 'nobody is paid in this pay period',
  DATE: 'a date is not right', DOUBLE_DAY: 'a day stands there twice', HOURS: 'hours are not a number', MORE_THAN_24: 'a day has more than 24 hours', RANGE: 'the first and the last day do not fit the days',
  READ_ALREADY: 'this timesheet was read already; its hours are there',
};
// What a refused payroll tool means for the user, in words. No typed value is repeated.
export function payrollRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const who = r?.employee ?? (Array.isArray(r?.employees) ? r.employees.map((x) => x?.code ?? x).join(', ') : '');
  // each finding is said once, with all its days
  const found = new Map();
  for (const f of Array.isArray(r?.findings) ? r.findings : []) found.set(f.code, (found.get(f.code) ?? new Set()).add(f.date));
  const by = [...found].map(([k, days]) => [k, [...days].filter(Boolean)]);
  const rule = /^E-(PAYROLL-PERIOD|INPUT)$/.test(code) && Object.hasOwn(RULES, r?.rule) ? RULES[r.rule] : '';
  const earlier = (Array.isArray(r?.periods) ? r.periods : []).map((x) => `${x?.employee} ${x?.start_date}`);
  const more = [r?.field && !by.length && !rule ? field(r.field) : '', r?.row !== undefined ? `day ${r.row}` : '', who, ...earlier, r?.holiday, r?.final_until ? `final until ${r.final_until}` : '',
    r?.min !== undefined && r?.max !== undefined ? `${r.min} to ${r.max}` : '',
    ...by.map(([k, days]) => [FINDING[k] ?? words(k), [...days].join(', ')].filter(Boolean).join(' '))].filter(Boolean).slice(0, 8);
  return `${rule || (CODES[code] ?? unknown(code))}${more.length ? `: ${more.join(', ')}` : ''}`;
}

// ------------------------------------------------------------------------------------------------------ forms
let serial = 0;
function input(name, label, o = {}) {
  serial += 1;
  const id = `p${serial}-${name}`;
  const need = o.optional ? '' : ' required';
  const v = o.value === undefined || o.value === null ? '' : String(o.value);
  const box = o.options ? `<select id="${id}" name="${name}">${o.options.map(([k, t]) => `<option value="${e(k)}"${k === v ? ' selected' : ''}>${e(t)}</option>`).join('')}</select>`
    : o.date ? `<input type="date" id="${id}" name="${name}" min="2000-01-01" max="2200-12-31" value="${e(v)}"${need}>`
      : `<input type="text" id="${id}" name="${name}" value="${e(v)}"${o.pattern ? ` pattern="${e(o.pattern)}"` : ''} maxlength="${o.max ?? 300}"${o.pattern ? ' inputmode="decimal"' : ''} autocomplete="off"${o.secret ? ' data-secret' : ''}${need}>`;
  return `<div class="field"><label for="${id}">${e(label)}${o.optional ? ' <small>(optional)</small>' : ''}</label>${box}${o.hint ? `<span class="hint">${e(o.hint)}</span>` : ''}</div>`;
}
const money = (name, label, o = {}) => input(name, label, { pattern: MONEY, max: 12, hint: 'For example 1250.00', ...o });

const YESNO = [['YES', 'Yes'], ['NO', 'No']];
const FREQUENCY = [['WEEKLY', 'Every week'], ['BIWEEKLY', 'Every two weeks'], ['SEMI_MONTHLY', 'Twice a month'], ['MONTHLY', 'Every month']];
const nameOf = (list, k) => list.find((x) => x[0] === k)?.[1] ?? words(k);
const REMITTER = [['REGULAR', 'Regular: due on the 15th of the next month'], ['QUARTERLY', 'Quarterly: due on the 15th after the quarter'],
  ['ACCELERATED_1', 'Accelerated, threshold 1: due on the 25th and the 10th']];
const KIND = [['BONUS', 'Bonus'], ['VACATION_PAYOUT', 'Vacation pay paid out'], ['HOLIDAY_PAY', 'Public holiday pay'], ['TAXABLE_BENEFIT', 'Taxable benefit, not paid in money']];
const OPENING = [['gross', 'Gross pay', 1], ['cpp', 'CPP withheld', 1], ['cpp2', 'CPP2 withheld', 1], ['ei', 'EI withheld', 1], ['tax', 'Income tax withheld', 1], ['net', 'Net pay', 1],
  ['pensionable', 'Pensionable earnings', 1], ['insurable', 'Insurable earnings', 1], ['vacation', 'Vacation pay, part of the gross pay'], ['bonus', 'Bonus, part of the gross pay'],
  ['bonus_f5', 'Additional CPP deducted for the bonus'], ['benefit', 'Taxable benefits, not paid in money'], ['vacation_balance', 'Vacation pay still owed'], ['employer_cpp', 'CPP of the employer'],
  ['employer_cpp2', 'CPP2 of the employer'], ['employer_ei', 'EI of the employer']];
const EMPLOYEE = ['effective_from', 'name', 'address', 'start_date', 'end_date', 'pay_basis', 'rate', 'frequency', 'week_hours', 'vacation_percent', 'vacation_method', 'td1_federal', 'td1_ontario',
  'extra_tax', 'relation', 'cpp', 'cpp_months', 'cpp_reason', 'ei', 'ei_reason', 'overtime_rule', 'holiday_rule', 'dental_code'];
const REPORT = [['PAYROLL_REGISTER', 'Payroll register'], ['PAYROLL_REMITTANCES', 'Payroll remittances'], ['EMPLOYEE_LIST', 'Employee list']];
const FIGURES = [['gross', 'Gross pay'], ['vacation', 'of it vacation pay'], ['cpp', 'CPP'], ['cpp2', 'CPP2'], ['ei', 'EI'], ['tax', 'Income tax'], ['net', 'Net pay']];
const DAY = ['regular', 'overtime', 'holiday', 'vacation', 'unpaid'];

const td1 = (v) => (v === 'BASIC' ? '' : v);
function employeeForm(ctx, x) {
  const r = x?.record ?? {};
  const f = (n, l, o = {}) => input(n, l, { value: r[n], ...o });
  return ctx.form('employee', `${x ? hidden('employee_id', x.employee_id) : ''}<div class="fields">`
    + f('name', 'Name of the employee', { max: 120 }) + f('address', 'Address', { optional: true }) + f('start_date', 'First day of work', { date: true }) + f('end_date', 'Last day of work', { date: true, optional: true })
    + input('effective_from', x ? 'The change is valid from' : 'Valid from', { date: true, value: x ? '' : ctx.today, hint: x ? 'Pay periods that end before this day keep the earlier record' : 'The first day of work, or earlier than the first pay period' })
    + f('pay_basis', 'Pay basis', { options: [['HOURLY', 'By the hour'], ['SALARY', 'A salary for each pay period']] }) + money('rate', 'Pay rate', { value: r.rate, hint: 'Dollars for one hour, or for one pay period' })
    + f('frequency', 'Pay period', { options: FREQUENCY }) + f('week_hours', 'Usual hours in a week', { pattern: NUMBER, max: 7, value: r.week_hours ?? '40', hint: '1 to 60' })
    + f('vacation_percent', 'Vacation pay, percent', { pattern: NUMBER, max: 5, value: r.vacation_percent ?? '4', hint: '4 and more; 6 after five years; 0 when the Employment Standards Act does not apply' })
    + f('vacation_method', 'Vacation pay is', { options: [['ACCRUED', 'Saved, and paid when taken'], ['EACH_PERIOD', 'Paid with each pay']], value: r.vacation_method ?? 'ACCRUED' })
    + money('td1_federal', 'Federal TD1, total claim', { optional: true, value: td1(r.td1_federal), hint: 'Empty: the basic personal amount' })
    + money('td1_ontario', 'Ontario TD1, total claim', { optional: true, value: td1(r.td1_ontario), hint: 'Empty: the basic personal amount' })
    + money('extra_tax', 'Extra tax each pay period', { optional: true, value: r.extra_tax === '0.00' ? '' : r.extra_tax, hint: 'Only when the employee asked for it' })
    + f('relation', 'Relation to the company', { options: [['NONE', 'None'], ['RELATED', 'Related to a person who controls the company'], ['CONTROLS_40', 'Controls more than 40 percent of the voting shares']] })
    + f('ei', 'Employment insurance', { options: [['INSURABLE', 'Insurable'], ['NOT_INSURABLE', 'Not insurable'], ['OPEN', 'Open: ask the CPA']] })
    + f('ei_reason', 'Reason for the employment insurance answer', { optional: true, hint: 'Needed for "not insurable", and for a relative the answer of the CPA' })
    + f('cpp', 'Canada Pension Plan', { options: [['NORMAL', 'Contributes'], ['EXEMPT', 'Exempt']] }) + f('cpp_months', 'Months with CPP in the year', { optional: true, pattern: '[0-9]{1,2}', max: 2, value: r.cpp_months ?? '', hint: 'Empty: 12' })
    + f('cpp_reason', 'Reason for an exemption from CPP', { optional: true })
    + f('overtime_rule', 'Overtime after 44 hours a week', { options: YESNO, value: r.overtime_rule ?? 'YES' }) + f('holiday_rule', 'Public holiday pay', { options: YESNO, value: r.holiday_rule ?? 'YES' })
    + f('dental_code', 'Dental benefits code (T4 box 45)', { options: [['', 'Not chosen yet'], ['1', '1: no dental insurance'], ['2', '2: employee only'], ['3', '3: employee, spouse and children'], ['4', '4: employee and spouse'], ['5', '5: employee and children']], value: r.dental_code ?? '' })
    + '</div>', x ? 'Save the change' : 'Save the employee');
}

function openingForm(ctx, x) {
  const o = x.opening ?? {};
  return ctx.form('opening', `${hidden('employee_id', x.employee_id)}<div class="fields">${input('until', 'Last pay date included', { date: true, value: o.until })}`
    + `${OPENING.map(([k, t, need]) => money(k, t, { value: need || Number(o[k] ?? 0) ? o[k] : '', optional: !need, hint: need ? 'From the pay slips, 0 if none' : 'Empty: 0, or worked out for the employer' })).join('')}</div>`, 'Save these figures');
}

const OPEN_TEXT = {
  CPA_EI: 'Ask the CPA whether this employee is insurable under employment insurance, then change the employee', SIN_MISSING: 'Enter the social insurance number', NO_RATES: 'This version has no CRA rates for the year of a pay date',
  RATES_UNCONFIRMED: 'Confirm the CRA rates before their first use', TIMESHEET_REFUSED: 'A timesheet is not right', TIMESHEET_WAITING: 'A filled in timesheet is missing in the Inbox folder 26',
  CALCULATE: 'Calculate the pay', CALCULATE_AGAIN: 'Something changed: calculate the pay again', PAYSLIP_DIFFERENT: 'The pay slip put back differs from the calculation',
  PAYSLIP_WAITING: 'Look at the calculated pay and approve the pay run', OUTSIDE_WAGES: 'Answer whether a wage of the year was paid outside this system', OUTSIDE_WAGES_AMOUNT: 'Enter the wages paid outside this system: open the employee, then Pay from before this system',
  TIMESHEET_PAPER: 'A timesheet waits for your confirmation', HOURS_DIFFER: 'The timesheets show other hours than the approved pay run', REMITTANCE_LATE: 'A remittance to the CRA is late, or its bank line is not matched yet', REMITTANCE_DUE: 'A remittance to the CRA is due soon',
};
const ANCHOR = { OUTSIDE_WAGES: 'outside', TIMESHEET_PAPER: 'papers', HOURS_DIFFER: 'differences' };
export function openHtml(ctx, open) {
  if (!open.length) return '<p>Nothing waits for you.</p>';
  return `<ol class="steps">${open.map((x) => {
    const to = x.period_id ? `${ctx.at}/${x.period_id}` : `${ctx.at}#${x.code.startsWith('REMITTANCE') ? 'remittances' : x.code.includes('RATES') ? 'rates' : ANCHOR[x.code] ?? 'employees'}`;
    const about = [x.employee ? data(x.employee) : '', x.employees?.length ? data(x.employees.join(', ')) : '', x.period_id ? `<span>pay date ${e(x.pay_date)}</span>` : '', x.pay_year ? `<span>calendar year ${e(x.pay_year)}</span>` : '',
      x.period_from ? `<span>${e(x.period_from)} to ${e(x.period_to)}</span>; <span>due ${e(x.due)}</span>` : '', x.pack ? data(x.pack) : ''].filter(Boolean).join('; ');
    return `<li><a href="${e(to)}">${e(OPEN_TEXT[x.code] ?? words(x.code))}</a>${about ? `: ${about}` : ''}</li>`;
  }).join('')}</ol>`;
}

const PERIOD_STATE = { OPEN: 'Waits for timesheets', READY: 'Ready to calculate', DRAFT: 'Calculated, waits for the approval', CALCULATE_AGAIN: 'Calculate again', FINAL: 'Final' };
function ratesHtml(ctx, rates, years) {
  const pct = (n) => `${Number((n * 100).toFixed(4))}%`;
  const steps = (rows) => rows.map(([from, rate]) => `<span>${e(`${pct(rate)} from ${amount(from)}`)}</span>`).join('; ');
  return rates.map((k) => `<details${k.confirmed_at || !years.includes(Number(k.year)) ? '' : ' open'}><summary>${e(k.edition)}: ${k.confirmed_at ? `confirmed ${e(when(k.confirmed_at))}` : 'not confirmed'}</summary><dl>`
    + `<dt>Federal tax</dt><dd>${steps(k.data.federal)}; <span>basic amount ${e(amount(k.data.bpaf.max))} to ${e(amount(k.data.bpaf.min))}; employment amount ${e(amount(k.data.cea))}</span></dd>`
    + `<dt>Ontario tax</dt><dd>${steps(k.data.ontario)}; <span>basic amount ${e(amount(k.data.ontario_basic))}; surtax from ${e(amount(k.data.surtax[0]))} and ${e(amount(k.data.surtax[1]))} of tax</span></dd>`
    + `<dt>CPP</dt><dd>${pct(k.data.cpp.rate)} of the earnings from ${amount(k.data.cpp.exemption)} to ${amount(k.data.cpp.ympe)}, at most ${amount(k.data.cpp.max)}; CPP2 ${pct(k.data.cpp.rate2)} up to ${amount(k.data.cpp.yampe)}, at most ${amount(k.data.cpp.max2)}</dd>`
    + `<dt>EI</dt><dd>${pct(k.data.ei.rate)} up to ${amount(k.data.ei.ceiling)}, at most ${amount(k.data.ei.max)}; the employer pays ${k.data.ei.employer} times that</dd>`
    + `<dt>Source</dt><dd><a href="${e(k.source)}" rel="noopener noreferrer" target="_blank">CRA, T4127</a> <span>read ${e(k.read_on)}</span></dd></dl>`
    + `${k.confirmed_at ? '' : ctx.form('rates', hidden('pack', k.pack), 'Confirm these rates')}</details>`).join('');
}

function remittanceHtml(ctx, r) {
  const act = r.candidates.map((c) => ctx.form('remittance', hidden('period_from', r.period_from) + hidden('line_id', c.line_id), `Paid by the bank line of ${c.posted_on}`, 'link', true)
    + `<p class="hint" translate="no">${e(c.description)}</p>`).join('')
    + r.payments.map((c) => `<p>Paid ${e(c.posted_on)}: ${e(amount(c.amount))}</p>${ctx.form('remittance', hidden('period_from', r.period_from) + hidden('line_id', c.line_id) + hidden('withdraw', 'true'), 'Not this bank line', 'no', true)}`).join('');
  return `<tr><td>${e(r.period_from)} to ${e(r.period_to)}</td><td>${e(r.due)}</td><td class="num">${e(r.payslips)}${r.not_final ? ` <span>(${e(r.not_final)} not final)</span>` : ''}</td><td class="num">${r.nil ? 'Nil: tell the CRA' : e(amount(r.due_amount))}</td>`
    + `<td class="num">${e(amount(r.paid))}</td><td class="num">${e(amount(r.difference))}</td><td>${act}</td></tr>`;
}

const context = (cid, csrf, st, back) => {
  const id = e(cid);
  return { at: `/app/c/${id}/payroll`, today: st.today, form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/payroll/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${back ? hidden('back', back) : ''}${body}${label.startsWith('<') ? label : `<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p>`}</form>` };
};

// ------------------------------------------------------------------------------------------------------ timesheets of every form
const APPROVAL = [['APPROVED', 'Approved'], ['NOT_APPROVED', 'Not approved'], ['NOT_STATED', 'Not stated']];
const PAPER_STATE = { WAITING: 'Waits for your confirmation', CONFIRMED: 'Confirmed', REFUSED: 'Refused', DUPLICATE: 'The same hours as another timesheet; counted once' };
const HOUR = { regular: 'Regular', overtime: 'Overtime', holiday: 'Public holiday', vacation: 'Vacation', unpaid: 'Unpaid' };
const PAPER_FINDING = { TOTAL_DIFFERS: 'The days do not add up to the total on the timesheet', NOT_APPROVED: 'The timesheet says that it is not approved', DAY_DIFFERS: 'Another timesheet has other hours on this day',
  NOT_EMPLOYED: 'The day is outside the employment', APPROVAL_NOT_STATED: 'The timesheet does not say whether it is approved', SAME_HOURS: 'All its hours are there already from another timesheet' };
const NEEDS_REASON = ['TOTAL_DIFFERS', 'NOT_APPROVED', 'DAY_DIFFERS', 'NOT_EMPLOYED'];
function paperHtml(ctx, x) {
  const says = (x.findings ?? []).map((f) => `<li><span>${e(PAPER_FINDING[f.code] ?? words(f.code))}</span>${f.date ? `: ${e(f.date)}` : ''}${f.code === 'TOTAL_DIFFERS' ? `: <span>days ${e(f.days_total)}, total ${e(f.printed_total)}</span>` : ''}`
    + `${f.here !== undefined ? `: <span>here ${e(f.here)}, there ${e(f.there)}</span>` : ''}</li>`).join('');
  const table = `<table><tr><th>Day</th>${DAY.map((k) => `<th class="num">${HOUR[k]}</th>`).join('')}</tr>${x.days.map((d) => `<tr><td>${WEEKDAY[new Date(`${d.date}T00:00:00Z`).getUTCDay()]} ${e(d.date)}</td>${DAY.map((k) => `<td class="num">${Number(d[k]) ? e(d[k]) : ''}</td>`).join('')}</tr>`).join('')}</table>`;
  const facts = `<dl><dt>Hours, without the unpaid ones</dt><dd>${e(x.days_total)}</dd>${x.printed_total ? `<dt>Total on the timesheet</dt><dd>${e(x.printed_total)}</dd>` : ''}<dt>Approval</dt><dd><span>${e(nameOf(APPROVAL, x.approval))}</span>${x.approved_by ? ` ${data(x.approved_by)}` : ''}</dd>`
    + `${x.note ? `<dt>Note</dt><dd>${data(x.note)}</dd>` : ''}${x.reason ? `<dt>Reason</dt><dd>${data(x.reason)}</dd>` : ''}</dl>`;
  const need = (x.findings ?? []).some((f) => NEEDS_REASON.includes(f.code));
  const act = x.state === 'WAITING' ? ctx.form('decide', hidden('paper_id', x.paper_id) + hidden('content_sha256', x.content_sha256) + input('reason', 'Reason', { max: 400, optional: true, hint: need ? 'Needed because of the points above' : 'Needed when you refuse it' }),
    `<div class="row"><button name="decision" value="CONFIRM">${icon('yes')}Confirm the hours</button><button class="quiet" name="decision" value="REFUSE">${icon('no')}Refuse</button></div>`) : '';
  const head = `${data(`${x.employee_code} ${x.name ?? ''}`)}, <span>${e(x.from_date)} to ${e(x.to_date)}</span>: <span>${e(PAPER_STATE[x.state] ?? words(x.state))}</span>`;
  const body = `<p>${x.file_name ? `${data(x.file_name)} ${openLink(x.file_id, 'Original')}` : 'Entered by hand'}</p>${says ? `<ul>${says}</ul>` : ''}${facts}`;
  return x.state === 'WAITING' ? `<section class="card"><h3>${head}</h3>${body}${table}${act}</section>` : `<details><summary>${head}</summary>${body}${table}</details>`;
}
function papersHtml(ctx, st, staff) {
  const list = st.papers ?? [];
  const unread = st.unread ?? [];
  const row = () => `<tr><td><input type="date" name="date" aria-label="Day" min="2000-01-01" max="2200-12-31"></td>${DAY.map((k) => `<td><input type="text" name="${k}" aria-label="${HOUR[k]}" pattern="[0-9]{1,2}(\\.[0-9]{1,2})?" maxlength="5" inputmode="decimal" autocomplete="off"></td>`).join('')}</tr>`;
  const enter = staff.length ? `<details><summary>Enter a timesheet by hand</summary><p>For a timesheet that is not the workbook of this system. Enter the days and the total exactly as they stand on it. The days reach the pay periods they belong to.</p>${ctx.form('paper', `<div class="fields">`
    + input('employee_code', 'Employee', { options: staff }) + input('source_id', 'Document', { options: [['', 'No document'], ...unread.map((x) => [x.source_id, x.name])] }) + input('approval', 'Approval on the timesheet', { options: APPROVAL })
    + input('approved_by', 'Approved by', { optional: true, max: 120 }) + input('printed_total', 'Total on the timesheet', { optional: true, pattern: NUMBER, max: 7 }) + input('note', 'Note', { optional: true, max: 400 })
    + `</div><table><tr><th>Day</th>${DAY.map((k) => `<th>${HOUR[k]}</th>`).join('')}</tr>${Array.from({ length: 14 }, row).join('')}</table>`, 'Record the timesheet')}</details>` : '';
  return `<h2 id="papers">Timesheets in other forms</h2><p>A weekly list, the form of a client or a scan is read by the AI assistant. Its hours count after you confirmed them.</p>`
    + `${unread.length ? `<p>${unread.length === 1 ? '1 document of the timesheet folder is not read yet:' : `${unread.length} documents of the timesheet folder are not read yet:`} ${unread.map((x) => driveFile(x.file_id, x.name)).join(', ')}</p>` : ''}${list.map((x) => paperHtml(ctx, x)).join('') || '<p>None.</p>'}${enter}`;
}
// R-083: only the days on which the approved run and the timesheets differ; nothing is changed by it
function differencesHtml(ctx, st) {
  const list = st.differences ?? [];
  return list.length ? `<h2 id="differences">Hours that differ from the timesheets</h2><p>The approved pay run used other hours than the timesheets show. The check changes nothing; open the pay period again to correct it.</p><table><tr><th>Employee</th><th>Pay period</th><th>Day</th><th>Hours</th><th class="num">Pay run</th><th class="num">Timesheet</th></tr>${list
    .map((d) => `<tr><td>${data(`${d.employee_code} ${d.name ?? ''}`)}</td><td><a href="${ctx.at}/${e(d.period_id)}">${e(d.start_date)} to ${e(d.end_date)}</a></td><td>${e(d.date)}</td><td>${e(HOUR[d.kind] ?? words(d.kind))}</td><td class="num">${e(d.run)}</td><td class="num">${e(d.sheet)}</td></tr>`).join('')}</table>` : '';
}
// R-134: a wage of the calendar year that another payroll paid before the first pay run here
function outsideHtml(ctx, st) {
  return (st.open ?? []).filter((x) => x.code === 'OUTSIDE_WAGES').map((x, i) => `<section class="panel"${i ? '' : ' id="outside"'}><h2>Wages paid outside this system</h2><p>Was a wage with a pay date in the calendar year ${e(x.pay_year)} paid before the first pay run here? It belongs in the T4 of that year.</p><p translate="no">${e((x.employees ?? []).join(', '))}</p>`
    + ctx.form('outside', hidden('year', x.pay_year) + input('note', 'Note', { optional: true, max: 400 }), `<div class="row"><button name="answer" value="NONE">${icon('no')}No, none was paid</button><button class="quiet" name="answer" value="SOME">${icon('yes')}Yes, I enter the figures</button></div>`) + '</section>').join('');
}

// ------------------------------------------------------------------------------------------------------ the approval of a pay run and its files
const FILE_STATE = { REQUESTED: 'Being written', WRITTEN: 'Written', FAILED: 'Not written; order it again', SUPERSEDED: 'Replaced by a newer version' };
const REMIT = { REGULAR: 'Regular', QUARTERLY: 'Quarterly', ACCELERATED_1: 'Accelerated, threshold 1' };
const link = (o) => (o.files ?? []).map((f) => driveFile(f.file_id, f.name)).join(' ') || data(o.name ?? '');
const written = (list) => `<table><tr><th>File</th><th class="num">Version</th><th>State</th></tr>${list.map((o) => `<tr><td>${link(o)}</td><td class="num">${e(o.version)}</td><td>${e(FILE_STATE[o.state] ?? words(o.state))}</td></tr>`).join('')}</table>`;
function approvalHtml(ctx, t) {
  const a = t.approval ?? {};
  if (a.state !== 'READY') return '';
  const other = a.different ?? [];
  return `<section class="panel"><h3>Approve the pay run</h3><p>Look at the figures of every employee. With your approval the pay slips become final and are written, together with a payment notice. No payment is started.</p>${other.length ? `<p class="notice warn">The figures of another pay slip differ for: <span translate="no">${e(other.join(', '))}</span></p>` : ''}`
    + ctx.form('approve', hidden('period_id', t.period_id) + hidden('content_sha256', a.content_sha256) + (other.length ? input('reason', 'Reason', { max: 400 }) : ''), 'Approve the pay run', 'yes') + '</section>';
}
function noticeHtml(ctx, t) {
  const n = t.notice;
  if (!n) return '';
  const of = (k) => (t.files ?? []).filter((o) => o.report === k);
  const slips = of('PAYSLIP');
  const again = slips.some((o) => o.state === 'FAILED') || of('PAYMENT_NOTICE').some((o) => o.state === 'FAILED');
  return `<h2 id="notice">Payment notice</h2><p>This notice starts no payment. You pay the employees and the CRA yourself.</p><table><tr><th>To be paid to</th><th class="num">Amount</th><th>Due</th></tr>${n.employees.map((x) => `<tr><td>${data(`${x.employee_code} ${x.name ?? ''}`)}</td><td class="num">${e(amount(x.net))}</td><td>${e(n.pay_date)}</td></tr>`).join('')}`
    + `<tr><td><strong>All employees</strong></td><td class="num"><strong>${e(amount(n.net_total))}</strong></td><td>${e(n.pay_date)}</td></tr>${n.cra ? `<tr><td>Canada Revenue Agency</td><td class="num">${e(amount(n.cra.amount))}</td><td>${e(n.cra.due)}</td></tr>` : ''}</table>`
    + `${n.cra ? `<p><span>Remitter type: ${e(REMIT[n.cra.remitter] ?? n.cra.remitter)}.</span> <span>All pay dates from ${e(n.cra.period_from)} to ${e(n.cra.period_to)} so far: ${e(amount(n.cra.period_amount))}.</span></p>` : ''}`
    + `${of('PAYMENT_NOTICE').length ? written(of('PAYMENT_NOTICE')) : ''}<h2 id="files">Pay slips as files</h2><p>They lie in the Inbox in the folder Pay-Slips, one PDF for each employee.</p>${slips.length ? written(slips) : ''}${of('PAYSLIP_ZIP').length ? `<h3>All pay slips in one file</h3>${written(of('PAYSLIP_ZIP'))}` : ''}`
    + (again ? ctx.form('approve', hidden('period_id', t.period_id) + hidden('content_sha256', t.approval.content_sha256), 'Write the missing files again', 'refresh', true) : '');
}

// The calendar years a T4 draft can be made for while a fiscal year is shown: those whose last day it holds; for a short fiscal year
// without a December 31, the one it ends in. The CRA wants the T4 by calendar year; everything else here goes by fiscal year.
const t4Years = (spans) => [...new Set(spans.flatMap((s) => {
  const [a, b] = [s.start_date, s.end_date].map((d) => Number(d.slice(0, 4)));
  const all = Array.from({ length: b - a + 1 }, (_, i) => a + i).filter((y) => `${y}-12-31` <= s.end_date);
  return all.length ? all : [b];
}))];

// The Payroll page of one company; `st` is payroll_status's result for one fiscal year, y, which stands in the head of the page
// check: the panel of the yearly check of the payroll against the timesheets (check_view.js)
export function payrollHtml(st, csrf, cid, check = '', y = undefined) {
  if (!st.ok) return { status: 409, body: `<p>${e(payrollRefusal(st))}</p>` };
  const ctx = context(cid, csrf, st);
  const year = Number(st.year);
  const spans = st.fiscal_years ?? [];
  const touched = spans.flatMap((s) => [Number(s.start_date.slice(0, 4)), Number(s.end_date.slice(0, 4))]);
  const periods = st.periods.map((t) => `<tr><td><a href="${ctx.at}/${e(t.period_id)}">${e(t.start_date)} to ${e(t.end_date)}</a></td><td>${e(t.pay_date)}</td><td>${e(nameOf(FREQUENCY, t.frequency))}</td>`
    + `<td>${e(PERIOD_STATE[t.state] ?? words(t.state))}</td><td class="num">${e((t.timesheets ?? []).filter((s) => s.state === 'ACCEPTED').length)} of ${e((t.timesheets ?? []).length)}</td><td class="num">${e(t.lines.filter((l) => l.state === 'FINAL').length)} of ${e(t.lines.length)}</td></tr>`).join('');
  const last = st.periods[0];
  const people = st.employees.map((x) => {
    const r = x.record ?? {};
    return `<section class="card"><h3 translate="no">${e(x.code)} ${e(r.name ?? '')}</h3><dl><dt>Pay</dt><dd>${e(amount(r.rate))} ${r.pay_basis === 'SALARY' ? 'for each pay period' : 'an hour'}, ${e(nameOf(FREQUENCY, r.frequency).toLowerCase())}</dd>`
      + `<dt>Social insurance number</dt><dd>${e(x.sin === 'MISSING' ? 'Missing' : x.sin)}</dd><dt>Employment insurance</dt><dd>${e({ INSURABLE: 'Insurable', NOT_INSURABLE: 'Not insurable', OPEN: 'Open: ask the CPA' }[r.ei] ?? '')}</dd>`
      + `<dt>Record</dt><dd>Version ${e(x.versions?.[0]?.version)}, valid from ${e(x.versions?.[0]?.effective_from)}</dd></dl>`
      + `<details${x.sin === 'MISSING' ? ' open' : ''}><summary>${x.sin === 'MISSING' ? 'Enter' : 'Replace'} the social insurance number</summary>${ctx.form('sin', hidden('employee_id', x.employee_id)
        + input('sin', 'Social insurance number', { secret: true, pattern: '[0-9]{3}[ \\-]?[0-9]{3}[ \\-]?[0-9]{3}', max: 11, hint: 'Stored encrypted. This page shows only the last three digits.' }), 'Store the number')}</details>`
      + `<details><summary>Change the employee</summary>${employeeForm(ctx, x)}</details><details><summary>Pay from before this system${x.opening ? '' : ' (none entered)'}</summary>`
      + `<p>Only when this employee was paid in the same calendar year before the first pay period here.</p>${openingForm(ctx, x)}</details></section>`;
  }).join('');
  return { status: 200, body: `<section class="panel"><h2>What to do now</h2>${openHtml(ctx, st.open)}</section>${outsideHtml(ctx, st)}`
    + `${y && spans.length ? '' : `<p>The page Settings holds the fiscal year of the company. <a href="/app/c/${e(cid)}/settings">Open Settings</a></p>`}`
    + check + `<h2 id="periods">Pay periods</h2>${periods ? `<table><tr><th>Period</th><th>Pay date</th><th>Paid</th><th>State</th><th class="num">Timesheets</th><th class="num">Final pay slips</th></tr>${periods}</table>` : '<p>No pay period in this year.</p>'}`
    + `<details${st.employees.length && !last ? ' open' : ''}><summary>Open a pay period</summary><p>One timesheet for each employee is written to the folder 50-Corp-Reports. The employee fills it in, and the file goes into the timesheet folder of the Inbox. An empty form without names is written as well.</p>`
    + `${ctx.form('period', `<div class="fields">${input('frequency', 'Pay period', { options: FREQUENCY, value: last?.frequency ?? st.employees[0]?.record?.frequency })}${input('start_date', 'First day', { date: true })}${input('end_date', 'Last day', { date: true })}`
      + `${input('pay_date', 'Pay date', { date: true, hint: 'The rates of this day apply' })}</div>`, 'Open the pay period and write the timesheets')}</details>${papersHtml(ctx, st, st.employees.map((x) => [x.code, `${x.code} ${x.record?.name ?? ''}`]))}${differencesHtml(ctx, st)}`
    + `<h2 id="remittances">Remittances to the CRA</h2>${st.remittances.length ? `<table><tr><th>Period</th><th>Due</th><th class="num">Pay slips</th><th class="num">To pay</th><th class="num">Paid</th><th class="num">Difference</th><th>Bank</th></tr>${st.remittances.map((r) => remittanceHtml(ctx, r)).join('')}</table>` : '<p>None in this year.</p>'}`
    + '<p class="lead">You pay the CRA yourself. The bank statement proves the payment.</p>'
    + `<h2 id="employees">Employees</h2>${people || '<p>No employee yet.</p>'}<details${people ? '' : ' open'}><summary>Add an employee</summary>${employeeForm(ctx)}</details>`
    + `<h2 id="rates">Rates</h2><p>The rates come from the CRA. You confirm each edition once before its first use.</p>${ratesHtml(ctx, st.rates, touched.length ? touched : [year])}`
    + `<h2 id="settings">How often you pay the CRA</h2><p>Now: ${e(nameOf(REMITTER, st.settings.remitter))}. The CRA tells the company its type by letter.</p><details><summary>Change it</summary>${ctx.form('settings', `<div class="fields">${input('remitter', 'Remitter type', { options: REMITTER, value: st.settings.remitter })}`
      + `${input('effective_from', 'Valid from', { date: true, hint: 'The first day of a month; for quarterly, of a quarter' })}</div>`, 'Save the type')}</details>`
    + '<p>Employer health tax and workplace insurance (WSIB) are not calculated.</p>'
    + `<h2 id="reports">Reports</h2><p>Each one is written to the company folder in Google Drive. The register and the remittances go by fiscal year. The CRA wants the T4 by calendar year; a T4 draft is prepared for CPA review and is not filed.</p>`
    + spans.map((s) => `${spans.length > 1 ? `<h3>Fiscal year ${e(s.start_date)} to ${e(s.end_date)}</h3>` : y ? `<p>${yearName(y)}</p>` : ''}<div class="row">${REPORT.slice(0, 2).map(([k, t]) => ctx.form('report', hidden('report', k)
      + hidden('year', year) + (s.recorded ? hidden('period_end', s.end_date) : ''), t, 'play', true)).join('')}</div>`).join('')
    + `<div class="row">${t4Years(spans).map((y) => ctx.form('report', hidden('report', 'T4_DRAFTS') + hidden('year', y), `T4 drafts, calendar year ${y}`, 'play', true)).join('')}`
    + `${ctx.form('report', hidden('report', 'EMPLOYEE_LIST'), 'Employee list', 'play', true)}</div>` };
}

// every label a page can show by a code; a Node test checks that each one has its Chinese entry
export const payrollLabels = () => [FIELD_TEXT, FINDING, CODES, RULES, OPEN_TEXT, PERIOD_STATE, LINE_STATE, PAPER_STATE, HOUR, PAPER_FINDING, FILE_STATE, REMIT, ...[APPROVAL, FREQUENCY, REMITTER, KIND, OPENING, REPORT, FIGURES].map((x) => Object.fromEntries(x.map(([k, t]) => [k, t])))]
  .flatMap((x) => Object.values(x));

const LINE_STATE = { DRAFT: 'Draft', STALE: 'Calculate again', FINAL: 'Final' };
const days = (from, to) => {
  const out = [];
  for (let d = Date.parse(`${from}T00:00:00Z`), z = Date.parse(`${to}T00:00:00Z`); d <= z && out.length < 40; d += 86400000) out.push(new Date(d).toISOString().slice(0, 10));
  return out;
};
const WEEKDAY = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

function hoursForm(ctx, t, s) {
  const row = (d) => `<tr><td>${WEEKDAY[new Date(`${d}T00:00:00Z`).getUTCDay()]} ${d}${hidden('date', d)}</td>${DAY.map((k) => `<td><input type="text" name="${k}" aria-label="${e(`${k} hours, ${d}`)}" pattern="[0-9]{1,2}(\\.[0-9]{1,2})?" maxlength="5" inputmode="decimal" autocomplete="off"></td>`).join('')}</tr>`;
  return ctx.form('timesheet', `${hidden('timesheet_id', s.timesheet_id)}<table><tr><th>Day</th>${DAY.map((k) => `<th>${e(words(k.toUpperCase()))}</th>`).join('')}</tr>${days(t.start_date, t.end_date).map(row).join('')}</table>`
    + input('reason', 'Where the hours come from', { max: 500, hint: 'For example: paper timesheet signed by the employee' }), 'Record these hours');
}

// One pay period; `st` is payroll_status's result for it
export function periodHtml(st, csrf, cid) {
  if (!st.ok) return { status: st.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(payrollRefusal(st))}</p>` };
  const t = st.periods[0];
  if (!t) return { status: 404, body: '<p>This pay period does not exist in this company.</p>' };
  const ctx = context(cid, csrf, st, t.period_id);
  const period = hidden('period_id', t.period_id);
  const sheets = (t.timesheets ?? []).map((s) => `<tr><td translate="no">${e(s.employee_code)} ${e(s.name)}</td><td>${e({ WAITING: 'Waits for the filled in file', ACCEPTED: 'Accepted', REFUSED: 'Not right', NOT_ORDERED: 'Not written' }[s.state] ?? words(s.state))}`
    + `${s.state === 'REFUSED' ? findings(s.findings) : ''}</td><td class="num">${e(s.hours ?? '')}</td><td>${e(s.basis === 'FILE' ? 'Read from the file' : s.basis ? 'Entered and confirmed' : '')}</td></tr>`).join('');
  const finals = t.lines.filter((l) => l.state === 'FINAL').length;
  const enter = (t.timesheets ?? []).filter((s) => s.timesheet_id && !t.lines.some((l) => l.state === 'FINAL' && l.employee_code === s.employee_code))
    .map((s) => `<details><summary>Enter the hours of ${e(s.employee_code)} here${s.state === 'ACCEPTED' ? ' again' : ''}</summary>${hoursForm(ctx, t, s)}</details>`).join('');
  const papers = (st.documents ?? []).map((d) => [d.source_id, d.name]);
  const sheetFiles = (t.files ?? []).filter((o) => /^TIMESHEET(_EMPTY)?$/.test(o.report) && !o.replaced);
  const forms = sheetFiles.length ? `<details><summary>The timesheets to fill in</summary>${written(sheetFiles)}</details>` : '';
  const slips = t.lines.map((l) => {
    const f = l.figures;
    const back = l.returned;
    const diff = (back?.differences ?? []).map((d) => `<li>${e(nameOf(FIGURES, d.figure))}: calculated ${e(amount(d.calculated))}, on the pay slip ${e(amount(d.pay_slip))}</li>`).join('');
    return `<section class="card"><h3>${data(`${l.employee_code} ${l.name}`)}: <span>${e(LINE_STATE[l.state] ?? words(l.state))}</span></h3><table><tr>${FIGURES.map(([, n]) => `<th class="num">${e(n)}</th>`).join('')}</tr><tr>${FIGURES.map(([k]) => `<td class="num">${e(amount(f[k]))}</td>`).join('')}</tr></table>`
      + `<p>The employer pays CPP ${e(amount(f.employer_cpp))}, CPP2 ${e(amount(f.employer_cpp2))} and EI ${e(amount(f.employer_ei))}. Vacation pay still owed: ${e(amount(f.vacation_balance))}.</p>`
      + `${back?.result === 'DIFFERENT' ? `<p class="notice bad">The pay slip put back differs. Correct the timesheet or the amounts and calculate again, or approve the pay run with a reason.</p><ul>${diff}</ul>` : ''}`
      + `${l.final_at ? `<p>Final since ${e(when(l.final_at))}.</p>` : ''}`
      + `<details><summary>How it was calculated</summary><table><tr><th>Item</th><th>Calculation</th><th class="num">Amount</th></tr>${(l.steps ?? []).map(([a, b, c]) => `<tr><td>${e(a)}</td><td translate="no">${e(b)}</td><td class="num">${e(amount(typeof c === 'number' ? c.toFixed(2) : c))}</td></tr>`).join('')}</table><p>Rates: ${e(l.pack)}</p></details>`
      + `${l.state === 'DRAFT' ? `<details><summary>Compare with a pay slip from elsewhere</summary><p>Only when this pay was already paid with another pay slip: put it in the timesheet folder of the Inbox, process the Inbox, and enter its figures here. When they agree with the calculation, this pay slip is final.</p>${papers.length
        ? ctx.form('returned', `${hidden('pay_line_id', l.pay_line_id)}<div class="fields">${input('source_id', 'Document', { options: papers })}${FIGURES.map(([k, n]) => money(k, n, { hint: '' })).join('')}</div>`, 'Compare with the calculation')
        : '<p>No such document has been read yet.</p>'}</details>` : ''}</section>`;
  }).join('');
  const amounts = t.amounts.map((a) => `<tr><td translate="no">${e(a.employee_code)}</td><td>${e(nameOf(KIND, a.kind))}</td><td class="num">${e(amount(a.amount))}</td><td translate="no">${e(a.reason)}</td></tr>`).join('');
  const staff = (t.timesheets ?? []).map((s) => [s.employee_code, `${s.employee_code} ${s.name ?? ''}`]);
  const entry = (t.entry ?? []).map((x) => `<tr><td>${e(x.title)}</td><td class="num">${e(Number(x.debit) ? amount(x.debit) : '')}</td><td class="num">${e(Number(x.credit) ? amount(x.credit) : '')}</td></tr>`).join('');
  return { status: 200, body: `<p><a class="button quiet" href="${ctx.at}">${icon('back')}Payroll</a></p><dl><dt>Period</dt><dd>${e(t.start_date)} to ${e(t.end_date)}</dd><dt>Pay date</dt><dd>${e(t.pay_date)}</dd>`
    + `<dt>State</dt><dd>${e(PERIOD_STATE[t.state] ?? words(t.state))}</dd></dl><h2>Timesheets</h2><table><tr><th>Employee</th><th>State</th><th class="num">Hours</th><th>How</th></tr>${sheets}</table>${forms}${enter}${(st.papers ?? []).length ? papersHtml(ctx, st, []) : ''}${differencesHtml(ctx, st)}`
    + `<h2>Amounts besides the hours</h2>${amounts ? `<table><tr><th>Employee</th><th>What</th><th class="num">Amount</th><th>Reason</th></tr>${amounts}</table>` : '<p>None.</p>'}`
    + `${finals === t.lines.length && finals ? '' : `<details><summary>Add or change an amount</summary>${ctx.form('amount', `${period}<div class="fields">${input('employee_code', 'Employee', { options: staff })}${input('kind', 'What', { options: KIND })}`
      + `${money('amount', 'Amount', { optional: true, hint: 'Empty: take the amount out again' })}${input('reason', 'Reason', { max: 300 })}</div>`, 'Save the amount')}</details>`}`
    + `<h2>Pay slips</h2>${slips || '<p>Not calculated yet.</p>'}${t.state === 'FINAL' ? '' : ctx.form('calculate', period, t.lines.length ? 'Calculate again' : 'Calculate the pay', 'play', t.approval?.state === 'READY')}${approvalHtml(ctx, t)}${noticeHtml(ctx, t)}`
    + `${entry && t.own ? `<h2>${t.entry_no ? 'Entry in the books' : 'Entry for the books'}</h2><table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${entry}</table>${t.entry_no ? `<p class="row"><a class="button quiet" href="/app/c/${e(cid)}/transactions?id=${e(t.entry_no)}">${icon('link')}Open the transaction</a></p>` : '<p>The approval of the pay run enters it in the books.</p>'}` : entry ? `<h2>Entry for the ledger</h2><table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${entry}</table><p>The entry is proposed with the account names of your ledger, approved on the page Decisions, and made in the ledger by hand.</p>` : ''}`
    + `${(t.proposals ?? []).map((q) => `<p><a href="/app/p/${e(cid)}/${e(q.proposal_id)}">Proposal: ${e(words(q.status))}</a></p>`).join('')}`
    + `${finals ? `<h2>Correct a final pay period</h2><details><summary>Open it again</summary><p>Its pay slips become drafts. After the correction you approve the pay run again; the new pay slips then replace the earlier ones, which are kept.</p>${ctx.form('reopen', period + input('reason', 'Reason', { max: 300 }), 'Open the pay period again', 'refresh', true)}</details>` : ''}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const pick = (form, keys, blank = false) => Object.fromEntries(keys.map((k) => [k, String(form.get(k) ?? '').trim()]).filter(([, v]) => blank || v !== ''));

// what a confirmed timesheet did to the pay periods of its days
function decided(r) {
  if (r.paper?.state === 'REFUSED') return 'The timesheet is refused. Its hours do not count.';
  const n = (states) => (r.periods ?? []).filter((x) => states.includes(x.state)).length;
  return ['The hours are confirmed.', n(['ACCEPTED']) ? `Pay periods with all hours: ${n(['ACCEPTED'])}.` : '', n(['DAYS_MISSING']) ? `Pay periods with days still missing: ${n(['DAYS_MISSING'])}.` : '',
    n(['FINAL', 'LOCKED']) ? 'An approved pay run is not changed; the differences are listed on this page.' : ''].filter(Boolean).join(' ');
}

// The tool call of one form: { tool, input, say(result) }; null when the action is not known
const ACTIONS = {
  employee: (f) => {
    const v = pick(f, EMPLOYEE, true);
    for (const k of ['td1_federal', 'td1_ontario']) v[k] ||= 'BASIC';
    return { tool: 'employee_set', input: { ...pick(f, ['employee_id']), ...v }, say: (r) => `${r.code} is saved, version ${r.version}.` };
  },
  settings: (f) => ({ tool: 'payroll_settings_set', input: pick(f, ['remitter', 'effective_from']), say: () => 'The remitter type is saved.' }),
  rates: (f) => ({ tool: 'payroll_rates_confirm', input: pick(f, ['pack']), say: () => 'The rates are confirmed and may be used.' }),
  period: (f) => ({ tool: 'payroll_period_open', input: pick(f, ['frequency', 'start_date', 'end_date', 'pay_date']),
    say: (r) => `The pay period is open; ${r.timesheets} timesheets are being written to Google Drive.` }),
  timesheet: (f) => {
    const cols = Object.fromEntries(['date', ...DAY].map((k) => [k, f.getAll(k).map((x) => String(x).trim())]));
    return { tool: 'timesheet_record', input: { ...pick(f, ['timesheet_id', 'reason']), rows: cols.date.slice(0, 40).map((d, i) => Object.fromEntries(['date', ...DAY].map((k) => [k, cols[k][i] ?? '']))) },
      say: (r) => `The hours are recorded: ${r.hours ?? 'the same hours as before'}.` };
  },
  amount: (f) => ({ tool: 'payroll_amount_set', input: { amount: 'NONE', ...pick(f, ['period_id', 'employee_code', 'kind', 'amount', 'reason']) }, say: (r) => (r.amount ? 'The amount is saved.' : 'The amount is taken out.') }),
  opening: (f) => ({ tool: 'payroll_opening_set', input: pick(f, ['employee_id', 'until', ...OPENING.map(([k]) => k)]), say: (r) => `The figures of ${r.year} until ${r.until} are saved.` }),
  calculate: (f) => ({ tool: 'payroll_calculate', input: pick(f, ['period_id']), say: () => 'The pay is calculated. Look at it and approve the pay run.' }),
  approve: (f) => ({ tool: 'payroll_approve', input: pick(f, ['period_id', 'content_sha256', 'reason']),
    say: (r) => (r.state === 'APPROVED' ? `The pay run is approved. ${r.pay_slips} pay slips and the payment notice are being written to Google Drive.` : 'The files are being written to Google Drive again.') }),
  paper: (f) => {
    const cols = Object.fromEntries(['date', ...DAY].map((k) => [k, f.getAll(k).map((x) => String(x).trim())]));
    return { tool: 'timesheet_submit', input: { ...pick(f, ['employee_code', 'source_id', 'approval', 'approved_by', 'printed_total', 'note']),
      days: cols.date.slice(0, 40).map((d, i) => Object.fromEntries(['date', ...DAY].map((k) => [k, cols[k][i] ?? '']))).filter((x) => Object.values(x).some(Boolean)) },
    say: (r) => (r.state === 'DUPLICATE' ? 'The same hours are there already from another timesheet. They count once.' : r.state === 'UNCHANGED' ? 'This timesheet is recorded already.' : 'The timesheet is recorded. Confirm its hours below.') };
  },
  decide: (f) => ({ tool: 'timesheet_decide', input: pick(f, ['paper_id', 'content_sha256', 'decision', 'reason']), say: (r) => decided(r) }),
  outside: (f) => ({ tool: 'wage_outside_set', input: { year: Number(f.get('year')), ...pick(f, ['answer', 'note']) }, say: (r) => (r.answer === 'NONE' ? 'Your answer is saved.' : 'Your answer is saved. Enter the figures with each employee, under Pay from before this system.') }),
  returned: (f) => ({ tool: 'payslip_return', input: { ...pick(f, ['pay_line_id', 'source_id']), figures: pick(f, FIGURES.map(([k]) => k)) },
    say: (r) => (r.returned?.result === 'DIFFERENT' ? 'The figures differ from the calculation; see below.' : 'The figures agree with the calculation.') }),
  reopen: (f) => ({ tool: 'payroll_reopen', input: pick(f, ['period_id', 'reason']), say: () => 'The pay period is open again.' }),
  remittance: (f) => ({ tool: 'payroll_remittance_match', input: { ...pick(f, ['period_from', 'line_id']), ...(f.get('withdraw') === 'true' ? { withdraw: true } : {}) },
    say: () => (f.get('withdraw') === 'true' ? 'The bank line is no longer matched.' : 'The bank line proves this remittance.') }),
  report: (f) => ({ tool: 'output_request', input: { report: String(f.get('report') ?? ''), ...(f.get('report') === 'EMPLOYEE_LIST' ? {} : { fiscal_year: Number(f.get('year')), ...pick(f, ['period_end']) }) },
    say: (r) => (r.state === 'NOT_APPLICABLE' ? 'There is no payroll in this year, so no report is made.' : 'The report is being written to Google Drive; it is there in a minute or two.') }),
};

// One form of the pages. deps: { call(tool, input), seal(company, employee, typed) } -> { view, text, ok }
export async function payrollPost(action, form, cid, { call, seal }) {
  const back = String(form.get('back') ?? '');
  const view = UUID_RE.test(back) ? `payroll/${back}` : 'payroll';
  const no = (r) => ({ view, ok: false, text: `Not done: ${payrollRefusal(r)}.` });
  if (action === 'sin') {
    const employee = String(form.get('employee_id') ?? '');
    const s = await seal(cid, employee, form.get('sin'));
    if (s.refused) return no({ code: s.refused === 'KEY' ? 'E-SIN-KEY' : 'E-SIN' });
    const r = await call('employee_sin_set', { company_id: cid, employee_id: employee, ...s });
    return r.ok ? { view, ok: true, text: `The number of ${r.code} is stored, encrypted.` } : no(r);
  }
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  const r = await call(a.tool, { company_id: cid, ...a.input });
  return r.ok ? { view, ok: true, text: a.say(r) } : no(r);
}
