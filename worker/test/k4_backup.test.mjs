// WP-09a increment C: K4, the backup module of the Apps Script agent (agent/k4/backup.js; TFAI-BDR-S3-001 §§3 to 5;
// FSD 1.0 FU-1, FU-7; scenario AT-053). The script runs unchanged in a Node vm with stand-ins for the Apps Script
// services and for the Owner's Drive (k4_stubs.mjs); its UrlFetchApp calls reach the real Worker and, through the
// Worker's backup module, the real K3 of an isolated synthetic instance (tests/test_wp09a_k4.py). Synthetic data only.
import assert from 'node:assert/strict';
import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { FakeClock, FakeDrive, K2Bridge, Utilities, loadScript, lockService, properties, scriptApp, urlFetchApp }
  from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const K4 = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const sha256 = (b) => createHash('sha256').update(b).digest('hex');

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.migrator_dsn, max: 1 });
after(() => db.end());
const q = async (text, params) => (await db.query(text, params)).rows;

const drive = new FakeDrive();
const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code, TFAI_BK_BATCH: '3' });
const { ScriptApp, triggers } = scriptApp();
const locks = lockService();
const hooks = { fault: null, onPart: null };
let parts = 0;
const { UrlFetchApp, calls } = urlFetchApp(bridge, {
  onCall: (tool) => { if (tool === 'agent_backup_part') { parts += 1; hooks.onPart?.(parts); } },
  fault: (tool, phase) => hooks.fault?.(tool, phase),
});
const logs = [];
const { DriveApp, Drive } = drive.services();
const k4 = loadScript(K4, { DriveApp, Drive, Utilities, UrlFetchApp, ScriptApp, LockService: locks.LockService,
  PropertiesService: { getScriptProperties: () => props }, console: { log: (s) => logs.push(String(s)) },
  Date: clock.dateClass() });

function run(fn = 'tfaiBackupNight') {
  clock.offset = 0;
  const from = calls.length;
  try {
    const res = k4[fn]();  // a plain copy: objects made in the vm have the vm's prototypes
    return { res: res === undefined ? res : JSON.parse(JSON.stringify(res)), tools: calls.slice(from).map((c) => c.tool) };
  } catch (e) {
    return { error: e, code: e.code, tools: calls.slice(from).map((c) => c.tool) };
  }
}
const last = () => JSON.parse(props.getProperty('TFAI_BK_LAST'));
const root = () => drive.path('TFAI-Backups');
const folder = (sid) => drive.path('TFAI-Backups', sid);
const state = async (sid) => (await q('SELECT state FROM tfai_bk.backup_set WHERE set_id = $1', [sid]))[0]?.state;
const touch = (label) => q("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
  + "VALUES (NULL, NULL, 'OPERATOR', 'TEST_TOUCH', $1, '{}'::jsonb)", [`test:k4:${label}`]);
async function manifestOf(sid) {
  const [r] = await q('SELECT manifest::text AS t FROM tfai_bk.backup_set WHERE set_id = $1', [sid]);
  return r.t;
}
const partFiles = (m) => Object.values(JSON.parse(m).tables).flatMap((t) => t.parts.map((p) => p.file)).sort();
const S = {};  // set ids by night

