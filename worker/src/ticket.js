// W-07: HMAC-signed upload ticket binding company, user, staging key, expiry and declared metadata.
import { b64url, fromB64url } from './util.js';

const TTL_SECONDS = 15 * 60;

async function key(secret) {
  if (!secret || secret.length < 32) throw new Error('TICKET_SECRET missing or too short');
  return crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false,
    ['sign', 'verify']);
}

export async function issueTicket(secret, fields, now = Date.now()) {
  const body = { ...fields, e: Math.floor(now / 1000) + TTL_SECONDS };
  const payload = b64url(new TextEncoder().encode(JSON.stringify(body)));
  const sig = await crypto.subtle.sign('HMAC', await key(secret), new TextEncoder().encode(payload));
  return { ticket: `${payload}.${b64url(sig)}`, expires_at: new Date(body.e * 1000).toISOString(), ttl: TTL_SECONDS };
}

// Returns the ticket fields, or null when the signature, the expiry, the user or the company do not hold.
export async function verifyTicket(secret, ticket, { userId, companyId }, now = Date.now()) {
  if (typeof ticket !== 'string' || ticket.length > 4096) return null;
  const [payload, sig, extra] = ticket.split('.');
  if (!payload || !sig || extra !== undefined) return null;
  let ok;
  try {
    ok = await crypto.subtle.verify('HMAC', await key(secret), fromB64url(sig), new TextEncoder().encode(payload));
  } catch {
    return null;
  }
  if (!ok) return null;
  let body;
  try {
    body = JSON.parse(new TextDecoder().decode(fromB64url(payload)));
  } catch {
    return null;
  }
  if (typeof body.e !== 'number' || body.e * 1000 <= now) return null;
  if (body.u !== String(userId) || body.c !== String(companyId)) return null;
  return body;
}
