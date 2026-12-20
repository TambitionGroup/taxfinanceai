// WP-03 increment G: the synthetic fixture set (release/qa/qa_fixtures.py) read by the real agent (agent/k4/intake.js)
// against the real Worker and the real K3 of an isolated synthetic instance (tests/test_wp03_fixtures.py), with the
// Apps Script services and the Owner's Drive stood in by k4_stubs.mjs (a workbook's conversion writes its first
// sheet's CSV as Google does: a numeric cell in its general form). The same files go to the Owner's real-Drive QA run.
//
// Cross-format: one statement as CSV, as XLSX and as PDF. The CSV and the converted XLSX import through the PARSER
// path into the same statement; the PDF's host reading carries the same values, passes the same checks and needs the
// user's confirmation. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { ContentService, FakeClock, FakeDrive, K2Bridge, Utilities, loadScript, lockService, printed, properties,
  scriptApp, urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4X_FIXTURE ?? '{}');
const MANIFEST = FX.dir ? JSON.parse(readFileSync(join(FX.dir, 'manifest.json'), 'utf8')) : { files: [], statement: {} };
const ST = MANIFEST.statement;
const ORIGIN = 'https://tfai.test';
const BACKUP = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const INTAKE = fileURLToPath(new URL('../../agent/k4/intake.js', import.meta.url));
const DIGEST = createHash('sha256').update(readFileSync(INTAKE)).digest('hex');

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.super_dsn, max: 1 });  // reads K3 past forced RLS
after(() => db.end());
const app = new pg.Pool({ connectionString: FX.app_dsn, max: 1 });
after(() => app.end());
const q = async (text, params) => (await db.query(text, params)).rows;

async function call(tool, input) {
  const [r] = (await app.query('SELECT tfai_api_call($1, $2::jsonb, $3::jsonb) AS r',
    [tool, JSON.stringify(FX.cred), JSON.stringify({ company_id: FX.cid, ...input })])).rows;
  return r.r;
}
// the user's own act in the web app (tfai_web_call; R1A2-REV-002: a confirmation is accepted only from there)
async function web(tool, input) {
  const [r] = (await app.query('SELECT tfai_web_call($1::jsonb, $2, $3, $4::jsonb) AS r',
    [FX.web.binding, FX.web.token, tool, JSON.stringify({ company_id: FX.cid, ...input })])).rows;
  assert.equal(r.r.ok, true, JSON.stringify(r.r));
  return r.r;
}
async function owner(tool, input) {
  const r = await call(tool, input);
  assert.equal(r.ok, true, `${tool} ${JSON.stringify(r)}`);
  return r;
}

// ------------------------------------------------------------------------------------------ the Owner's Drive
const drive = new FakeDrive();
const INBOX = drive.mkdir(drive.root, 'QA-A Inbox', { id: 'synthFixInbox01' });
const PROC = drive.mkdir(drive.root, 'QA-A Processed', { id: 'synthFixProc001' });
const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code, TFAI_IN_RELEASE_DIGEST: DIGEST });
const { ScriptApp } = scriptApp();
const locks = lockService();
const { UrlFetchApp, calls } = urlFetchApp(bridge, { google: drive.exportHandler('synthetic-oauth-token') });
const logs = [];
const { DriveApp, Drive } = drive.services();
const k4 = loadScript([BACKUP, INTAKE], { DriveApp, Drive, Utilities, UrlFetchApp, ScriptApp, ContentService,
  LockService: locks.LockService, PropertiesService: { getScriptProperties: () => props },
  console: { log: (s) => logs.push(String(s)) }, Date: clock.dateClass(), encodeURIComponent });