// ------------------------------------------------------------------------------------------ setup and signing
test('setup checks the properties, proves the code with K3, makes one folder and one nightly trigger', () => {
  props.setProperty('TFAI_K2_URL', 'http://tfai.test');
  assert.match(run('tfaiBackupSetup').error.message, /^E-K4-SETUP/);
  props.setProperty('TFAI_K2_URL', `${ORIGIN}/agent`);
  assert.match(run('tfaiBackupSetup').error.message, /^E-K4-SETUP/);
  props.setProperty('TFAI_K2_URL', `${ORIGIN}/`);
  props.setProperty('TFAI_AGENT_CODE', FX.code.slice(0, -1));
  assert.equal(run('tfaiBackupSetup').code, 'E-AGENT-CODE');
  assert.equal(calls.length, 0, 'nothing was sent');
  assert.equal(root(), null);
  props.setProperty('TFAI_AGENT_CODE', FX.code);
  const agentId = FX.code.split('.')[1];
  for (let i = 0; i < 2; i += 1) {
    const { res } = run('tfaiBackupSetup');
    assert.equal(res.outcome, 'SETUP');
    assert.equal(res.agent_id, agentId);
    assert.equal(res.folder, 'TFAI-Backups');
    assert.equal(res.staged, null);
  }
  assert.deepEqual(triggers.map((t) => [t.handler, t.kind, t.hour]), [['tfaiBackupNight', 'daily', 2]]);
  assert.deepEqual(drive.list(drive.root), ['TFAI-Backups']);
  assert.equal(props.getProperty('TFAI_BK_FOLDER_ID'), root());
  // the request K4 sent is the FU-1 envelope over the exact body bytes, signed with the code's key
  const c = calls.at(-1);
  const key = Buffer.from(FX.code.split('.')[2], 'base64url');
  const sts = ['TFAI-AGENT-1', 'agent_backup_manifest', agentId, '-', c.headers['X-TFAI-Timestamp'],
    c.headers['X-TFAI-Nonce'], sha256(Buffer.from(c.body, 'utf8'))].join('\n');
  assert.equal(c.body, '{"set_id":null}');
  assert.match(c.headers['X-TFAI-Nonce'], /^[0-9a-f]{32}$/);
  assert.equal(c.headers['X-TFAI-Signature'], createHmac('sha256', key).update(sts, 'utf8').digest('hex'));
  // the key is not in the record of the run, the logs or any other property
  const k = FX.code.split('.')[2];
  const others = { ...props.all() };
  delete others.TFAI_AGENT_CODE;
  assert.ok(!JSON.stringify(others).includes(k) && !logs.join('\n').includes(k));
});

test('the signature of K4 equals node:crypto for fixed vectors, with bytes above 127 in the key and the body', () => {
  const key = randomBytes(32);
  key[0] = 0xff;
  const code = `TFAI-AGENT-1.${randomUUID()}.${key.toString('base64url')}`;
  const cred = k4.parseCode_(code);
  assert.deepEqual(Buffer.from(cred.key.map((b) => (b < 0 ? b + 256 : b))), key);
  const body = '{"set_id":"é ü"}';
  const bytes = k4.utf8_(body);
  const h = k4.signedHeaders_(cred, 'agent_backup_part', bytes, '1766000000', '0'.repeat(32));
  const sts = `TFAI-AGENT-1\nagent_backup_part\n${cred.agentId}\n-\n1766000000\n${'0'.repeat(32)}\n`
    + sha256(Buffer.from(body, 'utf8'));
  assert.equal(h['X-TFAI-Signature'], createHmac('sha256', key).update(sts, 'utf8').digest('hex'));
  assert.equal(k4.hex_([-1, 0, 15, 16, 127, -128]), 'ff000f107f80');
});

// ------------------------------------------------------------------------------------------ the rotation (AT-053)
test('night 1 runs out of time mid-upload; the continuation resumes, fetching only the missing parts', async () => {
  props.setProperty('TFAI_BK_BUDGET_MS', '100000');
  hooks.onPart = (n) => { if (n === 4) clock.offset += 100000; };  // the budget is spent after the fourth part
  parts = 0;
  const r1 = run();
  hooks.onPart = null;
  assert.equal(r1.res.outcome, 'CONTINUE', r1.error?.stack);
  S.n1 = r1.res.set_id;
  assert.deepEqual(r1.tools.slice(0, 3), ['agent_backup_manifest', 'agent_backup_begin', 'agent_backup_manifest']);
  assert.equal(r1.tools.filter((t) => t === 'agent_backup_part').length, 4);
  assert.deepEqual(triggers.filter((t) => t.kind === 'once').map((t) => [t.handler, t.ms]), [['tfaiBackupContinue', 60000]]);
  assert.equal(await state(S.n1), 'UPLOADING');
  const m = await manifestOf(S.n1);
  const want = partFiles(m);
  assert.ok(want.length > 8, `enough parts (${want.length})`);
  const written = drive.list(folder(S.n1));
  assert.equal(written.length, 4);
  assert.ok(written.every((n) => want.includes(n)), 'only parts; no manifest and no marker');

  parts = 0;
  const r2 = run('tfaiBackupContinue');
  assert.equal(r2.res.outcome, 'COMPLETE', r2.error?.stack);
  assert.equal(r2.res.written, want.length - 4);
  assert.equal(r2.tools.filter((t) => t === 'agent_backup_part').length, want.length - 4);
  assert.equal(props.getProperty('TFAI_BK_CONTINUATIONS'), '1');
  assert.deepEqual(triggers.map((t) => t.handler), ['tfaiBackupNight'], 'the fired continuation trigger is removed');
  assert.equal(await state(S.n1), 'COMPLETE');
  assert.deepEqual(drive.list(folder(S.n1)), [...want, `${S.n1}.COMPLETE`, `${S.n1}.manifest.json`].sort());
  assert.equal(drive.read(folder(S.n1), `${S.n1}.manifest.json`).toString('utf8'), m);
  assert.deepEqual(JSON.parse(drive.read(folder(S.n1), `${S.n1}.COMPLETE`)),
    { format: 'TFAI-BACKUP-3-COMPLETE', manifest_sha256: sha256(Buffer.from(m, 'utf8')), set_id: S.n1 });
  for (const p of Object.values(JSON.parse(m).tables).flatMap((t) => t.parts)) {
    assert.equal(sha256(drive.read(folder(S.n1), p.file)), p.cipher_sha256);
  }
  props.deleteProperty('TFAI_BK_BUDGET_MS');
});

