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
import { sealText } from '../src/seal.js';
import { sealer } from '../src/sin.js';
import { ContentService, FakeClock, FakeDocs, FakeDrive, FakeGmail, K2Bridge, Utilities, loadScript, lockService, printed, properties,
  readZip, scriptApp, urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4D_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const FILES = ['backup.js', 'intake.js', 'desk.js'].map((f) => fileURLToPath(new URL(`../../agent/k4/${f}`, import.meta.url)));
const DIGEST = createHash('sha256').update(readFileSync(FILES[1])).digest('hex');
const sha256 = (b) => createHash('sha256').update(b).digest('hex');

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN, sin_key: 'ab'.repeat(32), store_key: 'cd'.repeat(32) });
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
const mails = [];
const MailApp = { getRemainingDailyQuota: () => 100 - mails.length, sendEmail: (m) => { mails.push(plain(m)); } };
const gmail = new FakeGmail();
const k4 = loadScript(FILES, { Gmail: gmail.service(), MailApp, DriveApp, Drive, DocumentApp, Utilities, UrlFetchApp, ScriptApp, ContentService, LockService: lockService().LockService,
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
// one document for each company: its name is the year and the company; the lines of all of them, by number
const logNames = (part = '') => drive.list(at('60-Daily-Logs')).filter((n) => n.startsWith(LOG) && n.includes(part));
const logDoc = () => logNames().flatMap((n) => docs.paragraphs(at('60-Daily-Logs', n))).filter((l) => l).sort((x, y) => Number(x.split(' ')[0].slice(2)) - Number(y.split(' ')[0].slice(2)));
// the code of a company: the short name of its settings; it stands in the names of the log document and of the copies
const code = async (co) => (await q('SELECT public.tfai_company_code($1) AS c', [FX[co].cid]))[0].c;
const keys = (lines) => lines.map((l) => l.split(' | ')[0]);
const files = () => [...drive.items.values()].filter((i) => i.kind === 'file' && !i.native);
const report = async (co) => owner(co, 'output_request', { report: 'MISSING_DOCUMENTS', fiscal_year: 2025 });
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
    for (const f of ['40-CPA-Worksheets', '50-Corp-Reports', '90-Archive']) assert.deepEqual(drive.list(at(co === 'a' ? 'CO-A Synthetic' : 'CO-B Synthetic', f)), ['2025']);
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
  const [name, ...more] = logNames(await code('a'));
  assert.deepEqual([more, logNames(await code('b')).length, name], [[], 1, `${LOG} ${await code('a')}`]);
  const old = at('60-Daily-Logs', name), others = logDoc().length - docs.paragraphs(old).filter((l) => l).length;
  drive.items.get(old).trashed = true;
  await owner('a', 'log_add', { kind: 'EVENT', text: 'After the document was removed.' });
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.codes], ['DONE', ['E-DESK-GONE']]);
  assert.notEqual(at('60-Daily-Logs', name), old);
  assert.equal(logDoc().length, others + 1);
});

