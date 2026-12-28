// Next version, step 4 (R-070): the reader of the text of a PDF (agent/k4/reader.js), run unchanged in a Node vm. The PDF files are made
// here, line by line, so that what is printed is known; k4_reader_pages.json holds pages of a ledger report with the text that the server
// is given for them (tests/test_year_import.py takes its input from the same pages). Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { deflateSync } from 'node:zlib';
import { loadScript } from './k4_stubs.mjs';

const agent = (name) => fileURLToPath(new URL(`../../agent/k4/${name}`, import.meta.url));
const k4 = loadScript([agent('backup.js'), agent('intake.js'), agent('reader.js')], { console: { log() {} } });
const HELD = JSON.parse(readFileSync(new URL('./k4_reader_pages.json', import.meta.url), 'utf8'));
const HEAD = ['Date', 'Description', 'Debit', 'Credit', 'Balance'];

const read = (bytes) => JSON.parse(JSON.stringify(k4.rdRead_(new Uint8Array(bytes))));
const widthOf = (t, size) => [...t].reduce((w, c) => w + (k4.TFAI_RD.HELV[c.charCodeAt(0) - 32] ?? 556), 0) * size / 1000;

// ------------------------------------------------------------------------------------------ a PDF
const GID = (c) => c.codePointAt(0) + 3;  // the number of a glyph is not the number of its character
const hex = (n) => n.toString(16).padStart(4, '0');
const escaped = (t) => t.replace(/[\\()]/g, (c) => `\\${c}`);

// one text at a place; wide: numbers of glyphs of a Type 0 font, in pieces with a kerning between them
function shown(t, wide) {
  if (!wide) return `(${escaped(t)}) Tj`;
  const cut = Math.ceil(t.length / 2);
  const part = (s) => `<${[...s].map((c) => hex(GID(c))).join('')}>`;
  return t.length > 3 ? `[${part(t.slice(0, cut))} -12 ${part(t.slice(cut))}] TJ` : `${part(t)} Tj`;
}

