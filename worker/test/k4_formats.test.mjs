// WP-03 increment E2: K4 reads the formats of the files it registered (agent/k4/intake.js, the work phase; FSD 1.0
// FU-3 items 1 and 4, FU-25 (1); INT-017; Annex B §4 "PARSER path"). The script runs unchanged in a Node vm with stand-ins
// for the Apps Script services and the Owner's synthetic Drive (k4_stubs.mjs); its calls reach the real Worker and the
// real K3 of an isolated synthetic instance (tests/test_wp03_k4.py). Synthetic data only: every file, account number and
// amount below is invented.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { ContentService, FakeClock, FakeDrive, K2Bridge, Utilities, loadScript, lockService, makeCfb, makeZip, printed,
  properties,
  scriptApp, urlFetchApp } from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_K4F_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const BACKUP = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const INTAKE = fileURLToPath(new URL('../../agent/k4/intake.js', import.meta.url));
const DIGEST = createHash('sha256').update(readFileSync(INTAKE)).digest('hex');
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const DOCX = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const DOCM = 'application/vnd.ms-word.document.macroEnabled.12';
const ACCT12 = '004587654321';  // a synthetic 12-digit account number

const bridge = new K2Bridge({ backup_dsn: FX.backup_dsn, binding: FX.binding, origin: ORIGIN });
after(() => bridge.close());
const db = new pg.Pool({ connectionString: FX.super_dsn, max: 1 });  // reads K3 past forced RLS
after(() => db.end());
const app = new pg.Pool({ connectionString: FX.app_dsn, max: 1 });
after(() => app.end());
const q = async (text, params) => (await db.query(text, params)).rows;

async function call(tool, input) {
  const [r] = (await app.query('SELECT tfai_api_call($1, $2::jsonb, $3::jsonb) AS r',
    [tool, JSON.stringify(FX.a.cred), JSON.stringify({ company_id: FX.a.cid, ...input })])).rows;
  return r.r;
}
async function owner(tool, input) {
  const r = await call(tool, input);
  assert.equal(r.ok, true, JSON.stringify(r));
  return r;
}

// ------------------------------------------------------------------------------------------ the Owner's Drive
const drive = new FakeDrive();
const D = drive.root;
const INBOX = drive.mkdir(D, 'CO-A Inbox', { id: 'synthFmtInbox01' });
const PROC = drive.mkdir(D, 'CO-A Processed', { id: 'synthFmtProc001' });

const clock = new FakeClock();
const props = properties({ TFAI_K2_URL: ORIGIN, TFAI_AGENT_CODE: FX.code, TFAI_IN_RELEASE_DIGEST: DIGEST });
const { ScriptApp } = scriptApp();
const locks = lockService();
const hooks = { fault: null };
const { UrlFetchApp, calls } = urlFetchApp(bridge, { fault: (tool, phase) => hooks.fault?.(tool, phase),
  google: drive.exportHandler('synthetic-oauth-token') });
const logs = [];
const { DriveApp, Drive } = drive.services();
const k4 = loadScript([BACKUP, INTAKE], { DriveApp, Drive, Utilities, UrlFetchApp, ScriptApp, ContentService,
  LockService: locks.LockService, PropertiesService: { getScriptProperties: () => props },
  console: { log: (s) => logs.push(String(s)) }, Date: clock.dateClass(), encodeURIComponent });

function run() {
  const from = calls.length;
  try {
    const res = k4.tfaiIntakeProcessNow();
    return { res: JSON.parse(JSON.stringify(res)), tools: calls.slice(from).map((c) => c.tool) };
  } catch (e) {
    return { error: e, code: e.code, tools: calls.slice(from).map((c) => c.tool) };
  }
}
const sha256 = (b) => createHash('sha256').update(b).digest('hex');
const put = (name, data, mimeType) => drive.mkfile(INBOX, name, Buffer.from(data), { mimeType });
async function processInbox() {
  await owner('intake_request', {});
  const out = run();
  assert.ok(out.res, String(out.error?.stack ?? ''));
  return out;
}
const srcOf = async (fileId) => (await q("SELECT id, kind, evidence_class, processing_state, text_basis, media_type "
  + "FROM tfai_source_record WHERE inbox_file_id = $1 AND integrity_state = 'VERIFIED' AND evidence_class <> 'DERIVED'",
[fileId]))[0];
const derivedOf = async (parent) => q('SELECT d.method, d.path, d.depth, d.outcome, s.media_type, s.kind, s.processing_state, '
  + 's.text_basis, d.file_id FROM tfai_derivation d LEFT JOIN tfai_source_record s ON s.id = d.source_id '
  + 'WHERE d.parent_source_id = $1 ORDER BY d.path', [parent]);
