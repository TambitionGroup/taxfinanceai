// WP-12: K4, the desk module of the Apps Script agent (agent/k4/desk.js, loaded with backup.js and intake.js as one
// Apps Script project; FU-36 to FU-39; TFAI-DEC-R1B-002). The script runs unchanged in a Node vm with stand-ins for the
// Apps Script services, the Owner's Drive and its Google Docs (k4_stubs.mjs); its calls reach the real Worker and the
// real K3 of an isolated synthetic instance (tests/test_wp12_k4.py). Requests for folders, reports and log lines are
// made with the user tools as the runtime calls them. Synthetic data only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { sealer } from '../src/sin.js';
import { ContentService, FakeClock, FakeDocs, FakeDrive, K2Bridge, Utilities, loadScript, lockService, printed, properties,
  readZip, scriptApp, urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4D_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const FILES = ['backup.js', 'intake.js', 'desk.js'].map((f) => fileURLToPath(new URL(`../../agent/k4/${f}`, import.meta.url)));
const DIGEST = createHash('sha256').update(readFileSync(FILES[1])).digest('hex');
const sha256 = (b) => createHash('sha256').update(b).digest('hex');

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN, sin_key: 'ab'.repeat(32) });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.super_dsn, max: 1 });
after(() => db.end());
const app = new pg.Pool({ connectionString: FX.app_dsn, max: 1 });
after(() => app.end());
const q = async (text, params) => (await db.query(text, params)).rows;
async function owner(co, tool, input = {}) {
  const [r] = (await app.query('SELECT tfai_api_call($1, $2::jsonb, $3::jsonb) AS r',
    [tool, JSON.stringify(FX[co].cred), JSON.stringify({ company_id: FX[co].cid, ...input })])).rows;
  assert.equal(r.r.ok, true, JSON.stringify(r.r));
  return r.r;
}

// ------------------------------------------------------------------------------------------ the Owner's Drive
const drive = new FakeDrive();
const docs = new FakeDocs();
drive.docs = docs;
const MAIN = drive.mkdir(drive.root, 'TaxFinanceAI', { id: 'synthMain00001' });
const HOME = { a: drive.mkdir(MAIN, 'CO-A Synthetic', { id: 'synthHomeA0001' }), b: drive.mkdir(MAIN, 'CO-B Synthetic', { id: 'synthHomeB0001' }) };
const ROOTS = {};
for (const co of ['a', 'b']) {
  ROOTS[co] = { INBOX: drive.mkdir(HOME[co], '20-Inbox', { id: `synthInbox${co}01` }), PROCESSED: drive.mkdir(HOME[co], '30-Processed', { id: `synthDone${co}001` }) };
}
const REPORTS_A = drive.mkdir(HOME.a, '50-Corp-Reports', { id: 'synthReportsA1' });  // the Owner made this one already

const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code, TFAI_IN_RELEASE_DIGEST: DIGEST });
const { ScriptApp, triggers } = scriptApp();
const hooks = { fault: null, onCall: null };
const { UrlFetchApp, calls } = urlFetchApp(bridge, { onCall: (tool) => hooks.onCall?.(tool), fault: (tool, phase) => hooks.fault?.(tool, phase),
  google: drive.exportHandler('synthetic-oauth-token') });
const { DriveApp, Drive } = drive.services();
const { DocumentApp } = docs.services();
const logs = [];
const k4 = loadScript(FILES, { DriveApp, Drive, DocumentApp, Utilities, UrlFetchApp, ScriptApp, ContentService, LockService: lockService().LockService,
  PropertiesService: { getScriptProperties: () => props }, console: { log: (s) => logs.push(String(s)) }, Date: clock.dateClass(), encodeURIComponent });