// ------------------------------------------------------------------------------------------ reports
test('a report is one XLSX and one PDF of the ordered content, with its totals and its trace', async () => {
  await report('a');
  const r = run();
  assert.deepEqual([r.desk.files, r.desk.codes], [2, []]);
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2025');
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2025 v1.pdf', '17 Missing documents 2025 v1.xlsx']);
  const [o] = await outputs();
  assert.equal(o.state, 'WRITTEN');
  for (const f of o.files) {
    const bytes = drive.read(dir, f.name);
    assert.deepEqual([f.sha256, f.size_bytes, f.folder_id], [sha256(bytes), bytes.length, dir]);
  }
  const x = drive.read(dir, '17 Missing documents 2025 v1.xlsx');
  if (FX.xlsx) writeFileSync(FX.xlsx, x);
  const part = Object.fromEntries(readZip(x).map((p) => [p.name, p.bytes.toString('utf8')]));
  assert.deepEqual([...part['xl/workbook.xml'].matchAll(/<sheet name="([^"]+)"/g)].map((m) => m[1]), ['Missing', 'Summary', 'All expected', 'Trace']);
  assert.match(part['xl/worksheets/sheet4.xml'], /settings version 1/);
  for (const t of o.totals) {
    const sheet = part[`xl/worksheets/sheet${t.sheet + 1}.xml`];
    assert.match(sheet, new RegExp(`<f>SUM\\([^)]+\\)</f><v>${t.total}</v>`));
  }
  const html = printed.at(-1);
  assert.ok(html.includes('<h1>Missing documents</h1>') && html.includes('<h2>Trace</h2>') && html.includes('17 Missing documents 2025 v1'));
  assert.equal(run().desk.files, 0, 'written once');
});

test('a new version: the earlier files move to 90-Archive, and text of a company never becomes markup', async () => {
  await change();
  await report('a');
  run();
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2025');
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2025 v2.pdf', '17 Missing documents 2025 v2.xlsx']);
  assert.deepEqual(drive.list(at('CO-A Synthetic', '90-Archive', '2025')), ['17 Missing documents 2025 v1.pdf', '17 Missing documents 2025 v1.xlsx']);
  assert.equal(drive.moves.length, 2);
  assert.deepEqual((await outputs()).map((o) => [o.v, o.state]), [[1, 'SUPERSEDED'], [2, 'WRITTEN']]);
  const x = readZip(drive.read(dir, '17 Missing documents 2025 v2.xlsx')).find((p) => p.name === 'xl/worksheets/sheet1.xml').bytes.toString('utf8');
  assert.ok(x.includes('&amp; &lt;Sons&gt;') && !x.includes('<Sons>'));
  assert.ok(printed.at(-1).includes('&amp; &lt;Sons&gt;') && !printed.at(-1).includes('<Sons>'));
});

test('a file the Owner changed or removed stays as it is when the next version is written', async () => {
  const dir = at('CO-A Synthetic', '50-Corp-Reports', '2025');
  drive.edit(drive.path('TaxFinanceAI', 'CO-A Synthetic', '50-Corp-Reports', '2025', '17 Missing documents 2025 v2.xlsx'), 'notes of the Owner');
  drive.items.get(drive.path('TaxFinanceAI', 'CO-A Synthetic', '50-Corp-Reports', '2025', '17 Missing documents 2025 v2.pdf')).trashed = true;
  await change();
  await report('a');
  run();
  assert.deepEqual(drive.list(dir), ['17 Missing documents 2025 v2.xlsx', '17 Missing documents 2025 v3.pdf', '17 Missing documents 2025 v3.xlsx']);
  assert.equal(drive.read(dir, '17 Missing documents 2025 v2.xlsx').toString(), 'notes of the Owner');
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
  const [name] = logNames();
  k4.dkNotes_(ctx, { path: `60-Daily-Logs/${name}`, name, parent_id: at('60-Daily-Logs'), doc_id: at('60-Daily-Logs', name),
    entries: [{ key: 'L-1', line: 'L-1 | another text', sha256: '0'.repeat(64) }] }, out);
  assert.deepEqual([plain(out), logDoc().length], [{ lines: 0, codes: ['E-DESK-HASH'] }, n]);
  await laterFolders();
  assert.equal(run().desk.outcome, 'DONE');
});

test('a year folder in the trash is made again and the report follows in the same run', async () => {
  drive.items.get(at('CO-A Synthetic', '50-Corp-Reports', '2025')).trashed = true;
  await change();
  await report('a');
  const r = run();
  assert.deepEqual([r.desk.files, r.desk.codes], [2, ['E-DESK-GONE']]);
  assert.deepEqual(drive.list(at('CO-A Synthetic', '50-Corp-Reports', '2025')), ['17 Missing documents 2025 v6.pdf', '17 Missing documents 2025 v6.xlsx']);
  assert.deepEqual((await outputs())[4].files.map((f) => f.archived), ['GONE', 'GONE']);
});

// ------------------------------------------------------------------------------------------ faults
test('two folders of one name: neither is used, the fault is in the log, the rest goes on', async () => {
  const twin = drive.mkdir(HOME.b, '90-Archive');
  await q("DELETE FROM tfai_drive_folder WHERE company_id = $1 AND path = '90-Archive'", [FX.b.cid]);
  await report('b');
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.files, r.desk.codes], ['DONE', 2, ['E-DESK-DOUBLE']]);  // 90-Archive/2025 is known already
  assert.ok(logDoc().some((l) => l.includes(' | CO-B Synthetic | FAULT | Folder or document not usable: 90-Archive, E-DESK-DOUBLE.')));
  drive.items.get(twin).trashed = true;
  await laterFolders();
  assert.deepEqual(run().desk.codes, []);
  assert.deepEqual(await q("SELECT state FROM tfai_event_log WHERE code = 'E-DESK-DOUBLE'"), [{ state: 'CLOSED' }]);
});

test('a folder K3 has on record follows the name of its fiscal year: the same folder with its files, also after a lost answer', async () => {
  const home = ['CO-B Synthetic', '50-Corp-Reports'], id = at(...home, '2025'), there = drive.list(id), files0 = files().length;
  await q("UPDATE tfai_drive_folder SET path = '50-Corp-Reports/2025-2', moved = true WHERE company_id = $1 AND path = '50-Corp-Reports/2025'", [FX.b.cid]);
  const order = plain(k4.inCall_(k4.inContext_('TEST'), 'agent_desk_next', {}, '-'));
  // in a list of its own: the version of the agent before this one does not know it, makes no second folder and goes on with its reports
  assert.deepEqual(order.moves.map((m) => [m.path, m.name, m.folder_id]), [['50-Corp-Reports/2025-2', '2025-2', id]]);
  assert.ok(!order.folders.some((f) => f.folder_id));
  lose('folders', 'before');
  assert.equal(run().desk.outcome, 'FAILED');
  const r = run();
  assert.deepEqual([r.desk.outcome, r.desk.codes], ['DONE', []]);
  assert.deepEqual([at(...home, '2025-2'), drive.list(id), files().length, drive.renames], [id, there, files0, [{ id, from: '2025', to: '2025-2' }]]);
  assert.deepEqual(drive.list(at(...home)), ['2025', '2025-2'], 'the year 2025 of this company gets its own folder again');
  assert.deepEqual(await q("SELECT folder_id, moved FROM tfai_drive_folder WHERE company_id = $1 AND path = '50-Corp-Reports/2025-2'", [FX.b.cid]), [{ folder_id: id, moved: false }]);
  assert.deepEqual([run().desk.outcome, drive.renames.length], ['IDLE', 1]);
});

