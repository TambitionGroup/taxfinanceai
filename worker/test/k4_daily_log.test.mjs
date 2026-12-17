// WP-09a increment D3: step 10 of K4, the reset log's Daily Log entries appended to the Owner's Daily Log (FSD 1.0
// FU-33 (b) step 7; agent/k4/backup.js dailyLog_). The script runs unchanged in a Node vm with stand-ins for the Apps
// Script services, the Owner's Drive and the Owner's Google Docs (k4_stubs.mjs); its UrlFetchApp calls reach the real
// Worker and, through the Worker's backup module, the real K3 of an isolated synthetic instance whose reset requests
// queued the entries (tests/test_wp09a_reset_records.py). The document ids are synthetic. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { FakeClock, FakeDocs, FakeDrive, K2Bridge, Utilities, loadScript, lockService, properties, scriptApp,
  urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const K4 = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const sha256 = (s) => createHash('sha256').update(s, 'utf8').digest('hex');
const DOC = 'synthetic-daily-log-document-0001';
const GONE = 'synthetic-daily-log-document-gone';

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.migrator_dsn, max: 1 });
after(() => db.end());
const q = async (text, params) => (await db.query(text, params)).rows;

const drive = new FakeDrive();
const docs = new FakeDocs();
const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code });
const { ScriptApp } = scriptApp();
const locks = lockService();
const hooks = { fault: null };
const { UrlFetchApp, calls } = urlFetchApp(bridge, { fault: (tool, phase) => hooks.fault?.(tool, phase) });
const { DriveApp, Drive } = drive.services();
const { DocumentApp } = docs.services();
const k4 = loadScript(K4, { DriveApp, Drive, DocumentApp, Utilities, UrlFetchApp, ScriptApp,
  LockService: locks.LockService, PropertiesService: { getScriptProperties: () => props }, console: { log: () => {} },
  Date: clock.dateClass() });

function run(fn) {
  const from = calls.length;
  try {
    const res = k4[fn]();
    return { res: res === undefined ? res : JSON.parse(JSON.stringify(res)), tools: calls.slice(from).map((c) => c.tool) };
  } catch (e) {
    return { error: e, code: e.code, tools: calls.slice(from).map((c) => c.tool) };
  }
}
const last = () => JSON.parse(props.getProperty('TFAI_BK_LAST'));
const queue = () => q('SELECT entry_no::int AS no, entry, entry_sha256 AS sha, appended_at, appended_by::text AS by '
  + 'FROM public.tfai_daily_log_queue ORDER BY entry_no');
const marker = (e) => `[TFAI reset log, Daily Log entry ${e.no}, ${e.sha.slice(0, 16)}]`;
const lines = (e) => [marker(e), ...e.entry.split('\n')];
const HEAD = ['TaxFinanceAI Daily Log', '2026-12-17: an earlier entry written by the Owner.'];

test('without the Daily Log property the step does nothing; a malformed id is refused before K3 is asked', async () => {
  const entries = await queue();
  assert.equal(entries.length, FX.entries, 'the reset requests of the fixture queued one entry each');
  assert.ok(entries.every((e) => e.appended_at === null && e.sha === sha256(e.entry)));
  let r = run('tfaiDailyLogNow');
  assert.deepEqual(r.res, { outcome: 'DAILY_LOG', kind: 'DAILY_LOG', daily_log: { outcome: 'NOT_CONFIGURED' } });
  assert.deepEqual(r.tools, []);
  for (const bad of ['short', `${DOC}/edit`, `https://docs.example/${DOC}`, `${DOC} `.repeat(2)]) {
    props.setProperty('TFAI_DAILY_LOG_DOC', bad);
    r = run('tfaiDailyLogNow');
    assert.equal(r.code, 'E-K4-SETUP', bad);
    assert.deepEqual(r.tools, []);
    assert.equal(last().outcome, 'FAILED');
  }
  assert.equal(docs.opened, 0);
});

