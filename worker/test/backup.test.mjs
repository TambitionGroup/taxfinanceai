// WP-09a increment C: the Worker's backup module (worker/src/backup.js; TFAI-BDR-S3-001 §§2, 4; FSD 1.0 FU-1). The
// Worker runs unchanged in Node; the backup module's database is an isolated PostgreSQL 17 test database reached as
// the tfai_backup login, with a synthetic key and agents set up by tests/test_wp09a_worker_backup.py. Requests are
// signed here with node:crypto exactly as K4 signs them (FU-1). The application handlers get no database at all, and
// every outbound request fails.
import assert from 'node:assert/strict';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { MAX_BODY, withoutBackupSecret } from '../src/backup.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_BK_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const SENTINEL = 'postgresql://tfai_backup:synthetic-backup-secret@backup.invalid/tfai';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.backup_dsn, max: 2 });
after(() => pool.end());
let dbCalls = 0;
async function backupQuery(text, params, opts = {}) {  // the shape of neonBackupQuery, on a local pool
  dbCalls += 1;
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
const seenApp = [];  // the environments the application handlers' database factory received
const seenBackup = [];  // the connection strings the backup module's factory received
const worker = createWorker({
  query: (e) => {
    seenApp.push(e);
    return async () => { throw new Error('no application database in the backup module tests'); };
  },
  backupQuery: (e) => {
    seenBackup.push(e.BACKUP_DATABASE_URL);
    return e.BACKUP_DATABASE_URL ? backupQuery : null;
  },
  fetch: async () => { throw new Error('no Google in the backup module tests'); },
});
const B = FX.binding ?? {};
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example',
  GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch),
  DATA_CLASS: B.data_class, BACKUP_DATABASE_URL: SENTINEL };
const ctx = { waitUntil() {}, passThroughOnException() {} };

function agentOf(code) {
  const m = /^TFAI-AGENT-1\.([0-9a-f-]{36})\.([A-Za-z0-9_-]{43})$/.exec(code ?? '');
  assert.ok(m, 'a registration code');
  return { id: m[1], key: Buffer.from(m[2], 'base64url') };
}
const A = agentOf(FX.code);
const REVOKED = agentOf(FX.revoked_code);
const sha256 = (b) => createHash('sha256').update(b).digest('hex');

// FU-1: string_to_sign = "TFAI-AGENT-1\n" + method + "\n" + agent_id + "\n" + company + "\n" + ts + "\n" + nonce +
// "\n" + hex(SHA-256(body bytes)); sig = hex(HMAC-SHA256(key, UTF-8(string_to_sign)))
function signedRequest(tool, body, o = {}) {
  const bytes = Buffer.isBuffer(body) ? body : Buffer.from(typeof body === 'string' ? body : JSON.stringify(body), 'utf8');
  const agent = o.agent ?? A;
  const ts = String(o.ts ?? Math.floor(Date.now() / 1000));
  const nonce = o.nonce ?? randomBytes(16).toString('hex');
  const company = o.company ?? '-';
  const sts = ['TFAI-AGENT-1', tool, agent.id, company, ts, nonce, sha256(bytes)].join('\n');
  const sig = createHmac('sha256', o.key ?? agent.key).update(sts, 'utf8').digest('hex');
  const headers = { 'content-type': 'application/json', 'x-tfai-agent-id': agent.id, 'x-tfai-company': company,
    'x-tfai-timestamp': ts, 'x-tfai-nonce': nonce, 'x-tfai-signature': sig };
  for (const h of o.drop ?? []) delete headers[h];
  return new Request(`${ORIGIN}/agent/v1/${o.path ?? tool}`, { method: o.method ?? 'POST', headers,
    body: (o.method ?? 'POST') === 'GET' ? undefined : (o.send ?? bytes) });
}
async function call(tool, body, o = {}) {
  const res = await worker.fetch(signedRequest(tool, body, o), o.env ?? env, ctx);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  return { status: res.status, body: await res.json() };
}