const containerOf = async (sid) => (await q('SELECT family, outcome, code, reason, members, skipped, macro_present '
  + 'FROM tfai_container WHERE source_id = $1', [sid]))[0];
const excOf = async (sid) => (await q('SELECT code, risk FROM tfai_exception WHERE subject_id = $1 ORDER BY code', [sid]))
  .map((e) => `${e.code}/${e.risk}`);

// e-mail fixtures (CRLF line ends, as mail is stored)
const crlf = (lines) => Buffer.from(lines.join('\r\n'), 'latin1');
const PDF_ATT = Buffer.from('%PDF-1.7 synthetic invoice 2026-11');
function mail({ boundary = 'synthB1', close = true, extra = [] } = {}) {
  const inner = crlf(['From: sender@synthetic.invalid', 'To: owner@synthetic.invalid', 'Subject: forwarded',
    'Date: Mon, 2 Nov 2026 10:00:00 -0500', 'Content-Type: text/plain; charset=utf-8', '', 'Forwarded synthetic text.', '']);
  return crlf([
    'From: bank@synthetic.invalid', 'To: owner@synthetic.invalid', 'Subject: Synthetic statement',
    'Date: Mon, 2 Nov 2026 09:00:00 -0500', 'MIME-Version: 1.0', `Content-Type: multipart/mixed; boundary="${boundary}"`, '',
    'preamble ignored', `--${boundary}`, 'Content-Type: multipart/alternative; boundary="synthA1"', '',
    '--synthA1', 'Content-Type: text/plain; charset=iso-8859-1', 'Content-Transfer-Encoding: quoted-printable', '',
    `Your statement is ready. Caf=E9 account ${ACCT12}.=`, ' Thank you.', '--synthA1',
    'Content-Type: text/html; charset=utf-8', 'Content-Transfer-Encoding: base64', '',
    Buffer.from('<html><head><title>t</title><script>alert(1)</script></head><body onload="x()"><p>Statement '
      + '<b>ready</b></p><img src="https://tracker.synthetic.invalid/p.gif"><a href="https://synthetic.invalid/x">link</a>'
      + '<iframe src="https://synthetic.invalid/f"></iframe></body></html>').toString('base64'),
    '--synthA1--', '', `--${boundary}`, 'Content-Type: application/pdf; name="invoice.pdf"',
    'Content-Disposition: attachment; filename="invoice.pdf"', 'Content-Transfer-Encoding: base64', '',
    PDF_ATT.toString('base64'), `--${boundary}`, 'Content-Type: application/octet-stream; name="tool.exe"',
    'Content-Disposition: attachment; filename="tool.exe"', 'Content-Transfer-Encoding: base64', '',
    Buffer.from('MZ synthetic').toString('base64'), `--${boundary}`, 'Content-Type: message/rfc822',
    'Content-Disposition: attachment; filename="forwarded.eml"', '', inner.toString('latin1'),
    ...extra, close ? `--${boundary}--` : '', '']);
}

// ------------------------------------------------------------------------------------------ setup
test('the agent is set up and the company roots are registered', async () => {
  assert.equal(k4.tfaiIntakeSetup().outcome, 'SETUP');
  await owner('drive_root_request', { root: 'INBOX', folder_id: INBOX });
  await owner('drive_root_request', { root: 'PROCESSED', folder_id: PROC });
  const { res } = run();
  assert.deepEqual(res.roots.map((r) => r.state), ['REGISTERED', 'REGISTERED']);
});

