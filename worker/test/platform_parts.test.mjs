// Step 6: the parts that need neither a database nor a request: the archive of a company (R-231), the search of the menu (R-240), the letters in the own
// mailbox (R-142), and the text of Excel and Word files for the AI (R-218). Synthetic values only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { csvBytes, entryName, zipParts, zipStream } from '../src/archive.js';
import { documentPart } from '../src/document_part.js';
import { letterText, lettersToHtml, mailLinks } from '../src/letter_view.js';
import { localize } from '../src/lang.js';
import { officeText } from '../src/office_text.js';
import { SEARCH_WORDS, bindSearch, placesOf, searchHtml } from '../src/search_view.js';

const bytes = (t) => new TextEncoder().encode(t);
async function* each(list) { for (const [name, t] of list) yield { name, bytes: typeof t === 'string' ? bytes(t) : t }; }
const zip = async (list) => { const out = []; for await (const p of zipParts(each(list))) out.push(p); return new Uint8Array(Buffer.concat(out)); };

test('a name in an archive leads nowhere outside its folder and stays readable', () => {
  for (const [from, to] of [['../../etc/passwd', '_/_/etc/passwd'], ['/abs/Synthetic.pdf', 'abs/Synthetic.pdf'], ['a\\..\\b.pdf', 'a/_/b.pdf'], ['Synthetic: "x"?.pdf', 'Synthetic_ _x__.pdf'], ['发票/收据.pdf', '发票/收据.pdf'], ['', 'File'], ['./.', '_/_']]) {
    assert.equal(entryName(from), to, from);
  }
});

test('the archive holds every byte, and it is finished only when the last one was taken', async () => {
  const b = await zip([['Inbox/发票.pdf', 'one'], ['empty.txt', '']]);
  const read = Buffer.from(b);
  assert.equal(read.readUInt32LE(0), 0x04034b50);
  assert.equal(read.readUInt16LE(b.length - 22 + 10), 2);
  assert.equal(read.readUInt32LE(b.length - 22 + 16), read.indexOf(Buffer.from([0x50, 0x4b, 1, 2])));
  assert.ok(read.includes(Buffer.from('Inbox/发票.pdf')));
  let done = 0;
  await new Response(zipStream(each([['a.txt', 'a']]), async () => { done += 1; })).arrayBuffer();
  assert.equal(done, 1);
  const broken = zipStream(each([['a.txt', 'a'], ['b.txt', 'b']]), async () => { done += 1; }).getReader();
  await broken.read();
  await broken.cancel();
  assert.equal(done, 1);
});

test('a table opens in a spreadsheet and starts no formula there', () => {
  const t = new TextDecoder('utf-8', { ignoreBOM: true }).decode(csvBytes(['Day', 'Text', 'Amount'], [['2026-01-05', '=1+1', '-12.50'], ['2026-01-06', 'a "b", c', '+3'], [null, '@x', 7]]));
  assert.equal(t, '\ufeffDay,Text,Amount\r\n2026-01-05,\'=1+1,-12.50\r\n2026-01-06,"a ""b"", c",\'+3\r\n,\'@x,7\r\n');
});

const SHEET = [['xl/workbook.xml', '<workbook><sheets><sheet name="Synthetic &amp; one" r:id="rId1"/></sheets></workbook>'],
  ['xl/_rels/workbook.xml.rels', '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>'],
  ['xl/sharedStrings.xml', '<sst><si><t>Supplier</t></si><si><r><t>Two </t></r><r><t>parts, one cell</t></r></si></sst>'],
  ['xl/styles.xml', '<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>'],
  ['xl/worksheets/sheet1.xml', '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row><row r="3"><c r="A3" s="1"><v>46027</v></c><c r="B3"><v>12.5</v></c><c r="C3" t="b"><v>1</v></c></row></sheetData></worksheet>']];

