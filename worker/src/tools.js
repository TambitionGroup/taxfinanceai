// W-06: the MCP tool list and dispatch. Every tool is a database tool passed through tfai_api_call
// unchanged. H-2 §1, §12: the Worker holds no original, no object store and no Google Drive credential;
// sources are registered as candidates (source_batch_open, source_candidate) and proven only by the
// Owner-run verifier, so the Worker-mediated upload and download tools of W-07…W-10 are retired.
import { deskWakeOf, wakeRequestOf } from './intake.js';

const CRED_KEYS = ['cred', 'user_id', 'connection_id'];
// H-2 §9 H-07: tools of an earlier release answer E-TOOL-UNKNOWN (a client may still hold the old catalogue).
// FSD 1.0 FU-35 (D-04): the membership, invitation, client-company and provider-policy tools were removed in WP-00.
const RETIRED = new Set(['source_register', 'source_download', 'source_upload_begin', 'source_upload_complete',
  'source_download_link', 'source_upload_authorize',
  'member_invite', 'invitation_accept', 'membership_change', 'member_list', 'company_create_client',
  'provider_policy_get', 'provider_policy_set',
  'settings_change_propose', 'settings_change_decide']);  // FSD 1.0 FU-28 (WP-01): one user confirms the settings version
// UL-023: the arguments the database takes only as a list, an object, a number or a true/false. An AI host that is told
// no type may send such an argument as text, which the database refuses. The type is published in tools/list, and the
// text form of exactly these arguments is read back here; the database stays the only judge of the content.
const L = { type: 'array', items: { type: 'object' } };
const T = { type: 'array', items: { type: 'string' } };
const O = { type: 'object' };
const N = { type: 'integer' };
const B = { type: 'boolean' };
const TYPED = {
  calendar_list: { details: B, all: B },
  calendar_mark: { deadline_id: N, done: B },
  calendar_set: { remind_days: { type: 'array', items: N }, todoist: B },
  checklist_ontario: { facts: O, invoices: L, payees: L },
  classification_rule_set: { rules: L },
  cost_entry: { fiscal_year: N, months: T, accounts: O },
  cost_list: { fiscal_year: N, trips: B },
  gst_list: { fiscal_year: N, details: B },
  gst_method_set: { not_excluded: B },
  gst_prepare: { amend: B },
  gst_record: { entries: L },
  event_confirm: { members: { type: 'array', items: T } },
  extraction_confirm: { decisions: L },
  extraction_submit: { classification: O, values: L, limitations: T, table: O },
  extraction_verify: { values: L },
  figure_attest: { value_minor: N },
  fiscal_period_list: { include_withdrawn: B },
  invoice_answer: { fiscal_year: N, answers: L },
  invoice_correct: { fiscal_year: N },
  invoice_list: { fiscal_year: N, details: B },
  invoice_reconcile: { fiscal_year: N },
  invoice_settings_set: { kinds: O, names: T },
  knowledge_get: { version_no: N },
  ledger_change_request: { lines: L },
  ledger_report_import: { columns: O },
  ledger_snapshot_status: { max_age_days: N },
  log_add: { for_all_companies: B },
  log_close: { entry_no: N },
  log_correct: { entry_no: N },
  log_list: { limit: N, before_entry_no: N },
  mapping_create: { spec: O },
  match_resolve: { items: T },
  mileage_record: { columns: O, rows: L },
  office_set: { areas: L, kinds: O, rent: O, names: T, accounts: O },
  output_list: { fiscal_year: N },
  output_request: { fiscal_year: N },
  cpa_package: { fiscal_year: N },
  register_list: { fiscal_year: N, documents: B },
  register_set: { entries: L },
  tax_worksheets: { fiscal_year: N },
  payroll_remittance_match: { withdraw: B },
  payroll_status: { year: N },
  payslip_return: { figures: O },
  profile_set: { tax_registrations: T },
  proposal_create: { content: O },
  proposal_revise: { content: O },
  reconciliation_rules_set: { rules: O },
  requirement_add: { for_all_companies: B },
  requirement_change: { requirement_no: N },
  requirement_list: { history: B },
  settings_confirm: { confirm_fields: T },
  settings_submit: { content: O, unresolved: T },
  skill_draft: { providers: T, data_categories: T },
  task_create: { line_ids: T },
  task_run_result: { output: O },
  timesheet_record: { rows: L },
  trial_balance_import: { columns: O },
};
const typedOf = (name) => (Object.prototype.hasOwnProperty.call(TYPED, name) ? TYPED[name] : null);

const isType = (type, v) => (type === 'array' ? Array.isArray(v)
  : type === 'object' ? v !== null && typeof v === 'object' && !Array.isArray(v)
    : type === 'integer' ? Number.isSafeInteger(v) : typeof v === 'boolean');

// The arguments with the JSON text of a typed argument read back. Text that is no JSON, or JSON of another type, stays
// as it came: the database refuses it as before.
function readTyped(name, input) {
  const types = typedOf(name);
  if (!types) return input;
  const out = { ...input };
  for (const [key, { type }] of Object.entries(types)) {
    if (typeof input[key] !== 'string') continue;
    try {
      const v = JSON.parse(input[key]);
      if (isType(type, v)) out[key] = v;
    } catch { /* not JSON: unchanged */ }
  }
  return out;
}

const schemaOf = (name) => {
  const types = typedOf(name);
  return { type: 'object', ...(types ? { properties: types } : {}), additionalProperties: true };
};

const refusal = (code) => ({ ok: false, code });

export async function listTools(db) {
  const rows = await db.tools();
  return rows.map((r) => ({
    name: r.name, description: r.description, inputSchema: schemaOf(r.name), annotations: { readOnlyHint: r.read_only === true },
  })).sort((a, b) => a.name.localeCompare(b.name));
}

export async function callTool(name, args, ctx) {
  const { db, cred } = ctx;
  const input = args && typeof args === 'object' && !Array.isArray(args) ? args : {};
  if (CRED_KEYS.some((k) => Object.prototype.hasOwnProperty.call(input, k))) return refusal('E-INPUT-CRED');
  if (RETIRED.has(name)) return refusal('E-TOOL-UNKNOWN');
  const r = await db.call(name, cred, readTyped(name, input));  // the database refuses tools outside its catalogue (E-UNKNOWN-TOOL)
  // WP-02 (FU-2 step 1): an intake request, or a status call that finds one due, wakes the agent after the response
  const wakeId = wakeRequestOf(name, r);
  if (wakeId && typeof ctx.wake === 'function') ctx.wake(wakeId);
  else if (typeof ctx.wake?.desk === 'function' && deskWakeOf(name, r)) ctx.wake.desk();
  return r;
}
