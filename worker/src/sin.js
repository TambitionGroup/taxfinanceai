// WP-14 (FU-40): the social insurance number of an employee. The user types it once, on the Payroll page. The Worker tests
// its check digit and encrypts it before anything is stored: AES-256-GCM with the Worker secret SIN_KEY, a new nonce for each
// number, and the company and the employee as additional data, so a ciphertext copied to another record does not open. The
// database holds the ciphertext, the first 16 hex digits of the key's hash and the last three digits, never the number or the
// key. The number is opened again in one place only: for the automation agent, when a report to the employer's private folder
// or a T4 draft needs it (backup.js). It is in no log, message, tool answer or page.
//
// SIN_KEY is 64 hexadecimal digits (openssl rand -hex 32). app.js takes it out of the environment of every handler; the web
// application gets the function that encrypts, and the agent route the one that decrypts.
import { b64url, fromB64url, sha256Hex, UUID_RE } from './util.js';

export const SIN_SECRET = 'SIN_KEY';
const CIPHER = /^v1\.([A-Za-z0-9_-]{16})\.([A-Za-z0-9_-]{34})$/;
const KEY = /^[0-9a-f]{64}$/i;

// nine digits, spaces and hyphens allowed between them, with a right check digit (Luhn); otherwise null
export function sinDigits(text) {
  const t = String(text ?? '').trim();
  if (!/^[0-9]{3}[ -]?[0-9]{3}[ -]?[0-9]{3}$/.test(t)) return null;
  const d = t.replace(/[ -]/g, '');
  const sum = [...d].reduce((n, c, i) => {
    const x = Number(c) * (i % 2 ? 2 : 1);
    return n + (x > 9 ? x - 9 : x);
  }, 0);
  return sum % 10 === 0 && d !== '000000000' ? d : null;
}

const aad = (company, employee) => new TextEncoder().encode(`tfai-sin:${company}:${employee}`.toLowerCase());
const importKey = (hex, use) => crypto.subtle.importKey('raw', Uint8Array.from(hex.match(/../g), (x) => parseInt(x, 16)),
  'AES-GCM', false, [use]);
const mark = async (hex) => (await sha256Hex(`tfai-sin-key:${hex.toLowerCase()}`)).slice(0, 16);

// (company, employee, typed text) -> { cipher, key, last3 } or { refused }: SIN = not a valid number, KEY = no key set
export function sealer(env) {
  const hex = String(env?.[SIN_SECRET] ?? '').trim();
  return async (company, employee, typed) => {
    const digits = sinDigits(typed);
    if (!digits || !UUID_RE.test(company) || !UUID_RE.test(employee)) return { refused: 'SIN' };
    if (!KEY.test(hex)) return { refused: 'KEY' };
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const out = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad(company, employee) },
      await importKey(hex, 'encrypt'), new TextEncoder().encode(digits));
    return { cipher: `v1.${b64url(iv)}.${b64url(out)}`, key: await mark(hex), last3: digits.slice(-3) };
  };
}

// The numbers a report order needs: [{ employee_id, cipher, key }] -> { employee_id: '046 454 286' }. One that does not open
// (no key, another key, a changed ciphertext) is left out: the agent then writes no file and answers E-SIN-KEY.
export async function openSins(env, company, list) {
  const hex = String(env?.[SIN_SECRET] ?? '').trim();
  const out = {};
  if (!KEY.test(hex)) return out;
  const own = await mark(hex);
  const key = await importKey(hex, 'decrypt');
  for (const x of Array.isArray(list) ? list : []) {
    const m = CIPHER.exec(String(x?.cipher ?? ''));
    if (!m || x.key !== own) continue;
    try {
      const d = new TextDecoder().decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: fromB64url(m[1]),
        additionalData: aad(company, x.employee_id) }, key, fromB64url(m[2])));
      if (sinDigits(d) === d) out[x.employee_id] = `${d.slice(0, 3)} ${d.slice(3, 6)} ${d.slice(6)}`;
    } catch { /* not this key or not this record: left out */ }
  }
  return out;
}