const plain = (x) => (x === undefined ? x : JSON.parse(JSON.stringify(x)));
function run(fn = 'tfaiIntakeProcessNow') {
  clock.offset = 0;
  return plain(k4[fn]());
}
// loses the answer (or the call) of the next desk acknowledgement of one kind
function lose(kind, phase) {
  hooks.fault = (tool, at) => {
    if (tool !== 'agent_desk_ack' || at !== phase || !(kind in JSON.parse(calls.at(-1).body))) return;
    hooks.fault = null;
    throw new Error('connection reset (simulated)');
  };
}
const later = () => q("UPDATE tfai_output SET tried_at = tried_at - interval '11 minutes' WHERE tried_at IS NOT NULL");
const laterFolders = () => q("UPDATE tfai_drive_folder SET tried_at = tried_at - interval '11 minutes'");
const at = (...names) => drive.path('TaxFinanceAI', ...names);
const LOG = `Event Log ${new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Toronto', year: 'numeric' }).format(new Date())}`;
const logDoc = () => docs.paragraphs(at('60-Daily-Logs', LOG)).filter((l) => l);
const keys = (lines) => lines.map((l) => l.split(' | ')[0]);
const files = () => [...drive.items.values()].filter((i) => i.kind === 'file' && !i.native);
const report = async (co) => owner(co, 'output_request', { report: 'MISSING_DOCUMENTS', fiscal_year: 2026 });
const outputs = async () => q('SELECT version_no AS v, state, code, files, totals FROM tfai_output WHERE company_id = $1 ORDER BY version_no', [FX.a.cid]);
async function change() {  // something the report shows changes: here the name of the company
  await q("SET session_replication_role = replica");
  await q("UPDATE tfai_company SET legal_name = legal_name || ' & <Sons>' WHERE id = $1", [FX.a.cid]);
  await q("SET session_replication_role = origin");
}

// ------------------------------------------------------------------------------------------ folders
test('before the company folders are registered nothing is made', () => {
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.blocked, r.desk.codes], ['IDLE', 'E-OUTPUT-NO-FOLDERS', []]);
  assert.deepEqual(drive.list(MAIN), ['CO-A Synthetic', 'CO-B Synthetic']);
});

test('a run makes the missing folders where they belong and uses the one that is there', async () => {
  for (const co of ['a', 'b']) for (const root of ['INBOX', 'PROCESSED']) await owner(co, 'drive_root_request', { root, folder_id: ROOTS[co][root] });
  const r = run();
  assert.deepEqual([r.outcome, r.desk.outcome, r.desk.codes], ['DONE', 'DONE', []]);
  assert.deepEqual(drive.list(MAIN), ['10-Governance', '60-Daily-Logs', 'CO-A Synthetic', 'CO-B Synthetic']);
  for (const co of ['a', 'b']) {
    assert.deepEqual(drive.list(HOME[co]), ['20-Inbox', '30-Processed', '40-CPA-Worksheets', '50-Corp-Reports', '70-Employee-Private', '90-Archive']);
    for (const f of ['40-CPA-Worksheets', '50-Corp-Reports', '90-Archive']) assert.deepEqual(drive.list(at(co === 'a' ? 'CO-A Synthetic' : 'CO-B Synthetic', f)), ['2026']);
  }
  assert.equal(at('CO-A Synthetic', '50-Corp-Reports'), REPORTS_A);
  assert.deepEqual([drive.list(ROOTS.a.INBOX), drive.list(ROOTS.a.PROCESSED)], [[], []]);
  const again = run();
  assert.deepEqual([again.desk.outcome, again.desk.folders], ['IDLE', 0]);
});

// ------------------------------------------------------------------------------------------ documents
test('every waiting line is in its document once, in order, also after a lost answer', async () => {
  const first = logDoc();
  assert.ok(first.length > 3 && first.every((l) => /^L-[0-9]+ \| [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \| /.test(l)), first.join('\n'));
  await owner('a', 'requirement_add', { words: 'Print the bank name first.', understanding: 'Bank reports start with the name of the bank.', effect: 'AT_ONCE' });
  await owner('a', 'log_add', { kind: 'REMINDER', text: 'Ask for the lease.' });
  lose('notes', 'after');
  const r = run();
  assert.deepEqual([r.outcome, r.desk.outcome], ['IDLE', 'FAILED']);  // the intake run itself is not a failure
  assert.equal((await q('SELECT count(*)::int AS n FROM tfai_requirement WHERE written_at IS NULL'))[0].n, 0, 'the answer was lost, not the record');
  lose('notes', 'before');  // now the record is lost as well: the lines are there and are not added again
  assert.equal(run().desk.outcome, 'FAILED');
  assert.ok((await q('SELECT count(*)::int AS n FROM tfai_event_log WHERE written_at IS NULL'))[0].n > 0);
  assert.equal(run().desk.outcome, 'DONE');
  const lines = logDoc();
  assert.equal(new Set(keys(lines)).size, lines.length);
  assert.deepEqual(keys(lines), [...keys(lines)].sort((x, y) => Number(x.slice(2)) - Number(y.slice(2))));
  assert.equal(lines.filter((l) => l.endsWith(' | REMINDER | Ask for the lease.')).length, 1);
  assert.deepEqual(docs.paragraphs(at('10-Governance', 'Temporary Requirements')).filter((l) => l).map((l) => l.split(' | ').slice(2)),
    [['CO-A Synthetic', 'AT_ONCE', 'ACTIVE', 'Said: Print the bank name first.', 'Understood: Bank reports start with the name of the bank.']]);
  assert.deepEqual(await q('SELECT count(*)::int AS n FROM tfai_event_log WHERE written_at IS NULL'), [{ n: 0 }]);
});

test('a document the Owner put into the trash is made again; the lines written before are not written again', async () => {
  const old = at('60-Daily-Logs', LOG);
  drive.items.get(old).trashed = true;
  await owner('a', 'log_add', { kind: 'EVENT', text: 'After the document was removed.' });
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.codes], ['DONE', ['E-DESK-GONE']]);
  assert.notEqual(at('60-Daily-Logs', LOG), old);
  assert.equal(logDoc().length, 1);
});

