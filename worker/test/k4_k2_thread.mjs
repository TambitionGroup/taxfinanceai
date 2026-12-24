// The real Worker (createWorker, worker/src/app.js) with its backup module on the tfai_backup login of an isolated
// test database, in a worker thread, answering the K4 stand-in's UrlFetchApp calls through shared memory
// (k4_stubs.mjs K2Bridge). The application handlers get no database and every outbound request fails.
import { parentPort, workerData } from 'node:worker_threads';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

guardNetwork();
const { sab, backup_dsn: dsn, binding: B, origin, sin_key: sinKey } = workerData;
const ctl = new Int32Array(sab, 0, 2);
const data = new Uint8Array(sab, 8);
const pool = new pg.Pool({ connectionString: dsn, max: 2 });

async function backupQuery(text, params, opts = {}) {  // the shape of neonBackupQuery, on a local pool
  const c = await pool.connect();
  try {
    if (!opts.repeatableRead) return (await c.query(text, params)).rows;
    await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ');
    try {
      const r = await c.query(text, params);
      await c.query('COMMIT');
      return r.rows;
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    }
  } finally {
    c.release();
  }
}

const worker = createWorker({
  query: () => async () => { throw new Error('no application database in the K4 tests'); },
  backupQuery: (e) => (e.BACKUP_DATABASE_URL ? backupQuery : null),
  fetch: async () => { throw new Error('no Google in the K4 tests'); },
});
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: origin, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, BACKUP_DATABASE_URL: 'postgresql://tfai_backup@k4-test.invalid/tfai',
  ...(sinKey ? { SIN_KEY: sinKey } : {}) };
const ctx = { waitUntil() {}, passThroughOnException() {} };

function answer(obj) {
  const bytes = Buffer.from(JSON.stringify(obj), 'utf8');
  if (bytes.length > data.length) throw new Error('answer larger than the bridge');
  data.set(bytes, 0);
  Atomics.store(ctl, 1, bytes.length);
  Atomics.store(ctl, 0, 1);
  Atomics.notify(ctl, 0);
}

parentPort.on('message', async (req) => {
  try {
    const res = await worker.fetch(new Request(req.url, { method: req.method, headers: req.headers,
      body: Buffer.from(req.body, 'base64') }), env, ctx);
    answer({ status: res.status, headers: Object.fromEntries(res.headers), text: await res.text() });
  } catch (e) {
    answer({ error: String(e && e.stack || e) });
  }
});