test('a Drive fault ends one order and no run', async () => {
  await change();
  await report('a');
  const create = Drive.Files.create;
  Drive.Files.create = () => { throw new Error('Service error: Drive (simulated)'); };
  const r = run();
  Drive.Files.create = create;
  assert.deepEqual([r.outcome, r.desk.codes, r.desk.files], ['IDLE', ['E-DESK-DRIVE'], 0]);  // the report; the log document keeps its name
  assert.deepEqual((await outputs()).at(-1).state, 'REQUESTED');
  await later();
  await laterFolders();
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
  await owner('a', 'cpa_package', { fiscal_year: 2025 });
  let r;
  for (let n = 0; n < 5 && !['DONE', 'FAILED'].includes((await pack()).stage); n += 1) { r = run(); await later(); }
  assert.deepEqual([(await pack()).stage, r.desk.codes], ['DONE', []]);
  const dir = at('CO-A Synthetic', '40-CPA-Worksheets', '2025');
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
  assert.throws(() => k4.dkZip_({ members: [{ ...spec.members[0], sha256: '0'.repeat(64) }] }, 'x.zip'), (e) => e.code === 'E-PACKAGE-FILE');
  assert.throws(() => k4.dkZip_({ members: [{ ...spec.members[0], file_id: 'synthGone00001' }] }, 'x.zip'), (e) => e.code === 'E-PACKAGE-FILE');
});

// ------------------------------------------------------------------------------------------ a client (TFAI-DEC-R1C-001)
const CLIENT = 'synthetic.client@gmail.com';
const web = async (tool, input) => {
  const { r } = (await app.query('SELECT tfai_web_call($1::jsonb, $2, $3, $4::jsonb) AS r', [FX.a.web.binding, FX.a.web.token, tool, JSON.stringify({ company_id: FX.a.cid, ...input })])).rows[0];
  assert.equal(r.ok, true, `${tool} ${JSON.stringify(r)}`);
  return r;
};
const retry = async () => {
  for (const t of ['tfai_client_mail', 'tfai_client_share', 'tfai_client_copy']) await q(`UPDATE ${t} SET tried_at = tried_at - interval '11 minutes' WHERE tried_at IS NOT NULL`);
};

test('a file of the Inbox is copied only after the CPA accepted it, under its standard name, and the reports for the client are not read', async () => {
  drive.account = FX.a.email;
  await web('client_set', { gmail: CLIENT, language: 'zh', month_limit: '744' });
  const year = drive.mkdir(ROOTS.a.INBOX, '2026'), bank = drive.mkdir(year, '25-Banking');
  drive.mkdir(year, '29-CRA-Report');
  const one = drive.mkfile(bank, 'May statement.csv', 'Date,Amount\n2026-05-01,1.00\n', { mimeType: 'text/csv' });
  const two = drive.mkfile(bank, 'June statement.csv', 'Date,Amount\n2026-06-01,1.00\n', { mimeType: 'text/csv' });
  drive.mkfile(drive.mkdir(drive.mkdir(ROOTS.a.INBOX, '99-From-CPA'), '2026'), 'From the CPA.pdf', '%PDF-1.7 synthetic', { mimeType: 'application/pdf' });
  const copies = () => drive.list(ROOTS.a.PROCESSED).flatMap((n) => drive.list(drive.path('TaxFinanceAI', 'CO-A Synthetic', '30-Processed', n)));
  await web('intake_request', { entry: 'PROCESS_INBOX' });
  const [r] = run().requests;
  assert.deepEqual([r.listed, r.skipped, r.registered, r.state, copies()], [2, 2, 0, 'DONE', []]);
  const { files, folders } = await web('inbox_list', {});
  assert.deepEqual(folders, ['2026', '2026/25-Banking', '2026/29-CRA-Report'], 'a folder without a file is there too');
  assert.deepEqual(files.map((f) => [f.file_id, f.state]).sort(), [[one, 'WAITING'], [two, 'WAITING']].sort());
  await web('inbox_decide', { decision: 'ACCEPT', files: files.filter((f) => f.file_id === one).map((f) => ({ file_id: f.file_id, revision: f.revision })) });
  await web('intake_request', { entry: 'PROCESS_INBOX' });
  const [s] = run().requests;
  assert.deepEqual([s.listed, s.skipped, s.registered, s.codes], [2, 1, 1, []]);
  assert.deepEqual(copies(), [`${await code('a')}_2026_25-Banking_May statement.csv`]);
  assert.deepEqual(drive.list(bank), ['June statement.csv', 'May statement.csv'], 'the Inbox stays as it is');
});

test('the Processed folder is shared with the client to read, once, and without an e-mail of Drive', async () => {
  const mine = () => drive.permissions.map((p) => [p.folder, p.email, p.role]);
  assert.deepEqual(mine(), [[ROOTS.a.PROCESSED, CLIENT, 'reader']]);
  assert.deepEqual((await q('SELECT state, code FROM tfai_client_share')), [{ state: 'SHARED', code: null }]);
  assert.equal(run().desk.jobs, 0);
  assert.equal((await web('processed_list', {})).share.state, 'SHARED');
});

