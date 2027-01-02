// Step 6 (OD-168, R-218): the content of one document for an AI, after document_open gave a ticket for it. The server redeems the ticket; the ticket
// itself and an address of the storage are never given to an AI. Excel and Word files are given as text.
import { Buffer } from 'node:buffer';
import { officeText } from './office_text.js';

const OFFICE = { 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'docx' };
const PICTURES = new Set(['image/jpeg', 'image/png', 'image/gif', 'image/webp']);
const MAX_TEXT = 400_000;

// the answer of document_open -> { r: the answer without the ticket, content: { kind: 'pdf' | 'picture' | 'text', type, data } | null }
export async function documentPart(r, store) {
  const { ticket, ...rest } = r;
  const f = ticket ? await store.redeem(ticket) : null;
  if (!f) return { r: { ok: false, code: 'E-FILE-MISSING', file_id: rest.file_id }, content: null };
  const type = String(f.media_type ?? '').split(';')[0].toLowerCase();
  if (type === 'application/pdf' || PICTURES.has(type)) return { r: rest, content: { kind: type === 'application/pdf' ? 'pdf' : 'picture', type, data: Buffer.from(f.bytes).toString('base64') } };
  let text = null;
  let left = false;
  if (type.startsWith('text/')) {
    text = new TextDecoder().decode(f.bytes);
    left = text.length > MAX_TEXT;
  } else if (OFFICE[type]) {
    try {
      ({ text, left_out: left } = await officeText(f.bytes, OFFICE[type]));
    } catch { /* damaged or locked: a person looks at it */ }
  }
  if (text === null) return { r: { ok: false, code: 'E-AI-FILE', file_id: rest.file_id, name: rest.name, note: 'This kind of file cannot be read here. Leave it to a person.' }, content: null };
  return { r: { ...rest, ...(left ? { note: 'Only the first part of this long file is given.' } : {}) }, content: { kind: 'text', type: 'text/plain', data: text.slice(0, MAX_TEXT) } };
}