test('night 2 re-verifies the complete set in Drive, releases it, and skips the unchanged night', async () => {
  const r = run();
  assert.equal(r.res.outcome, 'SKIPPED_UNCHANGED', r.error?.stack);
  assert.deepEqual(r.res.released, [{ set_id: S.n1, outcome: 'RELEASED' }]);
  assert.deepEqual(r.tools, ['agent_backup_manifest', 'agent_backup_release', 'agent_backup_manifest',
    'agent_backup_begin', 'agent_backup_manifest']);
  assert.equal(await state(S.n1), 'RELEASED');
  assert.deepEqual(drive.list(root()), [S.n1]);
  assert.equal(drive.trashLog.length, 0);
  assert.equal(props.getProperty('TFAI_BK_CONTINUATIONS'), '0');
});

test('night 3 loses the completion notice; night 4 finds the marker, completes, releases, skips and prunes', async () => {
  await touch('n3');
  hooks.fault = (tool, phase) => {
    if (tool === 'agent_backup_complete' && phase === 'before') {
      hooks.fault = null;
      throw new Error('Address unavailable: tfai.test (simulated)');
    }
  };
  const r3 = run();
  assert.match(r3.error?.message ?? '', /Address unavailable/);
  assert.equal(last().outcome, 'FAILED');
  const sid = (await q("SELECT set_id FROM tfai_bk.backup_set WHERE state = 'UPLOADING'"))[0].set_id;
  S.n3 = sid;
  const m = await manifestOf(sid);
  assert.deepEqual(drive.list(folder(sid)), [...partFiles(m), `${sid}.COMPLETE`, `${sid}.manifest.json`].sort());

  parts = 0;
  const r4 = run();
  assert.equal(r4.res.outcome, 'SKIPPED_UNCHANGED', r4.error?.stack);
  assert.equal(parts, 0, 'every file was already in Drive');
  assert.deepEqual(r4.tools, ['agent_backup_manifest', 'agent_backup_manifest', 'agent_backup_complete',
    'agent_backup_manifest', 'agent_backup_release', 'agent_backup_manifest', 'agent_backup_begin', 'agent_backup_manifest',
    'agent_backup_prune', 'agent_backup_prune']);  // authorize, trash, report the trash
  assert.equal(await state(sid), 'RELEASED');
  assert.equal(drive.list(folder(sid)).length, partFiles(m).length + 2, 'no duplicate manifest or marker');
  // night 1's set is now in no class (the same day has a newer set): authorized and logged in K3, moved to the Drive
  // trash, then recorded as pruned
  assert.deepEqual(r4.res.pruned, [S.n1]);
  assert.equal(folder(S.n1), null);
  assert.deepEqual(drive.trashLog.map((t) => [t.kind, t.name]), [['folder', S.n1]]);
  assert.deepEqual((await q("SELECT outcome, set_id::text AS s FROM tfai_bk.backup_run "
    + "WHERE outcome IN ('PRUNE_AUTHORIZED', 'PRUNED') ORDER BY run_no")).map((x) => [x.outcome, x.s]),
  [['PRUNE_AUTHORIZED', S.n1], ['PRUNED', S.n1]]);
});