function run() {
  const from = calls.length;
  const res = k4.tfaiIntakeProcessNow();
  return { res: JSON.parse(JSON.stringify(res)), tools: calls.slice(from).map((c) => c.tool) };
}
const F = {};  // fixture name -> Inbox file id
const srcOf = async (name) => (await q("SELECT id, kind, evidence_class, processing_state, text_basis, media_type, "
  + "blob_sha256 AS sha256_hex FROM tfai_source_record "
  + "WHERE inbox_file_id = $1 AND integrity_state = 'VERIFIED' AND evidence_class <> 'DERIVED'", [F[name]]))[0];
const derivedOf = async (parent) => q('SELECT d.method, d.path, d.depth, d.outcome, s.id AS source_id, s.media_type, '
  + 's.kind, s.processing_state, d.file_id FROM tfai_derivation d LEFT JOIN tfai_source_record s ON s.id = d.source_id '
  + 'WHERE d.parent_source_id = $1 ORDER BY d.path', [parent]);
const containerOf = async (sid) => (await q('SELECT family, outcome, code, reason, members, skipped, macro_present '
  + 'FROM tfai_container WHERE source_id = $1', [sid]))[0];
const excOf = async (sid) => (await q("SELECT code, risk FROM tfai_exception WHERE subject_id = $1 AND status <> 'RESOLVED' "
  + 'ORDER BY code', [sid])).map((e) => `${e.code}/${e.risk}`);
const box = (c) => c && [c.outcome, c.code, c.reason, c.members, c.skipped];

// ------------------------------------------------------------------------------------------ intake
test('the fixture set is the release\'s: every file in the manifest, with its SHA-256', () => {
  assert.equal(MANIFEST.files.length, 17);
  for (const f of MANIFEST.files) {
    const data = readFileSync(join(FX.dir, f.name));
    assert.equal(createHash('sha256').update(data).digest('hex'), f.sha256, f.name);
  }
  assert.equal(ST.closing, '1150.00');
});

test('every fixture is put into the Inbox and read to the end in one request', async () => {
  assert.equal(k4.tfaiIntakeSetup().outcome, 'SETUP');
  await owner('drive_root_request', { root: 'INBOX', folder_id: INBOX });
  await owner('drive_root_request', { root: 'PROCESSED', folder_id: PROC });
  assert.deepEqual(run().res.roots.map((r) => r.state), ['REGISTERED', 'REGISTERED']);
  for (const f of MANIFEST.files) {
    F[f.name] = drive.mkfile(INBOX, f.name, readFileSync(join(FX.dir, f.name)), { mimeType: f.media_type });
  }
  await owner('intake_request', {});
  let out = run();
  for (let i = 0; i < 4 && out.res.outcome !== 'IDLE'; i += 1) out = run();  // follow-ups until nothing is left
  assert.equal(out.res.outcome, 'IDLE', JSON.stringify(out.res));
  const [req] = await q('SELECT state, files_seen FROM tfai_intake_request WHERE company_id = $1', [FX.cid]);
  assert.deepEqual([req.state, req.files_seen], ['DONE', 17]);
  // every top-level fixture is a verified source; K3 refused no signed call: the archive three deep is refused by K4
  // before it is read (R1A2-REV-004), and K3 keeps its own nesting bound behind it (FU-25 (1))
  for (const f of MANIFEST.files) assert.ok(await srcOf(f.name), f.name);
  const refusals = await q("SELECT detail FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'");
  assert.deepEqual(refusals.map((r) => r.detail), []);
});