test('an Excel and a Word file are given as text, and a damaged one is left to a person', async () => {
  assert.equal((await officeText(await zip(SHEET), 'xlsx')).text.trim(), 'Sheet: Synthetic & one\n1: Supplier,,"Two parts, one cell"\n3: 2026-01-05,12.5,TRUE');
  const word = await zip([['word/document.xml', '<w:document><w:p><w:r><w:t>Synthetic &lt;letter&gt;</w:t></w:r></w:p><w:p><w:r><w:delText>gone</w:delText><w:t>Second</w:t></w:r></w:p></w:document>']]);
  assert.equal((await officeText(word, 'docx')).text.trim(), 'Synthetic <letter>\nSecond');
  await assert.rejects(officeText(bytes('no archive'), 'xlsx'), { code: 'E-AI-FILE' });
  const give = async (media_type, b) => documentPart({ ok: true, ticket: 'synthetic-ticket', file_id: 'pf_1', name: 'Synthetic' }, { redeem: async () => ({ media_type, bytes: b }) });
  const pdf = await give('application/pdf', bytes('%PDF-1.4'));
  assert.deepEqual([pdf.r, pdf.content.kind], [{ ok: true, file_id: 'pf_1', name: 'Synthetic' }, 'pdf']);
  assert.equal((await give('text/csv', bytes('a,b'))).content.data, 'a,b');
  for (const bad of [await give('application/msword', bytes('old')), await give('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', bytes('damaged'))]) assert.deepEqual([bad.r.code, bad.content], ['E-AI-FILE', null]);
  assert.equal(JSON.stringify([pdf]).includes('synthetic-ticket'), false);
});

const LETTER = { output_id: '00000000-0000-4000-8000-000000000001', code: 'L1', title: 'Synthetic letter', version: 1, written_at: '2026-07-01T14:00:00Z', firm: 'Synthetic Firm',
  sheets: [{ text: true, columns: [], rows: [['Dear client,'], [''], ['please read & answer: 1+1?']] }, { columns: [{ title: 'Item', type: 'TEXT' }, { title: 'Amount', type: 'MONEY' }], rows: [['Fee', 12345], ['Nothing', null]] }] };

test('a letter opens the own mailbox with recipient, subject and text; a long one is copied', () => {
  const text = letterText(LETTER);
  assert.match(text, /^Dear client,\n\nplease read & answer: 1\+1\?\n\nItem: Fee, Amount: \$123\.45\nItem: Nothing$/);
  const to = mailLinks('uma.rights@gmail.com', 'Synthetic & subject', text);
  const g = new URL(to.gmail.href);
  assert.deepEqual([g.origin + g.pathname, g.searchParams.get('to'), g.searchParams.get('su'), g.searchParams.get('body'), to.gmail.whole], ['https://mail.google.com/mail/', 'uma.rights@gmail.com', 'Synthetic & subject', text, true]);
  assert.ok(to.mail.href.startsWith('mailto:uma.rights@gmail.com?') && !to.mail.href.includes('+') && to.mail.href.includes('%0D%0A'));
  const long = mailLinks('uma.rights@gmail.com', 'S', 'x'.repeat(9000));
  assert.deepEqual([long.gmail.whole, long.mail.whole, long.gmail.href.includes('xxx'), long.gmail.href.length < 7600], [false, false, false, true]);
  const page = lettersToHtml({ ok: true, company: 'CO-RGK Synthetic', period_end: '2026-12-31', gmail: 'uma.rights@gmail.com', letters: [LETTER] });
  assert.ok(page.includes('id="mail"') && page.includes('Open in Gmail') && page.includes('data-copy=') && page.includes('rel="noopener noreferrer"') && !page.includes('<form'));
  assert.ok(lettersToHtml({ ok: true, company: 'CO', period_end: '2026-12-31', letters: [] }).includes('No letter is written for this year yet.'));
});

