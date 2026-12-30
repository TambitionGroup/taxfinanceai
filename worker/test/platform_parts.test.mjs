// Step 6: the parts that need neither a database nor a request: the archive of a company (R-231), the search of the menu (R-240), the letters in the own
// mailbox (R-142), and the text of Excel and Word files for the AI (R-218). Synthetic values only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { aiAdminHtml, aiUseHtml } from '../src/ai_view.js';
import { bankingHtml, craHtml, documentsPanel, earlierHtml, reportsHtml, slipsHtml } from '../src/area_view.js';
import { csvBytes, entryName, zipParts, zipStream } from '../src/archive.js';
import { documentPart } from '../src/document_part.js';
import { clientsHtml } from '../src/client_view.js';
import { gstHtml } from '../src/gst_view.js';
import { leaveHtml } from '../src/leave_view.js';
import { letterText, lettersToHtml, mailLinks } from '../src/letter_view.js';
import { localize } from '../src/lang.js';
import { ledgerHtml } from '../src/ledger_view.js';
import { officeText } from '../src/office_text.js';
import { overviewHtml } from '../src/overview_view.js';
import { pageOf } from '../src/people_view.js';
import { SEARCH_WORDS, bindSearch, placesOf, searchHtml } from '../src/search_view.js';
import { untranslated } from './chinese.mjs';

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
  for (const [word, first] of [['bank', 'banking'], ['导入', 'wave'], ['匯入', 'wave'], ['import the', 'wave'], ['purch', 'purchases'], ['稅務局', 'cra'], ['税务局', 'cra'], ['noa', 'cra'], ['  PAYROLL ', 'payroll'], ['工资单', 'payslips'], ['匹配', 'match'], ['no invoice', 'noinvoice'], ['hotmail', 'mail'], ['改名', 'rename']]) assert.equal(p.type(word)?.[0], first, word);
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

// ------------------------------------------------------------------------------------------------ the areas for papers, with literal answers
const CTX = { csrf: 'c', cid: '00000000-0000-4000-8000-0000000000aa', client: false, store: '', own: false, years: [], y: null, all: true };
const FILE = (k) => `synthetic-file-${k}-0001`;
const parts = (html, tag) => html.split(tag).slice(1);

test('Banking: each account apart, investment accounts by themselves, a missing month is named and each statement opens (5.28)', () => {
  const st = (from, to, n, more = {}) => ({ statement_id: `s${n}`, source_id: `q${n}`, file_id: FILE(`st${n}`), name: `st${n}.pdf`, from, to, opening_minor: 10000, closing_minor: 25050, lines: 3, ...more });
  const acct = (name, kind, statements = [], missing = []) => ({ account_id: name, name, kind, institution: 'Synthetic Bank', currency: 'CAD', identifier: '••4321', status: 'ACTIVE', ...(statements.length ? { last: { day: statements[0].to, balance_minor: 25050 } } : {}), statements, missing });
  const h = bankingHtml({ ok: true, files: [], accounts: [acct('Chequing', 'BANK', [st('2026-03-01', '2026-03-31', 3), st('2026-01-01', '2026-01-31', 1, { waiting: 2 })], [{ from: '2026-02-01', to: '2026-02-28' }]),
    acct('Savings', 'BANK'), acct('Card', 'CARD', [st('2026-01-01', '2026-01-31', 9)]), acct('Brokerage', 'OTHER_ASSET')] }, CTX).body;
  const at = ['<h2>Bank accounts</h2>', 'Chequing', 'Savings', '<h2>Credit cards</h2>', '>Card<', '<h2>Investment accounts</h2>', 'Brokerage'].map((x) => h.indexOf(x));
  assert.ok(at.every((x) => x >= 0) && at.every((x, i) => !i || x > at[i - 1]), JSON.stringify(at));
  const [main, savings, card, invest] = parts(h, '<section class="card account">');
  assert.match(main, /Statements are missing for:<\/span> <span>2026-02-01 to 2026-02-28<\/span><\/p>/);
  for (const k of ['st1', 'st3']) assert.ok(main.includes(FILE(k)), k);
  assert.ok(main.includes('2 lines to confirm') && main.includes('250.50') && !savings.includes('missing for') && savings.includes('No statement yet'));
  assert.ok(card.includes(FILE('st9')) && !invest.includes('synthetic-file'));
});