// ------------------------------------------------------------------------------------------ reports
test('a report is one XLSX and one PDF of the ordered content, with its totals and its trace', async () => {
  await report('a');
  const r = run();
  assert.deepEqual([r.desk.files, r.desk.codes], [2, []]);
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2026');
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2026 v1.pdf', '17 Missing documents 2026 v1.xlsx']);
  const [o] = await outputs();
  assert.equal(o.state, 'WRITTEN');
  for (const f of o.files) {
    const bytes = drive.read(dir, f.name);
    assert.deepEqual([f.sha256, f.size_bytes, f.folder_id], [sha256(bytes), bytes.length, dir]);
  }
  const x = drive.read(dir, '17 Missing documents 2026 v1.xlsx');
  if (FX.xlsx) writeFileSync(FX.xlsx, x);
  const part = Object.fromEntries(readZip(x).map((p) => [p.name, p.bytes.toString('utf8')]));
  assert.deepEqual([...part['xl/workbook.xml'].matchAll(/<sheet name="([^"]+)"/g)].map((m) => m[1]), ['Missing', 'Summary', 'All expected', 'Trace']);
  assert.match(part['xl/worksheets/sheet4.xml'], /settings version 1/);
  for (const t of o.totals) {
    const sheet = part[`xl/worksheets/sheet${t.sheet + 1}.xml`];
    assert.match(sheet, new RegExp(`<f>SUM\\([^)]+\\)</f><v>${t.total}</v>`));
  }
  const html = printed.at(-1);
  assert.ok(html.includes('<h1>Missing documents</h1>') && html.includes('<h2>Trace</h2>') && html.includes('17 Missing documents 2026 v1'));
  assert.equal(run().desk.files, 0, 'written once');
});

test('a new version: the earlier files move to 90-Archive, and text of a company never becomes markup', async () => {
  await change();
  await report('a');
  run();
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2026');
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2026 v2.pdf', '17 Missing documents 2026 v2.xlsx']);
  assert.deepEqual(drive.list(at('CO-A Synthetic', '90-Archive', '2026')), ['17 Missing documents 2026 v1.pdf', '17 Missing documents 2026 v1.xlsx']);
  assert.equal(drive.moves.length, 2);
  assert.deepEqual((await outputs()).map((o) => [o.v, o.state]), [[1, 'SUPERSEDED'], [2, 'WRITTEN']]);
  const x = readZip(drive.read(dir, '17 Missing documents 2026 v2.xlsx')).find((p) => p.name === 'xl/worksheets/sheet1.xml').bytes.toString('utf8');
  assert.ok(x.includes('&amp; &lt;Sons&gt;') && !x.includes('<Sons>'));
  assert.ok(printed.at(-1).includes('&amp; &lt;Sons&gt;') && !printed.at(-1).includes('<Sons>'));
});

test('a file the Owner changed or removed stays as it is when the next version is written', async () => {
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2026');
  drive.edit(drive.path('TaxFinanceAI', 'CO-A Synthetic', '50-Corp-Reports', '2026', '17 Missing documents 2026 v2.xlsx'), 'notes of the Owner');
  drive.items.get(drive.path('TaxFinanceAI', 'CO-A Synthetic', '50-Corp-Reports', '2026', '17 Missing documents 2026 v2.pdf')).trashed = true;
  await change();
  await report('a');
  run();
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2026 v2.xlsx', '17 Missing documents 2026 v3.pdf', '17 Missing documents 2026 v3.xlsx']);
  assert.equal(drive.read(dir, '17 Missing documents 2026 v2.xlsx').toString(), 'notes of the Owner');
  assert.deepEqual((await outputs())[1].files.map((f) => f.archived), ['GONE', 'CHANGED']);
  assert.equal(drive.moves.length, 2);
});

test('a run that ends before its answer arrives writes no second pair of files', async () => {
  await change();
  await report('a');
  const before = files().length;
  lose('output', 'before');
  assert.equal(run().desk.outcome, 'FAILED');
  assert.equal(files().length, before + 2);
  assert.equal(run().desk.files, 0, 'not at once again');
  await later();
  assert.equal(run().desk.files, 2);
  assert.equal(files().length, before + 2);
  assert.deepEqual((await outputs()).map((o) => o.state), ['SUPERSEDED', 'SUPERSEDED', 'SUPERSEDED', 'WRITTEN']);
});

test('an order that is not the one K3 has on record is not written', async () => {
  await change();
  await report('a');
  const before = files().length;
  const ctx = k4.inContext_('TEST');
  const next = () => k4.inCall_(ctx, 'agent_desk_next', {}, '-').output;
  const deed = (o) => { const out = { files: 0, codes: [] }; k4.dkOutput_(ctx, o, out); return plain(out); };
  assert.deepEqual(deed({ ...plain(next()), spec: '{}' }), { files: 0, codes: ['E-OUTPUT-SPEC'] });
  await later();
  const o = plain(next());
  assert.deepEqual(deed({ ...o, totals: o.totals.map((t) => ({ ...t, total: t.total + 1 })) }), { files: 0, codes: ['E-OUTPUT-TOTALS'] });
  assert.equal(files().length, before);
  assert.deepEqual((await outputs()).at(-1).code, 'E-OUTPUT-TOTALS');
  await later();
  assert.equal(run().desk.files, 2);
  // a line that differs from its hash is not written either
  const n = logDoc().length;
  const out = { lines: 0, codes: [] };
  k4.dkNotes_(ctx, { path: `60-Daily-Logs/${LOG}`, name: LOG, parent_id: at('60-Daily-Logs'), doc_id: at('60-Daily-Logs', LOG),
    entries: [{ key: 'L-1', line: 'L-1 | another text', sha256: '0'.repeat(64) }] }, out);
  assert.deepEqual([plain(out), logDoc().length], [{ lines: 0, codes: ['E-DESK-HASH'] }, n]);
  await laterFolders();
  assert.equal(run().desk.outcome, 'DONE');
});

test('a year folder in the trash is made again and the report follows in the same run', async () => {
  drive.items.get(at('CO-A Synthetic', '50-Corp-Reports', '2026')).trashed = true;
  await change();
  await report('a');
  const r = run();
  assert.deepEqual([r.desk.files, r.desk.codes], [2, ['E-DESK-GONE']]);
  assert.deepEqual(drive.list(at('CO-A Synthetic', '50-Corp-Reports', '2026')), ['17 Missing documents 2026 v6.pdf', '17 Missing documents 2026 v6.xlsx']);
  assert.deepEqual((await outputs())[4].files.map((f) => f.archived), ['GONE', 'GONE']);
});

// ------------------------------------------------------------------------------------------ faults
test('two folders of one name: neither is used, the fault is in the log, the rest goes on', async () => {
  const twin = drive.mkdir(HOME.b, '90-Archive');
  await q("DELETE FROM tfai_drive_folder WHERE company_id = $1 AND path = '90-Archive'", [FX.b.cid]);
  await report('b');
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.files, r.desk.codes], ['DONE', 2, ['E-DESK-DOUBLE']]);  // 90-Archive/2026 is known already
  assert.ok(logDoc().some((l) => l.includes(' | CO-B Synthetic | FAULT | Folder or document not usable: 90-Archive, E-DESK-DOUBLE.')));
  drive.items.get(twin).trashed = true;
  await laterFolders();
  assert.deepEqual(run().desk.codes, []);
  assert.deepEqual(await q("SELECT state FROM tfai_event_log WHERE code = 'E-DESK-DOUBLE'"), [{ state: 'CLOSED' }]);
});