// what bindSearch uses of a page
class Node {
  constructor(more = {}) { Object.assign(this, { hidden: true, dataset: {}, on: {}, value: '', kids: [], textContent: '' }, more); }
  addEventListener(k, f) { (this.on[k] ??= []).push(f); }
  fire(k, ev = {}) { const e = { key: '', target: this, prevented: false, preventDefault() { this.prevented = true; }, ...ev }; for (const f of this.on[k] ?? []) f(e); return e; }
  focus() { this.focused = true; }
  select() {}
  click() { this.clicked = (this.clicked ?? 0) + 1; }
  matches() { return Boolean(this.typing); }
  closest() { return this.inside ? this : null; }
}
function page(ctx, lang = 'en') {
  const none = new Node({ textContent: 'none' });
  const shown = localize(searchHtml(ctx), lang);
  const links = [...shown.matchAll(/<a href="([^"]*)" data-k="([^"]*)">([^<]*)<\/a>/g)].map(([, href, k, label]) => { const a = new Node({ href, textContent: label, dataset: { k } }); a.parentElement = new Node({ a }); return a; });
  const list = new Node({ order: links.map((a) => a.parentElement), querySelector: () => none,
    querySelectorAll(q) { return q === 'a[data-k]' ? links : this.order.filter((li) => !li.hidden).map((li) => li.a); },
    insertBefore(li) { this.order = [...this.order.filter((x) => x !== li), li]; } });
  const box = new Node({ typing: true, inside: true });
  const way = new Node({ checked: false });
  const doc = new Node({ querySelector: (q) => (q === '[data-find]' ? box : list), getElementById: (id) => (id === 'find-open' ? way : null) });
  const win = new Node();
  bindSearch(doc, win, SEARCH_WORDS);
  const type = (v) => { box.value = v; box.fire('input'); return list.hidden ? null : list.querySelectorAll('li').map((a) => a.dataset.k); };
  return { box, list, none, doc, win, way, links, type };
}
const CPA = { company: { id: '00000000-0000-4000-8000-0000000000aa' }, client: false, admin: false };

test('the search leads straight to the area in English and in both Chinese scripts', () => {
  const p = page(CPA);
  for (const [word, first] of [['bank', 'banking'], ['导入', 'wave'], ['匯入', 'wave'], ['import the', 'wave'], ['purch', 'purchases'], ['稅務局', 'cra'], ['税务局', 'cra'], ['noa', 'cra'], ['  PAYROLL ', 'payroll'], ['工资单', 'payslips']]) assert.equal(p.type(word)?.[0], first, word);
  assert.ok(p.type('发票').length >= 2 && p.type('发票').includes('sales') && p.type('发票').includes('purchases'));
  assert.ok(p.type('a').length <= 9);
  assert.deepEqual([p.type('zzqqx'), p.none.hidden], [[], false]);
  assert.equal(p.type('  '), null);
  assert.equal(page(CPA, 'zh').type('银行')[0], 'banking');
  assert.equal(page(CPA, 'zht').type('銀行')[0], 'banking');
});

test('the keyboard opens the search, takes the first hit and closes it; a word that is still being composed opens nothing', () => {
  const p = page(CPA);
  p.box.value = 'bank';
  p.box.fire('keydown', { key: 'Enter', isComposing: true });
  assert.ok(p.links.every((a) => !a.clicked));
  assert.ok(p.box.fire('keydown', { key: 'Enter' }).prevented);
  assert.equal(p.links.find((a) => a.clicked)?.dataset.k, 'banking');
  p.box.fire('keydown', { key: 'Escape' });
  assert.deepEqual([p.box.value, p.list.hidden], ['', true]);
  const elsewhere = new Node();
  assert.ok(p.doc.fire('keydown', { key: '/', target: elsewhere }).prevented && p.box.focused && p.way.checked);
  assert.ok(!p.doc.fire('keydown', { key: '/', target: new Node({ typing: true }) }).prevented);
  assert.ok(p.doc.fire('keydown', { key: 'k', ctrlKey: true, target: new Node({ typing: true }) }).prevented);
  p.type('bank');
  p.doc.fire('click', { target: elsewhere });
  assert.ok(p.list.hidden);
});

test('the search names no area that the person may not use, and none of a company when none is chosen', () => {
  const keys = (ctx) => new Set(placesOf(ctx).map(([k]) => k));
  const client = keys({ ...CPA, client: true });
  assert.ok(client.has('banking') && client.has('upload') && !client.has('wave') && !client.has('reset') && !client.has('admin'));
  assert.ok(keys({ ...CPA, admin: true }).has('admin') && !keys(CPA).has('admin'));
  const alone = placesOf({ company: null, client: false, admin: false });
  assert.ok(alone.length && alone.every(([, , to]) => to.startsWith('/app/') && !to.includes('undefined') && !to.includes('/c/')));
  for (const [k] of placesOf({ ...CPA, admin: true })) assert.ok(SEARCH_WORDS[k], k);
});
