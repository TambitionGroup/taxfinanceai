// R1B-REV-012: the web view Decisions. A decision reserved to the user (a year status step, a NOT_APPLICABLE mark, a
// bank line's classification, a match, a rate, a GIFI code, a CPA adjustment, a rule set...) that an AI host proposed
// waits here as a PENDING decision: the tool, the input, the subject it is bound to and the dry-run preview. The user
// confirms it with the hash shown (decision_confirm) or declines it (decision_decline); both are K3 tools of the web
// channel, which decide. A decision whose subject changed since it was proposed is refused (E-DECISION-STALE).
import { escapeHtml as e } from './util.js';
import { facts, icon, unknown, when, words } from './look.js';
import { labelOf } from './register_view.js';

export function decisionRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const text = {
    'E-DECISION-STALE': 'what this decision is about changed after it was proposed; ask your AI assistant to propose '
      + 'it again',
    'E-DECISION-CHANGED': 'the decision shown is not the one recorded; open Decisions again',
    'E-STATE-TRANSITION': 'the decision was already confirmed or declined',
    'E-USER-ACTION-REQUIRED': 'only you can do this, in this web application',
    'E-NOT-FOUND': 'not found in this company',
  }[code];
  return text ?? unknown(code);
}

const json = (v) => `<pre>${e(JSON.stringify(v ?? null, null, 2))}</pre>`;

const TITLES = { todo_add: 'New to-do', todo_close: 'Closing a to-do' };  // where the name of the tool is no heading
const toolText = (t) => TITLES[t] ?? words(String(t).toUpperCase());

