// Step 6 (OD-168, R-212): the files of a paper of a company whose files are in the platform's Drive. The writers are the agent's own, taken over
// without a change (k4_port.js, tools/k4_port.py), so that a paper looks the same wherever it is made. They were written for Apps Script:
// what they need of it stands here. Nothing is fetched in this file: a page that has to be printed is handed back ({ html }), and the files
// of a package are brought before (members).
import { createHash } from 'node:crypto';
import { deflateRawSync } from 'node:zlib';
import { k4Port } from './k4_port.js';

const enc = new TextEncoder();
const bytesOf = (v) => (typeof v === 'string' ? enc.encode(v) : v instanceof Uint8Array ? v : Uint8Array.from(v ?? []));
export const digest = (bytes, algorithm = 'sha256') => createHash(algorithm).update(bytes).digest('hex');

// name and bytes of each file -> one ZIP file (deflate, names in UTF-8, the fixed first day of the format as the time)
function zipOf(files, crc32) {
  const parts = [];
  const list = [];
  let at = 0;
  for (const { name, bytes } of files) {
    const n = enc.encode(name);
    const packed = deflateRawSync(bytes);
    const head = new DataView(new ArrayBuffer(26));
    [[0, 20], [2, 0x0800], [4, 8], [6, 0], [8, 0x21]].forEach(([o, v]) => head.setUint16(o, v, true));
    head.setUint32(10, crc32(bytes), true);
    head.setUint32(14, packed.length, true);
    head.setUint32(18, bytes.length, true);
    head.setUint16(22, n.length, true);
    const h = new Uint8Array(head.buffer);
    parts.push(Uint8Array.of(0x50, 0x4b, 3, 4), h, n, packed);
    const c = new DataView(new ArrayBuffer(16));
    c.setUint32(12, at, true);
    list.push(Uint8Array.of(0x50, 0x4b, 1, 2, 20, 0), h, new Uint8Array(c.buffer, 2, 14), n);
    at += 30 + n.length + packed.length;
  }
  const size = list.reduce((s, x) => s + x.length, 0);
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true);
  end.setUint16(8, files.length, true);
  end.setUint16(10, files.length, true);
  end.setUint32(12, size, true);
  end.setUint32(16, at, true);
  const all = [...parts, ...list, new Uint8Array(end.buffer)];
  const out = new Uint8Array(all.reduce((s, x) => s + x.length, 0));
  let o = 0;
  for (const x of all) { out.set(x, o); o += x.length; }
  return out;
}

export const NEEDS_PRINT = 'E-NEEDS-PRINT';
// printed: { html: bytes } of the pages printed so far; members: { file_id: bytes } of the files of a package
export function writers({ printed = new Map(), members = new Map() } = {}) {
  const blob = (data, type, name) => {
    let bytes = bytesOf(data);
    let nm = name;
    const b = {
      getBytes: () => bytes, getDataAsString: () => new TextDecoder().decode(bytes), getName: () => nm, getContentType: () => type,
      setName: (n) => { nm = n; return b; },
      setDataFromString: (s) => { bytes = enc.encode(s); return b; },
      getAs: () => {
        const html = new TextDecoder().decode(bytes);
        if (!printed.has(html)) throw Object.assign(new Error(NEEDS_PRINT), { code: NEEDS_PRINT, html });
        return blob(printed.get(html), 'application/pdf', nm);
      },
    };
    return b;
  };
  const port = k4Port({
    Utilities: { newBlob: blob, DigestAlgorithm: { SHA_256: 'sha256' }, computeDigest: (a, v) => new Uint8Array(createHash(a).update(bytesOf(v)).digest()),
      zip: (blobs, name) => blob(zipOf(blobs.map((x) => ({ name: x.getName(), bytes: x.getBytes() })), (u) => port.inCrc32_(u)), 'application/zip', name) },
    DriveApp: { getFileById: (id) => ({ getBlob: () => blob(members.get(id), 'application/octet-stream', id) }) },
    dkMeta_: (id) => (members.has(id) ? { id } : null),
  });
  return port;
}

export const FORMATS = ['XLSX', 'PDF', 'CSV', 'ZIP'];
// An order of the database -> { spec, totals }: the specification is the one that was ordered, and its totals come out the same.
export function orderOf(o, secrets) {
  const w = writers();
  if (digest(enc.encode(o.spec)) !== o.spec_sha256) throw w.err_('E-OUTPUT-SPEC', 'the specification differs from its hash');
  const spec = JSON.parse(o.spec);
  const totals = w.dkTotals_(spec);
  if (JSON.stringify(totals.map(w.dkTotalKey_)) !== JSON.stringify(o.totals.map(w.dkTotalKey_))) throw w.err_('E-OUTPUT-TOTALS', 'a control total differs');
  w.dkSecrets_(spec, secrets);
  if (o.logo) spec.logo_data = o.logo;
  return { spec, totals };
}
// One file. A page to print is thrown as { code: E-NEEDS-PRINT, html }.
export function fileOf({ spec, totals }, format, name, kept) {
  const w = writers(kept);
  if (format === 'XLSX') return w.dkXlsx_(spec, totals, name);
  if (format === 'PDF') return w.dkPdf_(spec, totals, name);
  if (format === 'CSV') return w.dkCsv_(spec);
  if (format === 'ZIP') return w.dkZip_(spec, `${name}.zip`);
  throw w.err_('E-OUTPUT-FORMAT', 'a format this version does not write');
}
// step 7: the page of a quote, an invoice or a credit note, the same as in its PDF (the web app shows it beside the form)
export const salePage = (spec, logo) => writers().dkSale_(spec, logo);
export const readPdf = (bytes) => {
  const w = writers();
  return { ...w.rdRead_(bytes), version: w.TFAI_RD.VERSION };
};