test('only POST to one of the six tools reaches the backup login; nothing else touches the database', async () => {
  const before = dbCalls;
  assert.equal((await call('agent_backup_manifest', { set_id: null }, { method: 'GET' })).status, 405);
  for (const path of ['tfai_bk.begin', 'agent_backup_begin/x', 'begin', 'agent_backup_restore', '']) {
    const r = await call('agent_backup_begin', { batch: 5 }, { path });
    assert.deepEqual([r.status, r.body.code], [404, 'E-AGENT-TOOL'], path);
  }
  const noLogin = withoutBackupSecret(env);  // a Worker without the backup login: unavailable, nothing reaches K3
  assert.deepEqual(await call('agent_backup_manifest', { set_id: null }, { env: noLogin }),
    { status: 503, body: { ok: false, code: 'E-UNAVAILABLE' } });
  assert.equal(dbCalls, before);
});

test('BDR §2: the backup login secret reaches the backup module and no other handler', async () => {
  for (const path of ['/healthz', '/app', '/app/proposals', '/authorize', '/mcp', '/register', '/callback', '/agent/x',
    '/.well-known/oauth-authorization-server']) {
    try {
      await worker.fetch(new Request(`${ORIGIN}${path}`, { redirect: 'manual' }), env, ctx);
    } catch { /* an error of the handler is fine here: only the environment it received matters */ }
  }
  assert.ok(seenApp.length >= 2, 'the application handlers asked for their database');
  for (const e of seenApp) {
    assert.ok(!('BACKUP_DATABASE_URL' in e) && e.INSTANCE_UID === env.INSTANCE_UID && e.OAUTH_KV === env.OAUTH_KV);
  }
  assert.equal(env.BACKUP_DATABASE_URL, SENTINEL, "the Worker's own environment is not changed");
  assert.ok(seenBackup.every((u) => u === SENTINEL || u === undefined));
  assert.deepEqual(Object.keys(withoutBackupSecret({ BACKUP_DATABASE_URL: 'x', DATABASE_URL: 'y', STORE_KEY: 'z', AI_KEY: 'z' })), ['DATABASE_URL']);
});

test('a whole set through the Worker: signed body passed unparsed, begin in REPEATABLE READ, parts, complete, release', async () => {
  const policy = { daily: 14, weekly: 8, monthly: 12, yearly: 7, timezone: 'UTC', year: 'CALENDAR' };
  assert.deepEqual(await call('agent_backup_manifest', { set_id: null }),
    { status: 200, body: { ok: true, result: { staged: null, retention: { policy, keep: [], prune: [] } } } });
  // the same JSON with other spacing, signed over its own bytes: K2 does not re-serialize the body
  assert.equal((await call('agent_backup_manifest', '{ "set_id" :  null }')).status, 200);
  const begun = await call('agent_backup_begin', { batch: 50 });  // K3 refuses begin outside REPEATABLE READ
  assert.equal(begun.status, 200, JSON.stringify(begun.body));
  assert.equal(begun.body.result.outcome, 'MATERIALIZED');
  const sid = begun.body.result.set_id;
  const m = await call('agent_backup_manifest', { set_id: sid });
  assert.equal(m.status, 200);
  const text = m.body.result.manifest_text;
  const manifest = JSON.parse(text);
  assert.equal(manifest.format, 'TFAI-BACKUP-3');
  assert.equal(manifest.set_id, sid);
  const parts = {};
  for (const [table, t] of Object.entries(manifest.tables).sort()) {
    for (const p of t.parts) {
      const r = await call('agent_backup_part', { set_id: sid, table, part_no: p.part_no });
      assert.equal(r.status, 200, JSON.stringify(r.body));
      const bytes = Buffer.from(r.body.result.cipher_b64, 'base64');
      assert.equal(sha256(bytes), p.cipher_sha256, p.file);
      assert.equal(r.body.result.cipher_sha256, p.cipher_sha256, p.file);
      parts[p.file] = sha256(bytes);
    }
  }
  assert.equal(Object.keys(parts).length, manifest.part_count);
  const report = { manifest_sha256: sha256(Buffer.from(text, 'utf8')), parts };
  assert.deepEqual((await call('agent_backup_complete', { set_id: sid, report })).body,
    { ok: true, result: { outcome: 'COMPLETE' } });
  const again = await call('agent_backup_begin', { batch: 50 });  // a refusal of the tool: a conflict, with its detail
  assert.deepEqual([again.status, again.body.code], [409, 'E-BK-RELEASE-FIRST']);
  assert.ok(again.body.detail.includes(sid), again.body.detail);
  const bad = await call('agent_backup_release', { set_id: sid, drive: { ...report, marker_manifest_sha256: '0'.repeat(64) } });
  assert.deepEqual([bad.status, bad.body.code], [409, 'E-BK-DRIVE-NOT-VERIFIED']);
  const drive = { marker_manifest_sha256: report.manifest_sha256, ...report };
  assert.deepEqual((await call('agent_backup_release', { set_id: sid, drive })).body,
    { ok: true, result: { outcome: 'RELEASED' } });
});