test('a damaged part, an extra file or a missing marker in Drive keeps the set and stops the rotation', async () => {
  await touch('n5');
  const r5 = run();
  assert.equal(r5.res.outcome, 'COMPLETE', r5.error?.stack);
  assert.deepEqual(r5.res.pruned, [S.n3]);
  const sid = r5.res.set_id;
  S.n5 = sid;
  const trashedBefore = drive.trashLog.length;
  const f = folder(sid);
  const m = await manifestOf(sid);
  const victim = partFiles(m)[0];
  const original = drive.read(f, victim);

  drive.replace(f, victim, Buffer.from('damaged in Drive'));
  let r = run();
  assert.equal(r.code, 'E-BK-DRIVE-CHECKSUM');
  assert.deepEqual(r.tools, ['agent_backup_manifest'], 'no release and no new set');
  drive.replace(f, victim, original);

  const extra = drive.mkfile(f, 'notes.txt', Buffer.from('x'));
  r = run();
  assert.equal(r.code, 'E-BK-DRIVE-FILES');
  drive.items.get(extra).trashed = true;

  const marker = drive.read(f, `${sid}.COMPLETE`);
  const markerItem = [...drive.items.values()].find((i) => i.parent === f && i.name === `${sid}.COMPLETE`);
  markerItem.trashed = true;
  r = run();
  assert.equal(r.code, 'E-BK-DRIVE-MARKER');
  markerItem.trashed = false;

  // a consistent forgery of the folder (part, manifest and marker changed together) passes K4's own check, but K3
  // compares the report with its staged hashes and releases nothing
  const forged = JSON.parse(m);
  const p0 = Object.values(forged.tables).flatMap((t) => t.parts).find((p) => p.file === victim);
  const fake = Buffer.from('forged part');
  p0.cipher_sha256 = sha256(fake);
  const forgedText = JSON.stringify(forged);
  drive.replace(f, victim, fake);
  drive.replace(f, `${sid}.manifest.json`, Buffer.from(forgedText, 'utf8'));
  drive.replace(f, `${sid}.COMPLETE`, Buffer.from(JSON.stringify({ format: 'TFAI-BACKUP-3-COMPLETE',
    manifest_sha256: sha256(Buffer.from(forgedText, 'utf8')), set_id: sid })));
  r = run();
  assert.equal(r.code, 'E-BK-DRIVE-NOT-VERIFIED');
  assert.deepEqual(r.tools, ['agent_backup_manifest', 'agent_backup_release']);
  assert.equal(await state(sid), 'COMPLETE');
  assert.equal(drive.trashLog.length, trashedBefore, 'nothing was moved to the trash');

  drive.replace(f, victim, original);
  drive.replace(f, `${sid}.manifest.json`, Buffer.from(m, 'utf8'));
  drive.replace(f, `${sid}.COMPLETE`, marker);
  r = run();
  assert.equal(r.res?.outcome, 'SKIPPED_UNCHANGED', r.error?.stack);
  assert.equal(await state(sid), 'RELEASED');
  assert.equal(drive.trashLog.length, trashedBefore);
});

test('an overlapping run does nothing, and a night stops after twelve continuations', () => {
  locks.state.external = true;
  const r = run();
  assert.deepEqual([r.res.outcome, r.tools], ['BUSY', []]);
  locks.state.external = false;
  props.setProperty('TFAI_BK_CONTINUATIONS', '12');
  const c = run('tfaiBackupContinue');
  assert.equal(c.code, 'E-K4-CONTINUATIONS');
  assert.deepEqual(c.tools, []);
});

