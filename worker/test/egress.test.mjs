// WP00-REV-002: the Worker's runtime egress allowlist (worker/src/egress.js). Every outbound request goes through
// guardedFetch: the Google token endpoint and this installation's database origin pass; any other origin, including a
// dynamically assembled payment endpoint and a request made by a scheduled handler through the global fetch, is
// refused with E-EGRESS-REFUSED before it leaves the Worker. Synthetic hosts only; no request leaves the test.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { neonConfig } from '@neondatabase/serverless';
import { neonBackupQuery } from '../src/backup.js';
import { neonQuery } from '../src/db.js';
import { readFileSync } from 'node:fs';
import { admitDatabase, EGRESS_ORIGINS, EGRESS_SUFFIXES, egressAllowed, egressFetch, FORBIDDEN_HOST_PATTERNS, forbiddenHost, guardedFetch,
  installGlobalEgress, originsOfDatabase } from '../src/egress.js';
import { GOOGLE_TOKEN, googleIdentity } from '../src/google.js';

const recorder = () => {
  const seen = [];
  const f = async (input) => {
    seen.push(String(typeof input === 'string' || input instanceof URL ? input : input.url));
    return new Response('{}', { status: 400 });
  };
  return { seen, f };
};
const refused = (origin) => (e) => e.code === 'E-EGRESS-REFUSED' && e.origin === origin;

test('the allowlist is the Google token origin, the Apps Script web apps, the Drive of the platform (step 6) and the mailbox of the owner at Microsoft (step 7); the database origin is admitted from the configuration', () => {
  // WP-02 (FU-2 step 1): the wake-up of the automation agent's own web app (worker/src/intake.js checks the path)
  assert.deepEqual([...EGRESS_ORIGINS], ['https://oauth2.googleapis.com', 'https://script.google.com', 'https://api.todoist.com',
    'https://fcm.googleapis.com', 'https://jmt17.google.com', 'https://updates.push.services.mozilla.com', 'https://www.bankofcanada.ca', 'https://www.googleapis.com', 'https://api.anthropic.com',
    'https://login.microsoftonline.com', 'https://graph.microsoft.com']);
  assert.deepEqual([...EGRESS_SUFFIXES], ['.notify.windows.com', '.push.apple.com']);
  assert.ok(Object.isFrozen(EGRESS_ORIGINS));
  assert.deepEqual(originsOfDatabase('postgresql://synthetic:pw@ep-synthetic-0001.region.example.test/tfai?sslmode=require'),
    ['https://ep-synthetic-0001.region.example.test', 'https://api.region.example.test']);
  for (const bad of ['', 'not a url', 'https://api.stripe.com/v1', 'mysql://h.example.test/db', undefined]) {
    assert.deepEqual(originsOfDatabase(bad), [], String(bad));
  }
});

test('a push service passes with the host of its region; a name that only looks like one does not', () => {
  for (const o of ['https://web.push.apple.com', 'https://wns2-bn3p.notify.windows.com', 'https://fcm.googleapis.com']) assert.ok(egressAllowed(o), o);
  for (const o of ['https://push.apple.com', 'https://.push.apple.com', 'http://web.push.apple.com', 'https://web.push.apple.com:8443', 'https://web.push.apple.com.example.test', 'https://xpush.apple.com', 'https://drive.googleapis.com', 'null']) assert.ok(!egressAllowed(o), o);
});