// R-044: the decisions stand in four groups, each with the way to the page it comes from. The first name that fits counts.
const GROUPS = [
  [/^(invoice_)/, 'Figures', 'invoices', 'Invoices'],
  [/^(payroll_|timesheet_|payslip_|employee_)/, 'Figures', 'payroll', 'Payroll'],
  [/^(line_|match_|transfer_|classification_|reconciliation_|ledger_|statement_)/, 'Figures', 'ledger', 'Ledger Reports'],
  [/^(coa_|cpa_|gst_|workpaper_|tax_)/, 'Tax', 'cpa', 'CPA area'],
  [/^(expected_|source_|extraction_|reference_|manual_)/, 'Documents', 'processed', 'Processed'],
  [/./, 'Company data', 'settings', 'Settings'],
];
const groupOf = (tool) => GROUPS.find(([re]) => re.test(tool));
const ORDER = ['Company data', 'Documents', 'Figures', 'Tax'];
// The names of the values a decision records, as they stand on its card. A person confirms by them, so every field has its name
// here: the register words are only for the registers, and a field that means something else in one tool is named for that tool.
const NAMES = { account: 'Ledger account', account_code: 'Ledger account', account_id: 'Account', account_kind: 'Account kind', accounts: 'Ledger accounts', act: 'Action', action: 'Action', active: 'Active',
  activity: 'Activity', address: 'Address', adjustment_id: 'Adjustment', area_id: 'Office area', cipher: 'Encrypted number', match_id: 'Matched item', after_cents: 'Cents a kilometre after 5,000 km', all: 'All files', amount: 'Amount', answer: 'Answer', answers: 'Answers', areas: 'Rooms',
  associated_sales: 'Sales of associated companies', benefit: 'Taxable benefit', bonus: 'Bonus', bonus_f5: 'Deduction on the bonus', business_area: 'Business area', category: 'Category', checklist_sha256: 'Checklist',
  class: 'Class', code: 'Code', columns: 'Columns of the file', contains: 'Description contains', cpp: 'CPP', cpp2: 'CPP2', cpp_months: 'CPP months', cpp_reason: 'Reason for CPP', currency: 'Currency',
  date: 'Date', date_format: 'Date format', day: 'Day', deadline_id: 'Deadline', decision: 'Decision', dental_code: 'Dental benefit code', description: 'Description', detail: 'Details', direction: 'Direction',
  distance: 'Distance', document_id: 'Document', done: 'Done', effective_from: 'From', ei: 'EI', ei_reason: 'Reason for EI', employee_code: 'Employee', employee_id: 'Employee', employer_cpp: 'CPP of the employer',
  employer_cpp2: 'CPP2 of the employer', employer_ei: 'EI of the employer', end_date: 'Ended on', entries: 'Entries', entry_date: 'Entry date', event_id: 'Record', evidence: 'Evidence', evidence_source_id: 'Document of the evidence',
  extra_tax: 'Extra tax each pay', file_id: 'File', files: 'Files', first_cents: 'Cents a kilometre up to 5,000 km', fiscal_year: 'Fiscal year', folder: 'Folder', frequency: 'Pay frequency', from: 'From', from_date: 'First day',
  functional_amount: 'Amount in the currency of the company', functional_currency: 'Currency of the company', fx_rates: 'Exchange rates', gifi_code: 'GIFI code', gmail: 'Gmail address', gross: 'Gross pay', group: 'Group', holiday: 'Holiday hours',
  holiday_rule: 'Holiday pay rule', host_label: 'Assistant', includes: 'Included in the rent', insurable: 'Insurable earnings', item_id: 'Entry', items: 'Items', key: 'Key', kind: 'Kind', kinds: 'Kinds', landlord: 'Landlord',
  language: 'Language of the reminders', last3: 'Last three digits', ledger_account: 'Account of the outside ledger', ledger_accounts: 'Ledger accounts', line_id: 'Bank line', lines: 'Lines', locator: 'Adjustment in the report', mark: 'Mark', materiality: 'Materiality threshold',
  method: 'Method', month: 'Month', month_limit: 'Hours of use a month', months: 'Months', name: 'Name', names: 'Names on the bills', net: 'Net pay', not_excluded: 'Not an excluded business', note: 'Note',
  ontario_90: 'At least 90% of the driving in Ontario', opening_km: 'Business kilometres before the first report', origin_item_id: 'Open item', other_account: 'Other account', outside: 'Prepared elsewhere', overtime: 'Overtime hours',
  overtime_rule: 'Overtime rule', owner: 'Owner of the vehicle', pack: 'Rate pack', parent_id: 'Account above', part: 'Reports', pay_basis: 'Pay basis', payer: 'Paid by', pensionable: 'Pensionable earnings', percent: 'Business share, percent', period_date: 'A day of the period',
  period_end: 'Year or period to', period_id: 'Period', place: 'Place of the CPA entry', purpose: 'Purpose', question: 'Question', rate: 'Rate', rate_date: 'Day of the rate', read_on: 'Read on', reason: 'Reason', reason_class: 'Kind of reason', record_id: 'Reading of the report',
  regular: 'Regular hours', relation: 'Relation', remind_days: 'Days of notice', remitter: 'CRA remitter type', rent: 'Rent', report_id: 'Export', request_id: 'Request', revision: 'Revision', rows: 'Rows', rules: 'Rules',
  shareholder_account: 'Shareholder account', side: 'Side', size: 'Area', slot_start: 'Expected from', source: 'Source', source_id: 'Document', source_url: 'Source page', start_date: 'Started on', stated_percent: 'Business share as stated, percent',
  statement_id: 'Statement', subject: 'About', target: 'Matched with', target_entry_key: 'Ledger entry', tax: 'Income tax', tax_account: 'GST/HST account', td1_federal: 'TD1 federal amount', td1_ontario: 'TD1 Ontario amount',
  timesheet_id: 'Timesheet', title: 'Title', to: 'To', to_date: 'Last day', to_state: 'New status', todo_id: 'To-do', todoist: 'Also to Todoist', tolerances: 'Tolerances', total_area: 'Total area', txn_amount: 'Transaction amount',
  txn_currency: 'Transaction currency', unit: 'Unit', unpaid: 'Unpaid hours', until: 'Figures up to', use: 'Use', vacation: 'Vacation pay', vacation_balance: 'Vacation pay owed', vacation_method: 'Vacation pay method',
  vacation_percent: 'Vacation pay, percent', values: 'Values', vehicle: 'Vehicle', week_hours: 'Hours a week', withdraw: 'Withdrawn', workpaper_id: 'Working paper', year: 'Year' };
// the same field, meaning something else in one tool
const TOOL_NAMES = {
  chart_account_set: { account_id: 'Account of the chart', name: 'Name of the account', names: 'Names in Chinese', version_no: 'Version seen' },
  client_set: { code: 'Company code' },
  employee_set: { rate: 'Pay rate' },
  gst_method_set: { category: 'Goods or services' },
  adjustment_place_set: { adjustment_id: 'CPA entry', report_id: 'Ledger report' },
  inbox_decide: { reason: 'Note' },
  invoice_answer: { code: 'Question code', period_end: 'Year to' },
  invoice_settings_set: { kinds: 'Account kinds', names: 'Other names of the company' },
  mileage_record: { rows: 'Trips', from: 'From', to: 'To', act: 'Activity' },
  office_set: { kinds: 'Own share for one cost' },
  reconciliation_rules_set: { rate: 'Exchange rate' },
  timesheet_record: { rows: 'Days', vacation: 'Vacation hours' },
  vehicle_set: { payer: 'Tolls and parking paid by' },
};
// what stands around the values of a register entry; the values themselves have the register names, by their kind
const ENTRY = ['entries', 'item_id', 'kind', 'values', 'source_id', 'reason', 'withdraw', 'host_label'];
export function cardName(tool, k, kind) {
  if (tool === 'register_set') return ENTRY.includes(k) ? NAMES[k] : labelOf(kind, k);
  return TOOL_NAMES[tool]?.[k] ?? NAMES[k];
}
// a key that is a code (a kind of cost) reads as its word; an account or a year stays as it is
const nameOf = (tool) => (k, kind) => cardName(tool, k, kind)
  ?? (/^[A-Z][A-Z_]+$/.test(k) ? words(k) : k.replace(/_minor$/, '').replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase()));