test('a Drive fault ends one order and no run', async () => {
  await change();
  await report('a');
  const create = Drive.Files.create;
  Drive.Files.create = () => { throw new Error('Service error: Drive (simulated)'); };
  const r = run();
  Drive.Files.create = create;
  assert.deepEqual([r.outcome, r.desk.codes, r.desk.files], ['IDLE', ['E-DESK-DRIVE'], 0]);
  assert.deepEqual((await outputs()).at(-1).state, 'REQUESTED');
  await later();
  assert.equal(run().desk.files, 2);
});

test('a run out of time leaves the desk to a follow-up run', async () => {
  await owner('a', 'log_add', { kind: 'EVENT', text: 'For the follow-up.' });
  clock.offset = 0;
  hooks.onCall = (tool) => { if (tool === 'agent_roots') clock.offset = 240000; };
  const r = plain(k4.tfaiIntakeProcessNow());
  hooks.onCall = null;
  assert.deepEqual([r.outcome, r.desk.outcome, r.follow_up], ['PARTIAL', 'LATER', true]);
  assert.deepEqual(triggers.map((t) => t.handler), ['tfaiIntakeRun']);
  assert.equal(run('tfaiIntakeRun').desk.outcome, 'DONE');
  assert.ok(logDoc().some((l) => l.endsWith('For the follow-up.')));
});

