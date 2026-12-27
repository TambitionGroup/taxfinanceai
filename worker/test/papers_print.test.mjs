// The papers for the CPA as files (next version, step 5; TFAI-DEC-NEXT-004, TFAI-NVR-002 R-094, R-097; criteria 12.2, 12.12, 12.15): agent/k4/desk.js
// builds the leadsheets and the letters. The first tests use invented specifications; the last one takes every paper that the database made for the
// synthetic companies of tests/test_papers.py (TFAI_PAPER_SPECS) and looks at each page. Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { Utilities, loadScript, printed, readZip, unsigned } from './k4_stubs.mjs';

const desk = loadScript(['backup.js', 'intake.js', 'desk.js'].map((f) => fileURLToPath(new URL(`../../agent/k4/${f}`, import.meta.url))), { Utilities });
const DRAFT = 'Draft prepared for the CPA. Not filed.';
const count = (text, part) => text.split(part).length - 1;
const inside = (spec) => JSON.parse(JSON.stringify(spec));
function pdf(spec, name = 'P02 Trial balance 2026 v1') {
  desk.dkPdf_(inside(spec), desk.dkTotals_(inside(spec)), name);
  return printed.at(-1);
}
const pages = (html) => html.split('<div class="pg"').slice(1);
const xlsx = (spec, name = 'P02 Trial balance 2026 v1') => Object.fromEntries(readZip(unsigned(desk.dkXlsx_(inside(spec), desk.dkTotals_(inside(spec)), name)))
  .map((p) => [p.name, p.bytes.toString('utf8')]));

const COLS = [{ title: 'Account', type: 'TEXT' }, { title: 'Name', type: 'TEXT' }, { title: 'Report', type: 'MONEY' }];
const paper = (sheets, more = {}) => ({ layout: 'PAPER', draft: DRAFT, title: 'Trial balance', lines: ['CO-INV Synthetic', 'Year ended 2026-12-31, amounts in CAD'], notes: ['Debits are positive.'],
  head: { company: 'CO-INV & Sons', title: 'Trial balance', number: 'P02', period: 'Year ended 2026-12-31', firm: 'Maple CPA <Example>' }, sheets, trace: [{ figure: 'Report', sources: 'Ledger', rule: 'Sum' }], ...more });

test('a leadsheet has company, year, number, firm and empty places for the initials on every page', () => {
  const rows = Array.from({ length: 90 }, (_, i) => [String(1000 + i), `Account ${i}`, i * 100]);
  const marks = rows.map((_, i) => (i === 32 ? 'H' : i === 89 ? 'T' : ''));
  const html = pdf(paper([{ name: 'Trial balance', columns: COLS, rows, marks }]));
  const p = pages(html);
  assert.ok(html.includes('size:letter portrait') && p.length === 4, String(p.length));
  for (const [i, x] of p.entries()) {
    assert.equal(count(x, DRAFT), 1);
    for (const t of ['CO-INV &amp; Sons', 'Year ended 2026-12-31', 'Paper P02', 'Maple CPA &lt;Example&gt;', 'Prepared by ____', 'Reviewed by ____', `P02 Trial balance 2026 v1, page ${i + 1} of 4`]) assert.ok(x.includes(t), t);
  }
  assert.deepEqual([count(html, '<tr class="'), count(html, '<tr class="H"'), count(html, '<tr class="T"')], [91, 1, 1]);  // each row once, and the line of the sources
  assert.ok(!p.some((x) => /<tr class="H">(?:(?!<\/tr>).)*<\/tr><\/tbody>/.test(x)), 'a heading does not stand last on a page');
  assert.ok(p[0].includes('Debits are positive.') && p[1].includes('Trial balance, continued') && p[3].includes('<h2>Trace</h2>'));
});

test('a wide paper lies across, a total and a table without rows are shown, and a sheet can begin a page', () => {
  const wide = [...COLS, ...COLS].map((c, i) => ({ ...c, title: `${c.title} ${i}`, ...(c.type === 'MONEY' ? { sum: true } : {}) }));
  const html = pdf(paper([{ name: 'Accounts', columns: wide, rows: [['1', 'a', 150, '2', 'b', -105]] }, { name: 'Entries', columns: COLS, rows: [], page: true }]));
  assert.ok(html.includes('size:letter landscape') && html.includes('>None</td>'));
  assert.match(html, /<tr class="T"><td align="left">Total<\/td>.*1\.50.*-1\.05/);
  assert.equal(pages(html).length, 3);
});

test('a cover has nothing but its words; the notes stand before the sources', () => {
  const one = (name, rows, more = {}) => ({ name, columns: [{ title: 'Text', type: 'TEXT' }], rows: rows.map((x) => [x]), text: true, marks: rows.map((_, i) => (i ? '' : 'H')), ...more });
  const p = pages(pdf(paper([one('Cover', ['CO-INV Synthetic', '', '(Unaudited)']), one('Note 1', ['Basis of accounting', 'x'.repeat(300)], { page: true })])));
  assert.equal(p.length, 3);
  assert.ok(p[0].includes('align="center"') && !p[0].includes('Debits are positive.') && p[2].indexOf('Debits are positive.') < p[2].indexOf('<h2>Trace</h2>'));
  assert.ok(p[1].includes('<h2>Basis of accounting</h2>') && !p[1].includes('<h2>Note 1</h2>'));
});