test('CRA: what is due stands first, then every notice, then every paper with its original (5.29)', () => {
  const n = (k, more) => ({ source_id: `00000000-0000-4000-8000-00000000000${k}`, version_no: 1, kind: 'ASSESSMENT', tax_account: 'INCOME_TAX', issued_on: '2026-05-04', effect: 'NONE', copy_file_id: FILE(`cra${k}`), name: `Synthetic letter ${k}.pdf`, ...more });
  const notices = { ok: true, today: '2026-06-01', letters: [], years: [{ year: 2026, notices: [n(1), n(2, { effect: 'DUE', amount: '120.00', due_on: '2026-07-15' }), n(3, { effect: 'DUE', amount: '80.00', due_on: '2026-06-10' }), n(4, { effect: 'DUE', amount: '9.00', due_on: '2026-05-10', done_on: '2026-05-09' })] }] };
  const files = [1, 2, 3].map((k) => ({ source_id: `f${k}`, file_id: FILE(`cra${k}`), name: `Synthetic letter ${k}.pdf`, kind: 'CRA_REPORT', year: 2026, got: '2026-05-06', state: 'READ' }));
  const h = craHtml(notices, { ok: true, area: 'CRA', files }, CTX).body;
  const due = h.slice(h.indexOf('id="due"'), h.indexOf('id="notices"'));
  assert.ok(h.indexOf('id="due"') > 0 && h.indexOf('id="due"') < h.indexOf('id="notices"') && h.indexOf('id="notices"') < h.indexOf('id="files"'));
  assert.ok(due.indexOf('due 2026-06-10') > 0 && due.indexOf('due 2026-06-10') < due.indexOf('due 2026-07-15'));
  assert.ok(due.includes(FILE('cra3')) && due.includes(FILE('cra2')) && !due.includes(FILE('cra1')) && !due.includes(FILE('cra4')));
  for (const k of [1, 2, 3]) assert.ok(h.slice(h.indexOf('id="files"')).includes(FILE(`cra${k}`)), k);
  assert.ok(!craHtml({ ok: true, today: '2026-06-01', letters: [], years: [] }, { ok: true, files: [] }, CTX).body.includes('id="due"'));
});

test('Tax slips received: by calendar year with boxes, use and original; a file that is not entered stands below (5.32)', () => {
  const h = slipsHtml({ ok: true, area: 'SLIPS', slips: [{ item_id: 'i1', source_id: 'q1', type: 'T5', issuer: 'Harbour Bank', tax_year: 2026, currency: 'CAD', file: 'T5.pdf', file_id: FILE('t5'), boxes: [{ box: '13', value: 15000, title: 'Interest from Canadian sources', role: 'INCOME' }] },
    { item_id: 'i2', type: 'T5008', issuer: 'Lakeside Trust', tax_year: 2025, currency: 'CAD', boxes: [{ box: '21', value: 90000, title: 'Proceeds of disposition', role: 'PROCEEDS' }] }],
  files: [{ source_id: 'q1', file_id: FILE('t5'), name: 'T5.pdf', kind: 'TAX_SLIP', state: 'READ' }, { source_id: 'q9', file_id: FILE('t3'), name: 'T3.pdf', kind: 'TAX_SLIP', state: 'TO_READ' }] }, CTX).body;
  const [, y26, y25] = h.split(/<h2>20\d\d<\/h2>/);
  assert.ok(y26.includes('Harbour Bank') && y26.includes('150.00') && y26.includes(FILE('t5')) && y26.includes('Income') && !y26.includes('Lakeside'));
  assert.ok(y25.includes('T5008') && y25.includes('900.00') && y25.includes('No original') && y25.includes('Proceeds'));
  const rest = h.slice(h.indexOf('id="files"'));
  assert.ok(rest.includes(FILE('t3')) && !rest.includes(FILE('t5')));
});