// ------------------------------------------------------------------------------------------ retention (BDR §5, FU-7)
test('retention trashes exactly the sets K3 names, after K3 logged each, and only folders that are those sets', async () => {
  // two months of synthetic released sets, each with its folder (manifest and marker) in TFAI-Backups
  const hist = [];
  for (let d = new Date(Date.UTC(2026, 9, 1, 23)); d < new Date(Date.UTC(2026, 11, 1)); d = new Date(d.getTime() + 86400000)) {
    const sid = randomUUID();
    const manifest = Buffer.from(JSON.stringify({ format: 'TFAI-BACKUP-3', set_id: sid, synthetic: true }), 'utf8');
    hist.push({ sid, at: d.toISOString(), msha: sha256(manifest), manifest });
  }
  const day = (iso) => hist.find((h) => h.at.startsWith(iso));
  const missing = day('2026-10-02');
  const mismatch = day('2026-10-03');
  const verified = day('2026-10-04');
  for (const h of hist) {
    await q("INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, key_fingerprint, schema_head, "
      + "data_sha256, manifest, manifest_sha256, cipher_bytes, completed_at, drive_verified_at, released_at, "
      + "restore_verified_at) VALUES ($1, $2, 'RELEASED', $3, 'synthetic', 'synthetic', 8, $4, '{}', $5, 0, $3, $3, $3, $6)",
    [h.sid, FX.code.split('.')[1], h.at, '0'.repeat(64), h.msha, h === verified ? h.at : null]);
    if (h === missing) continue;
    const f = drive.mkdir(root(), h.sid);
    drive.mkfile(f, `${h.sid}.manifest.json`, h.manifest);
    drive.mkfile(f, `${h.sid}.COMPLETE`, Buffer.from(JSON.stringify({ format: 'TFAI-BACKUP-3-COMPLETE',
      manifest_sha256: h === mismatch ? '0'.repeat(64) : h.msha, set_id: h.sid })));
  }
  // folders K3 does not name, and the Owner's other folders
  const abandoned = drive.mkdir(root(), randomUUID());
  drive.mkfile(abandoned, 'x.pgp', Buffer.from('partial'));
  drive.mkdir(root(), 'not-a-set');
  const inbox = drive.mkdir(drive.root, 'TFAI-Inbox');
  drive.mkfile(inbox, 'statement.pdf', Buffer.from('synthetic statement'));

  const [{ r: ret }] = await q('SELECT tfai_bk.retention() AS r');
  const listed = ret.prune.map((p) => p.set_id);
  assert.ok(listed.includes(missing.sid) && listed.includes(mismatch.sid));
  assert.ok(!listed.includes(S.n1) && !listed.includes(S.n3), 'a pruned set is not named again');
  assert.ok(!listed.includes(verified.sid) && !listed.includes(S.n5), 'the newest restore-verified and newest sets are kept');
  const kept = ret.keep.map((k) => k.set_id);
  const trashedBefore = drive.trashLog.length;
  const loggedBefore = (await q("SELECT count(*)::int AS n FROM tfai_bk.backup_run WHERE outcome = 'PRUNED'"))[0].n;

  const r = run();
  assert.equal(r.code, 'E-K4-ALERT');
  const rec = last();
  assert.equal(rec.outcome, 'SKIPPED_UNCHANGED');
  const expectPruned = listed.filter((s) => s !== missing.sid && s !== mismatch.sid);
  assert.deepEqual(rec.pruned, expectPruned);
  assert.deepEqual(rec.alerts, [{ code: 'E-K4-PRUNE-NOT-FOUND', set_id: missing.sid },
    { code: 'E-K4-PRUNE-MISMATCH', set_id: mismatch.sid }].sort((a, b) => listed.indexOf(a.set_id) - listed.indexOf(b.set_id)));
  // every trashed folder is a pruned set, logged in K3 before it was trashed; nothing else was trashed
  const trashed = drive.trashLog.slice(trashedBefore);
  assert.deepEqual(trashed.map((t) => [t.kind, t.name, t.trashed]), expectPruned.map((s) => ['folder', s, true]));
  const pruneCalls = r.tools.filter((t) => t === 'agent_backup_prune').length;
  assert.equal(pruneCalls, 2 * expectPruned.length);  // authorize, then report the trash
  const logged = (await q("SELECT set_id::text AS s FROM tfai_bk.backup_run WHERE outcome = 'PRUNED' ORDER BY run_no"))
    .map((x) => x.s);
  assert.deepEqual(logged.slice(loggedBefore), expectPruned);
  for (const s of kept) assert.ok(drive.path('TFAI-Backups', s) || s === missing.sid, `kept set ${s} is in Drive`);
  assert.ok(drive.path('TFAI-Backups', mismatch.sid), 'a folder that is not the set K3 names is not touched');
  assert.ok(drive.path('TFAI-Backups', 'not-a-set') && drive.list(abandoned).length === 1);
  assert.deepEqual(drive.list(inbox), ['statement.pdf']);
  assert.ok(drive.list(drive.root).includes('TFAI-Inbox'));

  // the next night: the pruned sets are not named again; the two folders K4 could not match are reported again
  const again = run();
  assert.equal(again.code, 'E-K4-ALERT');
  assert.deepEqual(last().pruned, []);
  assert.deepEqual(last().alerts.map((a) => a.set_id).sort(), [missing.sid, mismatch.sid].sort());
  assert.equal(drive.trashLog.length, trashedBefore + expectPruned.length);
  S.pruned = [S.n1, S.n3, ...expectPruned];
  S.hist = { missing, mismatch, verified };
});

