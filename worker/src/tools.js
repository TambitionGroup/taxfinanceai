// W-06: the MCP tool list and dispatch. Every tool is a database tool passed through tfai_api_call
// unchanged. H-2 §1, §12: the Worker holds no original, no object store and no Google Drive credential;
// sources are registered as candidates (source_batch_open, source_candidate) and proven only by the
// Owner-run verifier, so the Worker-mediated upload and download tools of W-07…W-10 are retired.
import { wakeRequestOf } from './intake.js';

const CRED_KEYS = ['cred', 'user_id', 'connection_id'];
// H-2 §9 H-07: tools of an earlier release answer E-TOOL-UNKNOWN (a client may still hold the old catalogue).
// FSD 1.0 FU-35 (D-04): the membership, invitation, client-company and provider-policy tools were removed in WP-00.
const RETIRED = new Set(['source_register', 'source_download', 'source_upload_begin', 'source_upload_complete',
  'source_download_link', 'source_upload_authorize',
  'member_invite', 'invitation_accept', 'membership_change', 'member_list', 'company_create_client',
  'provider_policy_get', 'provider_policy_set',
  'settings_change_propose', 'settings_change_decide']);  // FSD 1.0 FU-28 (WP-01): one user confirms the settings version
const OBJECT = { type: 'object', additionalProperties: true };

const refusal = (code) => ({ ok: false, code });

export async function listTools(db) {
  const rows = await db.tools();
  return rows.map((r) => ({
    name: r.name, description: r.description, inputSchema: OBJECT, annotations: { readOnlyHint: r.read_only === true },
  })).sort((a, b) => a.name.localeCompare(b.name));
}

export async function callTool(name, args, ctx) {
  const { db, cred } = ctx;
  const input = args && typeof args === 'object' && !Array.isArray(args) ? args : {};
  if (CRED_KEYS.some((k) => Object.prototype.hasOwnProperty.call(input, k))) return refusal('E-INPUT-CRED');
  if (RETIRED.has(name)) return refusal('E-TOOL-UNKNOWN');
  const r = await db.call(name, cred, input);  // the database refuses tools outside its catalogue (E-UNKNOWN-TOOL)
  // WP-02 (FU-2 step 1): an intake request, or a status call that finds one due, wakes the agent after the response
  const wakeId = wakeRequestOf(name, r);
  if (wakeId && typeof ctx.wake === 'function') ctx.wake(wakeId);
  return r;
}
