// WP-02 increment C: K4, the intake module of the Apps Script agent (agent/k4/intake.js, loaded with backup.js as one
// Apps Script project; FSD 1.0 FU-1, FU-2, FU-25 (3); Annex B §§2-3). The script runs unchanged in a Node vm with
// stand-ins for the Apps Script services and for the Owner's Drive (k4_stubs.mjs); its UrlFetchApp calls to K2 reach
// the real Worker and, through the Worker's intake module, the real K3 of an isolated synthetic instance
// (tests/test_wp02_k4.py); its Drive exports reach the synthetic Drive. The Owner's requests (root folders, Process
// Inbox) are made with the user tools as the runtime calls them. Synthetic data only.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { ContentService, FakeClock, FakeDrive, K2Bridge, Utilities, loadScript, lockService, makeZip, properties, scriptApp,
  urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4I_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const BACKUP = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const INTAKE = fileURLToPath(new URL('../../agent/k4/intake.js', import.meta.url));
const WEBAPP = 'https://script.google.com/macros/s/AKfycbSyntheticK4Intake0001/exec';  // synthetic
const DIGEST = createHash('sha256').update(readFileSync(INTAKE)).digest('hex');
const DOC = 'application/vnd.google-apps.document';
const SHEET = 'application/vnd.google-apps.spreadsheet';

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.super_dsn, max: 1 });  // reads K3 past forced RLS
after(() => db.end());
const app = new pg.Pool({ connectionString: FX.app_dsn, max: 1 });
after(() => app.end());
const q = async (text, params) => (await db.query(text, params)).rows;

// the Owner's requests, through the user tools (tfai_api_call), as the AI chat or the web app makes them
async function owner(co, tool, input) {
  const [r] = (await app.query('SELECT tfai_api_call($1, $2::jsonb, $3::jsonb) AS r',
    [tool, JSON.stringify(FX[co].cred), JSON.stringify({ company_id: FX[co].cid, ...input })])).rows;
  assert.equal(r.r.ok, true, JSON.stringify(r.r));
  return r.r;
}

// the same, synchronously, from inside a run (K4 is synchronous: the run cannot wait for a promise)
function ownerSync(co, tool, input) {
  const code = "import pg from 'pg'; const c = new pg.Client({ connectionString: process.env.DSN }); await c.connect();"
    + " const r = await c.query('SELECT tfai_api_call($1, $2::jsonb, $3::jsonb) AS r', JSON.parse(process.env.ARGS));"
    + ' process.stdout.write(JSON.stringify(r.rows[0].r)); await c.end();';
  const out = JSON.parse(execFileSync(process.execPath, ['--input-type=module', '-e', code], {
    cwd: fileURLToPath(new URL('..', import.meta.url)), encoding: 'utf8',
    env: { ...process.env, DSN: FX.app_dsn,
           ARGS: JSON.stringify([tool, JSON.stringify(FX[co].cred), JSON.stringify({ company_id: FX[co].cid, ...input })]) } }));
  assert.equal(out.ok, true, JSON.stringify(out));
  return out;
}

// ------------------------------------------------------------------------------------------ the Owner's Drive
const drive = new FakeDrive();
const D = drive.root;
const CLIENTS = drive.mkdir(D, 'Clients', { id: 'synthClients0001' });        // a CPA's common parent (SRC-009)
const INBOX = { a: drive.mkdir(CLIENTS, 'CO-A Inbox', { id: 'synthInboxA0001' }),
                b: drive.mkdir(CLIENTS, 'CO-B Inbox', { id: 'synthInboxB0001' }) };
const PROC = { a: drive.mkdir(D, 'CO-A Processed', { id: 'synthProcA00001' }),
               b: drive.mkdir(D, 'CO-B Processed', { id: 'synthProcB00001' }) };
const SHARED = drive.mkdir(D, 'Team folder', { id: 'synthShared0001', driveId: 'synthTeamDrive01' });
const LOOSE = drive.mkfile(CLIENTS, 'unsorted scan.pdf', Buffer.from('%PDF-1.7 synthetic unsorted'), { mimeType: 'application/pdf' });

const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code });
const sapp = scriptApp();
const { ScriptApp, triggers } = sapp;
const locks = lockService();
const hooks = { fault: null, onCall: null };
const { UrlFetchApp, calls } = urlFetchApp(bridge, {
  onCall: (tool) => hooks.onCall?.(tool),
  fault: (tool, phase) => hooks.fault?.(tool, phase),
  google: drive.exportHandler('synthetic-oauth-token'),
});
const logs = [];
const { DriveApp, Drive } = drive.services();
const k4 = loadScript([BACKUP, INTAKE], { DriveApp, Drive, Utilities, UrlFetchApp, ScriptApp, ContentService,
  LockService: locks.LockService, PropertiesService: { getScriptProperties: () => props },
  console: { log: (s) => logs.push(String(s)) }, Date: clock.dateClass(), encodeURIComponent });

function run(fn = 'tfaiIntakeProcessNow', ...args) {
  clock.offset = 0;
  const from = calls.length;
  try {
    const res = k4[fn](...args);  // a plain copy: objects made in the vm have the vm's prototypes
    return { res: res === undefined ? res : JSON.parse(JSON.stringify(res)), tools: calls.slice(from).map((c) => c.tool),
             calls: calls.slice(from) };
  } catch (e) {
    return { error: e, code: e.code, tools: calls.slice(from).map((c) => c.tool), calls: calls.slice(from) };
  }
}
const request = async (co, scope) => (await owner(co, 'intake_request', scope ? { scope } : {})).request_id;
const reqState = async (id) => (await q('SELECT state FROM tfai_intake_request WHERE id = $1', [id]))[0].state;
const sources = async (co) => q('SELECT inbox_file_id, evidence_class, integrity_state, copy_file_id, blob_sha256 '
  + "FROM tfai_source_record WHERE company_id = $1 ORDER BY inbox_file_id, integrity_state = 'VERIFIED'", [FX[co].cid]);