// ------------------------------------------------------------------------------------------ CSV and TXT
const F = {};
test('a CSV and a TXT are registered and parsed in the same run from their custody copies', async () => {
  F.csv = put('bank.csv', `date,description,amount,ref\n2026-03-05,Transfer from ${ACCT12},10.00,\n`, 'text/csv');
  F.txt = put('note.txt', 'synthetic note\n', 'text/plain');
  const { res, tools } = await processInbox();
  assert.equal(res.outcome, 'DONE', JSON.stringify(res));
  assert.deepEqual([res.requests[0].registered, res.work.done, res.work.failed], [2, 2, 0], JSON.stringify(res));
  assert.equal(tools.filter((t) => t === 'agent_parse_source').length, 2);
  const csv = await srcOf(F.csv);
  assert.deepEqual([csv.kind, csv.processing_state, csv.text_basis], ['STATEMENT_CSV', 'EXTRACTED', 'ORIGINAL_MASKED']);
  const [text] = await q('SELECT t.body FROM tfai_source_text t JOIN tfai_source_record s ON s.extracted_text_sha256 = t.sha256 '
    + 'AND s.company_id = t.company_id WHERE s.id = $1', [csv.id]);
  assert.ok(!text.body.includes(ACCT12), 'the text is stored masked');
  assert.equal((await srcOf(F.txt)).processing_state, 'EXTRACTED');
  // nothing left to do: the next run is idle
  assert.equal(run().res.outcome, 'IDLE');
});

// ------------------------------------------------------------------------------------------ ZIP
test('a ZIP: members of accepted types become derived sources, nested archives too; a repeat writes nothing', async () => {
  const inner = makeZip([['c.pdf', '%PDF-1.7 synthetic inner c']]);
  F.zip = put('archive.zip', makeZip([
    ['docs/', ''], ['docs/a.pdf', '%PDF-1.7 synthetic member a'], ['b.csv', 'date,amount\n2026-03-06,2.00\n'],
    ['notes.xyz', 'not a type K3 accepts'], ['sub/inner.zip', inner, { store: true }]]), 'application/zip');
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const zip = await srcOf(F.zip);
  assert.deepEqual(await containerOf(zip.id), { family: 'ZIP', outcome: 'EXPANDED', code: null, reason: 'SKIPPED',
                                                members: 3, skipped: 1, macro_present: false });
  const d = await derivedOf(zip.id);
  assert.deepEqual(d.map((x) => [x.method, x.path, x.depth, x.outcome, x.media_type, x.kind]), [
    ['ZIP_MEMBER', 'b.csv', 1, 'REGISTERED', 'text/csv', 'STATEMENT_CSV'],
    ['ZIP_MEMBER', 'docs/a.pdf', 1, 'REGISTERED', 'application/pdf', 'DOCUMENT'],
    ['ZIP_MEMBER', 'sub/inner.zip', 1, 'REGISTERED', 'application/zip', 'DOCUMENT']]);
  // the derived CSV was parsed in a later round of the same run; the nested archive expanded (depth 2)
  assert.equal(d[0].processing_state, 'EXTRACTED');
  const [nested] = await q("SELECT source_id FROM tfai_derivation WHERE path = 'sub/inner.zip'");
  assert.deepEqual((await derivedOf(nested.source_id)).map((x) => [x.path, x.depth, x.outcome]), [['c.pdf', 2, 'REGISTERED']]);
  // each derived file is in the Processed root with its appProperties; the Inbox is unchanged
  const made = [...drive.items.values()].filter((i) => i.parent === PROC && i.appProperties?.tfai_dsrc);
  assert.deepEqual(made.map((i) => i.name).sort(), ['a.pdf', 'b.csv', 'c.pdf', 'inner.zip']);
  assert.equal(made.find((i) => i.name === 'a.pdf').bytes.toString(), '%PDF-1.7 synthetic member a');
  const before = drive.items.size;
  await processInbox();
  assert.equal(drive.items.size, before, 'nothing written again');
  assert.equal((await derivedOf(zip.id)).length, 3);
});