// ------------------------------------------------------------------------------------------ containers and guards
test('ZIP archives: the members of the good one; each guard refuses its archive whole', async () => {
  const a = await srcOf('archive.zip');
  assert.deepEqual(box(await containerOf(a.id)), ['EXPANDED', null, 'SKIPPED', 3, 1]);
  const d = await derivedOf(a.id);
  assert.deepEqual(d.map((x) => [x.path, x.depth, x.outcome, x.media_type]), [
    ['docs/member-a.pdf', 1, 'REGISTERED', 'application/pdf'],
    ['inner.zip', 1, 'REGISTERED', 'application/zip'],
    ['member-b.csv', 1, 'REGISTERED', 'text/csv']]);
  const inner = d.find((x) => x.path === 'inner.zip');
  assert.deepEqual(box(await containerOf(inner.source_id)), ['EXPANDED', null, null, 1, 0]);
  assert.deepEqual((await derivedOf(inner.source_id)).map((x) => [x.path, x.depth]), [['member-c.pdf', 2]]);
  const refused = {};
  for (const n of ['zip-members.zip', 'zip-member-size.zip', 'zip-total-size.zip', 'zip-encrypted.zip', 'zip-method.zip',
    'zip-broken.zip']) {
    const s = await srcOf(n);
    refused[n] = [...box(await containerOf(s.id)), (await derivedOf(s.id)).length];
  }
  assert.deepEqual(refused, {
    'zip-members.zip': ['REFUSED', 'CONTAINER_LIMIT', 'MEMBERS', 0, 0, 0],
    'zip-member-size.zip': ['REFUSED', 'CONTAINER_LIMIT', 'MEMBER_SIZE', 0, 0, 0],
    'zip-total-size.zip': ['REFUSED', 'CONTAINER_LIMIT', 'SIZE', 0, 0, 0],
    'zip-encrypted.zip': ['REFUSED', 'CONTAINER_LIMIT', 'ENCRYPTED', 0, 0, 0],
    'zip-method.zip': ['REFUSED', 'CONTAINER_LIMIT', 'METHOD', 0, 0, 0],
    'zip-broken.zip': ['REFUSED', 'CONTAINER_LIMIT', 'FORMAT', 0, 0, 0] });
  // the nesting bound: two archives deep take members, the third level is refused
  const top = await srcOf('zip-depth.zip');
  const [l2] = await derivedOf(top.id);
  const [l3] = await derivedOf(l2.source_id);
  assert.deepEqual([l2.path, l2.depth, l3.path, l3.depth], ['level2.zip', 1, 'level3.zip', 2]);
  assert.deepEqual(box(await containerOf(l3.source_id)), ['REFUSED', 'CONTAINER_LIMIT', 'DEPTH', 0, 0]);
  assert.equal((await derivedOf(l3.source_id)).length, 0);
});