const pdf = (s) => Buffer.from(`%PDF-1.7 synthetic ${s}`);
const sha256 = (b) => createHash('sha256').update(b).digest('hex');
const keyOf = (code) => Buffer.from(code.split('.')[2], 'base64url');

// ------------------------------------------------------------------------------------------ setup and wake-up
test('setup needs the release digest, proves the code and registers the deployed web app with K3', async () => {
  assert.match(run('tfaiIntakeSetup').error.message, /^E-K4-SETUP: TFAI_IN_RELEASE_DIGEST/);
  assert.equal(calls.length, 0, 'nothing was sent');
  props.setProperty('TFAI_IN_RELEASE_DIGEST', DIGEST);
  let { res } = run('tfaiIntakeSetup');  // not deployed yet: the code is proved, no URL registered
  assert.deepEqual([res.outcome, res.web_app, res.webapp_url_registered, res.companies], ['SETUP', 'NOT_DEPLOYED', false, 2]);
  // run from the editor, the service URL is the editor's test URL even after deploying (D-16): it is not registered
  sapp.setUrl('https://script.google.com/macros/s/AKfycbSynthetic/dev');
  ({ res } = run('tfaiIntakeSetup'));
  assert.deepEqual([res.web_app, res.webapp_url_registered], ['NEEDS_TFAI_IN_WEBAPP_URL', false]);
  props.setProperty('TFAI_IN_WEBAPP_URL', 'https://script.google.com/macros/s/AKfycbSynthetic/dev');
  assert.match(run('tfaiIntakeSetup').error.message, /^E-K4-SETUP: TFAI_IN_WEBAPP_URL/);
  props.setProperty('TFAI_IN_WEBAPP_URL', ` ${WEBAPP} `);  // the URL copied from the deployment dialog
  ({ res } = run('tfaiIntakeSetup'));
  assert.deepEqual([res.web_app, res.webapp_url_registered], ['DEPLOYED', true]);
  assert.deepEqual(await q('SELECT webapp_url FROM tfai_agent WHERE id = $1', [FX.code.split('.')[1]]), [{ webapp_url: WEBAPP }]);
  props.deleteProperty('TFAI_IN_WEBAPP_URL');
  sapp.setUrl(WEBAPP);  // a service URL that is itself the deployment's is used as well
  ({ res } = run('tfaiIntakeSetup'));
  assert.deepEqual([res.web_app, res.webapp_url_registered], ['DEPLOYED', true]);
  assert.deepEqual(await q('SELECT webapp_url FROM tfai_agent WHERE id = $1', [FX.code.split('.')[1]]), [{ webapp_url: WEBAPP }]);
  // installation-scope tools are signed with company "-"
  assert.ok(calls.every((c) => c.headers['X-TFAI-Company'] === '-'));
  assert.equal(triggers.length, 0);
});

test('a wake-up with a good signature makes one trigger; a replayed, stale, forged or malformed one does nothing', () => {
  const key = keyOf(FX.code);
  const agent = FX.code.split('.')[1];
  const wake = ({ ts = String(Math.floor(Date.now() / 1000)), nonce = randomBytes(16).toString('hex'), id = agent, k = key,
                  extra = {} } = {}) => {
    const sig = createHmac('sha256', k).update(`TFAI-WAKE-1\n${id}\n${ts}\n${nonce}`).digest('hex');
    return { agent_id: id, ts, nonce, sig, ...extra };
  };
  const good = wake();
  const answer = (body) => {
    const r = k4.doPost(body === undefined ? undefined
      : { postData: { contents: typeof body === 'string' ? body : JSON.stringify(body) } });
    assert.equal(r.getMimeType(), 'JSON');
    return JSON.parse(r.getContent());
  };
  const sent = calls.length;
  assert.deepEqual(answer(good), { ok: true });
  assert.deepEqual(triggers.map((t) => [t.handler, t.kind, t.ms]), [['tfaiIntakeRun', 'once', 60000]]);
  assert.deepEqual(answer(good), { ok: false }, 'a replayed nonce');
  assert.deepEqual(answer(wake()), { ok: true }, 'a second wake-up while one run is pending');
  assert.equal(triggers.length, 1, 'still one trigger');
  for (const bad of [
    wake({ ts: String(Math.floor(Date.now() / 1000) - 301) }),                 // stale
    wake({ ts: String(Math.floor(Date.now() / 1000) + 301) }),                 // from the future
    wake({ k: randomBytes(32) }),                                              // another key
    wake({ id: '00000000-0000-4000-8000-000000000000' }),                      // another agent
    wake({ extra: { request_id: '00000000-0000-4000-8000-000000000000' } }),   // an instruction: not accepted
    { ...wake(), sig: 'A'.repeat(64) },
    'not json', '', JSON.stringify([1, 2]),
  ]) {
    assert.deepEqual(answer(bad), { ok: false }, JSON.stringify(bad).slice(0, 80));
  }
  assert.deepEqual(answer(undefined), { ok: false });
  assert.equal(triggers.length, 1);
  assert.equal(calls.length, sent, 'a wake-up calls nothing; the run does');
  // the trigger's run finds no request and no root request
  const { res } = run('tfaiIntakeRun');
  assert.equal(res.outcome, 'IDLE');
  assert.deepEqual(triggers, [], 'the fired one-off trigger is removed');
});

