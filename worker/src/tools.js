// W-06: the MCP tool list and dispatch. Every tool is a database tool passed through tfai_api_call
// unchanged. H-2 §1, §12: the Worker holds no original, no object store and no Google Drive credential;
// sources are registered as candidates (source_batch_open, source_candidate) and proven only by the
// Owner-run verifier, so the Worker-mediated upload and download tools of W-07…W-10 are retired.
import { TYPES } from './contracts.js';
import { deskWakeOf, wakeRequestOf } from './intake.js';

const CRED_KEYS = ['cred', 'user_id', 'connection_id'];
// H-2 §9 H-07: tools of an earlier release answer E-TOOL-UNKNOWN (a client may still hold the old catalogue).
// FSD 1.0 FU-35 (D-04): the membership, invitation, client-company and provider-policy tools were removed in WP-00.
const RETIRED = new Set(['source_register', 'source_download', 'source_upload_begin', 'source_upload_complete',
  'source_download_link', 'source_upload_authorize',
  'member_invite', 'invitation_accept', 'membership_change', 'member_list', 'company_create_client',
  'provider_policy_get', 'provider_policy_set',
  'settings_change_propose', 'settings_change_decide']);  // FSD 1.0 FU-28 (WP-01): one user confirms the settings version
// UL-023: the arguments the database takes only as a list, an object, a number or a true/false. An AI host may send such an
// argument as text, which the database refuses; the text form of exactly these arguments is read back here, and the
// database stays the only judge of the content. WP-07 (NFR-019): the types come from the one contract of each tool, which
// tools/build_contracts.py writes from the tool catalogue of the database.
const typedOf = (name) => (Object.prototype.hasOwnProperty.call(TYPES, name) ? TYPES[name] : null);

const isType = (type, v) => (type === 'array' ? Array.isArray(v)
  : type === 'object' ? v !== null && typeof v === 'object' && !Array.isArray(v)
    : type === 'integer' ? Number.isSafeInteger(v) : typeof v === 'boolean');

// The arguments with the JSON text of a typed argument read back. Text that is no JSON, or JSON of another type, stays
// as it came: the database refuses it as before.
function readTyped(name, input) {
  const types = typedOf(name);
  if (!types) return input;
  const out = { ...input };
  for (const [key, type] of Object.entries(types)) {
    if (typeof input[key] !== 'string') continue;
    try {
      const v = JSON.parse(input[key]);
      if (isType(type, v)) out[key] = v;
    } catch { /* not JSON: unchanged */ }
  }
  return out;
}

const refusal = (code) => ({ ok: false, code });

export async function listTools(db) {
  const rows = await db.tools();
  return rows.map((r) => ({
    name: r.name, description: r.description, inputSchema: r.input_schema, annotations: { readOnlyHint: r.read_only === true },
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
