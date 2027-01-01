// Next version, step 7, block 7.6: the page "Company reports" (report_view.js; R-270, R-271; F-512; criteria 17.1, 17.7, 17.17, 17.18, 17.23, 17.25 and 17.26 as far as the page has a
// part in them): the list of the 15 reports, the question, a report with its checks at the top, the entries behind a figure, the reports of Wave, and the files. The figures and rules of
// the database have their tests in tests/test_book_reports.py and tests/test_pay_reports.py. The PDF and the CSV are written here from the same answers that the page shows. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { partsOf, reportHtml, reportLabels, reportLink, reportPost, reportQuery, reportReads, reportRefusal } from '../src/report_view.js';
import { clientMay, forClient, forRights } from '../src/role_view.js';
import { makeTranslator } from '../src/lang.js';
import { NEEDS_PRINT, fileOf } from '../src/store_write.js';
import { yearHref } from '../src/years.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { DOLLARS, MAPLE, OFFICE, SALES } from './entry_world.mjs';
import { AT, BIRCH, CHANGE_FIGURE, COMPANY, EMPLOYEE, KINDS, PAY_FIGURE, PAY_RUN, PLACES_FIGURE, PROFIT_SAYS, SALES_FIGURE, SQL, TODAY, UNKNOWN, WAVE, YEARS, agedAnswer, answerOf, balancesAnswer, figureAnswer, listAnswer, madeOf, movesAnswer, payAnswer, plainAnswer, profitAnswer, sheetAnswer, waveAnswer, waveList, waveMissing } from './report_world.mjs';