// pages: [[{ y, size, at: [[x, text, right]] }]]; x is the right edge where right is set
function pdf(pages, { wide = false, packed = false, encrypted = false, rotate = 0, toUnicode = true } = {}) {
  const objects = [null];  // [number] = { d, stream }
  const add = (d, stream) => objects.push({ d, stream }) - 1;
  const catalog = add('');
  const tree = add('');
  let font;
  if (wide) {
    const chars = Array.from({ length: 95 }, (_, i) => String.fromCharCode(32 + i));
    const map = add('<< /Filter /FlateDecode', deflateSync(Buffer.from('/CIDInit /ProcSet findresource begin 1 begincmap\n'
      + '1 begincodespacerange <0000> <FFFF> endcodespacerange\n'
      + `1 beginbfrange <${hex(35)}> <${hex(35 + 64)}> <0020> endbfrange\n`
      + `30 beginbfchar ${chars.slice(65).map((c) => `<${hex(GID(c))}> <${hex(c.charCodeAt(0))}>`).join('\n')} endbfchar\nendcmap end`)));
    const down = add(`<< /Type /Font /Subtype /CIDFontType2 /BaseFont /AAAAAA+Synthetic /DW 1000 /W [35 [${k4.TFAI_RD.HELV.join(' ')}]] >>`);
    font = add(`<< /Type /Font /Subtype /Type0 /BaseFont /AAAAAA+Synthetic /Encoding /Identity-H /DescendantFonts [${down} 0 R]`
      + `${toUnicode ? ` /ToUnicode ${map} 0 R` : ''} >>`);
  } else {
    font = add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>');
  }
  const kids = pages.map((lines) => {
    const body = lines.flatMap(({ y, size = 9, at }) => at.map(([x, t, right]) => {
      const left = right ? x - widthOf(t, size) : x;
      const [a, b, c, d, e, f] = rotate === 90 ? [0, 1, -1, 0, 792 - y, left] : [1, 0, 0, 1, left, y];
      return `BT /F1 ${size} Tf ${a} ${b} ${c} ${d} ${e.toFixed(2)} ${f.toFixed(2)} Tm ${shown(t, wide)} ET`;
    })).join('\n');
    const contents = add('<< /Filter /FlateDecode', deflateSync(Buffer.from(`q\n${body}\nQ`, 'latin1')));
    return add(`<< /Type /Page /Parent ${tree} 0 R /MediaBox [0 0 612 792] /Contents ${contents} 0 R${rotate ? ` /Rotate ${rotate}` : ''} >>`);
  });
  objects[catalog].d = `<< /Type /Catalog /Pages ${tree} 0 R >>`;
  objects[tree].d = `<< /Type /Pages /Count ${kids.length} /Kids [${kids.map((k) => `${k} 0 R`).join(' ')}] /Resources << /Font << /F1 ${font} 0 R >> >> >>`;
  const out = [Buffer.from('%PDF-1.7\n%\xe2\xe3\xcf\xd3\n', 'latin1')];
  const put = (n, o) => out.push(Buffer.from(o.stream ? `${n} 0 obj\n${o.d} /Length ${o.stream.length} >>\nstream\n` : `${n} 0 obj\n${o.d}\nendobj\n`, 'latin1'),
    ...(o.stream ? [o.stream, Buffer.from('\nendstream\nendobj\n')] : []));
  const inside = [];
  objects.forEach((o, n) => {
    if (o && packed && !o.stream) inside.push([n, o.d]);
    else if (o) put(n, o);
  });
  if (inside.length) {
    let at = 0;
    const head = inside.map(([n, d]) => { const h = `${n} ${at}`; at += d.length + 1; return h; }).join(' ') + ' ';
    put(objects.length, { d: `<< /Type /ObjStm /N ${inside.length} /First ${head.length} /Filter /FlateDecode`,
      stream: deflateSync(Buffer.from(head + inside.map(([, d]) => d).join(' ') + ' ', 'latin1')) });
  }
  out.push(Buffer.from(`trailer\n<< /Root ${catalog} 0 R${encrypted ? ' /Encrypt 99 0 R' : ''} >>\nstartxref\n0\n%%EOF\n`));
  return Buffer.concat(out);
}

// the cells of a table row at their columns: the texts on the left edge, the amounts on the right edge
const LEFT = [40, 120];
const RIGHT = [400, 480, 560];
const row = (y, cells, size) => ({ y, size, at: cells.map((t, i) => (i < 2 ? [LEFT[i], t, false] : [RIGHT[i - 2], t, true])).filter(([, t]) => t) });
const paged = (pages) => pages.map((lines) => lines.map((cells, i) => row(750 - 14 * i, cells)));
const rows = (r) => r.text.split('\n').filter((l) => l && l[0] !== '#');

test('a ledger report: every line, its cells below the columns of the heading, and the count per page, in each kind of PDF', () => {
  for (const [name, how] of [['simple font', {}], ['Type 0 font', { wide: true }], ['objects in a stream', { wide: true, packed: true }],
    ['turned page', { rotate: 90 }]]) {
    const r = read(pdf(paged(HELD.pages), how));
    assert.equal(r.why, undefined, `${name}: ${r.why}`);
    assert.equal(r.pages, HELD.pages.length, name);
    assert.equal(r.text, HELD.text, name);
  }
});

test('the same file gives the same text each time', () => {
  const file = pdf(paged(HELD.pages), { wide: true, packed: true });
  assert.equal(read(file).text, read(file).text);
});