// ------------------------------------------------------------------------------------------ roots
test('a run reads each requested root folder and every current root live; K3 registers or refuses it', async () => {
  await owner('b', 'drive_root_request', { root: 'INBOX', folder_id: SHARED });  // in a shared drive
  let { res } = run();
  assert.deepEqual(res.roots.map((r) => [r.role, r.state, r.code]), [['INBOX', 'REFUSED', 'E-ROOT-INPUT']]);
  for (const co of ['a', 'b']) {
    await owner(co, 'drive_root_request', { root: 'INBOX', folder_id: INBOX[co] });
    await owner(co, 'drive_root_request', { root: 'PROCESSED', folder_id: PROC[co] });
  }
  ({ res } = run());
  assert.equal(res.outcome, 'DONE');
  assert.deepEqual(res.roots.map((r) => [r.role, r.state]).sort(),
    [['INBOX', 'REGISTERED'], ['INBOX', 'REGISTERED'], ['PROCESSED', 'REGISTERED'], ['PROCESSED', 'REGISTERED']]);
  const held = (await q('SELECT company_id::text AS c, role, folder_id, chain FROM tfai_drive_root WHERE valid_to IS NULL'))
    .map((r) => [r.c === FX.a.cid ? 'a' : 'b', r.role, r.folder_id, r.chain]).sort((x, y) => (`${x[0]}${x[1]}` < `${y[0]}${y[1]}` ? -1 : 1));
  assert.deepEqual(held, [['a', 'INBOX', INBOX.a, [CLIENTS, D]], ['a', 'PROCESSED', PROC.a, [D]],
    ['b', 'INBOX', INBOX.b, [CLIENTS, D]], ['b', 'PROCESSED', PROC.b, [D]]]);
});

// ------------------------------------------------------------------------------------------ Process Inbox
const F = {};
test('Process Inbox registers files by the H-2 path and Google files from their receipted exports', async () => {
  F.statement = drive.mkfile(INBOX.a, 'bank statement 2026-11.pdf', pdf('statement'), { mimeType: 'application/pdf' });
  F.ledger = drive.mkfile(INBOX.a, 'ledger.csv', 'date,amount\n2026-11-01,10.00\n', { mimeType: 'text/csv' });
  F.minutes = drive.mknative(INBOX.a, 'Board minutes', DOC, 'resolved: synthetic');
  F.budget = drive.mknative(INBOX.a, 'Budget', SHEET, 'A1=1');
  F.zip = drive.mkfile(INBOX.a, 'archive.zip', 'PK synthetic zip', { mimeType: 'application/zip' });
  F.huge = drive.mkfile(INBOX.a, 'huge.pdf', Buffer.alloc(20971521, 0x25), { mimeType: 'application/pdf' });
  drive.mkdir(INBOX.a, 'old letters');  // a folder in the Inbox is not a file
  const id = await request('a');
  const before = drive.copies;
  const { res, calls: cs } = run();
  assert.equal(res.outcome, 'DONE', JSON.stringify(res));
  const [r] = res.requests;
  assert.deepEqual([r.request_id, r.listed, r.registered, r.rejected, r.failed, r.skipped, r.state],
    [id, 6, 5, 1, 0, 0, 'DONE'], JSON.stringify(r));
  assert.deepEqual(r.codes.sort(), ['E-FMT-SIZE']);
  assert.equal(await reqState(id), 'DONE');
  // three copies made server-side (a ZIP is accepted since WP-03 E); the rejected file was not copied
  assert.equal(drive.copies - before, 3);
  const srcs = await sources('a');
  const by = Object.fromEntries(srcs.map((s) => [s.inbox_file_id, s]));  // the verified one last
  assert.equal(by[F.statement].evidence_class, 'BYTE_IDENTICAL');
  assert.equal(by[F.statement].blob_sha256, sha256(pdf('statement')));
  assert.equal(by[F.minutes].evidence_class, 'NATIVE_EXPORT');
  assert.equal(by[F.budget].evidence_class, 'NATIVE_EXPORT');
  assert.deepEqual([by[F.zip]?.integrity_state, by[F.huge]?.integrity_state], ['VERIFIED', 'REJECTED']);
  // the work phase of the same run: the CSV parsed, the unreadable archive refused whole (WP-03 E)
  assert.deepEqual([res.work.done, res.work.failed], [2, 0], JSON.stringify(res.work));
  assert.deepEqual((await q('SELECT outcome, code, reason FROM tfai_container WHERE source_id = (SELECT id FROM '
    + "tfai_source_record WHERE inbox_file_id = $1 AND integrity_state = 'VERIFIED')", [F.zip])),
  [{ outcome: 'REFUSED', code: 'CONTAINER_LIMIT', reason: 'FORMAT' }]);
  // the Processed root holds the copies and the artifacts, with the appProperties of the mapping
  assert.deepEqual(drive.list(PROC.a), ['Board minutes.docx', 'Board minutes.pdf', 'Budget.xlsx', 'archive.zip',
    'bank statement 2026-11.pdf', 'ledger.csv']);
  const copy = [...drive.items.values()].find((i) => i.parent === PROC.a && i.name === 'ledger.csv');
  assert.deepEqual(copy.appProperties, { tfai_src: F.ledger, tfai_rev: drive.items.get(F.ledger).rev });
  assert.equal(by[F.ledger].copy_file_id, copy.id);
  // three exports: PDF and DOCX of the Doc, XLSX of the Sheet
  assert.deepEqual(drive.exports.map((e) => e.mime.split('.').pop().split('/').pop()).sort(),
    ['application/pdf'.split('/').pop(), 'document', 'sheet'].sort());
  // nothing in the Inbox changed, nothing trashed
  assert.deepEqual(drive.list(INBOX.a), ['Board minutes', 'Budget', 'archive.zip', 'bank statement 2026-11.pdf',
    'huge.pdf', 'ledger.csv', 'old letters']);
  assert.deepEqual(drive.trashLog, []);
  // company tools are signed for the company; the export carries the script's own token, not the agent key
  for (const c of cs) {
    if (c.tool === 'google') assert.equal(c.headers.Authorization, 'Bearer synthetic-oauth-token');
    else if (['agent_roots', 'agent_run_requests'].includes(c.tool)) assert.equal(c.headers['X-TFAI-Company'], '-');
    else assert.equal(c.headers['X-TFAI-Company'], FX.a.cid, c.tool);
  }
  // the run's record has counts and codes, no file names
  const last = JSON.parse(props.getProperty('TFAI_IN_LAST'));
  assert.equal(last.outcome, 'DONE');
  assert.ok(!logs.join('\n').includes('bank statement') && !logs.join('\n').includes('Board minutes'));
});