test('a ZIP over its bounds, encrypted or unreadable is refused whole: no member is written', async () => {
  const many = Array.from({ length: 501 }, (_, i) => [`m${i}.txt`, 'x']);
  F.zips = {
    many: put('many.zip', makeZip(many), 'application/zip'),
    big: put('big.zip', makeZip([['huge.pdf', '%PDF-1.7 tiny', { usize: 52428801 }]]), 'application/zip'),
    locked: put('locked.zip', makeZip([['a.pdf', '%PDF-1.7 synthetic', { encrypted: true }]]), 'application/zip'),
    junk: put('junk.zip', 'PK synthetic but not an archive', 'application/zip'),
    // R1A2-REV-004/005: a good member first, then one the archive does not deliver as declared
    crc: put('crc.zip', makeZip([['a.pdf', '%PDF-1.7 synthetic good'], ['b.pdf', '%PDF-1.7 synthetic bad', { crc: 1 }]]),
      'application/zip'),
    understated: put('understated.zip', makeZip([['a.pdf', '%PDF-1.7 synthetic good'],
      ['b.txt', 'synthetic '.repeat(400), { usize: 100 }]]), 'application/zip'),
    traversal: put('traversal.zip', makeZip([['a.pdf', '%PDF-1.7 synthetic good'], ['../b.pdf', '%PDF-1.7 synthetic']]),
      'application/zip'),
    duplicate: put('duplicate.zip', makeZip([['a.pdf', '%PDF-1.7 synthetic good'], ['A.PDF', '%PDF-1.7 synthetic']]),
      'application/zip'),
  };
  const before = drive.items.size;
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const got = {};
  for (const [k, f] of Object.entries(F.zips)) {
    const s = await srcOf(f);
    const c = await containerOf(s.id);
    got[k] = [c.outcome, c.code, c.reason, (await derivedOf(s.id)).length, (await excOf(s.id)).join()];
  }
  assert.deepEqual(got, {
    many: ['REFUSED', 'CONTAINER_LIMIT', 'MEMBERS', 0, 'CONTAINER_LIMIT/MEDIUM'],
    big: ['REFUSED', 'CONTAINER_LIMIT', 'MEMBER_SIZE', 0, 'CONTAINER_LIMIT/MEDIUM'],
    locked: ['REFUSED', 'CONTAINER_LIMIT', 'ENCRYPTED', 0, 'CONTAINER_LIMIT/MEDIUM'],
    junk: ['REFUSED', 'CONTAINER_LIMIT', 'FORMAT', 0, 'CONTAINER_LIMIT/MEDIUM'],
    crc: ['REFUSED', 'CONTAINER_LIMIT', 'CRC', 0, 'CONTAINER_LIMIT/MEDIUM'],
    understated: ['REFUSED', 'CONTAINER_LIMIT', 'SIZE', 0, 'CONTAINER_LIMIT/MEDIUM'],
    traversal: ['REFUSED', 'CONTAINER_LIMIT', 'PATH', 0, 'CONTAINER_LIMIT/MEDIUM'],
    duplicate: ['REFUSED', 'CONTAINER_LIMIT', 'DUPLICATE', 0, 'CONTAINER_LIMIT/MEDIUM'] });
  // only the copies of the archives were written: no member of any of them
  assert.equal(drive.items.size - before, Object.keys(F.zips).length, 'the copies of the archives');
});

// ------------------------------------------------------------------------------------------ e-mail
test('an e-mail: its text, its HTML made inert and printed to PDF, its attachments; a forwarded mail is read in turn', async () => {
  F.eml = put('statement.eml', mail(), 'message/rfc822');
  printed.length = 0;
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const eml = await srcOf(F.eml);
  assert.deepEqual(await containerOf(eml.id), { family: 'EML', outcome: 'EXPANDED', code: null, reason: 'SKIPPED',
                                                members: 4, skipped: 1, macro_present: false });
  const d = await derivedOf(eml.id);
  assert.deepEqual(d.map((x) => [x.method, x.path, x.media_type]), [
    ['EML_TEXT', '1.1.1/body.txt', 'text/plain'],
    ['EML_HTML_PDF', '1.1.2/body.pdf', 'application/pdf'],
    ['MIME_DECODE', '1.2/invoice.pdf', 'application/pdf'],
    ['MIME_DECODE', '1.4/forwarded.eml', 'message/rfc822']]);
  // the text: recoded to UTF-8, parsed, stored masked
  assert.equal(d[0].processing_state, 'EXTRACTED');
  const body = drive.items.get(d[0].file_id).bytes.toString('utf8');
  assert.equal(body, `Your statement is ready. Café account ${ACCT12}. Thank you.`);
  // the HTML printed: no script, frame, image, link or event handler left
  assert.equal(printed.length, 1);
  assert.ok(printed[0].includes('<b>ready</b>'));
  for (const bad of ['script', 'iframe', '<img', 'href', 'onload', 'tracker', 'src=']) assert.ok(!printed[0].includes(bad), bad);
  // FSD 1.0 FU-25 (2): a link is its text and its address as plain text, an image the text [image: name]; no element
  // carries an attribute (R1A2-REV-003)
  assert.ok(printed[0].includes('link (https://synthetic.invalid/x)') && printed[0].includes('[image: p.gif]'));
  assert.ok(!/<[a-z0-9]+\s/i.test(printed[0].replace('<!DOCTYPE html>', '')), printed[0]);
  assert.equal(drive.items.get(d[2].file_id).bytes.toString(), PDF_ATT.toString());
  // the forwarded mail was expanded in a later round: its own text
  const [fwd] = await q("SELECT source_id FROM tfai_derivation WHERE path = '1.4/forwarded.eml'");
  assert.deepEqual((await derivedOf(fwd.source_id)).map((x) => [x.method, x.path, x.depth]), [['EML_TEXT', '1/body.txt', 2]]);
});