test('a description printed on several lines becomes one cell of the line with its day, above, below and around it', () => {
  const r = read(pdf([[row(700, HEAD), row(680, ['2025-07-15', 'Acme Industrial', '1,130.00', '', '1,130.00']), { y: 669, at: [[120, 'invoice INV-7']] },
    { y: 650, at: [[120, 'Payment to']] }, row(644, ['2025-07-16', '', '', '30.00', '1,100.00']), { y: 638, at: [[120, 'Maple Computers']] },
    row(610, ['', 'Totals and Ending Balance', '1,130.00', '30.00', '1,100.00'])]]));
  assert.deepEqual(rows(r).slice(1), ['1,2025-07-15,Acme Industrial invoice INV-7,"1,130.00",,"1,130.00"',
    '1,2025-07-16,Payment to Maple Computers,,30.00,"1,100.00"', '1,,Totals and Ending Balance,"1,130.00",30.00,"1,100.00"']);
  assert.match(r.text, /^#PAGE,1,7,2$/m);
});

test('a day at the beginning of a line of a description is no row of its own and is not counted as one', () => {
  const r = read(pdf([[row(700, HEAD), row(680, ['2025-07-15', 'Consulting until', '10.00', '', '10.00']), { y: 669, at: [[120, '2025-07-14']] }]]));
  assert.deepEqual(rows(r).slice(1), ['1,2025-07-15,Consulting until 2025-07-14,10.00,,10.00']);
  assert.match(r.text, /^#PAGE,1,3,1$/m);
});

test('an amount belongs to the column on whose right edge it ends, however wide it is', () => {
  const r = read(pdf([[row(700, HEAD), row(680, ['2025-07-15', 'Large', '', '12,345,678.90', '-12,345,678.90']), row(660, ['2025-07-16', 'Small', '1.00', '', '(0.50)'])]]));
  assert.deepEqual(rows(r).slice(1), ['1,2025-07-15,Large,,"12,345,678.90","-12,345,678.90"', '1,2025-07-16,Small,1.00,,(0.50)']);
});

test('a report of a year: 38 accounts and 1,304 postings on 87 pages, none lost', () => {
  const lines = [];
  for (let a = 0; a < 38; a++) {
    lines.push([`Account ${a + 1}`, '', '', '', '']);
    const n = 34 + (a < 12 ? 1 : 0);
    for (let i = 0; i < n; i++) {
      const day = new Date(Date.UTC(2025, 5, 1 + (i * 10) % 360)).toISOString().slice(0, 10);
      lines.push([day, `Posting ${a + 1}-${i + 1}`, i % 2 ? '' : `${i + 1}.25`, i % 2 ? `${i + 1}.25` : '', '7.00']);
    }
  }
  const size = Math.ceil(lines.length / 87);
  const parts = Array.from({ length: Math.ceil(lines.length / size) }, (_, i) => [HEAD, ...lines.slice(i * size, (i + 1) * size)]);
  const r = read(pdf(paged(parts), { wide: true, packed: true }));
  assert.equal(r.pages, parts.length);
  const got = rows(r).filter((l) => /^\d+,2\d{3}-/.test(l));
  assert.equal(got.length, 1304);
  assert.equal(r.text.split('\n').filter((l) => l.startsWith('#PAGE')).reduce((n, l) => n + Number(l.split(',')[3]), 0), 1304);
  assert.deepEqual(got.map((l) => l.replace(/^\d+,/, '')), lines.filter((c) => c[1]).map((c) => c.join(',')));
});

test('a character whose meaning the file does not say is marked, never guessed', () => {
  const r = read(pdf(paged([[['Total', '', '', '', '']]]), { wide: true, toUnicode: false }));
  assert.equal(rows(r)[0], `1,${'\ufffd'.repeat(5)}`);
});

test('a file without text, an encrypted one and one that is no PDF are said to be so', () => {
  assert.deepEqual(read(pdf([[], []])), { pages: 2, why: 'PICTURE' });
  assert.equal(read(pdf(paged(HELD.pages), { encrypted: true })).why, 'ENCRYPTED');
  assert.equal(read(Buffer.from('date,amount\n2025-01-01,1.00\n')).why, 'FORMAT');
  assert.equal(read(Buffer.from('%PDF-1.7\nsynthetic, without any object\n')).why, 'FORMAT');
});