test('folders below the Inbox: every level is read, the folder kept as a hint; a folder too deep is shown, not passed over', async () => {
  const year = drive.mkdir(INBOX.b, '2026');
  const inc = drive.mkdir(year, '27-Invoices-Income');
  const bank = drive.mkdir(year, 'Banking');
  const odd = drive.mkdir(INBOX.b, 'Misc/old');  // a name with a slash is one folder
  const files = {
    top: drive.mkfile(INBOX.b, 'top.pdf', pdf('b top'), { mimeType: 'application/pdf' }),
    inc: drive.mkfile(inc, 'invoice 1.pdf', pdf('b invoice'), { mimeType: 'application/pdf' }),
    bank: drive.mkfile(bank, 'statement.pdf', pdf('b statement'), { mimeType: 'application/pdf' }),
    odd: drive.mkfile(odd, 'letter.pdf', pdf('b letter'), { mimeType: 'application/pdf' }),
  };
  drive.mkfile(bank, 'shortcut to a folder', '', { mimeType: 'application/vnd.google-apps.shortcut' });
  let deep = odd;
  for (let i = 2; i <= 7; i++) deep = drive.mkdir(deep, `level ${i}`);
  drive.mkfile(deep, 'too deep.pdf', pdf('b deep'), { mimeType: 'application/pdf' });
  // a payroll or timesheet folder is read as every other one since WP-14
  const pay = [drive.mkdir(year, '26-Timesheet-Payroll')];
  const slip = drive.mkfile(pay[0], 'payroll register.pdf', pdf('b payroll'), { mimeType: 'application/pdf' });
  const below = drive.mkfile(drive.mkdir(pay[0], 'Banking'), 'below.pdf', pdf('b below'), { mimeType: 'application/pdf' });
  const copies = drive.copies;
  const id = await request('b');
  const { res } = run();
  const r = res.requests.find((x) => x.request_id === id);
  assert.deepEqual([r.registered, r.failed, r.state], [6, 1, 'DONE'], JSON.stringify(r));
  assert.equal(drive.copies - copies, 6);
  assert.deepEqual(await q("SELECT 1 FROM tfai_intake_item WHERE error_code = 'E-INTAKE-FOLDER-PAYROLL'"), []);
  assert.ok(r.codes.includes('E-INTAKE-FOLDER-DEPTH'));
  const by = Object.fromEntries((await q("SELECT file_id, folder FROM tfai_intake_item WHERE request_id = $1 AND outcome = 'REGISTERED'",
    [id])).map((x) => [x.file_id, x.folder]));
  assert.deepEqual(by, { [files.top]: '', [files.inc]: '2026/27-Invoices-Income', [files.bank]: '2026/Banking', [files.odd]: 'Misc_old', [slip]: '2026/26-Timesheet-Payroll',
    [below]: '2026/26-Timesheet-Payroll/Banking' });
  assert.deepEqual(await q("SELECT file_id, folder, state FROM tfai_intake_item WHERE request_id = $1 AND error_code = 'E-INTAKE-FOLDER-DEPTH'",
    [id]), [{ file_id: deep, folder: 'Misc_old/level 2/level 3/level 4/level 5/level 6', state: 'FAILED' }]);
  // what the page and the AI read: the folders with the year and the kind of their names, and the folder of a source
  const st = await owner('b', 'intake_status', {});
  const hint = Object.fromEntries(st.request.folders.map((f) => [f.folder, [f.year, f.kind, f.registered]]));
  assert.deepEqual([hint['2026/27-Invoices-Income'], hint['2026/Banking'], hint.Misc_old],
    [[2026, 'INVOICE_INCOME', 1], [2026, 'BANKING', 1], [null, null, 1]]);
  assert.deepEqual(st.request.folders.filter((f) => f.not_read).map((f) => f.folder), []);
  assert.equal(st.request.files_failed, 1, 'only the folder too deep');
  const src = (await owner('b', 'source_list', {})).sources.find((s) => s.inbox_file_id === files.inc);
  assert.deepEqual(src.inbox_folder, { path: '2026/27-Invoices-Income', year: 2026, kind: 'INVOICE_INCOME' });
  // a second request reads the folders again and registers nothing twice
  const again = await request('b');
  const r2 = run().res.requests.find((x) => x.request_id === again);
  assert.deepEqual([r2.registered, r2.state], [0, 'DONE'], JSON.stringify(r2));
  drive.items.get(year).trashed = true;  // the later tests count the files directly in this Inbox
  drive.items.get(odd).trashed = true;
  drive.items.get(files.top).trashed = true;
});