test('a malformed e-mail or one with too many parts is refused whole', async () => {
  const parts = Array.from({ length: 100 }, (_, i) => ['--synthB1', 'Content-Type: text/plain', '', `part ${i}`]).flat();
  F.badEml = put('open.eml', mail({ close: false }), 'message/rfc822');
  F.bigEml = put('parts.eml', mail({ extra: parts }), 'message/rfc822');
  F.noHead = put('nohead.eml', 'just some text without headers', 'message/rfc822');
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const got = [];
  for (const f of [F.badEml, F.bigEml, F.noHead]) {
    const s = await srcOf(f);
    const c = await containerOf(s.id);
    got.push([c.outcome, c.code, c.reason, (await derivedOf(s.id)).length, (await excOf(s.id)).join()]);
  }
  assert.deepEqual(got, [['REFUSED', 'MIME_MALFORMED', 'BOUNDARY', 0, 'MIME_MALFORMED/MEDIUM'],
    ['REFUSED', 'MIME_LIMIT', 'PARTS', 0, 'MIME_LIMIT/MEDIUM'],
    ['REFUSED', 'MIME_MALFORMED', 'HEADERS', 0, 'MIME_MALFORMED/MEDIUM']]);
});

// ------------------------------------------------------------------------------------------ spreadsheets and Word
// a workbook as Drive gets it: [Content_Types].xml, xl/workbook.xml naming its sheets, one part per sheet (in the
// stand-in conversion a sheet part holds the sheet's CSV)
const book = (sheets, extra = [], wb = '') => makeZip([
  ['[Content_Types].xml', '<Types><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-'
    + 'officedocument.spreadsheetml.sheet.main+xml"/></Types>'],
  ['xl/workbook.xml', `<workbook><sheets>${sheets.map((x, i) => `<sheet name="S${i + 1}" sheetId="${i + 1}"${x.state
    ? ` state="${x.state}"` : ''}/>`).join('')}</sheets>${wb}</workbook>`],
  ...sheets.map((x, i) => [`xl/worksheets/sheet${i + 1}.xml`, x.body]), ...extra]);

test('a one-sheet workbook converts to a parsed CSV; several sheets or a failed conversion go to the host path', async () => {
  F.xlsx = put('ledger.xlsx', book([{ body: 'date,amount\n2026-03-08,3.00\n' }]), XLSX);
  F.multi = put('book.xlsx', book([{ body: 'a\n1\n' }, { body: 'b\n2\n' }]), XLSX);
  F.broken = put('broken.xlsx', 'not a workbook', XLSX);
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const one = await srcOf(F.xlsx);
  assert.deepEqual(await containerOf(one.id), { family: 'SPREADSHEET', outcome: 'EXPANDED', code: null, reason: null,
                                                members: 1, skipped: 0, macro_present: false });
  const [csv] = await derivedOf(one.id);
  assert.deepEqual([csv.method, csv.path, csv.media_type, csv.kind, csv.processing_state],
    ['DRIVE_CONVERT_CSV', 'sheet-1.csv', 'text/csv', 'STATEMENT_CSV', 'EXTRACTED']);
  assert.equal(drive.items.get(csv.file_id).bytes.toString(), 'date,amount\n2026-03-08,3.00\n');
  const multi = await srcOf(F.multi);
  assert.deepEqual([(await containerOf(multi.id)).outcome, (await containerOf(multi.id)).code], ['HOST_PATH', 'MULTI_SHEET']);
  const broken = await srcOf(F.broken);
  assert.deepEqual([(await containerOf(broken.id)).code, (await containerOf(broken.id)).reason, await excOf(broken.id)],
    ['CONVERSION_FAILED', 'UNREADABLE', ['CONVERSION_FAILED/LOW']]);
  // the converted Sheet is reused, not made again, by a later run
  const conv = drive.conversions;
  await processInbox();
  assert.equal(drive.conversions, conv);
});