export const decisionLabels = () => [...Object.values(NAMES), ...Object.values(TOOL_NAMES).flatMap((x) => Object.values(x)), ...Object.values(TITLES)];
// R-046: several decisions of one kind are confirmed together; an invoice never is
export const together = (tool) => !String(tool).startsWith('invoice_');

export function decisionsHtml(r, cid, csrf) {
  if (!r.ok) return { status: 409, body: `<p>${e(decisionRefusal(r))}</p>` };
  const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
  const open = (d) => together(d.tool) && d.subject_current !== 'CHANGED';
  const many = new Set(r.decisions.filter((d, i, all) => open(d) && all.some((x, j) => j !== i && open(x) && x.tool === d.tool)).map((d) => d.tool));
  const card = (d) => `<section class="card"><h2>${e(toolText(d.tool))}</h2>`
    + `<p>Proposed ${e(when(d.proposed_at))} through ${e(words(d.proposed_via))}.`
    + `${d.subject_current === 'CHANGED' ? ' <strong class="rose">Its subject changed since: it can only be declined.</strong>' : ''}</p>`
    // the values themselves stand on the card: nobody confirms an amount that was not shown (review of step 2, B1)
    + `<h3>What will be recorded</h3>${facts(d.input, nameOf(d.tool)) || '<p>No value is entered.</p>'}`
    + `<h3>What it will do</h3>${facts(d.preview) || '<p>See the technical details.</p>'}`
    + `<p><a href="/app/c/${e(cid)}/${groupOf(d.tool)[2]}">Open the page ${groupOf(d.tool)[3]}</a></p>`
    + (open(d) && many.has(d.tool) ? `<p><label><input type="checkbox" name="pick" value="${e(d.decision_id)}:${e(d.decision_sha256)}" form="together-${e(d.tool)}"> Mark to confirm together</label></p>` : '')
    + `<div class="row"><form method="post" action="/app/decision/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}${hidden('decision_sha256', d.decision_sha256)}`
    + `<button${d.subject_current === 'CHANGED' ? ' disabled' : ''}>${icon('yes')}Confirm</button></form>`
    + `<form method="post" action="/app/decision/decline" class="row">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}<label>Reason (optional) <input name="reason" maxlength="400"></label> `
    + `<button class="quiet">${icon('no')}Decline</button></form></div>`
    + `<details><summary>Technical details</summary><h4>Tool</h4><p><code>${e(d.tool)}</code></p><h4>Request</h4>${json(d.input)}<h4>Bound to</h4>${json(d.subject)}`
    + `<h4>Dry run</h4>${json(d.preview)}<p>Decision SHA-256 <code>${e(d.decision_sha256)}</code></p></details></section>`;
  const rows = ORDER.map((group) => {
    const mine = r.decisions.filter((d) => groupOf(d.tool)[1] === group);
    if (!mine.length) return '';
    const bars = [...new Set(mine.map((d) => d.tool))].filter((t) => many.has(t)).map((t) => `<form method="post" action="/app/decision/together" id="together-${e(t)}" class="row">`
      + `${hidden('csrf', csrf)}${hidden('company_id', cid)}<button>${icon('yes')}Confirm the marked ones</button> <span>${e(toolText(t))}</span></form>`).join('');
    return `<p class="lead">${group}</p>${bars}${mine.map(card).join('')}`;
  }).join('');
  return {
    status: 200,
    body: (rows || '<p>No decision waits for you.</p>')
      + '<p class="lead">Your AI assistant proposes these; only you decide them, here. Each one runs exactly as previewed.</p>',
  };
}

export function decisionInput(form) {
  const s = (k) => String(form.get(k) ?? '');
  const id = s('decision_id');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return { refused: 'E-INPUT' };
  return { id, sha: s('decision_sha256'), reason: s('reason').trim() };
}