test('a statement file of a bank is known by its name, whatever type Drive gives it, and is read in the same run', async () => {
  const text = 'OFXHEADER:100\nDATA:OFXSGML\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>CAD<BANKACCTFROM><BANKID>000400<ACCTID>0012349990<ACCTTYPE>CHECKING</BANKACCTFROM>'
    + '<BANKTRANLIST><DTSTART>20261101<DTEND>20261130<STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261103<TRNAMT>12.50<FITID>K1<NAME>Synthetic credit</STMTTRN></BANKTRANLIST>'
    + '<LEDGERBAL><BALAMT>12.50<DTASOF>20261130</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n';
  const files = [['november.QBO', 'application/vnd.intu.qbo'], ['november.qfx', 'application/octet-stream'], ['november.ofx', 'text/plain']]
    .map(([name, mimeType], i) => drive.mkfile(INBOX.b, name, text.replace('K1', `K${i}`), { mimeType }));
  const id = await request('b');
  const { res } = run();
  const r = res.requests.find((x) => x.request_id === id);
  assert.deepEqual([r.registered, r.rejected, r.failed, r.state, res.work.done, res.work.failed], [3, 0, 0, 'DONE', 3, 0], JSON.stringify(res));
  const by = Object.fromEntries((await sources('b')).map((s) => [s.inbox_file_id, s]));
  assert.deepEqual(files.map((f) => by[f].evidence_class), ['BYTE_IDENTICAL', 'BYTE_IDENTICAL', 'BYTE_IDENTICAL']);
  assert.deepEqual(await q('SELECT s.media_type, s.processing_state, f.state, f.reason FROM tfai_source_record s JOIN tfai_statement_file f ON f.source_id = s.id WHERE s.inbox_file_id = ANY ($1)', [files]),
    files.map(() => ({ media_type: 'application/x-ofx', processing_state: 'EXTRACTED', state: 'WAITING', reason: 'ACCOUNT_NONE' })));
  for (const f of files) drive.items.get(f).trashed = true;
});

test('OD-114: the copy lies in the year folder of the Processed folder that the Inbox folder names; an earlier copy is used again', async () => {
  const y = drive.mkdir(INBOX.b, '2025');
  const bank = drive.mkdir(y, '25-Banking');
  const loose = drive.mkdir(INBOX.b, 'No year');
  const st = drive.mkfile(bank, 'y statement.pdf', pdf('y statement'), { mimeType: 'application/pdf' });
  const doc = drive.mknative(y, 'y minutes', DOC, 'resolved: synthetic year');
  const zip = drive.mkfile(y, 'y archive.zip', makeZip([['y member.csv', 'date,amount\n2025-11-01,1.00\n']]), { mimeType: 'application/zip' });
  const none = drive.mkfile(loose, 'y letter.pdf', pdf('y letter'), { mimeType: 'application/pdf' });
  // a copy from before the year folders, directly in the Processed folder: used where it is, never moved
  const before = drive.mkfile(bank, 'y before.pdf', pdf('y before'), { mimeType: 'application/pdf' });
  const old = drive.mkfile(PROC.b, 'y before.pdf', pdf('y before'), { mimeType: 'application/pdf',
    appProperties: { tfai_src: before, tfai_rev: drive.items.get(before).rev } });
  const years = () => drive.children(PROC.b, 'folder').filter((f) => f.name === '2025').map((f) => f.id);
  assert.deepEqual(years(), []);
  const copies = drive.copies;
  let id = await request('b');
  // the answer to the first copy is lost: the next run finds that copy in the year folder
  hooks.fault = (tool, phase) => { if (tool === 'agent_source_register' && phase === 'before' && years().length) throw new Error('lost'); };
  assert.equal(run().code, 'E-K4-K2-RESPONSE');
  hooks.fault = null;
  let { res } = run();
  let r = res.requests.find((x) => x.request_id === id);
  assert.deepEqual([r.registered, r.skipped, r.failed, r.state, res.work.failed], [4, 1, 0, 'DONE', 0], JSON.stringify(res));  // one was registered before the loss
  assert.equal(drive.copies - copies, 3, 'statement, archive and letter; the earlier copy is not made again');
  const [folder, ...more] = years();
  assert.deepEqual(more, []);
  assert.deepEqual(drive.list(folder), ['y archive.zip', 'y member.csv', 'y minutes.docx', 'y minutes.pdf', 'y statement.pdf']);
  assert.ok(drive.list(PROC.b).includes('y letter.pdf') && drive.items.get(old).parent === PROC.b);
  const held = Object.fromEntries((await sources('b')).filter((s) => s.integrity_state === 'VERIFIED').map((s) => [s.inbox_file_id, s.copy_file_id]));
  assert.equal(held[before], old);
  assert.equal(drive.items.get(held[st]).parent, folder);
  assert.ok(held[doc] && held[zip] && drive.items.get(held[none]).parent === PROC.b);
  // the next document of the year: the same folder. A second folder of that name, made by hand, is not written to
  drive.mkdir(PROC.b, '2025');
  drive.mkfile(bank, 'y second.pdf', pdf('y second'), { mimeType: 'application/pdf' });
  id = await request('b');
  ({ res } = run());
  r = res.requests.find((x) => x.request_id === id);
  assert.deepEqual([r.registered, r.failed, r.state], [1, 0, 'DONE'], JSON.stringify(r));
  assert.equal(years().length, 2);
  assert.ok(drive.list(folder).includes('y second.pdf') && !drive.list(years()[1]).length);
  assert.deepEqual([drive.trashLog, drive.moves], [[], []]);
  for (const x of [y, loose]) drive.items.get(x).trashed = true;  // the later tests count the files directly in this Inbox
});