test('OD-114: what is made from a copy in a year folder of the Processed folder lies beside that copy', async () => {
  const year = drive.mkdir(INBOX, '2024');
  F.dated = drive.mkfile(drive.mkdir(year, 'Ledger'), 'dated.xlsx', book([{ body: 'date,amount\n2024-03-08,3.00\n' }]), { mimeType: XLSX });
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const [folder] = drive.children(PROC, 'folder');
  assert.equal(folder.name, '2024');
  assert.deepEqual(drive.list(folder.id), ['dated.csv', 'dated.xlsx', 'dated.xlsx (converted)']);
  const [csv] = await derivedOf((await srcOf(F.dated)).id);
  assert.deepEqual([csv.outcome, csv.processing_state, drive.items.get(csv.file_id).parent], ['REGISTERED', 'EXTRACTED', folder.id]);
});

test('a workbook with a formula, an external link, a hidden sheet or a macro is never converted: the host path (R1A2-REV-006)', async () => {
  const conv = drive.conversions;
  F.books = {
    formula: put('formula.xlsx', book([{ body: '<row><c r="A1"><f>TODAY()</f><v>1</v></c></row>' }]), XLSX),
    external: put('external.xlsx', book([{ body: 'a\n1\n' }], [['xl/externalLinks/externalLink1.xml', '<externalLink/>']]),
      XLSX),
    hidden: put('hidden.xlsx', book([{ body: 'a\n1\n', state: 'hidden' }]), XLSX),
    macro: put('macro.xlsx', book([{ body: 'a\n1\n' }], [['xl/vbaProject.bin', 'synthetic inert']]), XLSX),
    xlsAsXlsx: put('legacy.xlsx', makeCfb([{ name: 'Workbook', data: Buffer.alloc(5000) }]), XLSX),
  };
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const got = {};
  for (const [k, f] of Object.entries(F.books)) {
    const s = await srcOf(f);
    const c = await containerOf(s.id);
    got[k] = [c.outcome, c.code, c.reason, (await derivedOf(s.id)).length, (await excOf(s.id)).join()];
  }
  const host = (why) => ['HOST_PATH', 'CONVERSION_FAILED', why, 0, 'CONVERSION_FAILED/LOW'];
  assert.deepEqual(got, { formula: host('FORMULA'), external: host('EXTERNAL_LINK'), hidden: host('HIDDEN_SHEET'),
    macro: host('MACRO'), xlsAsXlsx: host('FORMAT_MISMATCH') });
  assert.equal(drive.conversions, conv, 'Drive converted none of them');
});

test('Word files go to the host path as text only; a macro project is flagged, never run', async () => {
  const types = (main) => ['[Content_Types].xml', '<Types><Override PartName="/word/document.xml" ContentType="'
    + `application/${main}.main+xml"/></Types>`];
  const W = 'vnd.openxmlformats-officedocument.wordprocessingml.document';
  F.docx = put('letter.docx', makeZip([types(W), ['word/document.xml', '<w:document/>']]), DOCX);
  F.vba = put('renamed.docx', makeZip([types(W), ['word/document.xml', '<w:document/>'],
    ['word/vbaProject.bin', 'synthetic']]), DOCX);
  F.docm = put('macro.docm', makeZip([types('vnd.ms-word.document.macroEnabled'),
    ['word/document.xml', '<w:document>macro</w:document>']]), DOCM);
  const wordDoc = (more, fill = 1) => makeCfb([{ name: 'WordDocument', data: Buffer.alloc(5000, fill) }, ...more]);
  F.doc = put('old.doc', wordDoc([{ name: 'Macros', children: [{ name: 'VBA', children: [] }] }]), 'application/msword');
  F.plainDoc = put('plain.doc', wordDoc([]), 'application/msword');
  // R1A2-REV-013: a compound file named .docx, and a package with no Word main part, are read as what they are
  F.docAsDocx = put('disguised.docx', wordDoc([], 2), DOCX);
  F.noMain = put('nomain.docx', makeZip([['word/document.xml', '<w:document/>']]), DOCX);
  const { res } = await processInbox();
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const got = {};
  for (const k of ['docx', 'vba', 'docm', 'doc', 'plainDoc', 'docAsDocx', 'noMain']) {
    const s = await srcOf(F[k]);
    const c = await containerOf(s.id);
    got[k] = [c.outcome, c.code, c.reason, c.macro_present, (await excOf(s.id)).join()];
  }
  const flagged = (reason) => ['HOST_PATH', 'TEXT_ONLY', reason, true, 'MACRO_PRESENT/MEDIUM'];
  assert.deepEqual(got, { docx: ['HOST_PATH', 'TEXT_ONLY', null, false, ''], vba: flagged(null), docm: flagged(null),
    doc: flagged(null), plainDoc: ['HOST_PATH', 'TEXT_ONLY', null, false, ''], docAsDocx: flagged('MACRO_SUSPECT'),
    noMain: flagged('MACRO_SUSPECT') });
});

