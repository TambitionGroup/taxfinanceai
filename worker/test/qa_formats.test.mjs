// WP-03 increment G2: the QA-only format check (release/qa/qa_formats.js) run on the synthetic fixture set with the
// stand-ins of k4_stubs.mjs, as the Owner runs it on real Drive in a project of its own (backup.js, intake.js, then
// qa_formats.js). Its summary here is the expected result of the real-Drive run, field for field except what Google
// itself makes (the printed HTML's PDF, the converted Sheet's CSV), which the real run reports. Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { ContentService, FakeClock, FakeDrive, Utilities, loadScript, lockService, printed, properties, scriptApp }
  from './k4_stubs.mjs';

const FX = JSON.parse(process.env.TFAI_QAF_FIXTURE ?? '{}');
const MANIFEST = FX.dir ? JSON.parse(readFileSync(join(FX.dir, 'manifest.json'), 'utf8')) : { files: [] };
const path = (p) => fileURLToPath(new URL(p, import.meta.url));

const drive = new FakeDrive();
const IN = drive.mkdir(drive.root, 'TFAI QA Formats In', { id: 'synthQafIn00001' });
const OUT = drive.mkdir(drive.root, 'TFAI QA Formats Out', { id: 'synthQafOut0001' });
const props = properties({ TFAI_QAF_IN: IN, TFAI_QAF_OUT: OUT });
const fetched = [];
const exportOf = drive.exportHandler('synthetic-oauth-token');
const UrlFetchApp = { fetch: (url, opts) => {  // Drive's export endpoint only, as the agent calls it (inExport_)
  fetched.push(String(url).replace(/\/files\/[^/]+\//, '/files/<id>/'));
  const g = exportOf(url, opts);
  return { getResponseCode: () => g.status, getContent: () => [...g.bytes].map((b) => (b > 127 ? b - 256 : b)),
           getContentText: () => g.bytes.toString('utf8'), getHeaders: () => ({}) };
} };
const { ScriptApp } = scriptApp();
const logs = [];
const { DriveApp, Drive } = drive.services();
const clock = new FakeClock();
const k4 = loadScript([path('../../agent/k4/backup.js'), path('../../agent/k4/intake.js'),
  path('../../release/qa/qa_formats.js')], {
  DriveApp, Drive, Utilities, UrlFetchApp, ScriptApp, ContentService, LockService: lockService().LockService,
  PropertiesService: { getScriptProperties: () => props }, console: { log: (s) => logs.push(String(s)) },
  Date: clock.dateClass(), encodeURIComponent });

let out;
test('the check reads the 17 fixtures with the agent\'s own functions and calls neither K2 nor K3', () => {
  for (const f of MANIFEST.files) drive.mkfile(IN, f.name, readFileSync(join(FX.dir, f.name)), { mimeType: f.media_type });
  const before = [...drive.items.values()].filter((i) => i.parent === IN).map((i) => [i.name, i.version]);
  out = JSON.parse(JSON.stringify(k4.tfaiQaFormats()));
  assert.equal(out.tfai, 'TFAI-QA-FORMATS v1');
  assert.deepEqual(Object.keys(out.files), MANIFEST.files.map((f) => f.name).sort());
  // the only fetches are Drive exports of the converted Sheets; the inputs are unchanged; outputs only in OUT
  assert.ok(fetched.every((u) => u.startsWith('https://www.googleapis.com/drive/v3/files/<id>/export')), fetched.join());
  assert.deepEqual([...drive.items.values()].filter((i) => i.parent === IN).map((i) => [i.name, i.version]), before);
  assert.deepEqual(drive.trashLog, []);
  assert.ok([...drive.items.values()].filter((i) => i.appProperties?.tfai_dsrc || i.appProperties?.tfai_conv)
    .every((i) => i.parent === OUT));
  // the archive three deep is refused by the agent before it is read (R1A2-REV-004): K3's own bound is never reached
  assert.deepEqual(out.refusals, []);
  // the log line is the summary; it names no Drive id
  assert.equal(logs.length, 1);
  assert.ok(!logs[0].includes(IN) && !logs[0].includes(OUT) && !/"file_id"/.test(logs[0]));
});

test('each fixture ends as the local end-to-end test shows', () => {
  const F = out.files;
  const close = (n) => F[n].close && [F[n].close.outcome, F[n].close.code, F[n].close.reason, F[n].close.members,
    F[n].close.skipped, F[n].close.macro];
  assert.deepEqual(close('archive.zip'), ['EXPANDED', null, 'SKIPPED', 3, 1, false]);
  assert.deepEqual(F['archive.zip'].derived.map((d) => [d.path, d.depth]),
    [['docs/member-a.pdf', 1], ['inner.zip', 1], ['member-b.csv', 1]]);
  assert.deepEqual(F['archive.zip'].derived[1].derived.map((d) => [d.path, d.depth]), [['member-c.pdf', 2]]);
  assert.deepEqual(F['archive.zip'].derived[2].parsed.bytes, 69);
  for (const [n, why] of [['zip-members.zip', 'MEMBERS'], ['zip-member-size.zip', 'MEMBER_SIZE'],
    ['zip-total-size.zip', 'SIZE'], ['zip-encrypted.zip', 'ENCRYPTED'], ['zip-method.zip', 'METHOD'],
    ['zip-broken.zip', 'FORMAT']]) {
    assert.deepEqual([close(n), F[n].derived], [['REFUSED', 'CONTAINER_LIMIT', why, 0, 0, false], undefined], n);
  }
  const l2 = F['zip-depth.zip'].derived[0];
  assert.deepEqual([l2.path, l2.depth, l2.derived[0].path, l2.derived[0].depth, l2.derived[0].close.reason],
    ['level2.zip', 1, 'level3.zip', 2, 'DEPTH']);
  assert.deepEqual(close('mail.eml'), ['EXPANDED', null, null, 5, 0, false]);
  assert.deepEqual(F['mail.eml'].derived.map((d) => [d.method, d.path]).sort(), [['EML_HTML_PDF', 'body.pdf'],
    ['EML_TEXT', 'body.txt'], ['MIME_DECODE', 'SYN-INV-7.pdf'], ['MIME_DECODE', 'forwarded.eml'],
    ['MIME_DECODE', 'payment.csv']]);
  assert.deepEqual(close('mail-parts.eml').slice(0, 3), ['REFUSED', 'MIME_LIMIT', 'PARTS']);
  assert.deepEqual(close('mail-malformed.eml').slice(0, 2), ['REFUSED', 'MIME_MALFORMED']);
  assert.deepEqual(close('letter.docx'), ['HOST_PATH', 'TEXT_ONLY', null, 0, 0, false]);
  assert.deepEqual(close('letter.docm'), ['HOST_PATH', 'TEXT_ONLY', null, 0, 0, true]);
  assert.deepEqual(close('statement-2sheets.xlsx').slice(0, 2), ['HOST_PATH', 'MULTI_SHEET']);
  assert.deepEqual(close('statement.xlsx'), ['EXPANDED', null, null, 1, 0, false]);
  const [sheet] = F['statement.xlsx'].derived;
  assert.deepEqual([sheet.method, sheet.path, sheet.mime], ['DRIVE_CONVERT_CSV', 'sheet-1.csv', 'text/csv']);
  assert.equal(sheet.text, 'date,description,amount,ref\r\n2026-03-05,Synthetic customer deposit,200,SYN-R1\r\n'
    + '2026-03-12,Synthetic supplier payment,-35.25,SYN-R2\r\n2026-03-20,Synthetic bank fee,-14.75,SYN-R3');
  const csv = MANIFEST.files.find((f) => f.name === 'statement.csv');
  assert.deepEqual(F['statement.csv'].parsed, { bytes: csv.size, sha256: csv.sha256 });
  assert.deepEqual(F['statement.pdf'], { drive_mime: 'application/pdf' });  // the host's, not the agent's
  // the printed HTML holds no remote or active content
  const html = printed.find((p) => p.includes('SYN-INV-7'));
  for (const bad of ['example.invalid', '<script', 'onclick', '<img', '<form']) assert.ok(!html.includes(bad), bad);
  writeFileSync(FX.out, `${JSON.stringify(out)}\n`);
});