test('FU-1 refusals come back from K3 with their status; a body that is not clean UTF-8 is malformed, not an error', async () => {
  const st = async (...a) => {
    const r = await call(...a);
    return [r.status, r.body.code];
  };
  const body = { set_id: null };
  // E-AGENT-MALFORMED (400): a header missing; a body that is not UTF-8, holds a NUL, starts with a byte order mark
  // (kept, so the signature still matches) or is larger than the limit; a company on an installation tool
  assert.deepEqual(await st('agent_backup_manifest', body, { drop: ['x-tfai-signature'] }), [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', body, { drop: ['x-tfai-nonce'] }), [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', Buffer.from([0x7b, 0xff, 0xfe, 0x7d])), [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', '{"set_id":null,"x":"\u0000"}'), [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from('{"set_id":null}')])),
    [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', Buffer.alloc(MAX_BODY + 1, 0x20)), [400, 'E-AGENT-MALFORMED']);
  assert.deepEqual(await st('agent_backup_manifest', body, { company: A.id }), [400, 'E-AGENT-MALFORMED']);
  // 401: an agent K3 does not know, the wrong key, the body changed after signing, a stale timestamp, a replay
  assert.deepEqual(await st('agent_backup_manifest', body, { agent: { id: crypto.randomUUID(), key: randomBytes(32) } }),
    [401, 'E-AGENT-UNKNOWN']);
  assert.deepEqual(await st('agent_backup_manifest', body, { key: randomBytes(32) }), [401, 'E-AGENT-SIGNATURE']);
  assert.deepEqual(await st('agent_backup_manifest', body, { send: Buffer.from('{"set_id": null}') }), [401, 'E-AGENT-SIGNATURE']);
  assert.deepEqual(await st('agent_backup_manifest', body, { ts: Math.floor(Date.now() / 1000) - 400 }),
    [401, 'E-AGENT-STALE-REQUEST']);
  const nonce = randomBytes(16).toString('hex');
  assert.deepEqual(await st('agent_backup_manifest', body, { nonce }), [200, undefined]);
  assert.deepEqual(await st('agent_backup_manifest', body, { nonce }), [401, 'E-AGENT-REPLAY']);
  // 403: a revoked agent, after a valid signature
  assert.deepEqual(await st('agent_backup_begin', { batch: 5 }, { agent: REVOKED }), [403, 'E-AGENT-REVOKED']);
  // 503: a build of another instance, schema head or epoch (not audited, nothing used)
  for (const over of [{ INSTANCE_UID: crypto.randomUUID() }, { SCHEMA_HEAD_MIN: '7', SCHEMA_HEAD_MAX: '7' },
    { DEPLOY_EPOCH: String(Number(B.deploy_epoch) + 1) }]) {
    assert.deepEqual(await st('agent_backup_manifest', body, { env: { ...env, ...over } }), [503, 'E-BINDING-MISMATCH']);
  }
});