// ------------------------------------------------------------------------------------------ the full-bytes path
test('a statement cell masking changed is read once from the verified bytes; the statement then imports', async () => {
  F.ymd = put('ymd.csv', `date,description,amount,ref\n20260305,Transfer from ${ACCT12},12345678,\n`
    + '20260320,Synthetic fee,-1.50,\n', 'text/csv');
  await processInbox();
  const s = await srcOf(F.ymd);
  assert.equal(s.processing_state, 'EXTRACTED');
  const imp = { source_id: s.id, account_id: FX.account_id, mapping_id: FX.mapping_id, period_start: '2026-03-01',
                period_end: '2026-03-31', opening: '0.00', closing: '12345676.50' };
  const refused = await call('statement_import', imp);
  assert.deepEqual([refused.ok, refused.code, refused.reason], [false, 'E-PARSER-FORMAT', 'MASKED']);
  const pr = await owner('parse_request', { source_id: s.id, mapping_id: FX.mapping_id });
  const { res, tools } = run();  // the request's wake-up: the run reads the copy's bytes for it
  assert.ok(tools.includes('agent_parse_source'));
  assert.equal(res.work.failed, 0, JSON.stringify(res));
  const done = await owner('parse_request', { source_id: s.id, mapping_id: FX.mapping_id });
  assert.deepEqual([done.parse_request_id, done.state, done.cells], [pr.parse_request_id, 'DONE', 3]);
  const st = await owner('statement_import', imp);
  assert.ok(st.statement_id);
});

test('a custody copy changed after registration is not read; the item stays in the work list', async () => {
  F.late = put('late.csv', 'date,amount\n2026-03-07,1.00\n', 'text/csv');
  await owner('intake_request', {});
  // the copy is changed by hand once K3 has registered it, before the work phase reads it
  hooks.fault = (tool, phase) => {
    if (tool !== 'agent_source_register' || phase !== 'after') return;
    const copy = [...drive.items.values()].find((i) => i.parent === PROC && i.name === 'late.csv');
    if (copy && copy.version === 1) drive.edit(copy.id, 'date,amount\n');
  };
  const { res } = run();
  hooks.fault = null;
  assert.deepEqual([res.requests[0].registered, res.work.failed, res.work.codes], [1, 1, ['E-PARSER-COPY']], JSON.stringify(res));
  assert.equal((await srcOf(F.late)).processing_state, 'NEW');
});

test('summary: the agent wrote only into the Processed root, deleted nothing; its records name no file', async () => {
  assert.deepEqual(drive.trashLog, []);
  assert.ok([...drive.items.values()].filter((i) => i.appProperties?.tfai_dsrc || i.appProperties?.tfai_conv)
    .every((i) => i.parent === PROC || drive.items.get(i.parent).parent === PROC));
  const last = props.getProperty('TFAI_IN_LAST');
  for (const name of ['statement.eml', 'archive.zip', 'invoice', 'ledger']) assert.ok(!logs.join('\n').includes(name), name);
  assert.ok(!last.includes('archive.zip'));
  writeFileSync(FX.out, JSON.stringify({ derived: (await q('SELECT count(*)::int AS n FROM tfai_derivation'))[0].n,
                                         containers: (await q('SELECT count(*)::int AS n FROM tfai_container'))[0].n }));
});
