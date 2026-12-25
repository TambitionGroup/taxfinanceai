// Notifications on the users' own devices (Owner order of 2026-12-25): Web Push (RFC 8030) with the server's own signature (VAPID, RFC 8292).
// K3 decides which device is told and when (tfai_push_step, on the backup module's login); this file sends and hands back what became of each.
//
// A message has no content at all. The device shows a fixed sentence (deviceWorker in device_view.js), so no company, name, file or figure
// ever passes through the service of Google, Apple, Microsoft or Mozilla that carries it.
//
// The Worker secret PUSH_KEY is one P-256 key as a JSON Web Key: {"kty":"EC","crv":"P-256","x":"...","y":"...","d":"..."}. app.js takes it out
// of the environment of every handler; the pages get the public half only. Without it nothing is sent, and the page says so.
export const PUSH_SECRET = 'PUSH_KEY';
export const PUSH_TIMEOUT_MS = 10_000;
const STEP = 'SELECT tfai_bk.push_step($1::jsonb, $2::jsonb) AS r';
const TTL_S = 86_400;  // a device that is off gets the message for one day
const TOKEN_S = 12 * 3600;  // at most 24 hours (RFC 8292, 2)
const REUSE_MS = 3 * 3600_000;  // Apple: a new token at most once an hour

const b64u = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const unb64u = (t) => Uint8Array.from(atob(t.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
const text = (v) => b64u(new TextEncoder().encode(JSON.stringify(v)));

// The key as configured: { jwk, publicKey (65 bytes, uncompressed, base64url) }, or null when there is none or it is not one
export function pushKey(value) {
  try {
    const k = JSON.parse(String(value ?? ''));
    const [x, y, d] = [k.x, k.y, k.d].map((v) => unb64u(String(v)));
    if (k.kty !== 'EC' || k.crv !== 'P-256' || x.length !== 32 || y.length !== 32 || d.length !== 32) return null;
    return { jwk: { kty: 'EC', crv: 'P-256', x: k.x, y: k.y, d: k.d }, publicKey: b64u(Uint8Array.from([4, ...x, ...y])) };
  } catch {
    return null;
  }
}

const tokens = new Map();
// The Authorization header for one push service; subject: the address of this application, as the contact
export async function vapid(key, audience, subject, now) {
  const id = `${key.publicKey} ${audience} ${subject}`;
  const kept = tokens.get(id);
  if (kept && now - kept.at < REUSE_MS && now >= kept.at) return kept.header;
  const body = `${text({ typ: 'JWT', alg: 'ES256' })}.${text({ aud: audience, exp: Math.floor(now / 1000) + TOKEN_S, sub: subject })}`;
  const k = await crypto.subtle.importKey('jwk', key.jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, k, new TextEncoder().encode(body));
  const header = `vapid t=${body}.${b64u(sig)}, k=${key.publicKey}`;
  tokens.set(id, { at: now, header });
  return header;
}

// deps: { query (the tfai_backup login) or null, binding, key (the secret), subject, fetchImpl, now }. Never throws.
// -> 'OFF' | 'UNAVAILABLE' | 'NONE' | { sent, gone, failed }
export async function sendPush({ query, binding, key: value, subject, fetchImpl, now }) {
  const key = pushKey(value);
  if (!key || !query) return 'OFF';
  const step = async (report) => (await query(STEP, [JSON.stringify(binding), report === null ? null : JSON.stringify(report)]))[0].r;
  let due;
  try {
    due = (await step(null))?.due;
  } catch {
    return 'UNAVAILABLE';
  }
  if (!due?.length) return 'NONE';
  const one = async ({ id, endpoint }) => {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), PUSH_TIMEOUT_MS);
    let result = 'FAILED';
    try {
      const res = await fetchImpl(endpoint, { method: 'POST', redirect: 'manual', signal: ctl.signal,
        headers: { authorization: await vapid(key, new URL(endpoint).origin, subject, now()), ttl: String(TTL_S), urgency: 'normal', topic: 'tfai', 'content-length': '0' } });
      if (res.status >= 200 && res.status < 300) result = 'SENT';
      else if (res.status === 404 || res.status === 410) result = 'GONE';  // the browser gave the address back
    } catch { /* refused by the allowlist, unreachable or timed out */ }
    clearTimeout(timer);
    return { id, result };
  };
  const report = await Promise.all(due.map(one));
  try {
    await step(report);
  } catch { /* the devices are tried again a minute later at the earliest */ }
  const n = (r) => report.filter((x) => x.result === r).length;
  return { sent: n('SENT'), gone: n('GONE'), failed: n('FAILED') };
}
