// Step 6 (OD-171, R-218): the text of an Excel or Word file for the AI that the server calls, which reads PDF, pictures and text only. Nothing is
// calculated and nothing is completed: a cell gives the value the file holds, a date cell its date. The older formats (xls, doc) are not read.
import { Buffer } from 'node:buffer';

const MAX_PARTS = 2000;
const MAX_BYTES = 40 * 1048576;  // of one part after unpacking
const MAX_TEXT = 400_000;        // characters given to the AI; more is named as left out
const bad = () => Object.assign(new Error('E-AI-FILE'), { code: 'E-AI-FILE' });

async function inflate(bytes) {
  const out = [];
  let size = 0;
  for await (const chunk of new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate-raw'))) {
    if ((size += chunk.length) > MAX_BYTES) throw bad();
    out.push(chunk);
  }
  return Buffer.concat(out);
}
// the parts of a ZIP by name, each unpacked when it is asked for
function zipOf(bytes) {
  const b = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const end = b.lastIndexOf(Buffer.from([0x50, 0x4b, 5, 6]));
  if (end < 0 || end + 22 > b.length) throw bad();
  const count = b.readUInt16LE(end + 10);
  if (count > MAX_PARTS) throw bad();
  const parts = new Map();
  for (let i = 0, at = b.readUInt32LE(end + 16); i < count; i += 1) {
    if (at + 46 > b.length || b.readUInt32LE(at) !== 0x02014b50) throw bad();
    const names = b.readUInt16LE(at + 28);
    parts.set(b.toString('utf8', at + 46, at + 46 + names), { method: b.readUInt16LE(at + 10), size: b.readUInt32LE(at + 20), at: b.readUInt32LE(at + 42), locked: (b.readUInt16LE(at + 8) & 1) === 1 });
    at += 46 + names + b.readUInt16LE(at + 30) + b.readUInt16LE(at + 32);
  }
  return async (name) => {
    const p = parts.get(name);
    if (!p) return null;
    if (p.locked || p.at + 30 > b.length || b.readUInt32LE(p.at) !== 0x04034b50) throw bad();
    const from = p.at + 30 + b.readUInt16LE(p.at + 26) + b.readUInt16LE(p.at + 28);
    const raw = b.subarray(from, from + p.size);
    if (p.method !== 0 && p.method !== 8) throw bad();
    return (p.method === 0 ? raw : await inflate(raw)).toString('utf8');
  };
}