test('the nightly run brings along what no wake-up has written', async () => {
  await owner('a', 'log_add', { kind: 'EVENT', text: 'Seen by the night only.' });
  run('tfaiBackupSetup');
  const r = run('tfaiBackupNight');
  assert.deepEqual([r.desk.outcome, r.alerts], ['DONE', []]);
  assert.ok(logDoc().some((l) => l.endsWith('Seen by the night only.')));
  // a fault of the desk is an alert of the night, which itself is done and recorded
  await owner('a', 'log_add', { kind: 'EVENT', text: 'One more.' });
  lose('notes', 'before');
  assert.throws(() => run('tfaiBackupNight'), /E-K4-DESK/);
  assert.equal(JSON.parse(props.getProperty('TFAI_BK_LAST')).desk.outcome, 'FAILED');
  assert.equal(run().desk.outcome, 'DONE');
});

test('WP-14: an employee number is in the file in the private folder and nowhere else; one that does not come stops the file', async () => {
  const SIN = '046 454 286';  // fictitious: numbers that start with 0 are never issued
  const web = async (tool, input) => {
    const { r } = (await app.query('SELECT tfai_web_call($1::jsonb, $2, $3, $4::jsonb) AS r', [FX.a.web.binding, FX.a.web.token, tool, JSON.stringify({ company_id: FX.a.cid, ...input })])).rows[0];
    assert.equal(r.ok, true, JSON.stringify(r));
    return r;
  };
  const { employee_id: id } = await web('employee_set', { name: 'Synthetic Worker', address: '1 Example Road, Toronto ON', start_date: '2026-01-01', effective_from: '2026-01-01',
    pay_basis: 'HOURLY', rate: '25.00', frequency: 'BIWEEKLY', week_hours: '40', vacation_percent: '4', vacation_method: 'EACH_PERIOD', td1_federal: 'BASIC', td1_ontario: 'BASIC',
    relation: 'NONE', cpp: 'NORMAL', ei: 'INSURABLE', overtime_rule: 'YES', holiday_rule: 'YES', dental_code: '1' });
  const list = () => web('output_request', { report: 'EMPLOYEE_LIST' });
  const dir = at('CO-A Synthetic', '70-Employee-Private');
  // encrypted with another key: the Worker cannot open it, so the number does not come and no file is made
  await web('employee_sin_set', { employee_id: id, ...(await sealer({ SIN_KEY: 'cd'.repeat(32) })(FX.a.cid, id, SIN)) });
  await list();
  const no = run();
  assert.deepEqual([no.desk.outcome, no.desk.files, no.desk.codes, drive.list(dir)], ['DONE', 0, ['E-SIN-KEY'], []]);
  await web('employee_sin_set', { employee_id: id, ...(await sealer({ SIN_KEY: 'ab'.repeat(32) })(FX.a.cid, id, SIN)) });
  // the list names the second in which a number was recorded: with another second it is a new version beside the one that waits
  await q("UPDATE tfai_employee SET sin_set_at = sin_set_at + interval '2 seconds'");
  await list();
  await later();
  assert.deepEqual([run().desk.codes, drive.list(dir).length], [[], 2]);
  for (const name of drive.list(dir)) {
    const text = readZip(drive.read(dir, name)).map((p) => p.bytes.toString('utf8')).join('');
    assert.ok(name.endsWith('.xlsx') && text.includes(SIN) && !text.includes('{{SIN'));
  }
  const db1 = await q("SELECT o.spec::text AS s, o.files::text AS f FROM tfai_output o WHERE o.report = 'EMPLOYEE_LIST'");
  const said = [...calls.map((c) => String(c.body)), ...logs, ...logDoc(), JSON.stringify(props.all?.() ?? {}), JSON.stringify(db1)].join('\n');
  assert.ok(db1.length && said.includes('{{SIN:') && !/046.?454.?286/.test(said));
});

