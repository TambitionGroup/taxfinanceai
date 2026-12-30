// The real Worker (createWorker, worker/src/app.js) with its backup module on the tfai_backup login of an isolated
// test database, in a worker thread, answering the K4 stand-in's UrlFetchApp calls through shared memory
// (k4_stubs.mjs K2Bridge). The application handlers get no database and every outbound request fails.
import { parentPort, workerData } from 'node:worker_threads';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { FakeKV, guardNetwork } from './fakes.mjs';
import { FakeGraph, MS } from './graph_fake.mjs';

guardNetwork();
const { sab, backup_dsn: dsn, binding: B, origin, sin_key: sinKey, store_key: storeKey } = workerData;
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

// the owner's mailbox at Microsoft, for a test that has one (K2Bridge.graph); without it every request to the outside fails
const graph = new FakeGraph();
const worker = createWorker({
  query: () => async () => { throw new Error('no application database in the K4 tests'); },
  backupQuery: (e) => (e.BACKUP_DATABASE_URL ? backupQuery : null),
  fetch: async (u, init) => { if (storeKey && graph.is(new URL(String(u)))) return graph.fetch(u, init); throw new Error('no Google in the K4 tests'); },
  wait: async () => {},
});
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: origin, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, BACKUP_DATABASE_URL: 'postgresql://tfai_backup@k4-test.invalid/tfai',
  ...(sinKey ? { SIN_KEY: sinKey } : {}), ...(storeKey ? { STORE_KEY: storeKey, ...MS } : {}) };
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
    if (req.graph) {  // the mailbox as the test wants it now -> what was asked of Microsoft since the last time
      const text = JSON.stringify(graph.log.splice(0));
      Object.assign(graph.state, req.graph);
      return answer({ status: 200, headers: {}, text });
    }
    const res = await worker.fetch(new Request(req.url, { method: req.method, headers: req.headers,
      body: Buffer.from(req.body, 'base64') }), env, ctx);
    const headers = Object.fromEntries(res.headers);
    const file = /octet-stream/.test(headers['content-type'] ?? '');
    return answer({ status: res.status, headers, ...(file ? { b64: Buffer.from(await res.arrayBuffer()).toString('base64') } : { text: await res.text() }) });
  } catch (e) {
    return answer({ error: String(e && e.stack || e) });
  }
});
