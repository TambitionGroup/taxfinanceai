// Step 6 (OD-168, OD-170, OD-177): what the platform keeps sealed. Two things are encrypted here with the Worker secret STORE_KEY,
// AES-256-GCM with a new nonce each time: short secrets that the database holds (the permission for the platform's Drive or for the owner's Outlook
// mailbox, a user's own AI key), and the copies of the files in the backup account. The record a value belongs to is bound to it as additional data, so that a
// value copied to another record does not open. The key is in no table, log, message or page.
//
// STORE_KEY is 64 hexadecimal digits (openssl rand -hex 32). app.js takes it out of the environment of every handler. Without it nothing can be
// connected, and a copy in the backup account cannot be read: keep it with the offline backup key.
import { b64url, fromB64url, sha256Hex } from './util.js';

export const STORE_SECRET = 'STORE_KEY';
const KEY = /^[0-9a-f]{64}$/i;
const SEALED = /^v1\.([A-Za-z0-9_-]{16})\.([A-Za-z0-9_-]{20,7900})$/;  // a permission of Microsoft has up to about two thousand characters
const HEAD = new TextEncoder().encode('TFAIC1\n');  // the first bytes of an encrypted copy
const IV = 12;

const keyOf = (env) => String(env?.[STORE_SECRET] ?? '').trim();
const importKey = (hex, use) => crypto.subtle.importKey('raw', Uint8Array.from(hex.match(/../g), (x) => parseInt(x, 16)), 'AES-GCM', false, [use]);
const bound = (of) => new TextEncoder().encode(`tfai-store:${of}`);
export const hasStoreKey = (env) => KEY.test(keyOf(env));
export const storeKeyMark = async (env) => (await sha256Hex(`tfai-store-key:${keyOf(env).toLowerCase()}`)).slice(0, 16);

// a short secret -> { sealed, key_mark }, or null without a key
export async function sealText(env, of, text) {
  if (!hasStoreKey(env)) return null;
  const iv = crypto.getRandomValues(new Uint8Array(IV));
  const out = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: bound(of) }, await importKey(keyOf(env), 'encrypt'), new TextEncoder().encode(String(text)));
  return { sealed: `v1.${b64url(iv)}.${b64url(out)}`, key_mark: await storeKeyMark(env) };
}
// the secret again, or null: no key, another key, or a value of another record
export async function openText(env, of, sealed) {
  const m = SEALED.exec(String(sealed ?? ''));
  if (!m || !hasStoreKey(env)) return null;
  try {
    return new TextDecoder().decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: fromB64url(m[1]), additionalData: bound(of) }, await importKey(keyOf(env), 'decrypt'), fromB64url(m[2])));
  } catch {
    return null;
  }
}

// a file for the backup account
export async function sealBytes(env, of, bytes) {
  const iv = crypto.getRandomValues(new Uint8Array(IV));
  const body = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: bound(of) }, await importKey(keyOf(env), 'encrypt'), bytes));
  const out = new Uint8Array(HEAD.length + IV + body.length);
  out.set(HEAD);
  out.set(iv, HEAD.length);
  out.set(body, HEAD.length + IV);
  return out;
}
export async function openBytes(env, of, sealed) {
  if (!hasStoreKey(env) || sealed.length < HEAD.length + IV + 16 || HEAD.some((b, i) => sealed[i] !== b)) return null;
  try {
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: sealed.slice(HEAD.length, HEAD.length + IV), additionalData: bound(of) }, await importKey(keyOf(env), 'decrypt'), sealed.slice(HEAD.length + IV)));
  } catch {
    return null;
  }
}
