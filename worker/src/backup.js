// WP-09a increment C: the Worker's backup module (TFAI-BDR-S3-001 §§2, 4; FSD 1.0 FU-1 "Canonical signed bytes",
// FU-7). K4, the backup agent in the Owner's Google account, calls
//
//   POST /agent/v1/<tool>   tool: agent_backup_begin | _part | _manifest | _complete | _release | _prune, and (WP-09a
//                           increment D3) agent_daily_log_next | agent_daily_log_ack: the reset log's Daily Log entries
//                           K4 appends to the Owner's Daily Log (FU-33 (b) step 7)
//   headers X-TFAI-Agent-Id, X-TFAI-Company ('-' for the installation-wide backup tools), X-TFAI-Timestamp (Unix
//   seconds), X-TFAI-Nonce (32 lower-case hex), X-TFAI-Signature (hex HMAC-SHA256 over the FU-1 string to sign)
//   body: the tool's JSON arguments, UTF-8, at most MAX_BODY bytes (agent_parse_source: MAX_BODY_PARSE)
//
// The module checks nothing itself: it passes the build binding, the envelope and the body text, unparsed, to the
// signed tool in K3, where the FU-1 check runs in its order and every refusal is audited. A body that is not UTF-8,
// holds a NUL character or exceeds MAX_BODY is passed as NULL, so K3 refuses it as E-AGENT-MALFORMED and audits it.
//
// WP-02 (FSD 1.0 FU-1, FU-2): the same route serves the intake tools of the agent (INTAKE_TOOLS, intake.js),
// passed in the same way to tfai_bk.agent_intake. Their refusals other than the FU-1 checks (E-ROOT-*, E-VERIFY-*,
// E-INTAKE-*, E-COMPLIANCE-*) answer 409; K4 records them on the item and goes on with the next file.
//
// BDR §2: the module has its own database login, tfai_backup, whose connection string is the Worker secret
// BACKUP_DATABASE_URL. Only this module reads it: createWorker (app.js) removes it from the environment that every
// other handler receives, and the tfai_backup login itself reaches the eight signed tools and nothing else. begin runs
// in one REPEATABLE READ transaction (its snapshot is the set's); every other tool is one statement.
import { neon } from '@neondatabase/serverless';
import { bindingOf } from './db.js';
import { admitDatabase } from './egress.js';
import { INTAKE_STATEMENT, INTAKE_TOOLS } from './intake.js';
import { SIN_SECRET, openSins } from './sin.js';
import { PUSH_SECRET } from './push.js';
import { STORE_SECRET } from './seal.js';
import { OUTLOOK_SECRETS } from './outlook.js';
import { reminder } from './reminder.js';
import { TODOIST_SECRET } from './todoist.js';

export const SECRET = 'BACKUP_DATABASE_URL';
export const MAX_BODY = 1024 * 1024;
// WP-03 E (FU-3): agent_parse_source carries the bytes of one CSV or TXT file of at most 5 MiB as base64 (K3 refuses a
// longer field, tfai_format_bytes); its body may be larger than the other tools'.
export const MAX_BODY_PARSE = 8 * 1024 * 1024;
export const maxBodyOf = (tool) => (tool === 'agent_parse_source' ? MAX_BODY_PARSE : MAX_BODY);
export const AGENT_TOOLS = ['agent_backup_begin', 'agent_backup_part', 'agent_backup_manifest', 'agent_backup_complete',
  'agent_backup_release', 'agent_backup_prune', 'agent_daily_log_next', 'agent_daily_log_ack'];
// literal statements only, one per tool
const STATEMENTS = {
  agent_backup_begin: 'SELECT tfai_bk.agent_backup_begin($1::jsonb, $2::jsonb, $3) AS r',
  agent_backup_part: 'SELECT tfai_bk.agent_backup_part($1::jsonb, $2::jsonb, $3) AS r',
  agent_backup_manifest: 'SELECT tfai_bk.agent_backup_manifest($1::jsonb, $2::jsonb, $3) AS r',
  agent_backup_complete: 'SELECT tfai_bk.agent_backup_complete($1::jsonb, $2::jsonb, $3) AS r',
  agent_backup_release: 'SELECT tfai_bk.agent_backup_release($1::jsonb, $2::jsonb, $3) AS r',
  agent_backup_prune: 'SELECT tfai_bk.agent_backup_prune($1::jsonb, $2::jsonb, $3) AS r',
  agent_daily_log_next: 'SELECT tfai_bk.agent_daily_log_next($1::jsonb, $2::jsonb, $3) AS r',
  agent_daily_log_ack: 'SELECT tfai_bk.agent_daily_log_ack($1::jsonb, $2::jsonb, $3) AS r',
};
const HEADERS = { agent_id: 'x-tfai-agent-id', company: 'x-tfai-company', ts: 'x-tfai-timestamp',
  nonce: 'x-tfai-nonce', sig: 'x-tfai-signature' };
