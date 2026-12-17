// WP00-REV-002 (FSD 1.0 FU-24; CORE-003, CORE-016): the Worker's runtime egress allowlist. Every outbound request of
// the Worker goes through guardedFetch: its own Google token exchange (fetchImpl in app.js), the Neon HTTP driver
// (neonConfig.fetchFunction in db.js) and, in production, any library through the global fetch, from index.js. A request
// to any other origin is refused with E-EGRESS-REFUSED before it leaves the Worker. The allowed origins are
// EGRESS_ORIGINS and the origins of this installation's database: the host of env.DATABASE_URL and the "api." host the
// Neon HTTP driver derives from it. EGRESS_ORIGINS equals the "egress" list of governance/TFAI_Scope_Guard.json, and
// tools/scope_guard.py fails when they differ or when any other Worker source refers to the global fetch.
export const EGRESS_ORIGINS = Object.freeze(['https://oauth2.googleapis.com']);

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
  return [...new Set([`https://${u.hostname}`, `https://${u.hostname.replace(/^[^.]+\./, 'api.')}`])];
}

// Called with each request's env before any database statement (db.js); a Worker serves one installation.
export function admitDatabase(databaseUrl) {
  databaseOrigins = Object.freeze(originsOfDatabase(databaseUrl));
}

export function egressAllowed(origin) {
  return EGRESS_ORIGINS.includes(origin) || databaseOrigins.includes(origin);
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