test('a reminder goes out from the account of the Owner only, once, some minutes after the to-do, in the language of the client', async () => {
  await web('todo_add', { title: 'Send the lease', detail: 'The signed one.' });
  triggers.length = 0;
  const wait = run();
  assert.ok(wait.desk.later > 0 && wait.desk.later <= 600 && wait.desk.jobs === 0, JSON.stringify(wait.desk));
  assert.deepEqual(triggers.map((t) => [t.handler, t.ms]), [['tfaiIntakeRun', wait.desk.later * 1000]]);
  await q('UPDATE tfai_client_mail SET not_before = now()');
  drive.account = 'agent@synthetic.example';
  const other = run();  // another account than the one the Owner signs in with
  assert.deepEqual([other.desk.codes, mails], [['E-MAIL-SENDER'], []]);
  drive.account = FX.a.email.toUpperCase();
  await retry();
  lose('job', 'before');  // the e-mail went out, the answer did not arrive
  assert.equal(run().desk.outcome, 'FAILED');
  await retry();
  assert.equal(run().desk.jobs, 1);
  assert.equal(mails.length, 1);
  assert.equal(mails[0].to, CLIENT);
  assert.match(mails[0].subject, /^TaxFinanceAI：CO-A Synthetic.* 有 [0-9]+ 项待办$/);
  assert.ok(mails[0].body.includes(`${ORIGIN}/app/`) && !/lease|Synthetic lease/.test(mails[0].body));
  assert.deepEqual(await q('SELECT DISTINCT state FROM tfai_client_mail'), [{ state: 'SENT' }]);
  // a wake-up goes before a later run that only waits for a reminder
  triggers.length = 0;
  k4.inLater_(props, 500);
  assert.deepEqual(triggers.map((t) => t.ms), [500000]);
  k4.inLater_(props, 60);
  assert.equal(triggers.length, 1);
  assert.equal(props.getProperty('TFAI_IN_LATER'), '1');
  triggers.length = 0;
});