test('a payment endpoint, literal or dynamically assembled, is refused before the inner fetch runs', async () => {
  const r = recorder();
  const f = guardedFetch(r.f);
  await assert.rejects(f('https://api.stripe.com/v1/payment_intents', { method: 'POST' }), refused('https://api.stripe.com'));
  const host = ['api', 'stripe', 'com'].join('.');  // (c) a destination no source literal names
  await assert.rejects(f(`https://${host}/v1/charges`), refused('https://api.stripe.com'));
  await assert.rejects(f(new Request('https://api.waveapps.com/graphql/public', { method: 'POST' })),
    refused('https://api.waveapps.com'));
  await assert.rejects(f(new URL('https://www.canada.ca/en/revenue-agency.html')), refused('https://www.canada.ca'));
  await assert.rejects(f('/relative/path'), refused('null'));
  await assert.rejects(f('https://oauth2.googleapis.com.example.test/token'), refused('https://oauth2.googleapis.com.example.test'));
  await assert.rejects(f('https://script.google.com.example.test/macros/s/x/exec'),
    refused('https://script.google.com.example.test'));
  await assert.rejects(f('http://script.google.com/macros/s/x/exec'), refused('http://script.google.com'));
  await assert.rejects(f('https://script.googleusercontent.com/macros/echo'), refused('https://script.googleusercontent.com'));
  await assert.rejects(f('http://oauth2.googleapis.com/token'), refused('http://oauth2.googleapis.com'));
  assert.deepEqual(r.seen, []);
  assert.equal((await f(GOOGLE_TOKEN, { method: 'POST' })).status, 400);
  assert.deepEqual(r.seen, [GOOGLE_TOKEN]);
});

test('OD-207: the mailbox at Microsoft is only read; every other method is refused before the inner fetch runs', async () => {
  const r = recorder();
  const f = guardedFetch(r.f);
  const graph = 'https://graph.microsoft.com/v1.0/me/messages/m1';
  for (const method of ['POST', 'PATCH', 'PUT', 'DELETE', 'post']) await assert.rejects(f(graph, { method }), refused('https://graph.microsoft.com'), method);
  await assert.rejects(f(new Request(graph, { method: 'DELETE' })), refused('https://graph.microsoft.com'));
  assert.deepEqual(r.seen, []);
  await f(graph);
  await f(graph, { method: 'GET' });
  await f('https://login.microsoftonline.com/common/oauth2/v2.0/token', { method: 'POST' });
  assert.deepEqual(r.seen, [graph, graph, 'https://login.microsoftonline.com/common/oauth2/v2.0/token']);
});

test('the database origin passes only once admitted, and only for this installation', async () => {
  const r = recorder();
  const f = guardedFetch(r.f);
  admitDatabase('');
  await assert.rejects(f('https://api.region.example.test/sql'), refused('https://api.region.example.test'));
  admitDatabase('postgresql://synthetic:pw@ep-synthetic-0001.region.example.test/tfai');
  await f('https://api.region.example.test/sql');
  await assert.rejects(f('https://api.elsewhere.example.test/sql'), refused('https://api.elsewhere.example.test'));
  assert.deepEqual(r.seen, ['https://api.region.example.test/sql']);
  admitDatabase('');
});

test('the Neon HTTP driver goes through the allowlist and reaches only the admitted database origin', async () => {
  assert.equal(neonConfig.fetchFunction, egressFetch);
  const platform = globalThis.fetch;
  const seen = [];
  globalThis.fetch = async (input) => {
    seen.push(String(input));
    return Response.json({ fields: [{ name: 'r', dataTypeID: 25 }], rows: [['ok']], command: 'SELECT', rowCount: 1 });
  };
  try {
    const q = neonQuery({ DATABASE_URL: 'postgresql://synthetic:pw@ep-synthetic-0001.region.example.test/tfai' });
    await q('SELECT 1 AS r', []).catch(() => {});
    assert.deepEqual(seen, ['https://api.region.example.test/sql']);
    admitDatabase('postgresql://synthetic:pw@ep-other-0002.elsewhere.example.test/tfai');
    await assert.rejects(q('SELECT 1 AS r', []), /E-EGRESS-REFUSED/);
    assert.equal(seen.length, 1);
  } finally {
    globalThis.fetch = platform;
    admitDatabase('');
  }
});

test('the Google token exchange uses the guarded fetch it is given; it has no unguarded default', async () => {
  const r = recorder();
  const env = { GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'synthetic' };
  const out = await googleIdentity(env, 'https://tfai.test', 'code', { verifier: 'v', nonce: 'n' }, guardedFetch(r.f));
  assert.deepEqual(out, { error: 'token exchange failed' });
  assert.deepEqual(r.seen, [GOOGLE_TOKEN]);
  await assert.rejects(googleIdentity(env, 'https://tfai.test', 'code', { verifier: 'v', nonce: 'n' }), TypeError);
});