// Review TFAI-RR-R1A-WP09A1-001, W9A1-REV-001: pruning is restartable. A Drive fault in the trash step and a trash
// report that never reached K3 leave the set authorized, not pruned; the next night finishes both, and the set history
// matches Drive after each night.
test('a Drive fault or a lost trash report leaves the set authorized; the next night finishes it and K3 matches Drive', async () => {
  const { missing, mismatch, verified } = S.hist;
  // four days of one ISO week of September 2026: three in no class, the newest kept by the monthly class
  const week = [];
  for (const dd of [9, 10, 11, 12]) {
    const sid = randomUUID();
    const at = new Date(Date.UTC(2026, 8, dd, 23)).toISOString();
    const manifest = Buffer.from(JSON.stringify({ format: 'TFAI-BACKUP-3', set_id: sid, synthetic: true }), 'utf8');
    await q("INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, key_fingerprint, schema_head, "
      + "data_sha256, manifest, manifest_sha256, cipher_bytes, completed_at, drive_verified_at, released_at) "
      + "VALUES ($1, $2, 'RELEASED', $3, 'synthetic', 'synthetic', 8, $4, '{}', $5, 0, $3, $3, $3)",
    [sid, FX.code.split('.')[1], at, '0'.repeat(64), sha256(manifest)]);
    const f = drive.mkdir(root(), sid);
    drive.mkfile(f, `${sid}.manifest.json`, manifest);
    drive.mkfile(f, `${sid}.COMPLETE`, Buffer.from(JSON.stringify({ format: 'TFAI-BACKUP-3-COMPLETE',
      manifest_sha256: sha256(manifest), set_id: sid })));
    week.push(sid);
  }
  const [faulty, plain, lost, monthly] = week;
  const [{ r: ret }] = await q('SELECT tfai_bk.retention() AS r');
  assert.deepEqual(ret.prune.map((p) => [p.set_id, p.authorized]),
    [[faulty, false], [plain, false], [lost, false], [missing.sid, false], [mismatch.sid, false]]);
  assert.deepEqual(ret.keep.find((k) => k.set_id === monthly)?.classes, ['MONTHLY']);
  const protectedSets = [monthly, verified.sid, S.n5];
  const trashedBefore = drive.trashLog.length;
  const isTrashedFolder = (sid) => [...drive.items.values()].some((i) => i.parent === root() && i.name === sid
    && i.kind === 'folder' && i.trashed);
  // K3's set history and Drive agree: a pruned set's folder is in the trash, a set K3 did not authorize is in Drive; an
  // authorized set not yet recorded is pending (in Drive after a Drive fault, in the trash after a lost report) and is
  // listed for the next night
  async function auditMatchesDrive() {
    const rows = await q('SELECT set_id::text AS s, prune_authorized_at IS NOT NULL AS a, pruned_at IS NOT NULL AS p '
      + 'FROM tfai_bk.backup_set WHERE set_id = ANY($1::uuid[])', [[...week, verified.sid, S.n5]]);
    for (const x of rows) {
      if (x.p || !x.a) {
        assert.equal(isTrashedFolder(x.s), x.p, `set ${x.s}: pruned in K3 = folder in the Drive trash`);
        assert.equal(!!folder(x.s), !x.p, `set ${x.s}: not authorized = folder in Drive`);
      }
      const log = (await q("SELECT outcome FROM tfai_bk.backup_run WHERE set_id = $1 AND outcome IN "
        + "('PRUNE_AUTHORIZED', 'PRUNED') ORDER BY run_no", [x.s])).map((o) => o.outcome);
      assert.deepEqual(log, x.p ? ['PRUNE_AUTHORIZED', 'PRUNED'] : x.a ? ['PRUNE_AUTHORIZED'] : []);
    }
    return Object.fromEntries(rows.map((x) => [x.s, x.p ? 'PRUNED' : x.a ? 'AUTHORIZED' : 'KEPT']));
  }

  // night 1: Drive refuses to trash one folder; the trash report of another is lost before it reaches K3
  drive.trashFault = (id, name) => name === faulty;
  let prunes = 0;
  hooks.fault = (tool, phase) => {
    if (tool === 'agent_backup_prune' && phase === 'before' && ++prunes === 5) {  // faulty: 1; plain: 2, 3; lost: 4, 5
      hooks.fault = null;
      throw new Error('Address unavailable: tfai.test (simulated)');
    }
  };
  const n1 = run();
  drive.trashFault = null;
  assert.match(n1.error?.message ?? '', /Address unavailable/);
  assert.equal(last().outcome, 'FAILED');
  assert.deepEqual(await auditMatchesDrive(),
    { [faulty]: 'AUTHORIZED', [plain]: 'PRUNED', [lost]: 'AUTHORIZED', [monthly]: 'KEPT', [verified.sid]: 'KEPT', [S.n5]: 'KEPT' });
  assert.ok(folder(faulty), 'the folder Drive refused to trash is still in Drive');
  assert.ok(isTrashedFolder(lost), 'the folder whose report was lost is in the Drive trash');
  const [{ r: mid }] = await q('SELECT tfai_bk.retention() AS r');
  assert.deepEqual(mid.prune.map((p) => [p.set_id, p.authorized]),
    [[faulty, true], [lost, true], [missing.sid, false], [mismatch.sid, false]]);
  const [{ s: st1 }] = await q("SELECT jsonb_agg(set_id::text ORDER BY created_at) AS s FROM tfai_bk.backup_set "
    + 'WHERE prune_authorized_at IS NOT NULL AND pruned_at IS NULL');
  assert.deepEqual(st1, [faulty, lost]);

  // night 2: the folder still in Drive is trashed and reported; the one already in the trash is only reported
  const n2 = run();
  assert.equal(n2.code, 'E-K4-ALERT');
  assert.deepEqual(last().pruned, [faulty, lost]);
  assert.deepEqual(last().alerts.map((a) => [a.code, a.set_id]),
    [['E-K4-PRUNE-NOT-FOUND', missing.sid], ['E-K4-PRUNE-MISMATCH', mismatch.sid]]);
  assert.deepEqual(await auditMatchesDrive(),
    { [faulty]: 'PRUNED', [plain]: 'PRUNED', [lost]: 'PRUNED', [monthly]: 'KEPT', [verified.sid]: 'KEPT', [S.n5]: 'KEPT' });
  // each folder went to the trash once; the protected sets were never touched
  assert.deepEqual(drive.trashLog.slice(trashedBefore).map((t) => [t.kind, t.name, t.trashed]),
    [['folder', plain, true], ['folder', lost, true], ['folder', faulty, true]]);
  for (const s of protectedSets) assert.ok(folder(s), `protected set ${s} is in Drive`);
  // the third night finds nothing more to do for these sets
  const n3 = run();
  assert.equal(n3.code, 'E-K4-ALERT');
  assert.deepEqual(last().pruned, []);
  assert.equal(drive.trashLog.length, trashedBefore + 3);
  if (FX.out) {
    writeFileSync(FX.out, JSON.stringify({ pruned: [...S.pruned, plain, faulty, lost], alerts: last().alerts }));
  }
});

// last: a refusal is audited, and an audit event is a business write that would end the run of unchanged nights
test('a revoked or unknown agent is refused by K3 and changes nothing in Drive', () => {
  const before = JSON.stringify([...drive.items.values()]);
  props.setProperty('TFAI_AGENT_CODE', FX.revoked_code);
  let r = run();
  assert.equal(r.code, 'E-AGENT-REVOKED');
  assert.equal(last().code, 'E-AGENT-REVOKED');
  props.setProperty('TFAI_AGENT_CODE', `TFAI-AGENT-1.${randomUUID()}.${randomBytes(32).toString('base64url')}`);
  r = run();
  assert.equal(r.code, 'E-AGENT-UNKNOWN');
  props.setProperty('TFAI_AGENT_CODE', FX.code);
  assert.equal(JSON.stringify([...drive.items.values()]), before);
});
