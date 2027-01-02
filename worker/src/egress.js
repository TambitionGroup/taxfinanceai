// WP00-REV-002 (FSD 1.0 FU-24; CORE-003, CORE-016): the Worker's runtime egress allowlist. Every outbound request of
// the Worker goes through guardedFetch: its own Google token exchange (fetchImpl in app.js), the Neon HTTP driver
// (neonConfig.fetchFunction in db.js) and, in production, any library through the global fetch, from index.js. A request
// to any other origin is refused with E-EGRESS-REFUSED before it leaves the Worker. The allowed origins are
// EGRESS_ORIGINS and the origins of this installation's database: the host of env.DATABASE_URL and the "api." host the
// Neon HTTP driver derives from it, unless either is a filing, ledger or payment service (FORBIDDEN_HOST_PATTERNS).
// EGRESS_ORIGINS equals the "egress" list of governance/TFAI_Scope_Guard.json, and tools/scope_guard.py fails when they
// differ or when any other Worker source refers to the global fetch.
// WP-02 (FSD 1.0 FU-2 step 1): https://script.google.com, the wake-up POST to the agent's registered Apps Script web
// app (intake.js; the URL is checked against WEBAPP_RE before the request).
// WP-11 (FU-63): https://api.todoist.com, the tasks of the filing calendar (todoist.js, the only file that names it).
// TFAI-DEC-NEXT-003 (R-187): https://www.bankofcanada.ca, the published exchange rates (rates.js): currencies and dates are asked, nothing else.
// TFAI-DEC-NEXT-006 (OD-168): https://www.googleapis.com, the Google Drive of the platform (drive.js, store.js): only files that this program made.
// TFAI-DEC-NEXT-006 (OD-171): https://api.anthropic.com, the AI that the server calls within the limits of an account (system_ai.js).
// TFAI-DEC-NEXT-007 (OD-206): https://login.microsoftonline.com and https://graph.microsoft.com, the owner's own Outlook mailbox, reading only (outlook.js).
export const EGRESS_ORIGINS = Object.freeze(['https://oauth2.googleapis.com', 'https://script.google.com', 'https://api.todoist.com',
  'https://fcm.googleapis.com', 'https://jmt17.google.com', 'https://updates.push.services.mozilla.com', 'https://www.bankofcanada.ca',
  'https://www.googleapis.com', 'https://api.anthropic.com', 'https://login.microsoftonline.com', 'https://graph.microsoft.com']);
// Owner decision of 2026-12-30 (OD-207): at this origin the Worker reads only; a request with any other method than GET is refused as if the host were not allowed.
export const READ_ONLY_ORIGINS = Object.freeze(['https://graph.microsoft.com']);
// Owner order of 2026-12-25: the push services of the browsers, whose address a device names itself (push.js): Chrome, Edge on Android,
// Samsung Internet and Firefox above; Edge on Windows and Safari give each region its own host under one of these domains. A message to
// them has no content. banking/sql/two_role_push.sql (tfai_push_address_ok) takes no other address from a device.
export const EGRESS_SUFFIXES = Object.freeze(['.notify.windows.com', '.push.apple.com']);
// R1A-REV-001: the filing, ledger and payment services that no allowlist may admit, equal to forbidden_host_patterns of
// governance/TFAI_Scope_Guard.json (tools/scope_guard.py and test/egress.test.mjs check it). A database configuration
// that names one of them admits no origin at all.
export const FORBIDDEN_HOST_PATTERNS = Object.freeze([
  '(^|\\.)gc\\.ca$', '(^|\\.)canada\\.ca$', 'cra-arc', '(^|\\.)ontario\\.ca$', '(^|\\.)waveapps\\.com$',
  '(^|\\.)wave\\.com$', '(^|\\.)intuit\\.com$', 'quickbooks', '(^|\\.)xero\\.com$', '(^|\\.)sage\\.com$',
  'freshbooks', '(^|\\.)stripe\\.com$', 'paypal', 'interac', '(^|\\.)plaid\\.com$', '(^|\\.)moneris\\.',
  '(^|\\.)squareup\\.com$', '(^|\\.)wise\\.com$', 'efile', 'netfile'
]);
const DENY = FORBIDDEN_HOST_PATTERNS.map((p) => new RegExp(p, 'i'));

export function forbiddenHost(host) {
  const h = String(host ?? '').toLowerCase().replace(/\.$/, '');
  return DENY.some((d) => d.test(h));
}

let databaseOrigins = Object.freeze([]);

// The Neon HTTP driver posts to https://<host with its first label replaced by "api.">/sql (driver 1.2.1 default).
export function originsOfDatabase(databaseUrl) {
  let u;
  try {
    u = new URL(String(databaseUrl ?? ''));
  } catch {
    return [];
  }
  if (!/^postgres(ql)?:$/.test(u.protocol) || !u.hostname) return [];
  const hosts = [u.hostname, u.hostname.replace(/^[^.]+\./, 'api.')];
  if (hosts.some(forbiddenHost)) return [];  // fail closed: neither origin is admitted
  return [...new Set(hosts.map((h) => `https://${h}`))];
}

// Called with each request's env before any database statement (db.js); a Worker serves one installation.
export function admitDatabase(databaseUrl) {
  databaseOrigins = Object.freeze(originsOfDatabase(databaseUrl));
}

export function egressAllowed(origin) {
  const push = /^https:\/\/[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(origin) && EGRESS_SUFFIXES.some((s) => origin.endsWith(s));
  return EGRESS_ORIGINS.includes(origin) || databaseOrigins.includes(origin) || push;
}

function originOf(input) {
  try {
    return new URL(typeof input === 'string' || input instanceof URL ? input : input.url).origin;
  } catch {
    return 'null';
  }
}

export function egressRefused(origin) {
  return Object.assign(new Error(`E-EGRESS-REFUSED: ${origin}`), { code: 'E-EGRESS-REFUSED', origin });
}

export function guardedFetch(inner) {
  const guarded = (input, init) => {
    const origin = originOf(input);
    if (!egressAllowed(origin)) return Promise.reject(egressRefused(origin));
    if (READ_ONLY_ORIGINS.includes(origin) && String(init?.method ?? input?.method ?? 'GET').toUpperCase() !== 'GET') return Promise.reject(egressRefused(origin));
    return inner(input, init);
  };
  guarded.tfaiEgress = true;
  return guarded;
}

// The platform fetch, through the allowlist. The only reference to the global fetch in the Worker sources.
export const egressFetch = guardedFetch((input, init) => fetch(input, init));

// Production entry (index.js): the global fetch itself goes through the allowlist, so no library can reach another
// origin either. Idempotent.
export function installGlobalEgress(scope = globalThis) {
  if (scope.fetch?.tfaiEgress) return scope.fetch;
  const platform = scope.fetch.bind(scope);
  scope.fetch = guardedFetch(platform);
  return scope.fetch;
}