test('WP-16: a CSV is one table that no spreadsheet program runs as a formula', () => {
  const col = (title, type) => ({ title, type });
  const c = [col('Day', 'DATE'), col('Text', 'TEXT'), col('Debit', 'MONEY')];
  const csv = Buffer.from(k4.dkCsv_({ sheets: [{ name: 'Rows', columns: c, rows: [['2026-01-02', '=HYPERLINK("x")', -105], ['2026-01-03', 'a, b', null]] },
    { name: 'Rows 2', columns: c, rows: [['2026-01-04', '-12.50', 123456]] }, { name: 'Notes', columns: [col('Note', 'TEXT')], rows: [['not in the table']] }] }).map((b) => b & 255)).toString('utf8');
  assert.equal(csv, '\uFEFFDay,Text,Debit\r\n2026-01-02,"\'=HYPERLINK(""x"")",-1.05\r\n2026-01-03,"a, b",\r\n2026-01-04,-12.50,1234.56\r\n');
});

test('WP-16: the CPA package: its papers, its index, then ZIP files with every member byte for byte', async () => {
  const pack = async () => (await q("SELECT stage, code, papers, index_id, zips FROM tfai_cpa_package WHERE company_id = $1 ORDER BY requested_at DESC LIMIT 1", [FX.a.cid]))[0];
  await owner('a', 'cpa_package', { fiscal_year: 2026 });
  let r;
  for (let n = 0; n < 5 && !['DONE', 'FAILED'].includes((await pack()).stage); n += 1) { r = run(); await later(); }
  assert.deepEqual([(await pack()).stage, r.desk.codes], ['DONE', []]);
  const dir = at('CO-A Synthetic', '40-CPA-Worksheets', '2026');
  const zips = drive.list(dir).filter((n) => n.endsWith('.zip'));
  assert.ok(zips.length >= 1);
  const [z] = await q("SELECT spec, files FROM tfai_output WHERE company_id = $1 AND report = 'CPA_ZIP' AND state = 'WRITTEN' ORDER BY name LIMIT 1", [FX.a.cid]);
  const inside = readZip(drive.read(dir, z.files[0].name));
  assert.deepEqual(inside.map((m) => m.name), [...z.spec.members.map((m) => m.path), 'MANIFEST.csv']);
  z.spec.members.forEach((m, n) => assert.deepEqual([sha256(inside[n].bytes), inside[n].bytes.length], [m.sha256, m.size]));
  assert.deepEqual(inside.at(-1).bytes.toString('utf8').trim().split('\r\n').slice(1), z.spec.members.map((m) => [m.path, m.size, m.sha256].join(',')));
  assert.ok(inside[0].name.startsWith('A Index/') && !inside.some((m) => /70-Employee|Employee list/.test(m.name)));
  // a member that was changed or removed since: nothing is written
  const spec = { members: [{ ...z.spec.members[0] }] };
  assert.throws(() => k4.dkZip_({ members: [{ ...spec.members[0], sha256: '0'.repeat(64) }] }, 'x.zip'), (e) => e.code === 'E-PACKAGE-MEMBER');
  assert.throws(() => k4.dkZip_({ members: [{ ...spec.members[0], file_id: 'synthGone00001' }] }, 'x.zip'), (e) => e.code === 'E-PACKAGE-MEMBER');
});

test('nothing was trashed or removed, and no file name or line reached the script log', () => {
  assert.deepEqual(drive.trashLog.filter((t) => t.trashed && !/^TFAI|^[0-9a-f-]{36}$/.test(t.name)), []);
  assert.ok(logs.length && !logs.some((l) => /Missing documents|Synthetic|the lease/.test(l)));
  writeFileSync(FX.out, JSON.stringify({ lines: logDoc().length, moves: drive.moves.length }));
});
