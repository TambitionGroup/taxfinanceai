// Step 6 (OD-173, R-231): an archive that is written while it is sent, one file after the other, so that the server never holds more than one
// file. The files are stored without packing: PDF files and pictures are packed already. No file is larger than an upload may be and a part of an
// archive is small (tfai_leave_begin), so the plain form of the format is enough.
import { crc32 } from 'node:zlib';

const enc = new TextEncoder();
const view = (size, u16, u32) => {
  const v = new DataView(new ArrayBuffer(size));
  u16.forEach(([o, x]) => v.setUint16(o, x, true));
  u32.forEach(([o, x]) => v.setUint32(o, x, true));
  return new Uint8Array(v.buffer);
};
// a name can lead nowhere outside the folder where the archive is opened
export const entryName = (name) => String(name).split(/[\\/]+/).map((p) => p.replace(/[\x00-\x1f:*?"<>|]/g, '_').replace(/^\.+$/, '_').trim()).filter(Boolean).join('/') || 'File';

// files: an async iterable of { name, bytes }
export async function* zipParts(files) {
  const list = [];
  let at = 0;
  for await (const { name, bytes } of files) {
    const n = enc.encode(entryName(name));
    // version 2.0, names in UTF-8, stored, the first day of the format as the time; checksum and both sizes; length of the name
    const head = view(26, [[0, 20], [2, 0x0800], [4, 0], [6, 0], [8, 0x21], [22, n.length]], [[10, crc32(bytes)], [14, bytes.length], [18, bytes.length]]);
    yield Uint8Array.of(0x50, 0x4b, 3, 4);
    yield head;
    yield n;
    if (bytes.length) yield bytes;
    list.push(Uint8Array.of(0x50, 0x4b, 1, 2, 20, 0), head, view(14, [], [[10, at]]), n);
    at += 30 + n.length + bytes.length;
  }
  const count = list.length / 4;
  yield* list;
  yield view(22, [[8, count], [10, count]], [[0, 0x06054b50], [12, list.reduce((s, x) => s + x.length, 0)], [16, at]]);
}

// done() runs after the last byte was taken; a download that is broken off does not reach it
export function zipStream(files, done) {
  const parts = zipParts(files);
  return new ReadableStream({
    async pull(c) {
      try {
        const { value, done: end } = await parts.next();
        if (!end) return c.enqueue(value);
        await done?.();
        c.close();
      } catch (x) {
        c.error(x);
      }
    },
    async cancel() { await parts.return?.(); },
  });
}

// A table that every spreadsheet opens. A text that a spreadsheet would take for a formula gets an apostrophe in front; a number stays a number
const cell = (v) => {
  const s = String(v ?? '');
  const safe = /^[=+\-@\t\r]/.test(s) && !/^-?\d+(\.\d+)?$/.test(s) ? `'${s}` : s;
  return /[",\r\n]/.test(safe) ? `"${safe.replaceAll('"', '""')}"` : safe;
};
export const csvBytes = (columns, rows) => enc.encode(`\ufeff${[columns, ...rows].map((r) => r.map(cell).join(',')).join('\r\n')}\r\n`);
