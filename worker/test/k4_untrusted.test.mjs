// R1A2-REV-003, 004, 005, 006 and 013: the untrusted-file readers of the agent (agent/k4/intake.js) on adversarial
// synthetic inputs, without Drive or K3: K4's own ZIP reader and DEFLATE inflater, the HTML allow-list, the compound
// file reader, the Word macro check and the workbook check. Every input here is built by this file; synthetic only.
// The end-to-end cases (a refused container registers no member, a workbook goes to the host path) are in
// k4_formats.test.mjs against a real K3.
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { crc32, deflateRawSync } from 'node:zlib';
import { Utilities, loadScript, makeCfb } from './k4_stubs.mjs';

const BACKUP = fileURLToPath(new URL('../../agent/k4/backup.js', import.meta.url));
const INTAKE = fileURLToPath(new URL('../../agent/k4/intake.js', import.meta.url));
const k4 = loadScript([BACKUP, INTAKE], { Utilities, console });
const u8 = (b) => new Uint8Array(Buffer.from(b));
const same = (a, b) => Buffer.from(a).equals(Buffer.from(b));

// ------------------------------------------------------------------------------------------ a ZIP of chosen bytes
// entries: [name, data, o]; o: store, usize (declared), crc, flags, localName, extra (central), localExtra, lo (a
// central record pointing elsewhere), raw (the member's stored body as given), method
function zip(entries, o = {}) {
  const locals = [];
  const central = [];
  let off = o.prefix ? o.prefix.length : 0;
  const offs = [];
  for (const [name, data, e = {}] of entries) {
    const raw = Buffer.from(data ?? '');
    const nm = Buffer.from(name, 'utf8');
    const lnm = Buffer.from(e.localName ?? name, 'utf8');
    const method = e.method ?? (e.store || name.endsWith('/') ? 0 : 8);
    const body = e.raw ?? (method === 0 ? raw : deflateRawSync(raw));
    const flags = e.flags ?? (/[^\x00-\x7f]/.test(name) ? 0x800 : 0);
    const crc = e.crc ?? crc32(raw);
    const usize = e.usize ?? raw.length;
    const ext = e.extra ?? Buffer.alloc(0);
    const lext = e.localExtra ?? Buffer.alloc(0);
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(e.localFlags ?? flags, 6);
    lh.writeUInt16LE(method, 8); lh.writeUInt32LE(e.localCrc ?? crc, 14); lh.writeUInt32LE(body.length, 18);
    lh.writeUInt32LE(e.localUsize ?? usize, 22); lh.writeUInt16LE(lnm.length, 26); lh.writeUInt16LE(lext.length, 28);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(flags, 8);
    ch.writeUInt16LE(method, 10); ch.writeUInt32LE(crc, 16); ch.writeUInt32LE(body.length, 20);
    ch.writeUInt32LE(usize, 24); ch.writeUInt16LE(nm.length, 28); ch.writeUInt16LE(ext.length, 30);
    ch.writeUInt32LE(e.lo ?? off, 42);
    offs.push(off);
    locals.push(lh, lnm, lext, body);
    central.push(ch, nm, ext);
    off += 30 + lnm.length + lext.length + body.length;
  }
  const cd = Buffer.concat(central);
  const end = Buffer.alloc(22);
  const n = o.count ?? entries.length;
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(n, 8); end.writeUInt16LE(n, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(off, 16);
  return Buffer.concat([o.prefix ?? Buffer.alloc(0), ...locals, cd, end]);
}
const all = () => true;
const read = (buf, limits) => k4.inZipRead_(u8(buf), all, limits);
const why = (buf, limits) => read(buf, limits).why ?? null;
const PDF = Buffer.from('%PDF-1.4 synthetic member\n%%EOF\n');

// ------------------------------------------------------------------------------------------ DEFLATE
test('the inflater reads what zlib writes, at every level and with stored blocks, byte for byte', () => {
  const inputs = [Buffer.alloc(0), Buffer.from('synthetic'), randomBytes(70000),
    Buffer.from('Synthetic statement line 2026-03-05 12.34\n'.repeat(4000)), Buffer.alloc(300000, 7)];
  for (const raw of inputs) {
    for (const level of [0, 1, 6, 9]) {
      const z = deflateRawSync(raw, { level });
      const r = k4.inInflate_(u8(z), 0, z.length, raw.length);
      assert.equal(r.why, undefined, `level ${level} size ${raw.length}`);
      assert.ok(same(r.data, raw));
    }
  }
});

test('the inflater never writes past the declared size: an understated size stops at it (a 64 MiB bomb, 1 KiB cap)', () => {
  const bomb = deflateRawSync(Buffer.alloc(64 * 1024 * 1024), { level: 9 });
  const t0 = process.hrtime.bigint();
  const r = k4.inInflate_(u8(bomb), 0, bomb.length, 1024);
  const ms = Number(process.hrtime.bigint() - t0) / 1e6;
  assert.equal(r.why, 'SIZE');
  assert.ok(ms < 1000, `stopped after ${ms} ms`);
  const raw = Buffer.from('synthetic understated member');
  const z = deflateRawSync(raw);
  assert.equal(k4.inInflate_(u8(z), 0, z.length, raw.length - 1).why, 'SIZE');
  assert.equal(k4.inInflate_(u8(z), 0, z.length, raw.length + 1).why, 'FORMAT');  // overstated
  assert.equal(k4.inInflate_(u8(z), 0, z.length - 1, raw.length).why, 'FORMAT');  // truncated
  const tail = Buffer.concat([z, Buffer.from([0])]);
  assert.equal(k4.inInflate_(u8(tail), 0, tail.length, raw.length).why, 'FORMAT');  // data after the stream
  assert.equal(k4.inInflate_(u8([0xff, 0xff, 0xff]), 0, 3, 10).why, 'FORMAT');      // block type 3
});

// ------------------------------------------------------------------------------------------ ZIP
test('a well-formed archive is read whole: names, sizes, data, a directory entry', () => {
  const z = read(zip([['docs/', ''], ['docs/a.pdf', PDF], ['b.csv', 'date,amount\n2026-03-01,1.00\n', { store: true }]]));
  assert.equal(z.why, undefined);
  assert.deepEqual(JSON.parse(JSON.stringify(z.entries.map((e) => [e.name, e.dir, e.usize]))),
    [['docs/', true, 0], ['docs/a.pdf', false, PDF.length], ['b.csv', false, 28]]);
  assert.ok(same(z.entries[1].data, PDF));
});

test('an archive is refused whole for each unsafe or inconsistent structure (R1A2-REV-004)', () => {
  const big = Buffer.alloc(4096, 1);
  const cases = {
    understated: [zip([['a.pdf', PDF], ['b.txt', big, { usize: 100 }]]), 'SIZE'],
    overstated: [zip([['a.txt', 'synthetic', { usize: 20 }]]), 'FORMAT'],
    crc: [zip([['a.pdf', PDF, { crc: 12345 }]]), 'CRC'],
    localName: [zip([['a.pdf', PDF, { localName: 'b.pdf' }]]), 'HEADER'],
    localSize: [zip([['a.pdf', PDF, { localUsize: 3 }]]), 'HEADER'],
    localCrc: [zip([['a.pdf', PDF, { localCrc: 7 }]]), 'HEADER'],
    localFlags: [zip([['a.pdf', PDF, { localFlags: 2 }]]), 'HEADER'],
    duplicate: [zip([['Report.pdf', PDF], ['report.PDF', PDF]]), 'DUPLICATE'],
    duplicateNfc: [zip([['caf\u00e9.pdf', PDF], ['cafe\u0301.pdf', PDF]]), 'DUPLICATE'],
    parent: [zip([['../evil.pdf', PDF]]), 'PATH'],
    inner: [zip([['docs/../../evil.pdf', PDF]]), 'PATH'],
    absolute: [zip([['/etc/evil.pdf', PDF]]), 'PATH'],
    drive: [zip([['C:/evil.pdf', PDF]]), 'PATH'],
    backslash: [zip([['docs\\evil.pdf', PDF]]), 'PATH'],
    control: [zip([['a\u0001.pdf', PDF]]), 'PATH'],
    emptySegment: [zip([['docs//a.pdf', PDF]]), 'PATH'],
    undeclaredUtf8: [zip([['caf\u00e9.pdf', PDF, { flags: 0 }]]), 'NAME'],
    encrypted: [zip([['a.pdf', PDF, { flags: 1 }]]), 'ENCRYPTED'],
    strongEncryption: [zip([['a.pdf', PDF, { flags: 0x40 }]]), 'ENCRYPTED'],
    unknownFlag: [zip([['a.pdf', PDF, { flags: 0x2000 }]]), 'FLAGS'],
    method: [zip([['a.pdf', PDF, { method: 12, raw: PDF }]]), 'METHOD'],
    zip64: [zip([['a.pdf', PDF, { extra: Buffer.from([1, 0, 0, 0]) }]]), 'ZIP64'],
    zip64Local: [zip([['a.pdf', PDF, { localExtra: Buffer.from([1, 0, 0, 0]) }]]), 'ZIP64'],
    storedSizes: [zip([['a.txt', 'synthetic', { store: true, usize: 4 }]]), 'HEADER'],
    prefixed: [zip([['a.pdf', PDF]], { prefix: Buffer.from('synthetic prefix') }), 'FORMAT'],
    count: [zip([['a.pdf', PDF]], { count: 2 }), 'FORMAT'],
    truncated: [zip([['a.pdf', PDF]]).subarray(0, 40), 'FORMAT'],
  };
  const got = {};
  for (const [k, [buf]] of Object.entries(cases)) got[k] = why(buf);
  assert.deepEqual(got, Object.fromEntries(Object.entries(cases).map(([k, [, w]]) => [k, w])));
});

test('two members whose data overlap (one local header inside another member) are refused', () => {
  // member b's local header and data sit inside member a's stored data; both central records are well formed
  const inner = zip([['b.txt', 'synthetic overlapped member', { store: true }]]);
  const bLocal = inner.subarray(0, 30 + 5 + 27);
  const a = Buffer.concat([Buffer.from('xx'), bLocal]);
  const buf = zip([['a.bin', a, { store: true }], ['b.txt', 'synthetic overlapped member', { store: true, lo: 30 + 5 + 2 }]]);
  // the central record of b points into a's data; its own local copy after a is never referenced
  assert.equal(why(buf), 'OVERLAP');
});

test('the member count and the declared total are bounded before anything is inflated', () => {
  const many = zip(Array.from({ length: 6 }, (_, i) => [`m${i}.txt`, `synthetic ${i}`]));
  assert.equal(why(many, { members: 5, bytes: 1e6 }), 'MEMBERS');
  const bomb = deflateRawSync(Buffer.alloc(8 * 1024 * 1024));
  const huge = zip([['z.txt', '', { raw: bomb, usize: 8 * 1024 * 1024, crc: crc32(Buffer.alloc(8 * 1024 * 1024)) }]]);
  assert.equal(why(huge, { members: 5, bytes: 1024 }), 'SIZE');
  assert.equal(why(zip([['z.txt', '', { raw: bomb, usize: 21 * 1024 * 1024 }]])), 'MEMBER_SIZE');
  assert.equal(why(many, { members: 6, bytes: 1e6 }), null);
});

// ------------------------------------------------------------------------------------------ HTML
const ALLOWED = /^<!DOCTYPE html><html><body>(?:[^<]|<\/?(?:p|br|h[1-6]|ul|ol|li|table|thead|tbody|tfoot|tr|th|td|caption|b|strong|i|em|u)>)*<\/body><\/html>$/;

test('the HTML allow-list keeps text and the allowed elements, with no attribute, and nothing that fetches (R1A2-REV-003)', () => {
  const html = '<html><head><title>t</title><style>@import url(https://example.invalid/a.css); p{background:url(x.png)}'
    + '</style><link rel="stylesheet" href="https://example.invalid/b.css"><meta http-equiv="refresh" content="0;url=x">'
    + '<base href="https://example.invalid/"></head><body background="https://example.invalid/bg.png">'
    + '<div class="x" style="background-image:url(https://example.invalid/c.png)">Synthetic invoice SYN-7</div>'
    + '<p onclick="alert(1)" title="t">Total: <b data-x="1">35.25 CAD</b></p>'
    + '<img src="https://example.invalid/track.png?u=1" width="1"><img src="data:image/png;base64,AAAA" alt="logo">'
    + '<a href="javascript:alert(1)">bad anchor</a> <a href="https://example.invalid/pay">pay here</a>'
    + '<a href="data:text/html,<script>x</script>">third anchor</a>'
    + '<script>document.write("<img src=x>")</script><iframe src="https://example.invalid/f"></iframe>'
    + '<object data="https://example.invalid/o"></object><embed src="x.swf"><svg><image href="https://example.invalid/s"/></svg>'
    + '<math><mi>x</mi></math><form action="https://example.invalid/post"><input name="q" value="v"></form>'
    + '<table border="1" background="x.png"><tr><td style="color:red">2026-03-05</td><td>12.34</td></tr></table>'
    + '<p>unclosed <i>nesting <b>wrong</i> here</b><custom-tag foo="bar">kept text</custom-tag>'
    + '<!-- <img src="https://example.invalid/comment.png"> --><![CDATA[<img src=x>]]>'
    + '<p>5 < 6 &amp; 7 > 3 & caf\u00e9 \u{1F600}</p><textarea><img src=x></textarea>'
    + '<sCrIpT >evil()</ScRiPt ><img/src="x"onerror=alert(1)>"<a href=\'https://example.invalid/q?a=1&amp;b=2\'>q</a>'
    + '</body></html>';
  const out = k4.inSanitize_(html);
  assert.match(out, ALLOWED);
  for (const bad of ['javascript:', 'data:', 'url(', '@import', 'src=', 'href=', 'style', 'onclick', 'onerror',
    'background', 'script', 'iframe', 'object', 'embed', 'svg', 'math', 'form', 'input', 'meta', 'base', 'link',
    'title', 'textarea', 'evil', '<img', 'alert']) {
    assert.ok(!out.toLowerCase().includes(bad), `${bad} left in ${out}`);
  }
  for (const kept of ['Synthetic invoice SYN-7', '<b>35.25 CAD</b>', '[image: track.png]', '[image: logo]',
    'pay here (https://example.invalid/pay)', 'bad anchor (address not shown)', 'third anchor (address not shown)', '<td>2026-03-05</td><td>12.34</td>',
    'kept text', '5 &lt; 6 &amp; 7 &gt; 3 &amp; caf&#233; &#128512;', '[image: inline]']) {
    assert.ok(out.includes(kept), `${kept} missing in ${out}`);
  }
  assert.ok(!/[^\x00-\x7f]/.test(out), 'the output is ASCII');
  assert.equal(k4.inSanitize_(out), out, 'the allow-list is a fixed point');
  assert.equal(k4.TFAI_HTML.VERSION, 'HTML-ALLOW@2');
});

test('malformed markup cannot open a tag or an attribute in the output', () => {
  for (const html of ['<p', '<p class="x', '<b>x', '</p></p></table>', '<<script>>alert(1)<</script>',
    '<a href="https://x.invalid">never closed', '<p>"><img src=x onerror=alert(1)>', '<div><p><div>', '\u0000<p>\u0007x']) {
    assert.match(k4.inSanitize_(html), ALLOWED, html);
  }
});

// ------------------------------------------------------------------------------------------ Office files
const DOC = 'application/msword';
const DOCX = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const DOCM = 'application/vnd.ms-word.document.macroEnabled.12';
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const XLS = 'application/vnd.ms-excel';
const types = (main, extra = '') => '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/'
  + `package/2006/content-types">${extra}<Override PartName="/word/document.xml" ContentType="${main}"/></Types>`;
const WMAIN = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml';
const docx = (extra = [], ct = types(WMAIN)) => zip([['[Content_Types].xml', ct], ['word/document.xml',
  '<w:document><w:body><w:p><w:r><w:t>Synthetic</w:t></w:r></w:p></w:body></w:document>'], ...extra]);
const word = (buf, type) => JSON.parse(JSON.stringify(k4.inWordMacro_(u8(buf), type)));
const wordDoc = (more = []) => makeCfb([{ name: 'WordDocument', data: Buffer.alloc(5000, 1) },
  { name: '1Table', data: Buffer.alloc(200, 2) }, ...more]);

test('the compound file reader reads the directory tree and both regular and mini streams', () => {
  const big = randomBytes(9000);
  const small = Buffer.from('synthetic small stream');
  const c = k4.inCfb_(u8(makeCfb([{ name: 'Workbook', data: big }, { name: 'Small', data: small },
    { name: 'Macros', children: [{ name: 'VBA', children: [{ name: 'dir', data: 'x' }] }] }])));
  assert.deepEqual([...c.top].sort(), ['macros', 'small', 'workbook']);
  assert.deepEqual([...c.names].sort(), ['dir', 'macros', 'small', 'vba', 'workbook']);
  assert.ok(same(c.stream('workbook'), big));
  assert.ok(same(c.stream('small'), small));
  assert.equal(c.stream('vba'), null);  // not under the root
  assert.equal(k4.inCfb_(u8(Buffer.concat([Buffer.from('d0cf11e0a1b11ae1', 'hex'), Buffer.alloc(600)]))), null);
});

test('a Word file\'s format comes from its bytes; macros are found in either format; a mismatch is MACRO_SUSPECT (R1A2-REV-013)', () => {
  const got = {
    doc: word(wordDoc(), DOC),
    docMacro: word(wordDoc([{ name: 'Macros', children: [{ name: 'VBA', children: [{ name: 'dir', data: 'x' }] },
      { name: 'PROJECT', data: 'ID="{0}"' }] }]), DOC),
    docNotWord: word(makeCfb([{ name: 'Workbook', data: Buffer.alloc(5000) }]), DOC),
    docAsDocx: word(wordDoc([{ name: 'Macros', children: [] }]), DOCX),
    docxAsDoc: word(docx(), DOC),
    docx: word(docx(), DOCX),
    docxVba: word(docx([['word/vbaProject.bin', 'synthetic inert']]), DOCX),
    docxVbaData: word(docx([['word/vbaData.xml', '<x/>']]), DOCX),
    docxMacroType: word(docx([], types('application/vnd.ms-word.document.macroEnabled.main+xml')), DOCM),
    docxNoTypes: word(zip([['word/document.xml', '<w:document/>']]), DOCX),
    docxSheet: word(docx([], types('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml')), DOCX),
    docxBroken: word(zip([['[Content_Types].xml', types(WMAIN), { crc: 1 }]]), DOCX),
    text: word(Buffer.from('synthetic plain text, not a Word file'), DOCX),
  };
  const ok = { macro: false, suspect: false };
  const macro = { macro: true, suspect: false };
  const suspect = { macro: false, suspect: true };
  assert.deepEqual(got, { doc: ok, docMacro: macro, docNotWord: suspect, docAsDocx: suspect, docxAsDoc: suspect,
    docx: ok, docxVba: macro, docxVbaData: macro, docxMacroType: macro, docxNoTypes: suspect, docxSheet: suspect,
    docxBroken: suspect, text: suspect });
});

const sheetXml = (cells) => `<worksheet><sheetData><row r="1">${cells}</row></sheetData></worksheet>`;
const xlsx = ({ sheets = ['<sheet name="S" sheetId="1" r:id="rId1"/>'], ws = [sheetXml('<c r="A1"><v>1</v></c>')],
  extra = [], ct = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml', wbExtra = '' } = {}) =>
  zip([['[Content_Types].xml', `<Types><Override PartName="/xl/workbook.xml" ContentType="${ct}"/></Types>`],
    ['xl/workbook.xml', `<workbook><sheets>${sheets.join('')}</sheets>${wbExtra}</workbook>`],
    ...ws.map((w, i) => [`xl/worksheets/sheet${i + 1}.xml`, w]), ...extra]);
const rec = (type, data) => { const h = Buffer.alloc(4); h.writeUInt16LE(type, 0); h.writeUInt16LE(data.length, 2); return Buffer.concat([h, data]); };
const bof = (dt) => { const d = Buffer.alloc(16); d.writeUInt16LE(0x0600, 0); d.writeUInt16LE(dt, 2); return rec(0x0809, d); };
const sheet = (hidden = 0) => rec(0x0085, Buffer.concat([Buffer.from([0, 0, 0, 0, hidden, 0, 1, 0]), Buffer.from('S')]));
const number = rec(0x0203, Buffer.alloc(14));
const biff = (...r) => makeCfb([{ name: 'Workbook', data: Buffer.concat([bof(5), ...r, rec(0x000a, Buffer.alloc(0))]) }]);
const book = (buf, type) => k4.inWorkbookCheck_(u8(buf), type);

test('a workbook converts only as one visible sheet of stored values; anything else names its reason (R1A2-REV-006)', () => {
  const got = {
    xlsx: book(xlsx(), XLSX),
    formula: book(xlsx({ ws: [sheetXml('<c r="A1"><f>NOW()</f><v>1</v></c>')] }), XLSX),
    sharedFormula: book(xlsx({ ws: [sheetXml('<c r="A1"><x:f t="shared" si="0"/><v>1</v></c>')] }), XLSX),
    calcChain: book(xlsx({ extra: [['xl/calcChain.xml', '<calcChain/>']] }), XLSX),
    externalPart: book(xlsx({ extra: [['xl/externalLinks/externalLink1.xml', '<externalLink/>']] }), XLSX),
    externalRef: book(xlsx({ wbExtra: '<externalReferences><externalReference r:id="rId9"/></externalReferences>' }), XLSX),
    externalName: book(xlsx({ wbExtra: '<definedNames><definedName name="x">[1]Sheet1!$A$1</definedName></definedNames>' }), XLSX),
    connection: book(xlsx({ extra: [['xl/connections.xml', '<connections/>']] }), XLSX),
    hidden: book(xlsx({ sheets: ['<sheet name="S" sheetId="1" state="hidden" r:id="rId1"/>'] }), XLSX),
    veryHidden: book(xlsx({ sheets: ['<sheet name="S" sheetId="1" state="veryHidden" r:id="rId1"/>'] }), XLSX),
    twoSheets: book(xlsx({ sheets: ['<sheet name="A" sheetId="1"/>', '<sheet name="B" sheetId="2"/>'],
      ws: [sheetXml(''), sheetXml('')] }), XLSX),
    macro: book(xlsx({ extra: [['xl/vbaProject.bin', 'synthetic inert']] }), XLSX),
    noWorkbook: book(zip([['[Content_Types].xml', '<Types/>']]), XLSX),
    xlsAsXlsx: book(biff(sheet(), number), XLSX),
    xls: book(biff(sheet(), bof(0x10), number), XLS),
    xlsFormula: book(biff(sheet(), bof(0x10), rec(0x0006, Buffer.alloc(22))), XLS),
    xlsShared: book(biff(sheet(), bof(0x10), rec(0x04bc, Buffer.alloc(10))), XLS),
    xlsHidden: book(biff(sheet(1), number), XLS),
    xlsTwo: book(biff(sheet(), sheet(), number), XLS),
    xlsExternal: book(biff(rec(0x01ae, Buffer.from([1, 0, 4, 0, 0x41])), sheet(), number), XLS),
    xlsSelfRef: book(biff(rec(0x01ae, Buffer.from([1, 0, 1, 4])), sheet(), number), XLS),
    xlsEncrypted: book(biff(rec(0x002f, Buffer.alloc(6)), sheet()), XLS),
    xlsMacro: book(makeCfb([{ name: 'Workbook', data: Buffer.concat([bof(5), sheet()]) },
      { name: '_VBA_PROJECT_CUR', children: [{ name: 'VBA', children: [] }] }]), XLS),
    biff5: book(makeCfb([{ name: 'Book', data: Buffer.alloc(100) }]), XLS),
    garbage: book(Buffer.from('synthetic, not a workbook'), XLSX),
  };
  assert.deepEqual(got, { xlsx: null, formula: 'FORMULA', sharedFormula: 'FORMULA', calcChain: 'FORMULA',
    externalPart: 'EXTERNAL_LINK', externalRef: 'EXTERNAL_LINK', externalName: 'EXTERNAL_LINK',
    connection: 'EXTERNAL_LINK', hidden: 'HIDDEN_SHEET', veryHidden: 'HIDDEN_SHEET', twoSheets: 'MULTI_SHEET',
    macro: 'MACRO', noWorkbook: 'UNREADABLE', xlsAsXlsx: 'FORMAT_MISMATCH', xls: null, xlsFormula: 'FORMULA',
    xlsShared: 'FORMULA', xlsHidden: 'HIDDEN_SHEET', xlsTwo: 'MULTI_SHEET', xlsExternal: 'EXTERNAL_LINK',
    xlsSelfRef: null, xlsEncrypted: 'ENCRYPTED', xlsMacro: 'MACRO', biff5: 'LEGACY_FORMAT', garbage: 'UNREADABLE' });
});

test('workbook checks hold under any valid namespace prefix; a stored-value book with prefixes still passes (REL-R1-REV-004)', () => {
  const ns = (prefix) => ({
    formula: book(xlsx({ ws: [`<${prefix}:worksheet><${prefix}:sheetData><${prefix}:row r="1"><${prefix}:c r="A1">`
      + `<${prefix}:f>NOW()</${prefix}:f><${prefix}:v>1</${prefix}:v></${prefix}:c></${prefix}:row></${prefix}:sheetData></${prefix}:worksheet>`] }), XLSX),
    hidden: book(xlsx({ sheets: [`<${prefix}:sheet name="S" sheetId="1" state="hidden" r:id="rId1"/>`] }), XLSX),
    externalRef: book(xlsx({ wbExtra: `<${prefix}:externalReferences><${prefix}:externalReference r:id="rId9"/></${prefix}:externalReferences>` }), XLSX),
    externalName: book(xlsx({ wbExtra: `<${prefix}:definedNames><${prefix}:definedName name="x">[1]Sheet1!$A$1</${prefix}:definedName></${prefix}:definedNames>` }), XLSX),
    twoSheets: book(xlsx({ sheets: [`<${prefix}:sheet name="A" sheetId="1"/>`, `<${prefix}:sheet name="B" sheetId="2"/>`],
      ws: [sheetXml('')] }), XLSX),
    values: book(xlsx({ sheets: [`<${prefix}:sheet name="S" sheetId="1" r:id="rId1"/>`],
      ws: [`<${prefix}:worksheet><${prefix}:sheetData><${prefix}:row r="1"><${prefix}:c r="A1"><${prefix}:v>1</${prefix}:v></${prefix}:c></${prefix}:row></${prefix}:sheetData></${prefix}:worksheet>`] }), XLSX),
  });
  const want = { formula: 'FORMULA', hidden: 'HIDDEN_SHEET', externalRef: 'EXTERNAL_LINK', externalName: 'EXTERNAL_LINK',
    twoSheets: 'MULTI_SHEET', values: null };
  for (const prefix of ['x', 's.ml', 'x-1', 'ns_2', 'é', 'a.b-c_d']) assert.deepEqual(ns(prefix), want, prefix);
});

test('a hidden sheet or external name is found in any XML encoding; visible sheets and constants still pass (REL-R1-VER-002)', () => {
  const sheet = (attrs) => book(xlsx({ sheets: [`<sheet name="S" sheetId="1" ${attrs} r:id="rId1"/>`] }), XLSX);
  const name = (body) => book(xlsx({ wbExtra: `<definedNames><definedName name="x">${body}</definedName></definedNames>` }), XLSX);
  const hidden = {
    decimal: sheet('state="&#104;idden"'), hex: sheet('state="&#x68;&#x69;dden"'), mid: sheet("state='hid&#100;en'"),
    veryHidden: sheet('state="very&#x48;idden"'), spaced: sheet('state=" &#32;hidden"'),
    unknown: sheet('state="secret"'), malformed: sheet('state="&#xZZ;hidden"'), bare: sheet('state="&hidden"'),
    gtBefore: sheet('name2="a>b" state="hidden"'),
    prefixed: book(xlsx({ sheets: ['<x:sheet name="S" sheetId="1" state="&#x76;eryHidden" r:id="rId1"/>'] }), XLSX),
  };
  for (const [k, v] of Object.entries(hidden)) assert.equal(v, 'HIDDEN_SHEET', k);
  assert.deepEqual({
    visible: sheet('state="visible"'), encodedVisible: sheet('state="&#118;isible"'), none: sheet(''),
    externalEncoded: name('&#91;1]Sheet1!$A$1'), externalHex: name('&#x5b;1]Sheet1!$A$1'),
    externalBad: name('&#x5bq;1]Sheet1'), constant: name('42'), localRef: name('Sheet1!$A$1'),
    formula: book(xlsx({ ws: [sheetXml('<c r="A1"><f>1+1</f><v>2</v></c>')] }), XLSX),
  }, { visible: null, encodedVisible: null, none: null, externalEncoded: 'EXTERNAL_LINK', externalHex: 'EXTERNAL_LINK',
    externalBad: 'EXTERNAL_LINK', constant: null, localRef: null, formula: 'FORMULA' });
});

test('the versions of the readers are recorded with every derivation', () => {
  assert.deepEqual([k4.TFAI_IN.ZIP_METHOD, k4.TFAI_HTML.VERSION], ['ZIP@2', 'HTML-ALLOW@2']);
});
