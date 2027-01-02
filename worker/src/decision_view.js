// R1B-REV-012: the web view Decisions. A decision reserved to the user (a year status step, a NOT_APPLICABLE mark, a
// bank line's classification, a match, a rate, a GIFI code, a CPA adjustment, a rule set...) that an AI host proposed
// waits here as a PENDING decision: the tool, the input, the subject it is bound to and the dry-run preview. The user
// confirms it with the hash shown (decision_confirm) or declines it (decision_decline); both are K3 tools of the web
// channel, which decide. A decision whose subject changed since it was proposed is refused (E-DECISION-STALE).
import { escapeHtml as e } from './util.js';
import { facts, icon, unknown, when, wordOf, words } from './look.js';
import { labelOf } from './register_view.js';
import { original } from './invoice_view.js';
import { findYear } from './years.js';
import { billSays } from './bill_codes.js';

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
  return text ?? billSays(r) ?? unknown(code);
}

const json = (v) => `<pre>${e(JSON.stringify(v ?? null, null, 2))}</pre>`;

const TITLES = { todo_add: 'New to-do', todo_close: 'Closing a to-do', fx_rate_set: 'Own exchange rate', line_answer: 'What bank lines are for', letter_text_set: 'Text of a letter' };  // where the name of the tool is no heading
const toolText = (t) => TITLES[t] ?? words(String(t).toUpperCase());