test('a second request skips what is registered; an edited Inbox file is refused as changed, its source kept', async () => {
  drive.edit(F.ledger, 'date,amount\n2026-11-01,10.00\n2026-11-02,20.00\n');
  const before = { copies: drive.copies, exports: drive.exports.length };
  const id = await request('a');
  const { res } = run();
  const [r] = res.requests;
  assert.equal(r.state, 'DONE');
  assert.deepEqual([r.registered, r.skipped, r.already, r.rejected], [0, 4, 1, 1], JSON.stringify(r));  // the ZIP is registered since WP-03 E
  assert.ok(r.codes.includes('E-INBOX-FILE-CHANGED'));
  assert.equal(drive.copies - before.copies, 1, 'the new revision was copied before K3 decided; nothing is deleted');
  assert.equal(drive.exports.length, before.exports, 'no export of an unchanged Doc or Sheet');
  const ledger = (await sources('a')).filter((s) => s.inbox_file_id === F.ledger).map((s) => s.integrity_state);
  assert.deepEqual(ledger, ['VERIFIED'], 'the source of the first revision stands');
  assert.deepEqual((await q('SELECT outcome, reason FROM tfai_intake_receipt WHERE inbox_file_id = $1 ORDER BY recorded_at',
    [F.ledger])).map((x) => [x.outcome, x.reason]), [['REGISTERED', null], ['REJECTED', 'E-INBOX-FILE-CHANGED']]);
  assert.equal((await q("SELECT count(*)::int AS n FROM tfai_exception WHERE code = 'INBOX_FILE_CHANGED' AND company_id = $1",
    [FX.a.cid]))[0].n, 1);
  assert.equal(await reqState(id), 'DONE');
});

test('an interruption after the copy reuses it; a lost answer makes no second copy; duplicate copies use the oldest', async () => {
  F.note = drive.mkfile(INBOX.a, 'note.txt', 'synthetic note', { mimeType: 'text/plain' });
  const id = await request('a');
  const copied = (fid) => drive.query(`'${PROC.a}' in parents and trashed = false and appProperties has { key='tfai_src' and value='${fid}' }`).length > 0;
  // the request of note.txt's registration is lost (its copy exists by then)
  hooks.fault = (tool, phase) => { if (tool === 'agent_source_register' && phase === 'before' && copied(F.note)) throw new Error('lost'); };
  let out = run();
  hooks.fault = null;
  assert.equal(out.code, 'E-K4-K2-RESPONSE');
  assert.equal(JSON.parse(props.getProperty('TFAI_IN_LAST')).outcome, 'FAILED');
  assert.equal(await reqState(id), 'RUNNING');
  const copies = drive.copies;
  out = run();  // the same request: the copy is found by its appProperties
  assert.equal(out.res.requests[0].registered, 1);
  assert.equal(drive.copies, copies);
  // the answer of the registration lost: the next run lists the file as registered and does nothing with it
  F.memo = drive.mkfile(INBOX.a, 'memo.txt', 'synthetic memo', { mimeType: 'text/plain' });
  await request('a');
  hooks.fault = (tool, phase) => { if (tool === 'agent_source_register' && phase === 'after' && copied(F.memo)) throw new Error('lost'); };
  assert.equal(run().code, 'E-K4-K2-RESPONSE');
  hooks.fault = null;
  const c2 = drive.copies;
  out = run();
  // the same open request: every listed file has ended in it (registered, or refused earlier in this request)
  assert.deepEqual([out.res.requests[0].registered, out.res.requests[0].skipped], [0, 8]);
  assert.equal(drive.copies, c2);
  assert.ok(!out.tools.includes('agent_source_register'));
  // two copies of one revision in Processed (made by hand): the oldest is used, the duplicates reported, none deleted
  F.dup = drive.mkfile(INBOX.a, 'dup.txt', 'synthetic dup', { mimeType: 'text/plain' });
  const rev = drive.items.get(F.dup).rev;
  const oldest = drive.mkfile(PROC.a, 'dup.txt', 'synthetic dup', { mimeType: 'text/plain', appProperties: { tfai_src: F.dup, tfai_rev: rev } });
  const newer = drive.mkfile(PROC.a, 'dup (1).txt', 'synthetic dup', { mimeType: 'text/plain', appProperties: { tfai_src: F.dup, tfai_rev: rev } });
  await request('a');
  out = run();
  assert.deepEqual([out.res.requests[0].registered, out.res.requests[0].reports], [1, 1]);
  const s = (await sources('a')).find((x) => x.inbox_file_id === F.dup);
  assert.equal(s.copy_file_id, oldest);
  const [rep] = await q("SELECT code, file_id, detail FROM tfai_intake_report WHERE code = 'COPY_DUPLICATES'");
  assert.deepEqual([rep.code, rep.file_id, rep.detail.used, rep.detail.others], ['COPY_DUPLICATES', F.dup, oldest, [newer]]);
  assert.deepEqual(drive.trashLog, []);
});

test('native: an interrupted export resumes from its receipt; an artifact without a receipt is reported, not used', async () => {
  F.plan = drive.mknative(INBOX.a, 'Plan', DOC, 'synthetic plan');
  await request('a');
  let records = 0;
  hooks.fault = (tool, phase) => {
    if (tool === 'agent_native_export_record' && phase === 'before' && ++records === 3) throw new Error('lost');
  };  // 1: the N2 lookup, 2: the PDF receipt, 3: the DOCX receipt
  assert.equal(run().code, 'E-K4-K2-RESPONSE');
  hooks.fault = null;
  const ex = drive.exports.length;
  let out = run();
  assert.equal(out.res.requests[0].registered, 1, JSON.stringify(out.res));
  // only the DOCX without a receipt was exported again; its first, unreceipted artifact is reported, not used
  assert.deepEqual(drive.exports.slice(ex).map((e) => e.mime.endsWith('document')), [true]);
  assert.equal(out.res.requests[0].reports, 1);
  const planDocx = [...drive.items.values()].filter((i) => i.parent === PROC.a && i.name === 'Plan.docx').map((i) => i.id);
  assert.equal(planDocx.length, 2);
  const [unanchored] = await q("SELECT file_id FROM tfai_intake_report WHERE code = 'EXPORT_UNANCHORED'");
  assert.equal(unanchored.file_id, planDocx[0]);
  const derived = await q('SELECT d.kind, d.file_id FROM tfai_source_derived d JOIN tfai_source_record s ON s.id = d.source_id '
    + 'WHERE s.inbox_file_id = $1 ORDER BY d.kind', [F.plan]);
  assert.deepEqual(derived.map((d) => [d.kind, d.file_id === planDocx[1]]), [['DOCX', true], ['PDF', false]]);
  // a self-consistent artifact planted before the first export: reported, not used
  F.policy = drive.mknative(INBOX.a, 'Policy', DOC, 'synthetic policy');
  const planted = drive.mkfile(PROC.a, 'Policy.pdf', drive.exportBytes(F.policy, 'application/pdf'),
    { mimeType: 'application/pdf', appProperties: { tfai_src: F.policy, tfai_ver: '1', tfai_kind: 'PDF' } });
  await request('a');
  out = run();
  assert.equal(out.res.requests[0].registered, 1);
  const pol = await q('SELECT d.kind, d.file_id FROM tfai_source_derived d JOIN tfai_source_record s ON s.id = d.source_id '
    + "WHERE s.inbox_file_id = $1 AND d.kind = 'PDF'", [F.policy]);
  assert.notEqual(pol[0].file_id, planted);
  assert.equal((await q("SELECT count(*)::int AS n FROM tfai_intake_report WHERE code = 'EXPORT_UNANCHORED' AND file_id = $1",
    [planted]))[0].n, 1);
});

