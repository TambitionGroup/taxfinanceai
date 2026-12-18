// WP-09a increment D3: a request runner for the web app's S12 pages (FSD 1.0 FU-33, FU-11 item 0). The real Worker
// (createWorker, worker/src/app.js) as tfai_app on an isolated synthetic test database; a session cookie the Python test
// opened the way the Worker opens one (tfai_web_session_open with the hashes of the token and of its CSRF token). It
// sends the requests of TFAI_APP_REQUESTS in order and writes each answer (status, location, body) to the fixture's out
// file, for tests/test_wp09a_reset_records.py. Every outbound request fails. Synthetic data only.
//   node --import ./test/register.mjs test/app_request.mjs
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

guardNetwork();
const FX = JSON.parse(process.env.TFAI_APP_FIXTURE ?? '{}');
const REQUESTS = JSON.parse(process.env.TFAI_APP_REQUESTS ?? '[]');
const ORIGIN = 'https://tfai.test';
const B = FX.binding;
const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
const worker = createWorker({ query: () => (text, params) => pool.query(text, params).then((r) => r.rows),
  fetch: async (url) => { throw new Error(`unexpected outbound request ${url}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const csrfOf = (token) => createHash('sha256').update(`csrf:${token}`, 'utf8').digest('hex');

const out = [];
try {
  for (const r of REQUESTS) {
    const headers = { ...(r.token ? { cookie: `__Host-tfai_s=${r.token}` } : {}), ...(r.headers ?? {}) };
    const init = { method: r.method ?? 'GET', headers, redirect: 'manual' };
    if (init.method === 'POST') {
      // the page's own form: same origin, the session's CSRF token unless the test gives another
      init.headers = { origin: ORIGIN, 'sec-fetch-site': 'same-origin', ...headers };
      const form = new URLSearchParams();
      if (r.token && !(r.form && 'csrf' in r.form)) form.set('csrf', csrfOf(r.token));
      for (const [k, v] of Object.entries(r.form ?? {})) form.append(k, String(v));
      init.body = form;
    }
    const res = await worker.fetch(new Request(`${ORIGIN}${r.path}`, init), env, ctx);
    out.push({ status: res.status, location: res.headers.get('location'), type: res.headers.get('content-type'),
      csp: res.headers.get('content-security-policy'), body: await res.text() });
  }
} finally {
  await pool.end();
}
writeFileSync(FX.out, JSON.stringify(out));