const LETTER = { layout: 'LETTER', draft: DRAFT, title: 'Letter - T2 filing and payment', lines: ['CO-INV Synthetic'], notes: [], trace: [{ figure: 'Tax', sources: 'T2', rule: 'Sum' }],
  head: { firm: 'Maple CPA', address: '1 Example St', phone: '416 555 0100', email: 'cpa@example.com', company: 'CO-INV Synthetic', to: '2 Example Ave, Toronto, ON, M1M 1M1' },
  sheets: [{ name: 'Letter', columns: [{ title: 'Text', type: 'TEXT' }], text: true, marks: ['', ''], rows: [['Dear owner,'], ['Please pay.']] },
    { name: 'Amounts', columns: [{ title: 'What', type: 'TEXT' }, { title: 'Amount', type: 'MONEY' }], rows: [['Balance to pay', 687017]], marks: ['T'] },
    { name: 'Letter 2', columns: [{ title: 'Text', type: 'TEXT' }], text: true, marks: [''], rows: [['Signature: ____________________________']] }] };

test('a letter carries the firm and the address, its table, an empty signature and no sheet of sources', () => {
  const html = pdf(LETTER, 'P05 Letter 2026 v1');
  assert.deepEqual([pages(html).length, count(html, DRAFT), html.includes('Trace'), html.includes('Prepared by')], [1, 1, false, false]);
  const at = ['Maple CPA', '416 555 0100', '2 Example Ave', 'Dear owner,', 'Balance to pay', '6,870.17', 'Signature: ____'].map((t) => html.indexOf(t));
  assert.ok(at.every((x, i) => x > 0 && (i === 0 || x > at[i - 1])), String(at));
  const long = pages(pdf({ ...LETTER, sheets: [{ ...LETTER.sheets[0], rows: Array(80).fill(['A sentence.']), marks: Array(80).fill('') }] }));
  assert.ok(long.length === 3 && long.every((x) => count(x, DRAFT) === 1) && !long[1].includes('1 Example St'));
});

test('the workbook has the draft words, the places for the initials, bold totals and no column title above a text', () => {
  const x = xlsx(paper([{ name: 'Trial balance', columns: [...COLS, { title: 'Day', type: 'DATE' }], rows: [['A', 'Cash', null, null], ['1010', 'Chequing', 100, '2026-12-31'], ['', 'Total', 100, '2026-12-31']], marks: ['H', '', 'T'] },
    { name: 'Question', columns: [{ title: 'Text', type: 'TEXT' }], rows: [['Is it a loan?']], text: true, marks: [''] }]));
  const [a, b] = ['sheet1', 'sheet2'].map((n) => x[`xl/worksheets/${n}.xml`]);
  assert.ok(a.includes(DRAFT) && a.includes('Prepared by: ____') && a.includes(`<oddFooter>&amp;L${DRAFT}&amp;RPage &amp;P of &amp;N</oddFooter>`) && a.includes('orientation="portrait"'));
  assert.match(a, /s="5"><v>1\.00<\/v>.*s="9"><v>46387<\/v>/);
  assert.match(a, /s="2"><v>1\.00<\/v>/);
  assert.ok(b.includes('Is it a loan?') && !b.includes('>Text<') && x['xl/styles.xml'].includes('<cellXfs count="12">'));
  assert.equal(count(x['xl/styles.xml'].split('<cellXfs')[1].split('</cellXfs>')[0], '<xf '), 12);
});

test('every paper of the synthetic companies: each page says it is a draft and no row is lost', { skip: !process.env.TFAI_PAPER_SPECS }, () => {
  const specs = JSON.parse(readFileSync(process.env.TFAI_PAPER_SPECS, 'utf8'));
  assert.ok(specs.length > 20);
  const parts = {};
  for (const { report, name, spec, totals } of specs) {
    assert.deepEqual(inside(desk.dkTotals_(inside(spec))).map((t) => [t.sheet, t.column, t.total]), totals.map((t) => [t.sheet, t.column, t.total]), report);
    const html = pdf(spec, name);
    const p = pages(html);
    assert.ok(p.length < 60 && p.every((x, i) => count(x, DRAFT) === 1 && x.includes(`page ${i + 1} of ${p.length}`)), report);
    const rows = spec.sheets.filter((s) => !s.text).reduce((n, s) => n + s.rows.length + (s.columns.some((c) => c.sum) ? 1 : 0), 0);
    assert.equal(count(html, '<tr class="'), rows + (spec.layout === 'PAPER' ? spec.trace.length : 0), report);
    assert.ok(!/undefined|NaN|\[object/.test(html), report);
    if (spec.layout === 'PAPER') Object.assign(parts, Object.fromEntries(Object.entries(xlsx(spec, name)).map(([k, v]) => [`${report}/${k}`, v])));
  }
  if (process.env.TFAI_PAPER_PARTS) writeFileSync(process.env.TFAI_PAPER_PARTS, JSON.stringify(parts));
});