test('a change during the read or between N1 and N4 is retried at the next run', async () => {
  F.moving = drive.mkfile(INBOX.a, 'moving.csv', 'a,b\n1,2\n', { mimeType: 'text/csv' });
  F.draft = drive.mknative(INBOX.a, 'Draft', DOC, 'synthetic draft');
  const id = await request('a');
  let once = 2;
  drive.onRead = (fid) => { if (fid === F.moving && once === 2) { once -= 1; drive.edit(F.moving, 'a,b\n1,3\n'); } };
  drive.onExport = (fid) => { if (fid === F.draft && once === 1) { once -= 1; drive.edit(F.draft, 'synthetic draft, edited'); } };
  let out = run();
  drive.onRead = null;
  drive.onExport = null;
  const r = out.res.requests[0];
  assert.deepEqual([r.retry, r.registered], [2, 0], JSON.stringify(r));
  assert.ok(r.codes.includes('E-NATIVE-CHANGED') && r.codes.includes('E-VERIFY-UNSTABLE'), JSON.stringify(r.codes));
  assert.equal(await reqState(id), 'DONE');
  await request('a');
  out = run();
  assert.equal(out.res.requests[0].registered, 2);
  const [d] = await q("SELECT version FROM tfai_native_source WHERE file_id = $1", [F.draft]);
  assert.equal(Number(d.version), 2);
});

// ------------------------------------------------------------------------------------------ time, lock, scope
test('a run out of time reports PARTIAL and makes one follow-up, which finishes the request', async () => {
  for (let i = 0; i < 3; i += 1) drive.mkfile(INBOX.b, `receipt-${i}.pdf`, pdf(`receipt ${i}`), { mimeType: 'application/pdf' });
  const id = await request('b');
  hooks.onCall = (tool) => { if (tool === 'agent_source_register') clock.offset += 135000; };
  let out = run();
  hooks.onCall = null;
  assert.equal(out.res.outcome, 'PARTIAL', JSON.stringify(out.res));
  assert.deepEqual([out.res.requests[0].registered, out.res.follow_up], [2, true]);
  assert.equal(await reqState(id), 'PARTIAL');
  assert.deepEqual(triggers.map((t) => [t.handler, t.kind]), [['tfaiIntakeRun', 'once']]);
  out = run('tfaiIntakeRun');
  assert.equal(out.res.outcome, 'DONE');
  assert.deepEqual([out.res.requests[0].registered, out.res.requests[0].skipped], [1, 2]);
  assert.equal(await reqState(id), 'DONE');
  assert.deepEqual(triggers, []);
});

test('the end-of-run recheck takes a request made during the run; a held lock makes one follow-up only', async () => {
  drive.mkfile(INBOX.b, 'late.pdf', pdf('late'), { mimeType: 'application/pdf' });
  const first = await request('a');
  let late = null;
  hooks.onCall = (tool) => {  // the Owner presses Process Inbox for B while the run works on A
    if (tool === 'agent_intake_progress' && late === null) late = ownerSync('b', 'intake_request', {}).request_id;
  };
  const out = run();
  hooks.onCall = null;
  assert.deepEqual(out.res.requests.map((r) => [r.request_id, r.state]), [[first, 'DONE'], [late, 'DONE']]);
  assert.equal(out.res.requests[1].registered, 1);
  assert.equal(out.tools.filter((t) => t === 'agent_run_requests').length, 3, 'the first call, the recheck, the last');
  // the backup holds the script lock: the run does nothing and makes one follow-up trigger
  locks.state.external = true;
  const busy = run('tfaiIntakeRun');
  assert.deepEqual([busy.res.outcome, busy.res.follow_up, busy.tools], ['BUSY', true, []]);
  run('tfaiIntakeRun');
  assert.equal(triggers.length, 1, 'the fired trigger replaced, not added to');
  locks.state.external = false;
  assert.equal(run('tfaiIntakeRun').res.outcome, 'IDLE');
  assert.deepEqual(triggers, []);
});