const BASE = `/app/c/${CID}`;
const at = (s) => reportQuery(new URL(s.startsWith('/') ? s : `${BASE}/reports${s}`, 'https://tfai.test'));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ').trim();
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const hasNot = (t, ...words) => { for (const w of words) assert.ok(!t.includes(w), `${w} stands in: ${t}`); };
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const reports = (html) => links(html).filter((x) => x.startsWith(`${BASE}/reports?report=`)).map(at);
const options = (html, name) => [...html.match(new RegExp(`<select id="[^"]*" name="${name}"[^>]*>([^]*?)</select>`))[1].matchAll(/<option value="([^"]*)"[^>]*>([^<]*)</g)].map((m) => [m[1], back(m[2])]);
const question = (html) => html.match(/<form method="get"[^]*?<\/form>/)[0];
const makeForm = (html) => html.match(/<form method="post" action="\/app\/reports\/make">[^]*?<\/form>/)?.[0];
// the rows of the tables of a report: the text of each cell, and the cells themselves
const rows = (html) => [...html.matchAll(/<table class="report[^"]*">([^]*?)<\/table>/g)].flatMap((m) => [...m[1].matchAll(/<tr[^>]*>([^]*?)<\/tr>/g)].map((r) => [...r[1].matchAll(/<(t[hd])([^>]*)>([^]*?)<\/\1>/g)].map(([, , attrs, inner]) => ({ attrs, inner, text: plain(inner) }))));
const texts = (html) => rows(html).map((r) => r.map((c) => c.text));
// what a browser sends of a form: texts, chosen entries and marked boxes
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const of = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!of('name') || /\bdisabled\b/.test(attrs) || (/type="checkbox"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(of('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : of('value') ?? ''));
  }
  return f;
}
// the address that the form of the question leads to
const asked = (html, change = {}) => { const f = sent(question(html)); for (const [k, v] of Object.entries(change)) f.set(k, v); return at(`?${new URLSearchParams([...f])}`); };
const recorder = (answer) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answer; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const show = (report, q = {}, more = {}, outputs = undefined) => reportHtml({ report, outputs }, q, { csrf: 't', cid: CID, lang: 'en', years: YEARS, y: YEARS[1], ...more });
const page = (...a) => show(...a).body;
const files = (...versions) => ({ ok: true, reports: [], versions });
const Q2 = { report: 'PROFIT_LOSS', span: 'Q2' };

// ------------------------------------------------------------------------------------------------------ the list
test('the page opens with the 15 reports in four groups, each with its words and its address (17.1, R-270)', () => {
  const r = show(listAnswer());
  assert.deepEqual([r.status, KINDS.map((x) => x.n)], [200, Array.from({ length: 15 }, (_, i) => i + 1)]);
  assert.deepEqual([...r.body.matchAll(/<h2>([^<]*)<\/h2><div class="cards reports-of">([^]*?)<\/div>/g)].map(([, name, l]) => [name, l.match(/<h3>/g).length]),
    [['Financial statements', 3], ['Taxes', 4], ['Customers and suppliers', 5], ['Accounts and entries', 3]]);
  assert.deepEqual(reports(r.body), KINDS.map((x) => ({ report: x.report })));
  for (const x of KINDS) has(plain(r.body), `${x.title} ${x.says}`);
  has(r.body, `<a href="${BASE}/reports" aria-current="page">Reports of the books</a>`, `<a href="${BASE}/reports?part=made">Files that were made</a>`);
  hasNot(plain(r.body), 'Wave', 'fiscal year yet', 'The CPA makes');
});

test('a year on Wave names the report of Wave that is on file; without a fiscal year the page leads to the settings (17.26)', () => {
  const wave = page(waveList());
  has(plain(wave), 'The books of this fiscal year are kept in Wave. Its own reports are shown here; the two reports of wages are made here.', 'Income, costs and profit of a period. Report of Wave on file: 2025-01-01 to 2025-12-31', 'What the company owns and owes on a day. Report of Wave on file: 2025-12-31');
  assert.equal(wave.match(/No report of Wave on file/g).length, 11, 'the 13 reports of the books less the two on file');
  const none = page(listAnswer({ books: undefined, year: undefined }));
  has(plain(none), 'The settings of the company have no fiscal year yet. The reports need one. Open the settings');
  assert.ok(links(none).includes(`${BASE}/settings`));
});

test('a user of a CPA sees what was released and can open it; the reports themselves stay with the CPA (16.25)', () => {
  const html = page(listAnswer({ held: true }), {}, { client: true }, files(madeOf('WRITTEN', { released: true })));
  has(plain(html), 'The CPA makes these reports and releases them. What is released stands here and can be opened.', 'Profit and loss 2026-04-01 to 2026-06-30 by invoice', 'Released to the client', 'Income, costs and profit of a period.');
  assert.deepEqual([reports(html), links(html).filter((x) => x.includes('synthetic_file')).length, html.includes('class="card open"')], [[], 2, false]);
  const refused = page(listAnswer({ held: true }), {}, { client: true }, { ok: false, code: 'E-UNAVAILABLE' });
  assert.equal(links(refused).filter((x) => x === `${BASE}/reports?part=made`).length, 2, 'the tab and the line');
});

test('the files that were made are one line for each report and its days, with the earlier versions behind it', () => {
  const second = madeOf('WRITTEN', { output_id: id(643), version: 2, name: 'Profit and loss 2026-04-01 to 2026-06-30 by invoice v2', released: false });
  const r = show(undefined, { made: true }, { release: true }, files(second, madeOf('WRITTEN'), madeOf('REQUESTED', { output_id: id(644), name: 'Balance sheet 2026-06-30 by payment v1' })));
  assert.equal(r.status, 200);
  has(r.body, `<a href="${BASE}/reports?part=made" aria-current="page">Files that were made</a>`, `data-poll="${BASE}/reports?part=made"`, 'action="/app/reports/release"');
  has(plain(r.body), 'Profit and loss 2026-04-01 to 2026-06-30 by invoice 2 2026-07-10 11:02', 'Version 1, 2026-07-10 11:02', 'Balance sheet 2026-06-30 by payment 1 2026-07-10 11:00', 'Release the chosen reports to the client');
  assert.equal(r.body.match(/<td class="num">/g).length, 2, 'two reports');
});

// ------------------------------------------------------------------------------------------------------ the address and the question
test('the address holds the question and nothing else; what is not known is left out', () => {
  assert.deepEqual([at(''), at('?part=made'), at('?report=profit'), at('?report=PROFIT_LOSS&span=YEAR&basis=INVOICE&compare=NONE&rows=ALL&tag=+')], [{}, { made: true }, {}, { report: 'PROFIT_LOSS' }]);
  const full = { report: 'GL_DETAIL', span: 'Q2', basis: 'PAYMENT', compare: 'BEFORE', rows: 'SHORT', tag: 'Synthetic project & more', accounts: [AT.OFFICE, AT.SALES], line: `A:${AT.OFFICE}`, col: 'v', when: 'CHANGE', offset: '500', wave: WAVE.PL };
  assert.deepEqual(at(reportLink(BASE, full)), full);
  assert.deepEqual([reportLink(BASE), reportLink(BASE, { made: true }), reportLink(BASE, { report: 'PROFIT_LOSS' })], [`${BASE}/reports`, `${BASE}/reports?part=made`, `${BASE}/reports?report=PROFIT_LOSS`]);
  assert.deepEqual(at('?report=PROFIT_LOSS&span=Q5&basis=CASH&compare=MONTH&rows=LONG&account=x&col=V!&when=NOW&offset=0&wave=7'), { report: 'PROFIT_LOSS' });
  assert.deepEqual([at('?report=PROFIT_LOSS&from=2026-05-20&to=2026-09-10'), at('?report=PROFIT_LOSS&span=Q2&from=2026-05-20&to=2026-09-10'), at('?report=PAYROLL&span=PAY:2026-06-30'), at('?report=PAYROLL&span=CALENDAR')],
    [{ report: 'PROFIT_LOSS', from: '2026-05-20', to: '2026-09-10' }, Q2, { report: 'PAYROLL', span: 'PAY:2026-06-30' }, { report: 'PAYROLL', span: 'CALENDAR' }]);
});

test('the page reads the list with the files, one report, or the files alone, with the words of the program', () => {
  const reads = (s) => reportReads(new URL(`https://tfai.test${BASE}/reports${s}`));
  assert.deepEqual([reads(''), reads('?part=made')], [[['report', 'book_report', {}, 'FY'], ['outputs', 'output_list', {}, 'LIST']], [['outputs', 'output_list', {}, 'LIST']]]);
  const [[key, tool, input, year], ...others] = reads(`?report=GL_DETAIL&span=Q2&basis=PAYMENT&compare=YEAR&rows=SHORT&tag=x&account=${AT.OFFICE}&line=ALL&col=debit&when=THEN&offset=500&wave=${WAVE.PL}`);
  assert.deepEqual([key, tool, year, others, input], ['report', 'book_report', 'FY', [], { report: 'GL_DETAIL', span: 'Q2', basis: 'PAYMENT', compare: 'YEAR', view: 'SHORT', tag: 'x', accounts: [AT.OFFICE], line: 'ALL', col: 'debit', when: 'THEN', offset: 500, wave: WAVE.PL }]);
  assert.deepEqual(Object.keys(input).filter((k) => !(k in contract('book_report').properties)), []);
});

test('another fiscal year keeps the question, but not the days that were typed or a payday', () => {
  const to = (s) => yearHref(`${BASE}/reports${s}`, '2025');
  assert.deepEqual([to('?report=PROFIT_LOSS&span=Q2&basis=PAYMENT&compare=YEAR&rows=SHORT&line=PROFIT&col=v'), to('?report=PROFIT_LOSS&span=DAYS&from=2026-01-05&to=2026-01-09'), to('?report=PAYROLL&span=PAY:2026-06-30'), to('?part=made'), to('')],
    [`${BASE}/reports?report=PROFIT_LOSS&basis=PAYMENT&compare=YEAR&rows=SHORT&span=Q2&year=2025`, `${BASE}/reports?report=PROFIT_LOSS&year=2025`, `${BASE}/reports?report=PAYROLL&year=2025`, `${BASE}/reports?part=made&year=2025`, `${BASE}/reports?year=2025`]);
});

test('the quarters and months are counted from the first day of the fiscal year, and no day is left out (17.7)', () => {
  const parts = (from, to) => Object.fromEntries(partsOf(from, to).map(([k, , , a, b]) => [k, `${a} ${b}`]));
  const year = parts('2026-01-01', '2026-12-31');
  assert.deepEqual([Object.keys(year).length, year.YEAR, year.Q2, year.Q4, year.M02, year.M12], [17, '2026-01-01 2026-12-31', '2026-04-01 2026-06-30', '2026-10-01 2026-12-31', '2026-02-01 2026-02-28', '2026-12-01 2026-12-31']);
  const first = parts('2025-06-10', '2026-05-31');
  assert.deepEqual([first.M01, first.Q1, first.Q4, first.M12], ['2025-06-10 2025-07-09', '2025-06-10 2025-09-09', '2026-03-10 2026-05-31', '2026-05-10 2026-05-31']);
  assert.deepEqual(parts('2026-10-01', '2026-12-31'), { YEAR: '2026-10-01 2026-12-31', Q1: '2026-10-01 2026-12-31', M01: '2026-10-01 2026-10-31', M02: '2026-11-01 2026-11-30', M03: '2026-12-01 2026-12-31' });
  const late = parts('2025-08-31', '2026-08-30');
  assert.deepEqual([late.M01, late.M02, late.M06, late.M07, late.Q2], ['2025-08-31 2025-09-29', '2025-09-30 2025-10-30', '2026-01-31 2026-02-27', '2026-02-28 2026-03-30', '2025-11-30 2026-02-27']);
  for (const [from, to] of [['2025-08-31', '2026-08-30'], ['2025-06-10', '2026-05-31'], ['2027-12-01', '2028-11-30'], ['2026-01-30', '2027-01-29']]) {
    for (const mark of ['Q', 'M']) {
      const list = partsOf(from, to).filter(([k]) => k.startsWith(mark));
      assert.deepEqual([list[0][3], list.at(-1)[4]], [from, to]);
      list.slice(1).forEach(([k, , , a], i) => assert.equal(Date.parse(a) - Date.parse(list[i][4]), 86400000, `${from} ${k}`));
    }
  }
});

test('each report asks what it can answer, and an unchanged question leads to the same report (17.1, F-512)', () => {
  for (const k of KINDS) {
    const r = show(answerOf(k.report));
    const form = question(r.body);
    const day = k.what === 'DAY';
    assert.deepEqual([r.status, [...sent(form).keys()]], [200, ['report', 'was_span', 'was_from', 'was_to', 'span', ...(day ? ['to'] : ['from', 'to']), ...(k.what === 'PAY' ? [] : ['basis']), ...(k.report === 'GL_DETAIL' ? [] : ['compare']), ...(k.short ? ['rows'] : []), ...(k.tags ? ['tag'] : [])]], k.report);
    assert.deepEqual(asked(r.body), { report: k.report });
    const spans = options(form, 'span');
    assert.deepEqual(spans.map(([v]) => v), ['YEAR', 'Q1', 'Q2', 'Q3', 'Q4', ...Array.from({ length: 12 }, (_, i) => `M${String(i + 1).padStart(2, '0')}`), ...(k.what === 'PAY' ? ['CALENDAR', 'PAY:2026-06-30', 'PAY:2026-05-29'] : []), 'DAYS'], k.report);
    const named = Object.fromEntries(spans);
    // the balances of today, not of a day that is still to come
    assert.deepEqual([named.YEAR, named.Q1, named.Q3, named.DAYS], day ? [`Fiscal year, up to ${TODAY}`, 'Quarter 1, up to 2026-03-31', `Quarter 3, up to ${TODAY}`, 'Any other day'] : ['Fiscal year, 2026-01-01 to 2026-12-31', 'Quarter 1, 2026-01-01 to 2026-03-31', 'Quarter 3, 2026-07-01 to 2026-09-30', 'Other days']);
    if (k.what === 'PAY') assert.deepEqual([named.CALENDAR, named['PAY:2026-06-30']], ['Calendar year 2026', 'Payday 2026-06-30']);
    else assert.deepEqual(options(form, 'basis'), [['INVOICE', 'By invoice'], ['PAYMENT', 'By payment']]);
    if (k.report !== 'GL_DETAIL') assert.deepEqual(options(form, 'compare').map((x) => x[1]), day ? ['No comparison', 'The end of the year before', 'The same day a year earlier'] : ['No comparison', 'The period before', 'The same days a year earlier']);
    has(form, 'name="to" data-check="NEED:day');
    assert.equal(form.includes('data-check="NEED:day ORDER" data-with="from"'), !day);
  }
  has(question(page(answerOf('PROFIT_LOSS'))), '<option value="Synthetic project"></option><option value="Synthetic shop"></option>');
});

test('days that were typed win over the part of the year; another part wins over the days that stood there', () => {
  const html = page(profitAnswer());
  assert.deepEqual(asked(html), { ...Q2, compare: 'BEFORE' });
  assert.deepEqual(asked(html, { to: '2026-05-15' }), { ...Q2, span: 'DAYS', from: '2026-04-01', to: '2026-05-15', compare: 'BEFORE' });
  assert.deepEqual(asked(html, { span: 'Q3' }), { report: 'PROFIT_LOSS', span: 'Q3', compare: 'BEFORE' });
  assert.deepEqual(asked(html, { basis: 'PAYMENT', compare: 'NONE', rows: 'SHORT', tag: ' Synthetic  project ' }), { ...Q2, basis: 'PAYMENT', rows: 'SHORT', tag: 'Synthetic project' });
  const sheet = page(sheetAnswer());
  assert.deepEqual([asked(sheet), asked(sheet, { to: '2026-06-30' })], [{ report: 'BALANCE_SHEET' }, { report: 'BALANCE_SHEET', span: 'DAYS', to: '2026-06-30' }]);
  const days = page(answerOf('PROFIT_LOSS', { span: 'DAYS', from: '2026-05-20', to: '2026-06-10' }));
  assert.deepEqual([asked(days), asked(days, { span: 'YEAR' })], [{ report: 'PROFIT_LOSS', span: 'DAYS', from: '2026-05-20', to: '2026-06-10' }, { report: 'PROFIT_LOSS' }]);
});

test('the accounts of the account transactions are chosen from the list, in the language of the page', () => {
  const html = question(page(movesAnswer()));
  has(plain(html), 'Accounts: 1 account is chosen', 'Without a mark the report holds all accounts.', 'Assets 1002 Synthetic chequing 1060 Customers owe us Synthetic dollars Liabilities 2680 HST', `Costs 8710 Bank fees and interest 8810 ${OFFICE}`);
  assert.deepEqual(asked(page(movesAnswer())), { report: 'GL_DETAIL', span: 'Q2', accounts: [AT.OFFICE] });
  has(plain(page(answerOf('GL_DETAIL'))), 'Accounts: All accounts');
  has(plain(page(answerOf('GL_DETAIL', { accounts: [AT.OFFICE, AT.FEE] }))), 'Accounts: 2 accounts are chosen');
  has(plain(page(movesAnswer(), {}, { lang: 'zht' })), '8810 辦公費');
  hasNot(question(page(answerOf('PROFIT_LOSS'))), 'name="account"');
});

test('a fault of the question stands beside its field, and no figures are shown (F-512, R-277)', () => {
  const r = show(answerOf('GL_DETAIL', { span: 'DAYS', from: '2026-06-30', to: '2026-06-01' }, { faults: [{ field: 'to', rule: 'F-512', says: 'The last day is before the first.' }, { field: 'accounts', rule: 'F-512', says: 'Choose an account of the list.' }] }));
  assert.equal(r.status, 409);
  has(r.body, '<span class="msg" id="m-q-to">The last day is before the first.</span>', 'aria-invalid="true" aria-describedby="m-q-to"', '<details class="wide accounts-of" open>', '<p class="msg">Choose an account of the list.</p>', 'value="2026-06-30"', 'value="2026-06-01"');
  assert.deepEqual([rows(r.body).length, makeForm(r.body)], [0, undefined]);
});

// ------------------------------------------------------------------------------------------------------ one report
test('profit and loss with a comparison: the head, the check, every line, and each figure leads to its entries (17.17, 17.18, 17.25)', () => {
  const html = page(profitAnswer(), { ...Q2, compare: 'BEFORE' });
  has(plain(html), `Profit and loss Income, costs and profit of a period. Company ${COMPANY} Period 2026-04-01 to 2026-06-30 Basis By invoice Compared with 2026-01-01 to 2026-03-31 Made on ${TODAY}`, `1 check agrees ${PROFIT_SAYS} Profit 2,188.00`);
  hasNot(html, 'role="alert"', 'Inc. <b>');
  assert.deepEqual(texts(html), [['CRA code', 'Account', 'Amount', '2026-01-01 to 2026-03-31', 'Net change', 'Percent of income'], ['', 'Income', '', '', '', ''], ['8000', SALES, '2,200.00', '1,000.00', '1,200.00', '100.0'], ['', 'Income', '2,200.00', '1,000.00', '1,200.00', '100.0'],
    ['', 'Cost of sales', '0.00', '0.00', '0.00', '0.0'], ['', 'Gross profit', '2,200.00', '1,000.00', '1,200.00', '100.0'], ['', 'Costs', '', '', '', ''], ['8710', 'Bank fees and interest', '12.00', '0.00', '12.00', '0.5'], ['8810', OFFICE, '0.00', '300.00', '-300.00', '0.0'],
    ['', 'Costs', '12.00', '300.00', '-288.00', '0.5'], ['', 'Profit', '2,188.00', '700.00', '1,488.00', '99.5']]);
  const sales = rows(html)[2].map((c) => reports(c.inner)[0]);
  const line = { ...Q2, compare: 'BEFORE', line: `A:${AT.SALES}`, col: 'v' };
  assert.deepEqual(sales, [undefined, undefined, line, { ...line, when: 'THEN' }, { ...line, when: 'CHANGE' }, undefined]);
  assert.deepEqual(rows(html).at(-1).map((c) => reports(c.inner)[0]?.line), [undefined, undefined, 'PROFIT', 'PROFIT', 'PROFIT', undefined]);
  // the short form, and a tag
  assert.equal(rows(page(profitAnswer({ view: 'SHORT' }))).length, 6);
  const tagged = page(plainAnswer({ tag: 'Synthetic project' }));
  has(plain(tagged), 'Tag Synthetic project');
  assert.deepEqual(reports(rows(tagged)[2][2].inner), [{ ...Q2, tag: 'Synthetic project', line: `A:${AT.SALES}`, col: 'v' }]);
});

test('no figure of a report stands without a way to what it is made of (17.18)', () => {
  let count = 0;
  for (const r of [profitAnswer(), plainAnswer(), sheetAnswer(), agedAnswer(), balancesAnswer(), movesAnswer(), payAnswer()]) {
    const html = page(r);
    const columns = r.table.sheets.flatMap((s) => s.rows.map(() => s.columns));
    const shown = rows(html).filter((x) => !x[0].attrs.includes('num') && x.some((c) => c.attrs.includes('num')) && !/^(CRA code|Item|Customer|Day)$/.test(x[0].text));
    assert.equal(shown.length, columns.length, r.title);
    shown.forEach((cells, i) => cells.forEach((c, n) => {
      if (!c.attrs.includes('num') || !c.text || columns[i][n].pct) return;
      const to = links(c.inner);
      assert.equal(to.length, 1, `${r.title}: ${cells.map((x) => x.text)}`);
      assert.ok(to[0].startsWith(`${BASE}/transactions?id=`) || to[0].includes('synthetic_file') || (at(to[0]).line && at(to[0]).col), to[0]);
      count += 1;
    }));
  }
  assert.ok(count > 100, String(count));
});

test('a check that fails stands above the report with both amounts, and a point that is open with its names (17.26)', () => {
  const html = page(sheetAnswer());
  has(plain(html), `This check does not agree: Both sides are equal. Assets 11,802.50 Liabilities and equity 11,752.50 This point is open: ${UNKNOWN} ${DOLLARS} <b>`, `Day ${TODAY} Basis By invoice`);
  assert.equal(html.match(/role="alert"/g).length, 2);
  assert.ok(html.indexOf('role="alert"') < html.indexOf('report-head') && html.indexOf('report-head') < html.indexOf('<table class="report"'));
  hasNot(html, 'agrees', ' agree</summary>', 'dollars <b>');
  // a tax that the CRA owes back stands among the assets
  const refund = rows(html).find((x) => x[1].text === 'HST refund due');
  assert.deepEqual([refund[2].text, reports(refund[2].inner)[0].line], ['200.00', `R:${AT.HST}`]);
});

test('aged receivables show each invoice under its customer, every column with its own way in (17.23)', () => {
  const html = page(agedAnswer());
  assert.deepEqual(texts(html), [['Customer', 'Number', 'Day', 'Due', 'Not due', '1 to 30 days', '31 to 60 days', '61 to 90 days', 'Over 90 days', 'Total'], [BIRCH, '', '', '', '100.00', '200.00', '0.00', '0.00', '0.00', '300.00'],
    [BIRCH, 'S-101', '2026-05-30', '2026-06-29', '', '200.00', '', '', '', '200.00'], [BIRCH, 'S-104', '2026-05-31', '2026-06-30', '100.00', '', '', '', '', '100.00'], ['Total', '', '', '', '100.00', '200.00', '0.00', '0.00', '0.00', '300.00']]);
  assert.deepEqual(rows(html)[1].slice(4).map((c) => { const { line, col } = reports(c.inner)[0]; return [line, col]; }), ['b0', 'b1', 'b2', 'b3', 'b4', 'all'].map((c) => [`P:${id(611)}`, c]));
});

test('account transactions open the entry itself or the paper of the CPA; an account in another currency shows both balances', () => {
  const html = page(movesAnswer());
  assert.deepEqual(texts(html).slice(1), [['', '', OFFICE, '', '', '', '', '50.00'], ['2026-04-20', '412', OFFICE, 'Synthetic paper <b>', MAPLE, '300.00', '', '350.00'], ['2026-06-30', '', OFFICE, 'Synthetic entry of the CPA', '', '', '10.00', '340.00'], ['', '', OFFICE, '', '', '300.00', '10.00', '340.00']]);
  const to = (i) => links(rows(html)[i].map((c) => c.inner).join(''));
  assert.deepEqual([to(2), to(3).map((x) => x.includes('synthetic_file_0621'))], [Array(3).fill(`${BASE}/transactions?id=412`), [true, true]]);
  assert.deepEqual([...reports(rows(html)[1].at(-1).inner), ...rows(html)[4].flatMap((c) => reports(c.inner))].map(({ line, col }) => [line, col]), ['open', 'debit', 'credit', 'close'].map((c) => [`A:${AT.OFFICE}`, c]));
  has(plain(html), `Accounts ${OFFICE} Made on`);
  const usd = rows(page(balancesAnswer())).find((x) => x[1].text === DOLLARS);
  assert.deepEqual([usd.slice(6).map((c) => c.text), reports(usd[8].inner)[0].col], [['6,900.00', 'USD', '5,000.00'], 'foreign']);
});

test('a long report comes in pages of 500 lines; a figure on a later page opens from its first entry', () => {
  const pages = (offset, next) => page(movesAnswer({}, { count: 1200, offset, next }), { report: 'GL_DETAIL', offset: offset ? String(offset) : undefined });
  const turns = (html) => reports(html).filter((x) => !x.line).map((x) => x.offset);
  assert.deepEqual([turns(pages(0, 500)), turns(pages(500, 1000)), turns(pages(1000))], [['500'], [undefined, '1000'], ['500']]);
  has(plain(pages(500, 1000)), 'The lines before', 'The next 500 lines');
  assert.deepEqual(reports(pages(500, 1000)).filter((x) => x.line && x.offset), []);
});

test('the reports of wages name the account of the CRA, the paydays and the employee with three digits only (17.9)', () => {
  const html = page(payAnswer());
  has(plain(html), 'Payroll account number 123456782RP0001 Paydays 2026-05-29, 2026-06-30', '2 checks agree', 'E001 Synthetic Person *** *** 286', 'All employees', 'Employer Health Tax and WSIB premiums are not in the total tax liability.');
  hasNot(plain(html), 'Basis', 'By invoice');
  assert.deepEqual([...html.matchAll(/<h3>([^<]*)<\/h3><table/g)].map((m) => m[1]), ['Summary', 'Employees']);
  const gross = rows(html).filter((x) => x[0].text === 'Gross pay');
  assert.deepEqual(gross.map((x) => [x[1].text, x[2].text, reports(x[2].inner)[0].line]), [['14', '4,000.00', 'SUM:GROSS'], ['14', '4,000.00', `E${EMPLOYEE}:GROSS`], ['14', '4,000.00', 'SUM:GROSS']]);
});

test('a period without entries says so, and the head names at most three accounts', () => {
  const html = page(plainAnswer({}, { empty: 'There are no entries in these days.', checks: [], accounts: ['Synthetic A', 'Synthetic B', 'Synthetic C', 'Synthetic D', 'Synthetic E'], sheets: [{ name: 'Profit and loss', columns: [], rows: [] }] }));
  has(plain(html), 'There are no entries in these days.', 'Accounts Synthetic A, Synthetic B, Synthetic C and 2 more');
  assert.deepEqual([rows(html).length, html.includes('agreed')], [0, false]);
});

// ------------------------------------------------------------------------------------------------------ the files
test('the files of exactly this question stand in the head: to be made, being written, written, out of date (17.25)', () => {
  const of = (made) => page(profitAnswer({}, {}, { made }), { ...Q2, compare: 'BEFORE' });
  const fresh = of(undefined);
  assert.deepEqual([...sent(makeForm(fresh))], [['csrf', 't'], ['company_id', CID], ['report', 'PROFIT_LOSS'], ['span', 'Q2'], ['compare', 'BEFORE'], ['fiscal_year', '2026'], ['period_end', '2026-12-31']]);
  has(plain(makeForm(fresh)), 'Save as PDF and CSV');
  hasNot(fresh, 'Open the PDF', 'data-poll');
  const waits = of(madeOf('REQUESTED'));
  has(plain(waits), 'The files are being written. This page updates by itself.');
  has(makeForm(waits), '<button disabled>');
  assert.deepEqual(at(back(waits.match(/data-poll="([^"]*)"/)[1])), { ...Q2, compare: 'BEFORE' });
  const written = of(madeOf('WRITTEN'));
  has(plain(written), 'Open the PDF Open the CSV 2026-07-10 11:02');
  assert.deepEqual(links(written).filter((x) => x.includes('synthetic_file')).map((x) => x.match(/synthetic_file_\d+/)[0]), ['synthetic_file_0641', 'synthetic_file_0642']);
  hasNot(written, 'data-poll', 'The figures changed');
  for (const x of [{ changed: true }, { out_of_date: true }]) has(plain(of(madeOf('WRITTEN', x))), 'The figures changed since these files were written. Press the button for new ones.');
  has(plain(of(madeOf('FAILED'))), 'The files could not be written. Press the button once more.');
  // the accounts that were chosen go with the order
  assert.deepEqual(sent(makeForm(page(movesAnswer({ accounts: [AT.OFFICE, AT.FEE] })))).getAll('account'), [AT.OFFICE, AT.FEE]);
});

test('the button orders the files of this question once; what the program answers is said in words', async () => {
  const form = () => sent(makeForm(page(profitAnswer({ tag: 'Synthetic project', view: 'SHORT' }))));
  const k = recorder({ ok: true, ...madeOf('REQUESTED'), unchanged: false });
  const r = await reportPost('make', form(), CID, k);
  assert.deepEqual(k.calls, [['book_report_make', { company_id: CID, report: 'PROFIT_LOSS', span: 'Q2', compare: 'BEFORE', tag: 'Synthetic project', view: 'SHORT', fiscal_year: 2026, period_end: '2026-12-31' }]]);
  assert.deepEqual(Object.keys(k.calls[0][1]).filter((x) => !(x in contract('book_report_make').properties)), []);
  assert.deepEqual([r.ok, r.text, at(r.view), r.more], [true, 'The PDF and the CSV are being written to the folder 50-Corp-Reports.', { ...Q2, compare: 'BEFORE', tag: 'Synthetic project', rows: 'SHORT' }, undefined]);
  const says = async (answer) => { const x = await reportPost('make', form(), CID, recorder(answer)); return [x.ok, x.text, plain(x.more ?? '')]; };
  assert.deepEqual(await says({ ok: true, ...madeOf('WRITTEN'), unchanged: true }), [true, 'These figures are in a PDF and a CSV already. Nothing was written again.', '']);
  assert.match((await says({ ok: true, ...madeOf('REQUESTED'), blocked: 'E-OUTPUT-NO-AGENT' }))[2], /^No automation agent is bound to this company/);
  assert.deepEqual(await says({ ok: false, code: 'E-FIELDS', faults: [{ field: 'to', rule: 'F-512', says: 'Choose at most five years.' }] }), [false, 'Nothing was written. Choose at most five years.', '']);
  assert.deepEqual(await says({ ok: false, code: 'E-BOOK-SOURCE', reason: 'NOT_OWN_BOOKS' }), [false, 'Nothing was written: the books of this company are not kept here.', '']);
  const moves = recorder({ ok: true, ...madeOf('REQUESTED') });
  await reportPost('make', sent(makeForm(page(movesAnswer()))), CID, moves);
  assert.deepEqual(moves.calls[0][1].accounts, [AT.OFFICE]);
  for (const step of ['release', 'constructor', '']) assert.equal(await reportPost(step, new FormData(), CID, never), null);
});

// What is ordered of a report (tfai_rpt_spec in report_act.sql; that the stored order equals the page is a test of tests/test_book_reports.py), and the files that are written of it.
const specOf = ({ table: t }) => ({ title: t.title, layout: 'REPORT', lines: [], notes: [...(t.empty ? [t.empty] : []), ...t.notes], checks: t.checks,
  head: [['Company', t.company], t.from ? ['Period', `${t.from} to ${t.to}`] : ['Day', t.to], ...(t.basis ? [['Basis', t.basis === 'PAYMENT' ? 'By payment' : 'By invoice']] : []), ...(t.then_says ? [['Compared with', t.then_says]] : []), ...t.head, ['Made on', t.made]],
  sheets: t.sheets.map((x) => ({ name: x.name, columns: x.columns.map(({ title, type }) => ({ title, type })), rows: x.rows.map((r) => r.c), marks: x.rows.map((r) => r.m ?? '') })),
  trace: [{ figure: t.title, sources: 'The entries of the books', rule: 'Synthetic rule.' }] });
function pdfOf(answer, name = 'Synthetic report v1') {
  try { fileOf({ spec: specOf(answer), totals: [] }, 'PDF', name); } catch (x) { if (x.code === NEEDS_PRINT) return x.html; throw x; }
  return assert.fail('the page has to be printed');
}
// the tables of the PDF by their names: the titles once, then every row, also of a table that goes on on the next page
function tablesOf(html) {
  const out = {};
  for (const [, name, inner] of html.matchAll(/<h2>([^<]*)<\/h2><table class="r">([^]*?)<\/table>/g)) {
    const all = [...inner.matchAll(/<tr[^>]*>([^]*?)<\/tr>/g)].map((r) => [...r[1].matchAll(/<(t[hd])[^>]*>([^]*?)<\/\1>/g)].map((c) => plain(c[2])));
    const key = back(name).replace(/, continued$/, '');
    if (out[key]) { assert.deepEqual(all[0], out[key][0]); out[key].push(...all.slice(1)); } else out[key] = all;
  }
  return out;
}
const csvOf = (answer) => new TextDecoder('utf-8', { ignoreBOM: true }).decode(Uint8Array.from(fileOf({ spec: specOf(answer), totals: [] }, 'CSV', 'Synthetic report v1')));
const cellsOf = (csv) => csv.slice(1).split('\r\n').slice(0, -1).map((l) => [...`,${l}`.matchAll(/,(?:"((?:[^"]|"")*)"|([^,]*))/g)].map((m) => (m[1] === undefined ? m[2] : m[1].replaceAll('""', '"'))));

test('page, PDF and CSV have the same lines and figures; a name that begins with = is a text in the CSV (17.1, 17.25)', () => {
  const named = agedAnswer();
  named.table.sheets[0].rows = named.table.sheets[0].rows.map((r) => ({ ...r, c: r.c.map((v) => (v === BIRCH ? '=SUM(1,2)' : v)) }));
  for (const a of [profitAnswer(), profitAnswer({ view: 'SHORT' }), sheetAnswer(), named, balancesAnswer(), movesAnswer(), payAnswer()]) {
    const shown = texts(page(a));
    const once = shown.filter((r, i) => i === 0 || JSON.stringify(r) !== JSON.stringify(shown[0]));  // the titles of a second table
    const made = tablesOf(pdfOf(a));
    assert.deepEqual(a.table.sheets.flatMap((x, i) => made[x.name].slice(i ? 1 : 0)), once, a.table.title);
    const money = a.table.sheets[0].columns.map((c) => c.type === 'MONEY');
    const csv = csvOf(a);
    assert.equal(csv[0], '\uFEFF');
    assert.deepEqual(cellsOf(csv), once.map((r, n) => r.map((v, i) => (n && money[i] ? v.replaceAll(',', '') : v === '=SUM(1,2)' ? "'=SUM(1,2)" : v))), a.table.title);
  }
  assert.ok(csvOf(named).includes('\r\n"\'=SUM(1,2)",S-101,2026-05-30,2026-06-29,,200.00,,,,200.00\r\n') && plain(pdfOf(named)).includes('=SUM(1,2) S-101 2026-05-30'));
});

test('the PDF has the brand, the head of the page and a failed check with both amounts above the figures; all checks and the rule stand after them (17.1, 17.26)', () => {
  const html = pdfOf(sheetAnswer(), 'Balance sheet 2026-07-10 by invoice v1');
  const t = plain(html.split('<body>')[1]);
  const order = [`Balance sheet Tambition Company ${COMPANY} Day ${TODAY} Basis By invoice Made on ${TODAY}`, 'This check does not agree: Both sides are equal. Assets 11,802.50, Liabilities and equity 11,752.50', `This point is open: ${UNKNOWN} ${DOLLARS} <b>`, 'CRA code Account Amount Assets', 'How it was calculated',
    'Balance sheet 2026-07-10 by invoice v1, page 1 of 1'].map((x) => t.indexOf(x));
  assert.ok(order.every((x, i) => x >= 0 && (i === 0 || x > order[i - 1])), String(order));
  const made = tablesOf(html);
  assert.deepEqual(made.Checks, [['Check', 'First figure', 'Amount', 'Second figure', 'Amount', 'Result'], ['Both sides are equal.', 'Assets', '11,802.50', 'Liabilities and equity', '11,752.50', 'Differs'], [UNKNOWN, `${DOLLARS} <b>`, '', '', '', 'Open']]);
  assert.deepEqual(made['How it was calculated'], [['Figure', 'Sources', 'Rule'], ['Balance sheet', 'The entries of the books', 'Synthetic rule.']]);
  assert.ok(html.includes('size:letter portrait') && pdfOf(agedAnswer()).includes('size:letter landscape'));
  // a report whose checks hold has no box at the top; its notes stand above the figures
  const wages = pdfOf(payAnswer());
  assert.ok(!wages.includes('class="bad"') && wages.indexOf('Employer Health Tax and WSIB premiums') < wages.indexOf('<h2>Summary</h2>'));
  assert.deepEqual(tablesOf(wages).Checks.slice(1).map((r) => r[5]), ['Agrees', 'Agrees']);
  const none = profitAnswer({}, { empty: 'There are no entries in these days.', sheets: [{ ...profitAnswer().table.sheets[0], rows: [] }] });
  assert.match(plain(pdfOf(none)), /There are no entries in these days\..*Percent of income None/);
});

test('a long report goes on over the pages: each has the titles, the company, the days and its number, and no line is lost (17.1)', () => {
  const a = movesAnswer();
  const [first, line, , last] = a.table.sheets[0].rows;
  a.table.sheets[0].rows = [first, ...Array.from({ length: 120 }, (_, i) => ({ ...line, c: line.c.map((v, k) => (k === 3 ? `Synthetic line ${i + 1}` : v)) })), last];
  const html = pdfOf(a);
  const pages = html.split('<div class="pg"').slice(1);
  assert.ok(pages.length > 4, String(pages.length));
  pages.forEach((x, i) => {
    const t = plain(`<div${x}`);
    has(t, 'Tambition', `Synthetic report v1, page ${i + 1} of ${pages.length}`);
    if (i) has(t, `Account transactions , ${COMPANY}, 2026-04-01 to 2026-06-30`);
  });
  const all = tablesOf(html)['Account transactions'];
  assert.deepEqual([all.length, all.slice(2, -1).map((r) => r[3])], [123, Array.from({ length: 120 }, (_, i) => `Synthetic line ${i + 1}`)]);
});

// ------------------------------------------------------------------------------------------------------ the entries behind a figure
const behind = (of, figure, q = {}) => page(figureAnswer(of, figure), { report: of.form.report, line: figure.line, col: figure.col, when: figure.when === 'NOW' ? undefined : figure.when, ...q });
test('the entries behind a figure add up to it, and each opens its record (17.18, R-271)', () => {
  const html = behind(profitAnswer(), SALES_FIGURE());
  has(plain(html), `Profit and loss Line 8000 ${SALES} Column Amount Figure 2,200.00 Entries 2`);
  assert.deepEqual(texts(html), [['Day', 'Opens', 'Description', 'Name', 'Amount'], ['2026-05-20', '418', 'Invoice S-102', BIRCH, '2,000.00'], ['2026-06-01', '420', 'Invoice S-103', 'Synthetic Cedar <b>', '200.00'], ['', '', 'Total', '', '2,200.00']]);
  assert.deepEqual(links(html).filter((x) => x.includes('/transactions')), [`${BASE}/transactions?id=418`, `${BASE}/transactions?id=420`]);
  assert.deepEqual(reports(html), [{ ...Q2, compare: 'BEFORE' }], 'the way back is the report with its question');
  hasNot(html, 'role="alert"', 'report-ask', 'Cedar <b>');
  // the change since the earlier period holds the entries of both
  const change = behind(profitAnswer(), CHANGE_FIGURE());
  assert.deepEqual(texts(change), [['Day', 'Opens', 'Description', 'Name', 'Period', 'Amount'], ['2026-05-20', '418', 'Invoice S-102', BIRCH, 'This period', '2,000.00'], ['2026-06-01', '420', 'Invoice S-103', 'Synthetic Cedar <b>', 'This period', '200.00'], ['2026-03-10', '411', 'Invoice S-101', MAPLE, 'Earlier period', '-1,000.00'], ['', '', 'Total', '', '', '1,200.00']]);
});

test('every other source of a figure has its own way: an opening balance, a row of Wave, an entry of the CPA, a pay run (17.18)', () => {
  const html = behind(balancesAnswer(), PLACES_FIGURE());
  const to = rows(html).slice(1, 5).map((x) => [x[1].text, links(x[1].inner)[0]]);
  assert.deepEqual(to.map((x) => x[0]), ['Trial balance', 'Original', 'Original', 'CPA area']);
  assert.deepEqual([at(to[0][1]), to[1][1].includes('synthetic_file_0623'), to[2][1].includes('synthetic_file_0621'), to[3][1]], [{ report: 'TRIAL_BALANCE', span: 'DAYS', to: '2025-12-31' }, true, true, `${BASE}/cpa`]);
  has(plain(html), 'Line 1060 Customers owe us Column At the end Figure 360.00 Entries 4');
  has(plain(page(figureAnswer(balancesAnswer(), PLACES_FIGURE()), { line: 'x' }, { lang: 'zh' })), 'Line 1060 应收账款');
  const pay = behind(payAnswer(), PAY_FIGURE());
  assert.deepEqual(rows(pay).slice(1, 3).map((x) => [x[1].text, links(x[1].inner)[0], x[2].text]), [['Payroll', `${BASE}/payroll`, 'Figures before the payroll was kept here, until 2026-03-31'], ['Pay run', `${BASE}/payroll/${PAY_RUN}`, 'Pay run 2026-05-01 to 2026-05-31']]);
  has(plain(pay), 'Line Gross pay 14 Column Amount Figure 5,000.00');
});

test('entries that do not add up are named with both amounts; a figure of 0.00 without entries says so; long lists have pages', () => {
  const wrong = behind(profitAnswer(), SALES_FIGURE({ sum: 219900 }));
  has(plain(wrong), 'These entries do not add up to the figure. Figure 2,200.00 Entries 2,199.00');
  has(wrong, 'role="alert"');
  has(plain(behind(profitAnswer(), SALES_FIGURE({ figure: 0, sum: 0, count: 0, rows: [] }))), 'No entry stands behind this figure. It is 0.00.');
  const middle = behind(profitAnswer(), SALES_FIGURE({ count: 1200, next: 1000 }), { offset: '500' });
  assert.deepEqual(reports(middle).map((x) => [Boolean(x.line), x.offset]), [[false, undefined], [true, undefined], [true, '1000']]);
  assert.ok(!texts(middle).some((x) => x.includes('Total')), 'the sum stands on the last page');
});

// ------------------------------------------------------------------------------------------------------ Wave
test('for a year on Wave the report shows the figures of Wave with their file, the other reports on file, and no files of its own (17.26)', () => {
  const r = show(waveAnswer());
  const html = r.body;
  assert.equal(r.status, 200);
  has(plain(html), 'These are the figures of Wave, as its report was read.', 'File synthetic profit and loss <b>.pdf Original Period 2025-01-01 to 2025-12-31 Basis By invoice Read at 2026-01-05 10:00', 'Other reports of this kind on file (2) 2025-01-01 to 2025-12-31 By payment 2025-10-01 to 2025-12-31 By invoice');
  hasNot(html, 'There is no report of Wave for exactly these days', 'counts on the other basis', 'loss <b>', 'name="compare"', 'name="rows"', 'name="tag"');
  assert.deepEqual(texts(html), [['Synthetic Income', ''], ['Synthetic consulting', '$25,000.00'], ['Synthetic office', '($300.00)'], ['Synthetic Net Profit', '24,700.00']]);
  assert.deepEqual([rows(html).map((x) => x[1].attrs.includes('num')), makeForm(html), reports(html).map((x) => x.wave)], [[false, true, true, true], undefined, [WAVE.PAID, WAVE.QUARTER]]);
  const other = plain(page(waveAnswer({ exact: undefined, other_basis: true, next: 500 })));
  has(other, 'There is no report of Wave for exactly these days. This one is the nearest of the fiscal year.', 'This report of Wave counts on the other basis.', 'The next 500 lines');
  const trial = page(waveAnswer({ columns: ['Code', 'Account', 'Debit', 'Credit'], rows: [[null, 'Synthetic bank', '1,000.00', null], ['8000', 'Synthetic consulting', null, '1,000.00']], others: [] }, 'TRIAL_BALANCE'));
  assert.deepEqual(texts(trial), [['Code', 'Account', 'Debit', 'Credit'], ['', 'Synthetic bank', '1,000.00', ''], ['8000', 'Synthetic consulting', '', '1,000.00']]);
});

test('a report of Wave that is not on file leads to the import and names the others that are', () => {
  const html = page(waveMissing());
  has(plain(html), 'Cash flow', 'The books of these days are kept in Wave, and no report of this kind is on file. Import the year');
  assert.ok(links(html).includes(`${BASE}/import`) && !html.includes('Other reports'));
  assert.deepEqual(reports(page(waveMissing([{ report_id: WAVE.QUARTER, from: '2025-10-01', to: '2025-12-31', read_at: '2026-01-05T15:00:00Z' }]))), [{ report: 'CASH_FLOW', wave: WAVE.QUARTER }]);
});

// ------------------------------------------------------------------------------------------------------ who may, what is refused, and the languages
test('who may not order files reads the report and can ask every question; the button is grey (16.25, R-276)', () => {
  assert.deepEqual([clientMay('/app/reports/make'), clientMay('/app/reports/release')], [false, false]);
  const html = page(movesAnswer());
  for (const x of [forClient(html), forRights(html, { reader: true })]) {
    assert.match(makeForm(x), /<button[^>]* disabled/);
    hasNot(question(x), 'disabled');
    assert.equal(reports(x).length, reports(html).length);
  }
  hasNot(makeForm(forRights(html, { suspended: true })), 'disabled');
});

test('a refusal is said in words and leads back to the list', () => {
  const r = show({ ok: false, code: 'E-NOT-FOUND', field: 'line' }, { report: 'PROFIT_LOSS', line: 'A:x', col: 'v' });
  assert.equal(r.status, 409);
  has(plain(r.body), 'Nothing can be shown: this figure is not in the report any more. All reports');
  assert.ok(links(r.body).includes(`${BASE}/reports`));
  assert.deepEqual([reportRefusal({ code: 'E-NOT-FOUND', field: 'wave' }), reportRefusal({ code: 'E-INPUT', field: 'report' }), reportRefusal({ code: 'E-INPUT', field: 'span' })], ['this report of Wave is not there any more', 'there is no such report', 'an entry is not right']);
  assert.ok(!/undefined/.test(plain(page(undefined))));
});

test('every state of the page is in Chinese, and the names of the company stay as they are', () => {
  const held = files(madeOf('WRITTEN', { released: true }));
  const states = [[listAnswer()], [waveList()], [listAnswer({ books: undefined, year: undefined })], [listAnswer({ held: true }), {}, { client: true }, held], [undefined, { made: true }, {}, held], ...KINDS.map((k) => [answerOf(k.report)]),
    ...[profitAnswer, plainAnswer, sheetAnswer, agedAnswer, balancesAnswer, movesAnswer, payAnswer].map((f) => [f()]), ...['REQUESTED', 'WRITTEN', 'FAILED'].map((s) => [profitAnswer({}, {}, { made: madeOf(s, { changed: true }) })]), [movesAnswer({}, { count: 1200, offset: 500, next: 1000 }), { offset: '500' }],
    [answerOf('PROFIT_LOSS', {}, { faults: [{ field: 'to', says: 'Choose at most five years.' }] })], ...[SALES_FIGURE(), CHANGE_FIGURE(), SALES_FIGURE({ sum: 1 }), SALES_FIGURE({ rows: [], figure: 0, sum: 0 })].map((x) => [figureAnswer(profitAnswer(), x), { line: x.line, col: x.col }]),
    [figureAnswer(balancesAnswer(), PLACES_FIGURE()), { line: 'x' }], [figureAnswer(payAnswer(), PAY_FIGURE()), { line: 'x' }], [waveAnswer()], [waveAnswer({ exact: undefined, other_basis: true })], [waveMissing()], [{ ok: false, code: 'E-NOT-FOUND', field: 'line' }]];
  for (const s of states) assert.deepEqual(untranslated(page(...s)), [], JSON.stringify(s).slice(0, 200));
  const zh = makeTranslator(ZH);
  assert.deepEqual(reportLabels().filter((t) => zh(t) === null), []);
});

// the words of the report come from the database; a new one there cannot stay English on the page
test('every text that the program writes into a report has its Chinese', () => {
  const zh = makeTranslator(ZH);
  const rules = new Set(KINDS.map((k) => k.rule));  // they stand on the sheet "How it was calculated" of the file
  const all = new Set();
  for (const s of Object.values(SQL)) {
    const code = s.split('DO $do$')[0].replace(/CREATE FUNCTION public\.tfai_rpt_words[^]*?\$fn\$;/, '').replace(/^\s*--.*$|\s--\s.*$/gm, '');
    for (const [, x] of code.matchAll(/'((?:[^'\n]|'')*)'/g)) if (/^[A-Z][A-Za-z0-9]*[a-z]/.test(x) && !/\s$/.test(x) && !rules.has(x)) all.add(x.replaceAll("''", "'"));
    for (const [, x] of code.matchAll(/"([A-Z][a-z][^"\n]{2,400})"/g)) all.add(x);
  }
  assert.ok(all.size > 180, String(all.size));
  assert.deepEqual([...all].filter((x) => zh(x) === null), []);
  const made = ['2025-01-01 to 2025-12-31, before tax', '2025-12-31, debit', 'Code 8000', 'Line 16A equals the draft of the T4 Summary.', 'Sales with HST Ontario', 'Sales with GST', 'Sales with Synthetic tax', `Brought forward: ${DOLLARS}`, 'Pay run 2026-01-01 to 2026-01-15', 'Figures before the payroll was kept here, until 2026-03-31',
    'At most 60 characters; 64 were typed.', 'A part of these days is kept in Wave. Choose days from 2026-01-01 on, or days up to 2025-12-31.', 'The EI premiums of the employer are rounded in each pay run. They differ by 0.01 from 1.4 times the premiums of the employees.', 'Employees without a T4 slip, not in the T4 Summary: E-3, E-4.', 'No wages were paid from 2026-01-01 to 2026-03-31.',
    'The wages before the payroll was kept here are known as one sum until 2026-03-31. They are not in this report.', 'Pay runs of these days that are not approved and not in this report: 1.'];
  assert.deepEqual(made.filter((x) => zh(x) === null), []);
});
