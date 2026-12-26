// R1B-REV-012: the web view Decisions. A decision reserved to the user (a year status step, a NOT_APPLICABLE mark, a
// bank line's classification, a match, a rate, a GIFI code, a CPA adjustment, a rule set...) that an AI host proposed
// waits here as a PENDING decision: the tool, the input, the subject it is bound to and the dry-run preview. The user
// confirms it with the hash shown (decision_confirm) or declines it (decision_decline); both are K3 tools of the web
// channel, which decide. A decision whose subject changed since it was proposed is refused (E-DECISION-STALE).
import { escapeHtml as e } from './util.js';
import { facts, icon, unknown, when, words } from './look.js';
import { LABEL } from './register_view.js';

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
// The names of the values a decision records, as they stand on its card: those of the registers, and those of the other tools
// where the register word would be wrong or there is none
const NAMES = { entries: 'Entries', item_id: 'Entry', kind: 'Kind', values: 'Values', withdraw: 'Withdrawn',
  employee_code: 'Employee', until: 'Figures up to', gross: 'Gross pay', benefit: 'Taxable benefit', vacation: 'Vacation pay', cpp: 'CPP', cpp2: 'CPP2', ei: 'EI', tax: 'Income tax', net: 'Net pay',
  pensionable: 'Pensionable earnings', insurable: 'Insurable earnings', bonus: 'Bonus', bonus_f5: 'Deduction on the bonus', employer_cpp: 'CPP of the employer', employer_cpp2: 'CPP2 of the employer', employer_ei: 'EI of the employer', vacation_balance: 'Vacation pay owed',
  from_date: 'First day', to_date: 'Last day', unit: 'Unit', date_format: 'Date format', columns: 'Columns of the file', rows: 'Trips', date: 'Date', distance: 'Distance', activity: 'Activity', purpose: 'Purpose', vehicle: 'Vehicle' };
const nameOf = (k) => NAMES[k] ?? LABEL[k] ?? (k.replace(/_minor$/, '').replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase()));
export const decisionLabels = () => [...Object.values(NAMES), ...Object.values(TITLES)];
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
    + `<h3>What will be recorded</h3>${facts(d.input, nameOf) || '<p>No value is entered.</p>'}`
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