test('one-step set-up: the company\'s folders in TaxFinanceAI are found, made and registered; what is unclear is asked', async () => {
  const setup = async (co, args = {}) => {
    const r = await owner(co, 'company_setup_request', args);
    const { res, calls: cs } = run();
    const x = res.requests.find((y) => y.request_id === r.request_id);
    assert.equal(x.state, 'DONE', JSON.stringify(res));
    assert.ok(cs.every((k) => !['agent_source_register', 'agent_native_source_register'].includes(k.tool)));  // no document
    const st = await owner(co, 'intake_status', {});
    assert.equal(st.request, null);  // a set-up is not shown as an intake of documents
    return st;
  };
  const names = (id) => drive.children(id, 'folder').map((f) => f.name).sort();
  const how = (st) => Object.fromEntries(st.setup.result.folders.map((f) => [f.role, [f.path, f.how]]));
  let st = await setup('c');
  assert.equal(st.setup.result.state, 'NO_TOP_FOLDER');
  assert.ok(st.binding);  // the press bound the agent

  // an Inbox is there, Processed is missing: made beside it; the name differs only in capitals and punctuation
  const top = drive.mkdir(D, 'TaxFinanceAI');
  drive.mkdir(top, '00-Operations');
  const home = drive.mkdir(top, 'co-k4i-c  SYNTHETIC.');
  const inbox = drive.mkdir(home, '20-Inbox');
  drive.mkfile(inbox, 'waiting.pdf', pdf('c waiting'), { mimeType: 'application/pdf' });
  st = await setup('c');
  assert.deepEqual([st.setup.result.state, how(st)], ['READY', { INBOX: ['co-k4i-c  SYNTHETIC./20-Inbox', 'FOUND'],
    PROCESSED: ['co-k4i-c  SYNTHETIC./30-Processed', 'CREATED'] }], JSON.stringify(st.setup));
  assert.deepEqual([names(home), names(inbox), st.roots.INBOX.folder_id], [['20-Inbox', '30-Processed'], [], inbox]);
  assert.equal((await owner('c', 'company_setup_request', {})).state, 'READY');  // pressed again: nothing to do

  // an Inbox directly in TaxFinanceAI may be common to several companies: asked, nothing made
  const common = drive.mkdir(top, '20-Inbox');
  st = await setup('d');
  assert.deepEqual([st.setup.result.state, st.setup.result.choices, names(top).length], ['CHOOSE', [], 3]);
  drive.items.delete(common);

  // no folder carries the name and another one has an Inbox: nothing is made, the user is asked
  const old = drive.mkdir(top, 'Old Books Ltd');
  const oldInbox = drive.mkdir(old, 'Inbox');
  st = await setup('d');
  assert.deepEqual([st.setup.result.state, st.setup.result.choices, st.roots], ['CHOOSE', [{ folder_id: old, name: 'Old Books Ltd' }], {}]);
  // "none of these": the company's own folder, both roots, and the folders of the years of its fiscal periods
  await db.query(`BEGIN; SET LOCAL session_replication_role = replica;
    INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name)
    VALUES ('${FX.d.cid}', 'FY2026-05-31', '2025-06-10', '2026-05-31', 'SHORT', 'OPEN', 'FIRST_YEAR', 1, '2025'); COMMIT`);
  st = await setup('d', { new_folders: true });
  assert.deepEqual([st.setup.result.state, how(st)], ['READY', { INBOX: ['CO-K4I-D Synthetic/20-Inbox', 'CREATED'],
    PROCESSED: ['CO-K4I-D Synthetic/30-Processed', 'CREATED'] }], JSON.stringify(st.setup));
  assert.deepEqual(names(st.roots.INBOX.folder_id), ['2025']);  // named by the year in which it begins
  assert.equal(names(drive.children(st.roots.INBOX.folder_id, 'folder')[0].id).length, 10);

  // two Inbox folders in the chosen folder: nothing registered; after one is renamed the choice goes through
  drive.mkdir(old, '20-Inbox');
  st = await setup('e', { folder_id: old });
  assert.deepEqual([st.setup.result.state, st.roots], ['SEVERAL', {}]);
  assert.deepEqual(names(old), ['20-Inbox', 'Inbox']);  // nothing made either
  drive.children(old, 'folder').find((f) => f.name === '20-Inbox').name = 'spare';
  st = await setup('e', { folder_id: old });
  assert.deepEqual([st.setup.result.state, st.roots.INBOX.folder_id, names(old)], ['READY', oldInbox, ['30-Processed', 'Inbox', 'spare']]);

  // a folder of another company is refused; a folder that is gone is said to be gone
  st = await setup('f', { folder_id: old });
  assert.deepEqual([st.setup.result.state, st.roots], ['OTHER_COMPANY', {}]);
  st = await setup('f', { folder_id: 'synthGoneFolder01' });
  assert.equal(st.setup.result.state, 'FOLDER_GONE');
  drive.mkdir(D, 'TaxFinanceAI');
  st = await setup('f');
  assert.equal(st.setup.result.state, 'SEVERAL_TOP_FOLDERS');
  assert.equal(drive.trashLog.length, 0);
});

test('the common parent: its loose files are reported UNASSIGNED, never registered', async () => {
  const id = await request('a', 'INSTALLATION_UNASSIGNED');
  const { res } = run();
  assert.deepEqual([res.requests[0].scope, res.requests[0].reports, res.requests[0].state],
    ['INSTALLATION_UNASSIGNED', 1, 'DONE']);
  const reps = await q("SELECT file_id, detail FROM tfai_intake_report WHERE code = 'UNASSIGNED'");
  assert.deepEqual(reps.map((r) => [r.file_id, r.detail.parent_id]), [[LOOSE, CLIENTS]]);
  assert.equal((await q('SELECT count(*)::int AS n FROM tfai_source_record WHERE inbox_file_id = $1', [LOOSE]))[0].n, 0);
  assert.equal(await reqState(id), 'DONE');
  const summary = { registered: (await q("SELECT count(*)::int AS n FROM tfai_source_record WHERE integrity_state = 'VERIFIED'"))[0].n,
                    exports: drive.exports.length, copies: drive.copies, trashed: drive.trashLog.length };
  writeFileSync(FX.out, JSON.stringify(summary));
});