test('e-mail: text, the HTML printed after it is made inert, the attachments and the forwarded mail', async () => {
  const m = await srcOf('mail.eml');
  assert.deepEqual(box(await containerOf(m.id)), ['EXPANDED', null, null, 5, 0]);
  const d = await derivedOf(m.id);
  assert.deepEqual(d.map((x) => [x.method, x.path.replace(/^[0-9.]+\//, ''), x.media_type]).sort(), [
    ['EML_HTML_PDF', 'body.pdf', 'application/pdf'], ['EML_TEXT', 'body.txt', 'text/plain'],
    ['MIME_DECODE', 'SYN-INV-7.pdf', 'application/pdf'], ['MIME_DECODE', 'forwarded.eml', 'message/rfc822'],
    ['MIME_DECODE', 'payment.csv', 'text/csv']]);
  const fwd = d.find((x) => x.path.endsWith('forwarded.eml'));
  assert.deepEqual((await derivedOf(fwd.source_id)).map((x) => [x.method, x.path.replace(/^[0-9.]+\//, '')]),
    [['EML_TEXT', 'body.txt']]);
  // the attachment's bytes are the fixture's PDF exactly; the HTML Google printed holds no remote or active content
  const att = d.find((x) => x.path.endsWith('SYN-INV-7.pdf'));
  assert.ok(drive.items.get(att.file_id).bytes.toString('latin1').startsWith('%PDF-1.4'));
  const html = printed.find((p) => p.includes('SYN-INV-7'));
  assert.ok(html, 'the HTML part was printed');
  for (const bad of ['example.invalid', '<script', 'onclick', '<img', '<form', '<input', '<style']) {
    assert.ok(!html.includes(bad), bad);
  }
  assert.ok(html.includes('Total: <b>35.25 CAD</b>'));
  // the two broken e-mails are refused whole
  const p = await srcOf('mail-parts.eml');
  const x = await srcOf('mail-malformed.eml');
  assert.deepEqual([box(await containerOf(p.id)), (await derivedOf(p.id)).length], [['REFUSED', 'MIME_LIMIT', 'PARTS', 0, 0], 0]);
  assert.deepEqual([box(await containerOf(x.id)).slice(0, 2), (await derivedOf(x.id)).length], [['REFUSED', 'MIME_MALFORMED'], 0]);
});

test('Word files go to the host path; the macro project of the DOCM is flagged, never run', async () => {
  const docx = await srcOf('letter.docx');
  const docm = await srcOf('letter.docm');
  const c1 = await containerOf(docx.id);
  const c2 = await containerOf(docm.id);
  assert.deepEqual([c1.outcome, c1.code, c1.macro_present, (await excOf(docx.id)).join()], ['HOST_PATH', 'TEXT_ONLY', false, '']);
  assert.deepEqual([c2.outcome, c2.code, c2.macro_present, (await excOf(docm.id)).join()],
    ['HOST_PATH', 'TEXT_ONLY', true, 'MACRO_PRESENT/MEDIUM']);
});

// ------------------------------------------------------------------------------------------ one statement, three forms
const LINES = () => ST.lines.map((l) => [l.date, Math.round(Number(l.amount) * 100)]);
async function imported(sourceId, account) {
  const st = await owner('statement_import', { source_id: sourceId, account_id: account, mapping_id: FX.mapping_id,
    period_start: ST.period_start, period_end: ST.period_end, opening: ST.opening, closing: ST.closing });
  const [s] = await q('SELECT period_start::text AS ps, period_end::text AS pe, opening_minor::int AS o, '
    + 'closing_minor::int AS c, balance_state FROM tfai_statement WHERE id = $1', [st.statement_id]);
  const lines = (await q("SELECT posted_on::text AS d, CASE effect WHEN 'INCREASE' THEN amount_minor ELSE -amount_minor END::int AS a "
    + 'FROM tfai_txn_line WHERE statement_id = $1 ORDER BY line_no', [st.statement_id])).map((r) => [r.d, r.a]);
  const [rec] = await q("SELECT method, state FROM tfai_extraction_record WHERE source_id = $1 AND state <> 'SUPERSEDED'",
    [sourceId]);
  return { statement: s, lines, record: rec, exceptions: await excOf(st.statement_id) };
}

test('the CSV and the converted XLSX import into the same statement through the PARSER path', async () => {
  const csv = await srcOf('statement.csv');
  assert.deepEqual([csv.kind, csv.processing_state], ['STATEMENT_CSV', 'EXTRACTED']);
  const xlsx = await srcOf('statement.xlsx');
  assert.deepEqual(box(await containerOf(xlsx.id)), ['EXPANDED', null, null, 1, 0]);
  const [sheet] = await derivedOf(xlsx.id);
  assert.deepEqual([sheet.method, sheet.path, sheet.kind, sheet.processing_state],
    ['DRIVE_CONVERT_CSV', 'sheet-1.csv', 'STATEMENT_CSV', 'EXTRACTED']);
  // Google writes a numeric cell in its general form: 200.00 is 200 in the converted CSV
  assert.match(drive.items.get(sheet.file_id).bytes.toString(), /^date,description,amount,ref\r\n2026-03-05,Synthetic customer deposit,200,SYN-R1\r\n/);
  const two = await srcOf('statement-2sheets.xlsx');
  assert.deepEqual(box(await containerOf(two.id)).slice(0, 2), ['HOST_PATH', 'MULTI_SHEET']);
  const a = await imported(csv.id, FX.accounts.csv);
  const b = await imported(sheet.source_id, FX.accounts.xlsx);
  const want = { ps: ST.period_start, pe: ST.period_end, o: 100000, c: 115000, balance_state: 'BALANCED' };
  assert.deepEqual([a.statement, b.statement], [want, want]);
  assert.deepEqual([a.lines, b.lines], [LINES(), LINES()]);
  assert.deepEqual([a.record, b.record], [{ method: 'PARSER', state: 'ACTIVE' }, { method: 'PARSER', state: 'ACTIVE' }]);
  assert.deepEqual([a.exceptions, b.exceptions], [[], []]);
  F.csvSource = csv.id;
});

test('the PDF\'s host reading carries the same values, passes the same checks and waits for the user', async () => {
  const pdf = await srcOf('statement.pdf');
  assert.equal(pdf.kind, 'DOCUMENT');
  const [copy] = await q('SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = $1 ORDER BY binding_no DESC LIMIT 1',
    [pdf.id]);
  const v = (key, value, line) => ({ key, value, locator: { page: 1, line }, confidence: 0.96 });
  const values = [v('period_start', ST.period_start, 3), v('period_end', ST.period_end, 3),
    v('opening_balance', ST.opening, 4), v('closing_balance', ST.closing, 11)];
  ST.lines.forEach((l, i) => values.push(v(`line.${i + 1}.date`, l.date, 7 + i), v(`line.${i + 1}.amount`, l.amount, 7 + i)));
  const rec = await owner('extraction_submit', { source_id: pdf.id, copy_file_id: copy.copy_file_id, host: 'claude',
    model: 'synthetic-model-1', observed_sha256: pdf.sha256_hex, account_last4: '4321',
    classification: { kind: 'BANK_STATEMENT', evidence: ['synthetic header'] }, values });
  // the statement checks pass on the host's values: no BALANCE_MISMATCH, no CONTINUITY_GAP
  assert.deepEqual((await excOf(rec.record_id)).filter((e) => /BALANCE|CONTINUITY/.test(e)), []);
  const [got] = (await owner('extraction_get', { record_id: rec.record_id })).records;
  assert.equal(got.review, 'NEEDS_CONFIRMATION');
  const pending = got.values.filter((x) => x.present && !x.usable);
  assert.equal(pending.length, values.length, 'every value of a host reading waits for the user');
  // the same figures as the PARSER record of the CSV
  const [parsed] = (await owner('extraction_get', { source_id: F.csvSource })).records;
  const amounts = (r) => r.values.filter((x) => /^line\.\d+\.amount$/.test(x.key)).map((x) => Number(x.value)).sort();
  assert.deepEqual(amounts(got), amounts(parsed));
  assert.deepEqual(amounts(got), ST.lines.map((l) => Number(l.amount)).sort());
  // the user confirms the values; they become usable
  const decisions = pending.map((x) => ({ value_id: x.value_id, decision: 'CONFIRM', value_sha256: x.value_sha256 }));
  await web('extraction_confirm', { record_id: rec.record_id, decisions });
  const [done] = (await owner('extraction_get', { record_id: rec.record_id })).records;
  assert.equal(done.review, 'COMPLETE');
  assert.ok(done.values.filter((x) => x.present).every((x) => x.usable));
});

test('summary: nothing deleted; derived files only in the Processed root; no fixture name in the agent\'s log', async () => {
  assert.deepEqual(drive.trashLog, []);
  assert.ok([...drive.items.values()].filter((i) => i.appProperties?.tfai_dsrc || i.appProperties?.tfai_conv)
    .every((i) => i.parent === PROC));
  for (const f of MANIFEST.files) assert.ok(!logs.join('\n').includes(f.name), f.name);
  writeFileSync(FX.out, JSON.stringify({
    derived: (await q('SELECT count(*)::int AS n FROM tfai_derivation'))[0].n,
    containers: (await q('SELECT outcome, count(*)::int AS n FROM tfai_container GROUP BY outcome ORDER BY outcome')),
    statements: (await q('SELECT count(*)::int AS n FROM tfai_statement'))[0].n }));
});