const NAMED = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
const plain = (s) => s.replace(/&(?:#x([0-9a-f]{1,6})|#(\d{1,7})|([a-z]+));/gi, (m, x, d, n) => {
  if (n) return NAMED[n] ?? m;
  const c = parseInt(x ?? d, x ? 16 : 10);
  return c <= 0x10ffff ? String.fromCodePoint(c) : '';
});
const attr = (tag, name) => new RegExp(`(?:^|\\s)${name}="([^"]*)"`).exec(tag)?.[1];
const texts = (xml) => [...xml.replace(/<rPh\b[\s\S]*?<\/rPh>/g, '').matchAll(/<(?:\w+:)?t(?:\s[^>]*)?>([\s\S]*?)<\/(?:\w+:)?t>/g)].map((m) => plain(m[1])).join('');
const cellText = (v) => (/[",\n\r]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);

// a number format that shows a date; the text parts of the format do not count
const showsDate = (id, code) => (id >= 14 && id <= 17) || id === 22 || (code !== undefined && /[dy]/i.test(code.replace(/"[^"]*"|\\.|\[[^\]]*\]/g, '')));
function dayOf(serial, from1904) {
  const n = Number(serial);
  if (!Number.isFinite(n) || n < 1 || n > 2958465) return null;
  const t = new Date(Math.round((n + (from1904 ? 1462 : 0) - 25569) * 86400) * 1000);
  return Number.isInteger(n) ? t.toISOString().slice(0, 10) : t.toISOString().slice(0, 16).replace('T', ' ');
}
const column = (ref) => [...(/^[A-Z]{1,3}/.exec(ref ?? '')?.[0] ?? '')].reduce((n, c) => n * 26 + c.charCodeAt(0) - 64, 0);

async function workbook(part) {
  const book = await part('xl/workbook.xml');
  const rels = await part('xl/_rels/workbook.xml.rels');
  if (!book || !rels) throw bad();
  const target = new Map([...rels.matchAll(/<Relationship\b([^>]*)>/g)].map((m) => [attr(m[1], 'Id'), attr(m[1], 'Target')]));
  const strings = [...((await part('xl/sharedStrings.xml')) ?? '').matchAll(/<si\b[^>]*?(?:\/>|>([\s\S]*?)<\/si>)/g)].map((m) => texts(m[1] ?? ''));
  const styles = (await part('xl/styles.xml')) ?? '';
  const formats = new Map([...styles.matchAll(/<numFmt\b([^>]*)>/g)].map((m) => [attr(m[1], 'numFmtId'), plain(attr(m[1], 'formatCode') ?? '')]));
  const dates = [...(/<cellXfs\b[^>]*>([\s\S]*?)<\/cellXfs>/.exec(styles)?.[1] ?? '').matchAll(/<xf\b([^>]*)>/g)].map((m) => { const id = attr(m[1], 'numFmtId'); return showsDate(Number(id), formats.get(id)); });
  const from1904 = /<workbookPr\b[^>]*date1904="(?:1|true)"/.test(book);
  let out = '';
  for (const [, tag] of book.matchAll(/<sheet\b([^>]*)>/g)) {
    const path = target.get(attr(tag, 'r:id')) ?? '';
    const xml = await part(path.startsWith('/') ? path.slice(1) : `xl/${path}`);
    if (xml === null) continue;
    out += `Sheet: ${plain(attr(tag, 'name') ?? '')}\n`;
    for (const [, rowTag, body = ''] of xml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
      const row = [];
      for (const [, c, inner = ''] of body.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const kind = attr(c, 't');
        const v = /<v\b[^>]*>([\s\S]*?)<\/v>/.exec(inner)?.[1];
        const shown = kind === 's' ? strings[Number(v)] ?? '' : kind === 'inlineStr' ? texts(inner) : kind === 'b' ? (v === '1' ? 'TRUE' : 'FALSE')
          : v === undefined ? '' : (!kind || kind === 'n') && dates[Number(attr(c, 's') ?? 0)] ? dayOf(v, from1904) ?? plain(v) : plain(v);
        const at = Math.min(Math.max(column(attr(c, 'r')) - 1, row.length), row.length + 200);
        while (row.length < at) row.push('');
        row.push(cellText(shown));
      }
      if (row.some(Boolean)) out += `${attr(rowTag, 'r') ?? ''}: ${row.join(',')}\n`;
      if (out.length > MAX_TEXT) return out;
    }
    out += '\n';
  }
  return out;
}

async function letter(part) {
  const xml = await part('word/document.xml');
  if (!xml) throw bad();
  return plain(xml.replace(/<w:(?:instrText|delText)\b[\s\S]*?<\/w:(?:instrText|delText)>/g, '').replace(/<w:tab\/>/g, '\t').replace(/<w:br\b[^>]*>/g, '\n').replace(/<\/w:p>\s*<\/w:tc>/g, ' | ')
    .replace(/<\/w:(?:p|tr)>/g, '\n').replace(/<[^>]+>/g, '')).replace(/\n{3,}/g, '\n\n');
}

// kind: 'xlsx' or 'docx'. Rows of a sheet begin with their number, the cells are separated by commas.
export async function officeText(bytes, kind) {
  const text = await (kind === 'xlsx' ? workbook : letter)(zipOf(bytes));
  return text.length > MAX_TEXT ? { text: text.slice(0, MAX_TEXT), left_out: true } : { text, left_out: false };
}