// FU-1 refusals by kind; any other code of a tool (E-BK-*) is a conflict with the state of the backup
const STATUS = { 'E-AGENT-MALFORMED': 400, 'E-AGENT-UNKNOWN': 401, 'E-AGENT-SIGNATURE': 401,
  'E-AGENT-STALE-REQUEST': 401, 'E-AGENT-REPLAY': 401, 'E-AGENT-REVOKED': 403, 'E-AGENT-COMPANY': 403,
  'E-AGENT-NO-BACKUP-AUTHORITY': 403, 'E-BINDING-MISMATCH': 503, 'E-MAINTENANCE': 503 };

// Production: the Neon HTTP driver on the tfai_backup login. (text, params, {repeatableRead}) -> rows
// WP00-REV-002: the driver's requests go through the egress allowlist (db.js sets its fetchFunction), and the only
// database origins admitted are those of this installation's DATABASE_URL. A BACKUP_DATABASE_URL that names another
// host is therefore refused with E-EGRESS-REFUSED before any request leaves the Worker.
export function neonBackupQuery(url, databaseUrl) {
  admitDatabase(databaseUrl);
  const sql = neon(url);
  return async (text, params, opts = {}) => {
    if (!opts.repeatableRead) return sql.query(text, params);
    const [rows] = await sql.transaction((txn) => [txn.query(text, params)], { isolationLevel: 'RepeatableRead' });
    return rows;
  };
}

// The environment every other handler receives: the same bindings without the backup login's connection string and
// without the key of the employees' numbers (WP-14), the token of Todoist (WP-11) and the key of the notifications.
export function withoutBackupSecret(env) {
  const out = { ...(env ?? {}) };
  delete out[SECRET];
  delete out[SIN_SECRET];
  delete out[TODOIST_SECRET];
  delete out[PUSH_SECRET];
  delete out[STORE_SECRET];
  delete out.AI_KEY;  // step 6: system_ai.js alone reads it
  for (const k of OUTLOOK_SECRETS) delete out[k];  // step 7: outlook.js alone reads them
  return out;
}

const reply = (body, status) => new Response(JSON.stringify(body), { status,
  headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });

// The body as text exactly as sent, or null (not UTF-8, a NUL character, or more than max bytes).
async function bodyText(request, max) {
  const declared = Number(request.headers.get('content-length') ?? NaN);
  if (Number.isFinite(declared) && declared > max) return null;
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) {
    bytes.set(c, at);
    at += c.byteLength;
  }
  let text;
  try {
    text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);  // a BOM stays in the text
  } catch {
    return null;
  }
  return text.includes('\u0000') ? null : text;
}

// One agent request. deps: { query: (text, params, opts) -> rows on the tfai_backup login, or null when the Worker has no backup login
// configured; origin; outlook: (o) -> Response, the owner's mailbox (outlook.js) }.
export async function handleAgent(request, env, deps) {
  const tool = new URL(request.url).pathname.slice('/agent/v1/'.length);
  const intake = INTAKE_TOOLS.includes(tool);
  if (!AGENT_TOOLS.includes(tool) && !intake) return reply({ ok: false, code: 'E-AGENT-TOOL' }, 404);
  if (request.method !== 'POST') return reply({ ok: false, code: 'E-AGENT-METHOD' }, 405);
  if (!deps.query) return reply({ ok: false, code: 'E-UNAVAILABLE' }, 503);
  const envelope = { method: tool };
  for (const [k, h] of Object.entries(HEADERS)) {
    const v = request.headers.get(h);
    if (v !== null) envelope[k] = v;  // a missing header stays missing: K3 refuses and audits the request
  }
  const text = await bodyText(request, maxBodyOf(tool));
  let r;
  try {
    const args = [JSON.stringify(bindingOf(env)), JSON.stringify(envelope), text];
    const rows = intake ? await deps.query(INTAKE_STATEMENT, [tool, ...args])
      : await deps.query(STATEMENTS[tool], args, { repeatableRead: tool === 'agent_backup_begin' });
    r = rows[0].r;
  } catch {
    return reply({ ok: false, code: 'E-UNAVAILABLE' }, 503);  // K4 retries the next night; nothing is half-done
  }
  if (r && r.ok === true) {
    // step 7 (OD-206): the agent asked for the mailbox of the owner; the encrypted permission in this answer goes to outlook.js, never to the agent
    const mail = tool === 'agent_mail' ? r.result?.outlook : null;
    if (mail && typeof mail === 'object') return deps.outlook ? deps.outlook(mail) : reply({ ok: false, code: 'E-MAIL-SECRET' }, 409);
    // WP-14 (FU-40): a report that needs employees' numbers comes with their ciphertexts; they are opened here, for the agent
    const o = tool === 'agent_desk_next' ? r.result?.output : null;
    if (o?.secrets) o.secrets = await openSins(env, o.company_id, o.secrets);
    // the reminder to a client: its words are written here, in the client's language
    const job = tool === 'agent_desk_next' ? r.result?.job : null;
    if (job?.kind === 'MAIL') Object.assign(job, reminder(job, `${deps.origin}/app/`));
    return reply(r, 200);
  }
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  return reply({ ok: false, code, ...(r?.detail ? { detail: r.detail } : {}) }, STATUS[code] ?? (code === 'E-UNAVAILABLE' ? 503 : 409));
}