test('(d) the production entry guards the global fetch, so a scheduled handler cannot reach another host', async () => {
  const r = recorder();
  const scope = { fetch: r.f };
  const g = installGlobalEgress(scope);
  assert.equal(installGlobalEgress(scope), g, 'idempotent');
  const scheduled = async () => scope.fetch(new URL('/v1/charges', 'https://api.stripe.com'), { method: 'POST' });
  await assert.rejects(scheduled(), refused('https://api.stripe.com'));
  await scope.fetch(GOOGLE_TOKEN, { method: 'POST' });
  assert.deepEqual(r.seen, [GOOGLE_TOKEN]);
});

test('WP-09a: the backup login reaches only the database origin of this installation', async () => {
  const platform = globalThis.fetch;
  const seen = [];
  globalThis.fetch = async (input) => {
    seen.push(String(input));
    return Response.json({ fields: [{ name: 'r', dataTypeID: 25 }], rows: [['ok']], command: 'SELECT', rowCount: 1 });
  };
  const mine = 'postgresql://synthetic:pw@ep-synthetic-0001.region.example.test/tfai';
  try {
    const same = neonBackupQuery('postgresql://synthetic-backup:pw@ep-synthetic-0001.region.example.test/tfai', mine);
    await same('SELECT 1 AS r', []).catch(() => {});
    await same('SELECT 1 AS r', [], { repeatableRead: true }).catch(() => {});
    assert.deepEqual(seen, ['https://api.region.example.test/sql', 'https://api.region.example.test/sql']);
    // a BACKUP_DATABASE_URL that names another host, or no DATABASE_URL at all: refused before any request
    const other = neonBackupQuery('postgresql://synthetic-backup:pw@ep-other-0002.elsewhere.example.test/tfai', mine);
    await assert.rejects(other('SELECT 1 AS r', []), /E-EGRESS-REFUSED/);
    const unbound = neonBackupQuery('postgresql://synthetic-backup:pw@ep-synthetic-0001.region.example.test/tfai', undefined);
    await assert.rejects(unbound('SELECT 1 AS r', []), /E-EGRESS-REFUSED/);
    assert.equal(seen.length, 2);
  } finally {
    globalThis.fetch = platform;
    admitDatabase('');
  }
});

test('R1A-REV-001: a database configuration that names a filing, ledger or payment service admits no origin', async () => {
  const registry = JSON.parse(readFileSync(new URL('../../governance/TFAI_Scope_Guard.json', import.meta.url), 'utf8'));
  assert.deepEqual([...FORBIDDEN_HOST_PATTERNS], registry.forbidden_host_patterns);
  assert.ok(Object.isFrozen(FORBIDDEN_HOST_PATTERNS));
  for (const host of ['api.stripe.com', 'API.Stripe.Com.', 'gql.waveapps.com', 'www.canada.ca', 'quickbooks.api.example.test']) {
    assert.ok(forbiddenHost(host), host);
  }
  assert.ok(!forbiddenHost('ep-synthetic-0001.region.example.test'));
  // the host itself, or the api. host the Neon driver derives from it (x.stripe.com -> api.stripe.com)
  for (const url of ['postgresql://synthetic:pw@api.stripe.com/db', 'postgres://synthetic@ep-1.stripe.com:5432/db',
    'postgresql://synthetic@db.netfile.example.test/db']) {
    assert.deepEqual(originsOfDatabase(url), [], url);
  }
  const r = recorder();
  const f = guardedFetch(r.f);
  admitDatabase('postgresql://synthetic:pw@ep-1.stripe.com/db');
  await assert.rejects(f('https://api.stripe.com/sql'), refused('https://api.stripe.com'));
  await assert.rejects(f('https://ep-1.stripe.com/sql'), refused('https://ep-1.stripe.com'));
  assert.deepEqual(r.seen, []);
  admitDatabase('');
});