test('entries are appended after their marker and saved before K3 hears of them; a lost acknowledgement waits', async () => {
  docs.create(DOC, HEAD);
  props.setProperty('TFAI_DAILY_LOG_DOC', DOC);
  const entries = await queue();
  let acks = 0;
  hooks.fault = (tool, phase) => {
    if (tool === 'agent_daily_log_ack' && phase === 'before' && (acks += 1) === 2) throw new Error('the network failed');
  };
  const r = run('tfaiDailyLogNow');
  hooks.fault = null;
  assert.match(String(r.error), /the network failed/);
  assert.deepEqual(r.tools, ['agent_daily_log_next', 'agent_daily_log_ack', 'agent_daily_log_ack']);
  assert.equal(last().outcome, 'FAILED');
  // the first two entries are in the document, each once, after the Owner's own text; only the first is acknowledged
  assert.deepEqual(docs.paragraphs(DOC), [...HEAD, ...lines(entries[0]), ...lines(entries[1])]);
  const after1 = await queue();
  assert.equal(after1[0].by, FX.agent_id);
  assert.ok(after1[0].appended_at);
  assert.ok(after1.slice(1).every((e) => e.appended_at === null));
  // the entry is the reset log's text: no secret, no key, no document id
  assert.ok(!docs.paragraphs(DOC).join('\n').includes(FX.code.split('.')[2]));
});

test('a night whose Daily Log cannot be opened backs up all the same and raises the Daily Log alert', async () => {
  const r0 = run('tfaiBackupSetup');
  assert.equal(r0.res?.outcome, 'SETUP', r0.error?.stack);
  props.setProperty('TFAI_DAILY_LOG_DOC', GONE);
  const r = run('tfaiBackupNight');
  assert.equal(r.code, 'E-K4-ALERT', r.error?.stack);
  const l = last();
  assert.equal(l.kind, 'NIGHT');
  assert.ok(['COMPLETE', 'RELEASED', 'SKIPPED_UNCHANGED'].includes(l.outcome), l.outcome);
  assert.ok(l.set_id);
  assert.deepEqual(l.daily_log, { outcome: 'FAILED', code: 'E-K4' });
  assert.deepEqual(l.alerts, [{ code: 'E-K4-DAILY-LOG', detail: 'E-K4' }]);
  assert.equal(r.tools.filter((t) => t.startsWith('agent_daily_log_')).join(), 'agent_daily_log_next');
  assert.equal((await q('SELECT count(*)::int AS n FROM tfai_bk.backup_set WHERE set_id = $1', [l.set_id]))[0].n, 1);
  assert.equal((await queue()).filter((e) => e.appended_at === null).length, FX.entries - 1);
});

test('the next night finds the unacknowledged entry by its marker, appends only the rest, and acknowledges all', async () => {
  props.setProperty('TFAI_DAILY_LOG_DOC', DOC);
  const before = await queue();
  const r = run('tfaiBackupNight');
  assert.equal(r.error, undefined, r.error?.stack);
  const nos = before.map((e) => e.no);
  assert.deepEqual(r.res.daily_log, { outcome: 'DONE', appended: nos.slice(2), already: [nos[1]], pending: 0 });
  assert.deepEqual(r.res.alerts, []);
  assert.deepEqual(docs.paragraphs(DOC), [...HEAD, ...before.flatMap(lines)]);
  for (const e of before) {
    assert.equal(docs.paragraphs(DOC).filter((p) => p === marker(e)).length, 1, `marker ${e.no} once`);
  }
  const done = await queue();
  assert.ok(done.every((e) => e.appended_at && e.by === FX.agent_id));
});

test('with nothing waiting the Daily Log is not opened', () => {
  const opened = docs.opened;
  const paragraphs = docs.paragraphs(DOC);
  const r = run('tfaiDailyLogNow');
  assert.deepEqual(r.res.daily_log, { outcome: 'DONE', appended: [], already: [], pending: 0 });
  assert.deepEqual(r.tools, ['agent_daily_log_next']);
  assert.equal(docs.opened, opened);
  assert.deepEqual(docs.paragraphs(DOC), paragraphs);
  if (FX.out) writeFileSync(FX.out, JSON.stringify({ document: docs.paragraphs(DOC) }));
});