// R-044: the decisions stand in four groups, each with the way to the page it comes from. The first name that fits counts.
const GROUPS = [
  [/^(invoice_|supplier_document_)/, 'Figures', 'invoices', 'Invoices'],
  [/^(payroll_|timesheet_|payslip_|employee_)/, 'Figures', 'payroll', 'Payroll'],
  [/^(office_|vehicle_|mileage_|cost_)/, 'Figures', 'costs', 'Office and vehicle'],
  [/^line_answer$/, 'Figures', 'bookkeeping', 'Bookkeeping'],
  [/^(line_|match_|transfer_|classification_|reconciliation_|ledger_|statement_|adjustment_)/, 'Figures', 'ledger', 'Ledger and comparison'],
  [/^register_/, 'Figures', 'registers', 'Registers'],
  [/^fx_/, 'Figures', 'rates', 'Exchange rates'],
  [/^gst_/, 'Tax', 'gst', 'GST/HST'],
  [/^(coa_|chart_|cpa_|workpaper_|tax_|year_|paper_|letter_)/, 'Tax', 'cpa', 'CPA area'],
  [/^inbox_/, 'Documents', 'inbox', 'Inbox'],
  [/^(expected_|source_|extraction_|reference_|manual_)/, 'Documents', 'processed', 'Processed'],
  [/^todo_/, 'Company data', 'confirm#todos', 'Confirmation'],
  [/^calendar_/, 'Company data', 'calendar', 'Calendar'],
  [/^client_/, 'Company data', '', 'Companies and clients'],
  [/./, 'Company data', 'settings', 'Settings'],
];
const groupOf = (tool) => GROUPS.find(([re]) => re.test(tool));
const ORDER = ['Company data', 'Documents', 'Figures', 'Tax'];
// the page a decision comes from, in the fiscal year it is about
function pageOf(d, cid, years) {
  const [, , page, name] = groupOf(d.tool);
  if (!page) return ['/app/clients', name];
  const { fiscal_year: no, period_end: end, side } = d.input ?? {};
  const y = no || end ? findYear(years, no, end) : null;
  const q = new URLSearchParams({ ...(page === 'invoices' && /^(INCOME|EXPENSE)$/.test(side ?? '') ? { side } : {}), ...(y ? { year: y.name } : {}) });
  const [path, mark] = page.split('#');
  return [`/app/c/${cid}/${path}${q.size ? `?${q}` : ''}${mark ? `#${mark}` : ''}`, name];
}
// The names of the values a decision records, as they stand on its card. A person confirms by them, so every field has its name
// here: the register words are only for the registers, and a field that means something else in one tool is named for that tool.
const NAMES = { account: 'Ledger account', account_code: 'Ledger account', account_id: 'Account', account_kind: 'Account kind', accounts: 'Ledger accounts', act: 'Action', action: 'Action', active: 'Active',
  activity: 'Activity', address: 'Address', adjustment_id: 'Adjustment', area_id: 'Office area', cipher: 'Encrypted number', match_id: 'Matched item', after_cents: 'Cents a kilometre after 5,000 km', all: 'All files', amount: 'Amount', answer: 'Answer', answers: 'Answers', areas: 'Rooms', ask_days: 'Days between two requests for a missing paper',
  associated_sales: 'Sales of associated companies', benefit: 'Taxable benefit', body: 'Text', bonus: 'Bonus', bonus_f5: 'Deduction on the bonus', business_area: 'Business area', category: 'Category', checklist_sha256: 'Checklist',
  class: 'Class', code: 'Code', codes: 'CRA codes', columns: 'Columns of the file', contains: 'Description contains', cost: 'Whose cost', cpp: 'CPP', cpp2: 'CPP2', cpp_months: 'CPP months', cpp_reason: 'Reason for CPP', currency: 'Currency',
  date: 'Date', date_format: 'Date format', day: 'Day', deadline_id: 'Deadline', decision: 'Decision', dental_code: 'Dental benefit code', description: 'Description', detail: 'Details', direction: 'Direction',
  distance: 'Distance', document_id: 'Document', document_kind: 'Kind of document', done: 'Done', effective_from: 'From', ei: 'EI', ei_reason: 'Reason for EI', employee_code: 'Employee', employee_id: 'Employee', employer_cpp: 'CPP of the employer',
  employer_cpp2: 'CPP2 of the employer', employer_ei: 'EI of the employer', end_date: 'Ended on', entries: 'Entries', entry_date: 'Entry date', event_id: 'Record', evidence: 'Evidence', evidence_source_id: 'Document of the evidence',
  extra_tax: 'Extra tax each pay', file_id: 'File', files: 'Attached files', first_cents: 'Cents a kilometre up to 5,000 km', fiscal_year: 'Fiscal year', folder: 'Folder', frequency: 'Pay frequency', from: 'From', from_date: 'First day',
  functional_amount: 'Amount in the currency of the company', functional_currency: 'Currency of the company', fx_rates: 'Exchange rates', gifi_code: 'GIFI code', gmail: 'Gmail address', gross: 'Gross pay', group: 'Group', holiday: 'Holiday hours',
  holiday_rule: 'Holiday pay rule', host_label: 'Assistant', includes: 'Included in the rent', insurable: 'Insurable earnings', invoices: 'Invoices', item_id: 'Entry', items: 'Items', key: 'Key', kind: 'Kind', kinds: 'Kinds', landlord: 'Landlord',
  language: 'Language of the reminders', last3: 'Last three digits', ledger_account: 'Account of the outside ledger', ledger_accounts: 'Ledger accounts', line_id: 'Bank line', line_ids: 'Bank lines', lines: 'Lines', locator: 'Adjustment in the report', mark: 'Mark', materiality: 'Materiality threshold',
  method: 'Method', month: 'Month', month_limit: 'Hours of use a month', months: 'Months', name: 'Name', names: 'Names on the bills', net: 'Net pay', next_number: 'Next number of the series', not_excluded: 'Not an excluded business', note: 'Note',
  ontario_90: 'At least 90% of the driving in Ontario', opening_km: 'Business kilometres before the first report', origin_item_id: 'Open item', other_account: 'Other account', outside: 'Prepared elsewhere', overtime: 'Overtime hours',
  overtime_rule: 'Overtime rule', owner: 'Owner of the vehicle', pack: 'Rate pack', parent_id: 'Account above', part: 'Reports', pay_basis: 'Pay basis', payer: 'Paid by', pensionable: 'Pensionable earnings', percent: 'Business share, percent', period_date: 'A day of the period',
  period_end: 'Year or period to', period_id: 'Period', place: 'Place of the CPA entry', purpose: 'Purpose', question: 'Question', rate: 'Rate', rate_date: 'Day of the rate', read_on: 'Read on', reason: 'Reason', reason_class: 'Kind of reason', reason_code: 'Reason of the change', record_id: 'Reading of the report', reference: 'What it rests on',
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
  invoice_mark: { finding: 'Question of the review', asset: 'This is used for years', in_service: 'First day of use', class: 'CCA class' },
  invoice_answer: { code: 'Question code', period_end: 'Year to' },
  invoice_settings_set: { kinds: 'Account kinds', names: 'Other names of the company' },
  letter_text_set: { code: 'Letter' },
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
// the words of what a decision acts on, and of the amounts that its trial run worked out
const ABOUT = { file: 'File', folder: 'Folder', document: 'Document', account: 'Account', date: 'Date', description: 'Description', amount_minor: 'Amount', currency: 'Currency', bank_amount_minor: 'Bank amount', ledger_amount_minor: 'Amount in the ledger',
  difference_minor: 'Difference', lines: 'Lines', from: 'From', to: 'To', ledger_account: 'Ledger account', gifi_code: 'GIFI code', kind: 'Kind', entry: 'Entry', employee: 'Employee', pay_date: 'Pay date', todo: 'To-do', business_area: 'Business area',
  total_area: 'Total area', unit: 'Unit', deadline: 'Deadline', due: 'Due' };
const PREVIEW = { distance_km: 'Kilometres in all', employer_cpp_minor: 'CPP of the employer', employer_cpp2_minor: 'CPP2 of the employer', employer_ei_minor: 'EI of the employer' };
const previewName = (k) => PREVIEW[k] ?? wordOf(k);
export const decisionLabels = () => [EMPTY, ...Object.values(HELD), ...Object.values(ABOUT), ...Object.values(PREVIEW), ...Object.values(NAMES), ...Object.values(TOOL_NAMES).flatMap((x) => Object.values(x)), ...Object.values(TITLES)];
// R-046: several decisions of one kind are confirmed together; an invoice never is
export const together = (tool) => !String(tool).startsWith('invoice_');

// what the decision acts on, named by K3 (tfai_decision_about): files, documents, bank lines, open items, people, each with its original
const aboutHtml = (d) => ((d.about ?? []).length ? `<h3>What it acts on</h3><ul>${d.about.map((x) => `<li>${facts(x, (k) => ABOUT[k] ?? k)}${original(d.originals, x.source_id)}</li>`).join('')}</ul>` : '');
const EMPTY = 'Left empty: a value recorded before is removed';
// R-246: the user of a CPA reads which decisions wait and since when. What they change, with its amounts, comes with the release of the CPA.
// where a proposal came from, in words
const VIA = { MCP: 'your AI assistant', PWA: 'the web app' };
const HELD = { PENDING: 'Waits for your CPA', CONFIRMED: 'Confirmed', DECLINED: 'Declined' };
const heldHtml = (list) => (list.length ? `<section class="card"><table><tr><th>Decision</th><th>Proposed</th><th>State</th></tr>${list.map((d) => `<tr><td>${e(toolText(d.tool))}</td><td>${e(when(d.proposed_at))}</td><td>${HELD[d.state] ?? e(words(d.state))}</td></tr>`).join('')}</table></section>`
  : '<p>No decision waits for your CPA.</p>') + '<p class="lead">Your CPA decides these. You see the figures as soon as the CPA releases them.</p>';

export function decisionsHtml(r, cid, csrf, years = []) {
  if (!r.ok) return { status: 409, body: `<p>${e(decisionRefusal(r))}</p>` };
  if (r.held) return { status: 200, body: heldHtml(r.decisions) };
  const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
  const open = (d) => together(d.tool) && d.subject_current !== 'CHANGED';
  const many = new Set(r.decisions.filter((d, i, all) => open(d) && all.some((x, j) => j !== i && open(x) && x.tool === d.tool)).map((d) => d.tool));
  // R-223: on a wide window the question and the buttons stand on the left and stay in view, what the decision rests on stands on the right; on a
  // narrow one everything stands in one column, the values before the buttons (look.js, .decision)
  const card = (d) => `<section class="card decision"><div class="say"><div class="why"><h2>${e(toolText(d.tool))}</h2>`
    + `<p>Proposed ${e(when(d.proposed_at))} through ${e(VIA[d.proposed_via] ?? words(d.proposed_via))}.`
    + `${d.subject_current === 'CHANGED' ? ' <strong class="rose">Its subject changed since: it can only be declined.</strong>' : ''}</p>`
    + `<p><a href="${e(pageOf(d, cid, years)[0])}">Open the page ${pageOf(d, cid, years)[1]}</a></p>`
    + (open(d) && many.has(d.tool) ? `<p><label><input type="checkbox" name="pick" value="${e(d.decision_id)}:${e(d.decision_sha256)}" form="together-${e(d.tool)}"> Mark to confirm together</label></p>` : '')
    + `</div><div class="act"><form method="post" action="/app/decision/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}${hidden('decision_sha256', d.decision_sha256)}`
    + `<button${d.subject_current === 'CHANGED' ? ' disabled' : ''}>${icon('yes')}Confirm</button></form>`
    + `<form method="post" action="/app/decision/decline" class="row">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}<label>Reason (optional) <input name="reason" maxlength="400"></label> `
    + `<button class="quiet">${icon('no')}Decline</button></form></div></div>`
    // the values themselves stand on the card: nobody confirms an amount that was not shown (review of step 2, B1)
    + `<div class="proof">${aboutHtml(d)}`
    + `<h3>What will be recorded</h3>${facts((d.about ?? []).some((x) => x.file) ? { ...d.input, files: null } : d.input, nameOf(d.tool), undefined, d.tool === 'register_set' ? EMPTY : '') || '<p>No value is entered.</p>'}`
    + `<h3>What it will do</h3>${facts(d.preview, previewName) || '<p>See the technical details.</p>'}`
    + `<details><summary>Technical details</summary><h4>Tool</h4><p><code>${e(d.tool)}</code></p><h4>Request</h4>${json(d.input)}<h4>Bound to</h4>${json(d.subject)}`
    + `<h4>Dry run</h4>${json(d.preview)}<p>Decision SHA-256 <code>${e(d.decision_sha256)}</code></p></details></div></section>`;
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
