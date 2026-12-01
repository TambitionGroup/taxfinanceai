// W-06…W-10: the MCP tool list and dispatch. Database tools pass through tfai_api_call unchanged;
// source_register and source_download are reachable only through the Worker tools below.
import { presignDownload, presignUpload, verifyAndStore } from './blobs.js';
import { issueTicket, verifyTicket } from './ticket.js';
import { MAX_BYTES, UUID_RE } from './util.js';

const WORKER_MEDIATED = new Set(['source_register', 'source_download']);
const CRED_KEYS = ['cred', 'user_id', 'connection_id'];
const OBJECT = { type: 'object', additionalProperties: true };
const TEXT_MEDIA = new Set(['text/csv', 'text/plain']);

export const WORKER_TOOLS = [
  {
    name: 'source_upload_begin',
    description: 'Start a source upload for a company: returns a ticket and a presigned PUT URL (15 minutes) for the '
      + 'original bytes. Arguments: company_id, filename, media_type, kind (optional).',
    inputSchema: { type: 'object', required: ['company_id', 'filename', 'media_type'], properties: {
      company_id: { type: 'string' }, filename: { type: 'string' }, media_type: { type: 'string' },
      kind: { type: 'string' } } },
    annotations: { readOnlyHint: false },
  },
  {
    name: 'source_upload_complete',
    description: 'Finish an upload: the Worker hashes the stored bytes, keeps them content-addressed and registers '
      + 'the source. For PDF or image sources, text may carry the extracted text (evidence only). '
      + 'Arguments: company_id, ticket, text (optional), extraction_failed_reason (optional).',
    inputSchema: { type: 'object', required: ['company_id', 'ticket'], properties: {
      company_id: { type: 'string' }, ticket: { type: 'string' }, text: { type: 'string' },
      extraction_failed_reason: { type: 'string' }, extractor: { type: 'string' } } },
    annotations: { readOnlyHint: false },
  },
  {
    name: 'source_download_link',
    description: 'A short-lived (5 minutes) download link for one source original. Arguments: company_id, source_id.',
    inputSchema: { type: 'object', required: ['company_id', 'source_id'], properties: {
      company_id: { type: 'string' }, source_id: { type: 'string' } } },
    annotations: { readOnlyHint: true },
  },
];

const refusal = (code) => ({ ok: false, code });

export async function listTools(db) {
  const rows = await db.tools();
  const fromDb = rows.filter((r) => !WORKER_MEDIATED.has(r.name)).map((r) => ({
    name: r.name, description: r.description, inputSchema: OBJECT, annotations: { readOnlyHint: r.read_only === true },
  }));
  return [...fromDb, ...WORKER_TOOLS].sort((a, b) => a.name.localeCompare(b.name));
}

export async function callTool(name, args, ctx) {
  const { db, cred } = ctx;
  const input = args && typeof args === 'object' && !Array.isArray(args) ? args : {};
  if (CRED_KEYS.some((k) => Object.prototype.hasOwnProperty.call(input, k))) return refusal('E-INPUT-CRED');
  switch (name) {
    case 'source_upload_begin': return uploadBegin(input, ctx);
    case 'source_upload_complete': return uploadComplete(input, ctx);
    case 'source_download_link': return downloadLink(input, ctx);
    default: break;
  }
  if (WORKER_MEDIATED.has(name)) return refusal('E-TOOL-UNKNOWN');
  return db.call(name, cred, input);  // the database refuses tools outside its catalogue (E-UNKNOWN-TOOL)
}

async function uploadBegin(input, { db, env, cred }) {
  const auth = await db.call('source_upload_authorize', cred, { company_id: input.company_id });
  if (!auth.ok) return auth;
  const filename = String(input.filename ?? '').slice(0, 255);
  const media = String(input.media_type ?? '').toLowerCase().slice(0, 100);
  const kind = String(input.kind ?? '').slice(0, 40);
  if (!filename || !/^[a-z]+\/[a-z0-9.+-]+$/.test(media)) return refusal('E-INPUT-FILE');
  const stagingKey = `staging/${auth.company_id}/${crypto.randomUUID()}`;
  const t = await issueTicket(env.TICKET_SECRET, { c: String(auth.company_id), u: cred.user_id, k: stagingKey,
    n: filename, m: media, kind });
  return { ok: true, ticket: t.ticket, upload_url: await presignUpload(env, stagingKey, t.ttl), method: 'PUT',
    expires_at: t.expires_at, max_size_bytes: Math.min(auth.max_size_bytes ?? MAX_BYTES, MAX_BYTES) };
}

async function uploadComplete(input, { db, env, cred }) {
  if (typeof input.company_id !== 'string' || !UUID_RE.test(input.company_id)) return refusal('E-TICKET');
  const t = await verifyTicket(env.TICKET_SECRET, input.ticket, { userId: cred.user_id, companyId: input.company_id });
  if (!t || !t.k.startsWith(`staging/${input.company_id}/`)) return refusal('E-TICKET');
  if (TEXT_MEDIA.has(t.m) && input.text !== undefined) return refusal('E-INPUT-TEXT');
  const stored = await verifyAndStore(env, input.company_id, t.k);
  if (stored.code) return refusal(stored.code);
  const reg = { company_id: input.company_id, sha256: stored.sha256, size_bytes: stored.size, filename: t.n,
    media_type: t.m };
  if (t.kind) reg.kind = t.kind;
  if (TEXT_MEDIA.has(t.m)) {
    try {  // W-09: the text of a text original is its bytes (BOM kept, so the text hashes to the blob)
      reg.text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(stored.bytes);
      reg.extractor = 'worker-utf8';
    } catch {
      return refusal('E-TEXT-ENCODING');
    }
  } else {
    if (typeof input.text === 'string') reg.text = input.text;
    if (typeof input.extraction_failed_reason === 'string') reg.extraction_failed_reason = input.extraction_failed_reason;
    if (typeof input.extractor === 'string') reg.extractor = input.extractor;
  }
  return db.call('source_register', cred, reg);
}

async function downloadLink(input, { db, env, cred }) {
  const r = await db.call('source_download', cred, { company_id: input.company_id, source_id: input.source_id });
  if (!r.ok) return r;
  return { ok: true, source_id: r.source_id, filename: r.filename, sha256: r.sha256, size_bytes: r.size_bytes,
    url: await presignDownload(env, r.storage_key, r.filename, 300),
    expires_at: new Date(Date.now() + 300 * 1000).toISOString() };
}