test('Company reports: by year, the newest version first, the earlier ones kept; a release is marked and a draft is no filed return (5.31, 4.43)', () => {
  const v = (report, folder, year, version, more = {}) => ({ output_id: `00000000-0000-4000-8000-0000000${year}${version}`, report, fiscal_year: year, year_name: String(year), version, name: `${report} v${version}`, folder: `${folder}/${year}`, state: 'WRITTEN', closed_at: '2027-02-01T15:00:00Z', files: [{ format: 'PDF', file_id: FILE(`${report}${year}v${version}`) }], ...more });
  const r = { ok: true, reports: [{ report: 'TRIAL', title: 'Trial balance' }, { report: 'T2_DRAFT', title: 'T2 draft' }], versions: [v('TRIAL', '50-Corp-Reports', 2026, 2, { released: false }), v('TRIAL', '50-Corp-Reports', 2026, 1, { released: true }), v('T2_DRAFT', '40-CPA-Worksheets', 2026, 1, { released: true }), v('TRIAL', '50-Corp-Reports', 2025, 1, { released: true, out_of_date: true })] };
  const cpa = reportsHtml(r, { ...CTX, release: true }).body;
  const [, y26, y25] = cpa.split('<h2><span>Fiscal year</span>');
  assert.ok(y26.indexOf(FILE('TRIAL2026v2')) > 0 && y26.indexOf(FILE('TRIAL2026v2')) < y26.indexOf('<details>') && y26.indexOf('<details>') < y26.indexOf(FILE('TRIAL2026v1')));
  assert.ok(y26.indexOf('Reports of the company') < y26.indexOf('Papers and tax forms') && y25.includes('Out of date') && !y25.includes(FILE('TRIAL2026v1')));
  assert.deepEqual([...cpa.matchAll(/name="output" value="([^"]+)"/g)].map((x) => x[1]), [r.versions[0].output_id]);
  const client = reportsHtml({ ...r, versions: r.versions.map((x) => (x.released ? x : { ...x, files: [] })) }, { ...CTX, client: true }).body;
  assert.ok(client.includes('Not released by the CPA yet') && !client.includes(FILE('TRIAL2026v2')) && client.includes(FILE('TRIAL2026v1')) && !client.includes('name="output"'));
  assert.equal(client.split('Draft, not filed').length - 1, 1);
});

test('the papers of an earlier year and the company documents: each in its place, one that ends is marked (5.26, 5.27)', () => {
  const f = (name, kind, more = {}) => ({ source_id: `q-${name}`, file_id: FILE(name.replaceAll(' ', '-')), name: `${name}.pdf`, kind, year: 2025, got: '2026-05-06', state: 'READ', ...more });
  const [t2, papers, notice] = parts(earlierHtml({ ok: true, files: [f('T2 return', 'CPA_REPORT'), f('Working papers', 'CPA_REPORT'), f('Assessment', 'CRA_REPORT')] }, CTX), '<section class="card">');
  assert.ok(t2.includes('T2-return') && !t2.includes('Working-papers') && papers.includes('Working-papers') && !papers.includes('T2-return') && notice.includes('Assessment'));
  assert.equal(parts(earlierHtml({ ok: true, files: [] }, CTX), 'Not there yet for this year.').length, 3);
  const d = (name, kind, valid_to) => f(name, 'CORPORATION', { document: { kind, title: `Synthetic ${name}`, day: '2020-02-03', ...(valid_to ? { valid_to } : {}) } });
  const r = { ok: true, today: '2026-06-01', files: [d('policy', 'INSURANCE', '2026-06-20'), d('lease', 'CONTRACT', '2026-05-31'), d('later', 'CONTRACT', '2027-05-31'), d('articles', 'ARTICLES'), f('unknown', 'CORPORATION')] };
  const rows = parts(documentsPanel(r, CTX), '<tr>').slice(1);
  const of = (name) => rows.find((x) => x.includes(FILE(name)));
  assert.ok(rows[0].includes(FILE('articles')) && rows.at(-1).includes(FILE('unknown')) && of('unknown').includes('Not described yet'));
  assert.deepEqual(['policy', 'lease', 'later', 'articles'].map((n) => [of(n).includes('Ends soon'), of(n).includes('No longer valid')]), [[true, false], [false, true], [false, false], [false, false]]);
  assert.ok(!documentsPanel(r, { ...CTX, client: true }).includes('<form'));
});

test('the overview keeps the order of the database, and each number leads to its page (19.9)', () => {
  const c = (n, end, more = {}) => ({ company_id: `00000000-0000-4000-8000-00000000000${n}`, code: `RG${n}`, legal_name: `CO-${n} Synthetic`, role: 'OWNER', next_end: end, ...more });
  const h = overviewHtml({ ok: true, today: '2027-01-15', companies: [c(1, '2027-03-31', { missing: 2, letters: 1 }), c(2, '2027-06-30'), c(3, '2027-12-31', { ai: 1250000 })] }).body;
  const rows = parts(h, '<tr>').slice(1);
  assert.deepEqual(rows.map((x) => /20\d\d-\d\d-\d\d/.exec(x)[0]), ['2027-03-31', '2027-06-30', '2027-12-31']);
  assert.ok(rows[0].includes('/banking"><span>Statements missing</span>: <b>2</b>') && rows[0].includes('/cra">') && rows[1].includes('Nothing open') && rows[2].includes('1.25'));
});

test('the cost of the AI: counted beside billed, only the own calls are counted, and no amount stands in the form of a client (20.1, 20.7, 20.16)', () => {
  const account = { user_id: 7, name: 'Synthetic CPA' };
  const p = { settings: { ai_month_cents: 5000, ai_model: 'synthetic-model-1' }, accounts: [account], ai: { used: 9000000, accounts: { 7: { allowance_cents: 2000, used: 1500000, notices: { NEAR: '2027-01-02T00:00:00Z' } } }, prices: [], unclear: [],
    months: [{ month: '2026-12', calls: 4, used: 8000000, bill_cents: 1234 }, { month: '2026-11', calls: 1, used: 1000000, bill_cents: null }] } };
  const text = (h) => h.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ');
  const admin = text(aiAdminHtml(p, 't'));
  assert.ok(admin.includes('2026-12 4 US$ 8.00 US$ 12.34 US$ 4.34') && /2026-11 1 US\$ 1\.00 (?!US)/.test(admin), admin);
  assert.ok(admin.includes('Synthetic CPA US$ 1.50 20 Over 80%') && admin.includes('US$ 9.00 / US$ 50.00'), admin);
  assert.ok(text(aiAdminHtml({ ...p, ai: undefined }, 't')).includes('Synthetic CPA US$ 0.00 0 '));  // a new account may use nothing
  assert.ok(text(aiUseHtml({ ok: true, source: 'PLATFORM', platform_on: true, allowance_cents: 2000, used: 1500000, companies: [] }, 't').body).includes('Only the calls that this program makes are counted.'));
  const clients = clientsHtml({ ok: true, clients: [] }, 't').body;
  assert.ok(clients.includes('name="month_limit"') && !clients.includes('month_usd') && !clients.includes('US$'));
});

test('leaving says what goes along, and a permitted reading names the page that was opened (21.15, 4.8)', () => {
  const said = 'Entries, reviews and numbers are not taken over.';
  assert.ok(leaveHtml({ ok: true, may: true, client: true, files: { count: 2, bytes: 1048576 }, leave: null }, { csrf: 't', cid: 'x' }).body.includes(said));
  assert.ok(leaveHtml({ ok: true, may: false }, { csrf: 't', cid: 'x' }).body.includes(said));
  assert.deepEqual([['area_banking', 'intake_status'], ['cra_notice_list', 'area_files'], ['area_files', 'intake_status'], ['output_list'], ['settings_get', 'proposal_list', 'cra_notice_list'], ['settings_get', 'log_list'], ['something_else']].map(pageOf),
    ['Banking', 'CRA', 'Tax slips received', 'Company reports', 'Home', 'Status', 'Decisions, or a single document']);
});

test('the user of a CPA finds no figure of GST/HST and of the reconciliation before the release, but the way to what is released (4.42)', () => {
  // the server sends no figure; should one come all the same, no page shows it
  const held = { ok: true, held: true, fiscal_year: 2026, year_name: '2026', period_from: '2026-01-01', period_end: '2026-12-31', stage: 'OPEN', state: 'READY', open: [], periods: [{ net_tax: 98765 }], items: [{ amount: 98765 }], run: { latest: true } };
  const cid = '00000000-0000-4000-8000-000000000001', y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
  const gst = gstHtml(held, 't', cid), ledger = ledgerHtml({ ok: true, reports: [], not_imported: [] }, held, 't', cid, { y, client: true });
  assert.ok(gst.status === 200 && gst.body.includes('You see the figures as soon as the CPA releases them.') && ledger.status === 200 && ledger.body.includes('You see the report as soon as the CPA releases it.'));
  for (const { body } of [gst, ledger]) assert.ok(body.includes(`href="/app/c/${cid}/reports"`) && !body.includes('<form') && !/98765|987\.65/.test(body), body);
  assert.deepEqual([gst, ledger].flatMap((x) => untranslated(x.body)), []);
});
