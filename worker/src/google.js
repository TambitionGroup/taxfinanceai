// W-03: Google sign-in (authorization code + PKCE S256 + nonce). The id_token comes from Google's
// token endpoint over TLS with the client secret; its claims are checked here.
import { b64url, fromB64url, randomToken, sha256Hex } from './util.js';

export const GOOGLE_AUTH = 'https://accounts.google.com/o/oauth2/v2/auth';
export const GOOGLE_TOKEN = 'https://oauth2.googleapis.com/token';
const ISSUERS = new Set(['https://accounts.google.com', 'accounts.google.com']);

// `path` is the redirect path registered with Google: /callback (MCP connection) or /app/callback (web app, D-06)
export async function googleRedirect(env, origin, state, path = '/callback') {
  const verifier = randomToken(32);
  const nonce = randomToken(16);
  const challenge = b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  const u = new URL(GOOGLE_AUTH);
  u.search = new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, redirect_uri: `${origin}${path}`,
    response_type: 'code', scope: 'openid email', state, code_challenge: challenge, code_challenge_method: 'S256',
    nonce, prompt: 'select_account' }).toString();
  return { url: u.toString(), verifier, nonce };
}

// Returns {subjectSha256, subject, email} or {error}. The subject is shown only to its own signer (H-05). `fetchImpl` is
// the Worker's egress-guarded fetch, per WP00-REV-002; there is no default, so no call reaches the network unguarded.
export async function googleIdentity(env, origin, code, { verifier, nonce, path = '/callback' }, fetchImpl, now = Date.now()) {
  if (!code) return { error: 'missing code' };
  const res = await fetchImpl(GOOGLE_TOKEN, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ code, client_id: env.GOOGLE_CLIENT_ID, client_secret: env.GOOGLE_CLIENT_SECRET,
      redirect_uri: `${origin}${path}`, grant_type: 'authorization_code', code_verifier: verifier }).toString() });
  if (!res.ok) return { error: 'token exchange failed' };
  const tok = await res.json();
  const parts = typeof tok.id_token === 'string' ? tok.id_token.split('.') : [];
  if (parts.length !== 3) return { error: 'no id_token' };
  let c;
  try {
    c = JSON.parse(new TextDecoder().decode(fromB64url(parts[1])));
  } catch {
    return { error: 'bad id_token' };
  }
  if (!ISSUERS.has(c.iss) || c.aud !== env.GOOGLE_CLIENT_ID || !(c.exp * 1000 > now) || c.nonce !== nonce
      || c.email_verified !== true || typeof c.sub !== 'string' || !c.sub || typeof c.email !== 'string') {
    return { error: 'id_token claims refused' };
  }
  return { subjectSha256: await sha256Hex(c.sub), subject: c.sub, email: c.email };
}