test('the reports for the client are copied into 99-From-CPA of the Inbox once; a closed access takes the share back', async () => {
  const order = await web('year_files', { fiscal_year: 2025, part: 'REPORTS' });
  assert.ok(order.reports.length);
  const there = () => drive.list(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox', '99-From-CPA', '2025')).filter((n) => n !== 'From the CPA.pdf');
  lose('job', 'before');
  for (let n = 0; n < 6; n += 1) { run(); await later(); await retry(); }
  const names = there();
  assert.ok(names.length && new Set(names).size === names.length, names.join());
  assert.deepEqual(await q('SELECT count(*)::int AS n FROM tfai_client_copy WHERE copied_at IS NULL'), [{ n: 0 }]);
  assert.equal(names.length, (await q('SELECT count(*)::int AS n FROM tfai_client_copy'))[0].n);
  await web('client_set', { active: false });
  await retry();
  run();
  assert.deepEqual([drive.permissions, await q('SELECT state FROM tfai_client_share')], [[], [{ state: 'REMOVED' }]]);
  // Drive made the share, its answer was lost and the access was closed: the share is found by the address and taken back
  await web('client_set', { active: true });
  drive.permissions.push({ id: 'another', folder: ROOTS.a.PROCESSED, email: 'colleague@synthetic.example', role: 'reader' });
  lose('job', 'before');
  run();
  assert.deepEqual([drive.permissions.map((p) => p.email), await q('SELECT state, permission_id FROM tfai_client_share')],
    [['colleague@synthetic.example', CLIENT], [{ state: 'ADDING', permission_id: null }]]);
  drive.permissions[1].email = 'Synthetic.Client@gmail.com';  // Drive writes the address as the account does
  await web('client_set', { active: false });
  await retry();
  run();
  assert.deepEqual([drive.permissions.map((p) => p.id), await q('SELECT state FROM tfai_client_share')], [['another'], [{ state: 'REMOVED' }]]);
  drive.permissions.length = 0;
});

// ------------------------------------------------------------------------------------------ the mailbox
const read = async () => { await web('intake_request', { entry: 'PROCESS_INBOX' }); return run().requests[0]; };
const box = async () => (await web('inbox_list', {})).mail;
const laterMail = () => q("UPDATE tfai_mail_message SET tried_at = tried_at - interval '11 minutes' WHERE tried_at IS NOT NULL");
const invoices = (year = '2025') => drive.list(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox', year, '30-Expense-Invoice'));
const PDF = { mimeType: 'application/pdf', data: '%PDF-1.7 synthetic invoice' };
let LABEL;

test('only the messages with the label of the company are read; each attachment is one file of the Inbox that waits for the CPA', async () => {
  const label = `@Corp/Invoice/${await code('a')}`;
  let r = await read();
  assert.deepEqual([r.mail, r.codes, r.state], [0, [], 'DONE'], 'no label: nothing is read and nothing is wrong');
  assert.deepEqual([(await box()).label, (await box()).code], [label, 'E-MAIL-LABEL']);
  drive.mkdir(drive.mkdir(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox'), '2025'), '30-Expense-Invoice');  // the fiscal year from 2025-06-01 to 2026-05-31
  await read();  // the folder is known now
  LABEL = gmail.label(label);
  const other = gmail.label(`${label}9`);
  gmail.message('m1', { label: LABEL, at: '2026-03-01T03:30:00Z', from: '"Acme, Supplies/Ltd" <billing@acme.example>', subject: 'Invoice 17', parts: [
    { parts: [{ mimeType: 'text/plain', data: 'See attached' }, { mimeType: 'image/png', filename: 'logo.png', data: 'png', headers: [{ name: 'Content-ID', value: '<x>' }] }] },
    { ...PDF, filename: 'Invoice 17.pdf' }, { mimeType: 'application/octet-stream', filename: 'Copy.PDF', data: '%PDF-1.7 synthetic copy' },
    { mimeType: 'text/calendar', filename: 'invite.ics', data: 'x' }, { mimeType: 'application/x-msdownload', filename: 'setup.exe', data: 'MZ' }] });
  gmail.message('m2', { label: other, at: '2026-03-02T12:00:00Z', from: 'x@y.example', subject: 'Of another company', parts: [{ ...PDF, filename: 'other.pdf' }] });
  r = await read();
  assert.deepEqual([r.mail, r.codes, r.state], [2, [], 'DONE']);
  assert.deepEqual(gmail.read, ['m1'], 'nothing else in the mailbox is opened');
  assert.deepEqual(invoices(), ['2026-02-28 Acme, Supplies Ltd - Copy.PDF', '2026-02-28 Acme, Supplies Ltd - Invoice 17.pdf'], 'the day is the day in Toronto');
  const { files: listed, mail } = await web('inbox_list', { folder: '2025/30-Expense-Invoice' });
  assert.deepEqual(listed.map((f) => [f.state, f.mail.subject, f.mail.sender]), Array(2).fill(['WAITING', 'Invoice 17', '"Acme, Supplies/Ltd" <billing@acme.example>']));
  assert.deepEqual([mail.saved, mail.code, mail.open.map((m) => [m.saved, m.skipped])], [1, undefined, [[true, 1]]]);
  assert.equal(drive.read(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox', '2025', '30-Expense-Invoice'), '2026-02-28 Acme, Supplies Ltd - Invoice 17.pdf').toString(), PDF.data);
});

test('a message is saved once, also after a lost answer or when the file was removed; one without an attachment becomes a PDF', async () => {
  gmail.bytes = 'text';
  gmail.message('m3', { label: LABEL, at: '2027-01-05T15:00:00Z', from: 'shop@store.example', subject: 'Receipt <42>', parts: [{ parts: [{ mimeType: 'text/plain', data: 'plain' }, { mimeType: 'text/html', data: '<p>Total 12.00</p><script>x()</script><img src="https://track.example/x.png">' }] }] });
  hooks.fault = (tool, at) => { if (tool === 'agent_mail' && at === 'before' && JSON.parse(calls.at(-1).body).step === 'DONE') { hooks.fault = null; throw new Error('connection reset (simulated)'); } };
  await web('intake_request', { entry: 'PROCESS_INBOX' });
  assert.throws(() => run(), /agent_mail not answered/);
  assert.equal(hooks.fault, null);
  assert.deepEqual(invoices('2026'), ['2027-01-05 store.example - Receipt 42.pdf'], 'the fiscal year of the day; a year without the folder gets one of the same name');
  await laterMail();
  run();
  assert.equal(invoices('2026').length, 1);
  assert.deepEqual((await q("SELECT state, cardinality(file_ids) AS n FROM tfai_mail_message WHERE message_id = 'm3'")), [{ state: 'SAVED', n: 1 }]);
  const page = printed.at(-1);
  assert.ok(page.includes('Total 12.00') && page.includes('Receipt &lt;42&gt;') && !/<script|track\.example/.test(page), page);
  const [copy] = drive.children(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox', '2026', '30-Expense-Invoice'), 'file');
  drive.items.delete(copy.id);
  await read();
  assert.deepEqual([invoices('2026'), gmail.read.filter((x) => x === 'm3').length], [[], 2]);
});

test('a receipt in the text of an e-mail is printed also when a large picture stands in the text', async () => {
  gmail.message('m9', { label: LABEL, at: '2028-02-01T15:00:00Z', from: 'Shop <billing@shop.example>', subject: 'Your receipt', parts: [{ mimeType: 'text/html', data: '<p>Total 113.00</p>' },
    { mimeType: 'image/png', filename: 'banner.png', data: 'x', size: 45000, headers: [{ name: 'Content-ID', value: '<banner>' }, { name: 'Content-Disposition', value: 'inline; filename="banner.png"' }] }] });
  await read();
  assert.deepEqual(invoices('2027'), ['2028-02-01 Shop - Your receipt.pdf', '2028-02-01 Shop - banner.png']);
  assert.ok(printed.at(-1).includes('Total 113.00'));
});

test('a fault of the mailbox is shown and never keeps the Inbox from being read; a message that cannot be read is given up after three tries', async () => {
  const own = drive.account;
  drive.account = 'someone.else@synthetic.example';
  let r = await read();
  assert.deepEqual([r.codes, r.state, (await box()).code], [['E-MAIL-ACCOUNT'], 'DONE', 'E-MAIL-ACCOUNT']);
  assert.deepEqual(await q("SELECT code, state FROM tfai_event_log WHERE source_ref = 'mail:box'"), [{ code: 'E-MAIL-ACCOUNT', state: 'OPEN' }]);
  drive.account = own;
  gmail.fault = (call) => { if (call === 'labels') throw new Error('Service error (simulated)'); };
  r = await read();
  assert.deepEqual([r.codes, r.state], [['E-MAIL-BOX'], 'DONE']);
  gmail.message('m4', { label: LABEL, at: '2026-04-01T15:00:00Z', from: 'a@b.example', subject: 'Damaged', parts: [{ ...PDF, filename: 'a.pdf' }] });
  gmail.message('m5', { label: LABEL, at: '2026-04-02T15:00:00Z', from: 'a@b.example', subject: 'Good', parts: [{ ...PDF, filename: 'b.pdf' }] });
  gmail.fault = (call, id) => { if (call === 'attachment' && id === 'm4') throw new Error('Service error (simulated)'); };
  for (let n = 0; n < 3; n += 1) { r = await read(); assert.deepEqual([r.codes, r.mail, r.state], [['E-MAIL-READ'], n ? 0 : 1, 'DONE']); await laterMail(); }
  assert.deepEqual([(await read()).codes, (await box()).code], [[], undefined]);
  const [m] = (await box()).open;
  assert.deepEqual([m.saved, m.subject, m.sender], [false, 'Damaged', 'a@b.example']);
  assert.deepEqual(await q("SELECT code, state FROM tfai_event_log WHERE source_ref IN ('mail:box', 'mail:m4') ORDER BY code"), [{ code: 'E-MAIL-ACCOUNT', state: 'CLOSED' }, { code: 'E-MAIL-BOX', state: 'CLOSED' }, { code: 'E-MAIL-READ', state: 'OPEN' }]);
  gmail.fault = null;
  // the label was taken off between the list and the reading: the message is not opened further, and comes when the label is back
  gmail.message('m6', { label: LABEL, at: '2026-04-03T15:00:00Z', from: 'a@b.example', subject: 'Moved', parts: [{ ...PDF, filename: 'c.pdf' }] });
  const m6 = gmail.messages[0];
  gmail.fault = (call, id) => { if (id === 'm6') m6.labelIds = ['INBOX']; };
  await read();
  gmail.fault = null;
  assert.deepEqual(await q("SELECT state FROM tfai_mail_message WHERE message_id = 'm6'"), [{ state: 'MOVED' }]);
  m6.labelIds.push(LABEL);
  assert.equal((await read()).mail, 1);
  assert.deepEqual(invoices().filter((n) => /^2026-04/.test(n)), ['2026-04-02 b.example - b.pdf', '2026-04-03 b.example - c.pdf']);
});

test('many messages are taken over in more than one run; the request ends when the last one is there', async () => {
  gmail.page = 4;
  for (let n = 10; n < 17; n += 1) gmail.message(`m${n}`, { label: LABEL, at: '2026-05-01T15:00:00Z', from: 'a@b.example', subject: `No ${n}`, parts: [{ ...PDF, filename: `n${n}.pdf` }] });
  hooks.onCall = (tool) => { if (tool === 'agent_mail' && JSON.parse(calls.at(-1).body).message?.id === 'm14') clock.offset = 200000; };
  let r = await read();
  hooks.onCall = null;
  assert.deepEqual([r.mail, r.state], [5, 'PARTIAL']);
  [r] = run().requests;
  assert.deepEqual([r.mail, r.state], [2, 'DONE']);
  assert.equal(invoices().filter((n) => /^2026-05/.test(n)).length, 7);
});

test('the copy of an accepted invoice gets the name of its number; its content and its place stay, and a second time changes nothing', () => {
  const place = at('CO-A Synthetic', '30-Processed');
  const id = drive.mkfile(place, 'Synthetic bill.pdf', '%PDF-1.7 synthetic bill', { mimeType: 'application/pdf' });
  const [was, before] = [drive.items.get(id).bytes.toString(), drive.renames.length];
  assert.deepEqual(plain(k4.dkName_({ id, name: 'T-Y25-0001.pdf' })), {});
  const now = drive.items.get(id);
  assert.deepEqual([now.name, now.parent, now.bytes.toString(), drive.renames.slice(before)], ['T-Y25-0001.pdf', place, was, [{ id, from: 'Synthetic bill.pdf', to: 'T-Y25-0001.pdf' }]]);
  k4.dkName_({ id, name: 'T-Y25-0001.pdf' });
  assert.equal(drive.renames.length, before + 1);
  assert.throws(() => k4.dkName_({ id: 'fake-that-is-not-there', name: 'T-Y25-0002.pdf' }), (e) => e.code === 'E-DESK-GONE' || /E-DESK-GONE/.test(String(e.message ?? e)));
});

test('the copy of a file that a person corrected goes to the folder of its year, one taken out to the archive; nothing else is a place for it', () => {
  const place = at('CO-A Synthetic', '30-Processed');
  const id = drive.mkfile(drive.mkdir(place, '2031'), 'Synthetic slip.pdf', '%PDF-1.7 synthetic slip', { mimeType: 'application/pdf' });
  const before = drive.moves.length;
  assert.deepEqual(plain(k4.dkPlace_({ kind: 'MOVE', id, folder_id: place, path: ['2032'] })), {});
  assert.equal(drive.items.get(id).parent, drive.path('TaxFinanceAI', 'CO-A Synthetic', '30-Processed', '2032'));
  k4.dkPlace_({ kind: 'MOVE', id, folder_id: place, path: ['2032'] });
  assert.equal(drive.moves.length, before + 1, 'it is there already');
  k4.dkPlace_({ kind: 'MOVE', id, folder_id: HOME.a, path: ['90-Archive', '2032'] });
  const now = drive.items.get(id);
  assert.deepEqual([now.parent, now.name, now.bytes.toString()], [drive.path('TaxFinanceAI', 'CO-A Synthetic', '90-Archive', '2032'), 'Synthetic slip.pdf', '%PDF-1.7 synthetic slip']);
  const code = (fn) => { try { fn(); return ''; } catch (e) { return String(e.code ?? e.message); } };
  assert.match(code(() => k4.dkPlace_({ id, folder_id: place, path: ['20-Inbox'] })), /E-DESK-JOB/);
  assert.match(code(() => k4.dkPlace_({ id, folder_id: place, path: ['90-Archive', '..'] })), /E-DESK-JOB/);
  assert.match(code(() => k4.dkPlace_({ id: 'fake-that-is-not-there', folder_id: place, path: ['2032'] })), /E-DESK-GONE/);
  assert.match(code(() => k4.dkPlace_({ id, folder_id: 'fake-that-is-not-there', path: ['2032'] })), /E-DESK-PARENT/);
  assert.equal(drive.moves.length, before + 2);
});

test('a message with the labels of two companies is read for neither and waits for a person; an answer of the own account is not a paper', async () => {
  const other = gmail.label(`@Corp/Invoice/${await code('b')}`);
  gmail.message('t1', { label: LABEL, at: '2026-05-20T15:00:00Z', from: 'a@two.example', subject: 'For which one', parts: [{ ...PDF, filename: 'two.pdf' }] });
  gmail.messages[0].labelIds.push(other);
  const answer = (id, to) => {
    gmail.message(id, { label: LABEL, at: '2026-05-21T15:00:00Z', from: drive.account, subject: 'Answer', parts: [{ ...PDF, filename: `${id}.pdf` }] });
    gmail.messages[0].labelIds.push('SENT');
    gmail.messages[0].payload.headers.push({ name: 'To', value: to });
  };
  answer('o1', 'Shop <billing@shop.example>');
  answer('o2', `Me <${drive.account.toUpperCase()}>`);
  let r = await read();
  assert.deepEqual([r.codes, r.mail, r.state], [[], 1, 'DONE'], 'neither is a fault');
  assert.deepEqual(await q("SELECT message_id, state FROM tfai_mail_message WHERE message_id IN ('t1', 'o1', 'o2') ORDER BY 1"), [{ message_id: 'o1', state: 'OWN' }, { message_id: 'o2', state: 'SAVED' }, { message_id: 't1', state: 'ASKED' }]);
  assert.deepEqual((await box()).open.filter((m) => m.asked).map((m) => m.subject), ['For which one']);
  const named = () => invoices().filter((n) => /two\.pdf|o1\.pdf|o2\.pdf/.test(n));
  assert.deepEqual(named(), ['2026-05-21 ' + named()[0].slice(11)]);
  // the person takes one label off: the message is read with the next look
  const m = gmail.messages.find((x) => x.id === 't1');
  m.labelIds = m.labelIds.filter((l) => l !== other);
  r = await read();
  assert.deepEqual([r.codes, r.mail], [[], 1]);
  assert.ok(named().some((n) => n.endsWith('two.pdf')) && !named().some((n) => n.endsWith('o1.pdf')) && !(await box()).open.some((x) => x.asked));
});

// ------------------------------------------------------------------------------------------ the mailbox in Outlook (step 7, OD-206; 16.64)
const MAILBOX = 'e'.repeat(64);
const outlook = async () => (await box()).outlook;
const connect = async (refresh) => web('mail_connection_set', { ...await sealText({ STORE_KEY: 'cd'.repeat(32) }, `outlook:${MAILBOX}`, JSON.stringify({ refresh, address: 'synthetic.owner@outlook.example' })),
  account_sha256: MAILBOX, account: 'sy…@outlook.example' });
const letter = (id, day, from, subject, more) => ({ id, folder: 'f-a', at: `${day}T15:00:00Z`, from, subject, ...more });
const PAPER = (name) => ({ text: 'See attached', files: [{ id: `part-${name.replace(/ /g, '-')}`, name: `${name}.pdf`, data: `%PDF-1.7 synthetic ${name}` }] });
let folderA;

test('Outlook: nothing is asked before the owner connected it; without the folder nothing is wrong; then its invoices lie in the Inbox beside those of Gmail', async () => {
  folderA = `Invoice ${await code('a')}`;
  assert.deepEqual([(await outlook()).folder, (await outlook()).connected], [folderA, false]);
  await read();
  assert.deepEqual(bridge.graph({ folders: [{ id: 'f-x', name: `${folderA}9` }] }), []);
  await connect('refresh-1');
  let r = await read();
  assert.deepEqual([r.codes, r.state, (await outlook()).connected, (await outlook()).code], [[], 'DONE', true, 'E-MAIL-LABEL']);
  bridge.graph({ folders: [{ id: 'f-x', name: `${folderA}9` }, { id: 'f-a', name: folderA, parent: 'inbox' }], messages: [
    letter('u1', '2026-05-25', 'Acme Tools <billing@tools.example>', 'Invoice 88', PAPER('Invoice 88')),
    letter('u2', '2026-05-26', 'Shop <receipts@shop.example>', 'Your receipt 7', { html: '<p>Total 56.50</p><script>x()</script><img src="https://track.example/o.png">' }),
    letter('u3', '2026-05-27', 'synthetic.owner@outlook.example', 'My question', { to: ['Shop <receipts@shop.example>'], ...PAPER('Question') }),
    { ...letter('u4', '2026-05-28', 'x@y.example', 'Of another company', PAPER('Other')), folder: 'f-x' }] });
  r = await read();
  assert.deepEqual([r.mail, r.codes, r.state], [2, [], 'DONE']);
  const got = invoices().filter((n) => /^2026-05-2[5-8] (Acme Tools|Shop|synthetic|y\.example)/.test(n));
  assert.deepEqual(got, ['2026-05-25 Acme Tools - Invoice 88.pdf', '2026-05-26 Shop - Your receipt 7.pdf']);
  assert.equal(drive.read(drive.path('TaxFinanceAI', 'CO-A Synthetic', '20-Inbox', '2025', '30-Expense-Invoice'), got[0]).toString(), '%PDF-1.7 synthetic Invoice 88', 'the bytes of the attachment');
  assert.ok(printed.at(-1).includes('Total 56.50') && !/<script|track\.example/.test(printed.at(-1)));
  const o = await outlook();
  assert.deepEqual([o.saved, o.code], [2, undefined]);
  assert.deepEqual((await q("SELECT state FROM tfai_mail_message WHERE box = 'OUTLOOK' ORDER BY received_at")).map((x) => x.state), ['SAVED', 'SAVED', 'OWN']);
  // the mailbox was only read, the agent never saw the permission, and a second look opens nothing again
  const asked = bridge.graph();
  assert.ok(asked.length && asked.every((x) => x.startsWith('GET /') || x === 'POST /common/oauth2/v2.0/token') && !asked.some((x) => x.includes('u4') || x.includes('f-x')), asked.join());
  assert.ok(!calls.some((c) => /refresh-1|access-refresh|"sealed"/.test(c.body ?? '')));
  assert.equal((await read()).mail, 0);
  assert.ok(!bridge.graph().some((x) => x.startsWith('GET /messages')));
});

test('Outlook: a lost answer makes no second file; a mailbox that asks for a new sign-in is said once, keeps the messages, and goes on after connecting again', async () => {
  bridge.graph({ messages: [letter('u5', '2026-05-29', 'Acme Tools <billing@tools.example>', 'Invoice 89', PAPER('Invoice 89'))] });
  hooks.fault = (tool, at) => { if (tool === 'agent_mail' && at === 'before' && JSON.parse(calls.at(-1).body).step === 'DONE') { hooks.fault = null; throw new Error('connection reset (simulated)'); } };
  await web('intake_request', { entry: 'PROCESS_INBOX' });
  assert.throws(() => run(), /agent_mail not answered/);
  await laterMail();
  run();
  assert.equal(invoices().filter((n) => n.includes('Invoice 89')).length, 1);
  // Microsoft takes the permission back between two looks
  bridge.graph({ refresh: 'refresh-7', messages: [letter('u6', '2026-05-30', 'Acme Tools <billing@tools.example>', 'Invoice 90', PAPER('Invoice 90'))] });
  let r = await read();
  assert.deepEqual([r.codes, r.state, (await outlook()).connected, (await outlook()).code], [['E-MAIL-SIGNIN'], 'DONE', false, 'E-MAIL-SIGNIN']);
  bridge.graph();
  r = await read();
  assert.deepEqual([r.codes, bridge.graph()], [[], []], 'not asked again before the owner connects');
  assert.deepEqual(await q("SELECT code, state FROM tfai_event_log WHERE source_ref = 'mail:outlook' AND company_id = $1", [FX.a.cid]), [{ code: 'E-MAIL-SIGNIN', state: 'OPEN' }]);
  await connect('refresh-7');
  r = await read();
  assert.deepEqual([r.mail, r.codes, invoices().filter((n) => n.includes('Invoice 90')).length], [1, [], 1]);
  assert.deepEqual(await q("SELECT DISTINCT state FROM tfai_event_log WHERE source_ref = 'mail:outlook' AND company_id = $1", [FX.a.cid]), [{ state: 'CLOSED' }]);
  // disconnected: the permission is erased and nothing more is asked
  await web('mail_connection_end', {});
  bridge.graph({ messages: [letter('u7', '2026-05-31', 'Acme Tools <billing@tools.example>', 'Invoice 91', PAPER('Invoice 91'))] });
  assert.equal((await read()).mail, 0);
  assert.deepEqual(bridge.graph(), []);
  assert.deepEqual(await q('SELECT count(*)::int AS n FROM tfai_mail_connection WHERE ended_at IS NULL OR (end_code = $1 AND sealed <> repeat($2, 40))', ['E-MAIL-DISCONNECTED', '0']), [{ n: 0 }]);
});

test('nothing was trashed or removed, and no file name or line reached the script log', () => {
  assert.deepEqual(drive.trashLog.filter((t) => t.trashed && !/^TFAI|^[0-9a-f-]{36}$/.test(t.name)), []);
  assert.ok(logs.length && !logs.some((l) => /Missing documents|Synthetic|the lease|acme|Invoice 17|Invoice 8|Invoice 9|outlook\.example/.test(l)));
  writeFileSync(FX.out, JSON.stringify({ lines: logDoc().length, moves: drive.moves.length }));
});
