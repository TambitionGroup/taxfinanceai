// Next version, step 7, block 7.7: the part "Internal reports" of the page "Company reports" (pack_view.js, chart.js; R-272; F-512, F-521; criteria 17.4 and 17.27 to 17.29 as far as the page has a
// part in them): nine parts with their tables, the way from every figure to what it is made of, the charts, the checks, the sentences with their states, and the PDF. The figures and the
// check of the sentences belong to the database and have their tests in tests/test_internal_reports.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { aheadLink, packHtml, packLabels, packPost } from '../src/pack_view.js';
import { bars, columns, legend, scale } from '../src/chart.js';
import { reportLink, reportQuery, reportReads } from '../src/report_view.js';
import { INSIDE_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { makeTranslator } from '../src/lang.js';
import { yearHref } from '../src/years.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { MAPLE } from './entry_world.mjs';
import { AT, BIRCH, COMPANY, TODAY } from './report_world.mjs';
import { AHEAD, LEFT, NO_TEXT, OWES, PACK_SQL, PAPER, PARTS, SAYS, THEN, emptyAnswer, notBegun, packAnswer, packMade, pastAnswer, textOf, waveStop } from './pack_world.mjs';

const BASE = `/app/c/${CID}`;
const at = (s) => reportQuery(new URL(s.startsWith('/') ? s : `${BASE}/reports${s}`, 'https://tfai.test'));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ').trim();
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const hasNot = (t, ...words) => { for (const w of words) assert.ok(!t.includes(w), `${w} stands in: ${t}`); };
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const tables = (html) => [...html.matchAll(/<table class="report[^"]*">([^]*?)<\/table>/g)].map((m) => [...m[1].matchAll(/<tr([^>]*)>([^]*?)<\/tr>/g)].map(([, row, inner]) => ({ row, cells: [...inner.matchAll(/<(t[hd])([^>]*)>([^]*?)<\/\1>/g)].map(([, , attrs, x]) => ({ attrs, inner: x, text: plain(x) })) })));
const texts = (html) => tables(html).map((t) => t.map((r) => r.cells.map((c) => c.text)));
const charts = (html) => [...html.matchAll(/<figure class="chart">([^]*?)<\/figure>/g)].map((m) => m[1]);
const count = (html, x) => html.split(x).length - 1;
const form = (html, step) => html.match(new RegExp(`<form method="post" action="/app/inside/${step}"[^]*?</form>`))?.[0];
const question = (html) => html.match(/<form method="get"[^]*?<\/form>/)[0];
// what a browser sends of a form when one of its buttons is pressed
function sent(html, button = null) {
  const f = new FormData();
  for (const [, box, area, typed, list, inner] of html.matchAll(/<input\b([^>]*)>|<textarea\b([^>]*)>([^]*?)<\/textarea>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? area ?? list;
    const of = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    f.append(of('name'), back(typed ?? (inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/))[1] : of('value') ?? '')));
  }
  if (button) { assert.ok(html.includes(`name="then" value="${button}"`), button); f.append('then', button); }
  return f;
}
const recorder = (answer) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answer; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const show = (r, q = {}, more = {}) => packHtml(r, { inside: true, ...q }, { csrf: 't', cid: CID, lang: 'en', client: false, store: false, company: COMPANY, ...more });
const page = (...a) => show(...a).body;
const part = (name, over = {}, more = {}) => page(packAnswer(name, over), {}, more);
const money = (v) => (v === null || v === undefined ? '' : (v / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
const LAST = `${BASE}/reports?report=PROFIT_LOSS&span=DAYS&from=2026-01-01&to=${TODAY}`;

// ------------------------------------------------------------------------------------------------------ the address and the list
test('the address holds the period and the part; the page asks the program for exactly that (17.4)', () => {
  assert.deepEqual([at('?part=inside'), at('?part=inside&span=Q2&of=CASH'), at('?part=inside&span=M07'), at('?part=inside&span=YEAR&of=cash'), at('?part=inside&span=Q5&of=ODD')], [{ inside: true }, { inside: true, span: 'Q2', of: 'CASH' }, { inside: true, span: 'M07' }, { inside: true }, { inside: true, of: 'ODD' }]);
  for (const q of [{ inside: true }, { inside: true, span: 'Q2', of: 'CASH' }]) assert.deepEqual(at(reportLink(BASE, q)), q);
  const reads = (s) => reportReads(new URL(`https://tfai.test${BASE}/reports${s}`));
  assert.deepEqual([reads('?part=inside'), reads('?part=inside&span=Q2&of=CASH')], [[['inside', 'internal_report', {}, 'FY']], [['inside', 'internal_report', { span: 'Q2', part: 'CASH' }, 'FY']]]);
  assert.deepEqual(Object.keys(reads('?part=inside&span=Q2&of=CASH')[0][2]).filter((k) => !(k in contract('internal_report').properties)), []);
  assert.deepEqual(at(yearHref(`${BASE}/reports?part=inside&span=Q2&of=CASH`, '2025')), { inside: true, span: 'Q2', of: 'CASH' });
});

test('the nine parts stand in a list with what each of them says; the open one is marked and the period stays (17.4)', () => {
  assert.deepEqual(PARTS.map((x) => [x.n, x.part]), ['YEAR', 'MONTHS', 'COSTS', 'CUSTOMERS', 'CASH', 'OPEN', 'TAX', 'OWNER', 'ODD'].map((x, i) => [i + 1, x]));
  for (const x of PARTS) {
    const r = show(packAnswer(x.part));
    assert.equal(r.status, 200, x.part);
    has(r.body, `<a href="${BASE}/reports?part=inside" aria-current="page">Internal reports</a>`);
    const list = r.body.match(/<nav class="list"[^]*?<\/nav>/)[0];
    assert.deepEqual(links(list), PARTS.map((y) => `${BASE}/reports?part=inside&of=${y.part}`));
    for (const y of PARTS) has(plain(list), `${y.title} ${y.says}`);
    assert.deepEqual([count(list, 'aria-current="page"'), list.includes(`of=${x.part}" aria-current="page"`), count(list, '<span>Comment:</span>')], [1, true, 1]);
    has(plain(r.body.match(/<section class="record report-head">[^]*?<\/section>/)[0]), `${x.title} ${x.says} Period 2026-01-01 to 2026-12-31 Counted up to ${TODAY}`);
  }
  const quarter = page(packAnswer('CASH', { span: 'Q2' }), { span: 'Q2', of: 'CASH' });
  assert.ok(links(quarter.match(/<nav class="list"[^]*?<\/nav>/)[0]).every((x) => at(x).span === 'Q2'));
  has(plain(quarter), 'Period 2026-04-01 to 2026-06-30');
  hasNot(plain(quarter), 'Counted up to');
});

test('the question offers the periods that have begun and the nine parts (F-512)', () => {
  const ask = question(part('COSTS'));
  const options = (name) => [...ask.match(new RegExp(`name="${name}"[^>]*>([^]*?)</select>`))[1].matchAll(/<option value="([^"]*)"([^>]*)>([^<]*)</g)].map((m) => [m[1], back(m[3]), m[2].includes('selected')]);
  const spans = options('span');
  assert.deepEqual(spans.map((x) => x[0]), ['YEAR', 'Q1', 'Q2', 'Q3', 'M01', 'M02', 'M03', 'M04', 'M05', 'M06', 'M07']);
  assert.deepEqual([spans[0][1], spans.filter((x) => x[2]).map((x) => x[0]), spans[3][1].endsWith('2026-07-01 to 2026-09-30')], ['Fiscal year, 2026-01-01 to 2026-12-31', ['YEAR'], true]);
  assert.deepEqual(options('of'), PARTS.map((x) => [x.part, x.title, x.part === 'COSTS']));
  const f = sent(ask);
  f.set('span', 'Q2');
  assert.deepEqual(at(`?${new URLSearchParams([...f])}`), { inside: true, span: 'Q2', of: 'COSTS' });
});

// ------------------------------------------------------------------------------------------------------ the figures
test('every table of every part has the figures of the program, and a figure leads to what it is made of (17.4, 17.18)', () => {
  let ways = 0;
  for (const x of PARTS) {
    const r = packAnswer(x.part);
    const html = page(r);
    const shown = tables(html);
    assert.equal(shown.length, r.report.sheets.length, x.part);
    r.report.sheets.forEach((s, n) => {
      assert.deepEqual(shown[n].map((row) => row.cells.map((c) => c.text)), [s.columns.map((c) => c.title), ...s.rows.map((row) => row.c.map((v, i) => (v === null ? '' : s.columns[i].type === 'MONEY' ? money(v) : String(v).replace(/\s+/g, ' '))))], `${x.part} ${s.name}`);
      s.rows.forEach((row, k) => row.l.forEach((l, i) => {
        const to = links(shown[n][k + 1].cells[i].inner);
        assert.equal(to.length, l && row.c[i] !== null ? 1 : 0, `${x.part} ${s.name}: ${row.c}`);
        if (l?.h) assert.ok(html.includes(` id="${l.h}"`), l.h);
        ways += to.length;
      }));
      if (r.report.sheets.length > 1) has(html, `<h3>${s.name}</h3>`);
    });
  }
  assert.ok(ways > 150, String(ways));
  // the only figures without a way are sums and counts of the lines beside them
  const without = PARTS.flatMap((x) => packAnswer(x.part).report.sheets.flatMap((s) => s.rows.flatMap((row) => row.c.flatMap((v, i) => (v !== null && v !== 0 && s.columns[i].type === 'MONEY' && !row.l[i] ? [`${s.name}: ${s.columns[i].title}`] : [])))));
  assert.deepEqual([...new Set(without)], ['The year on one page: Net change', 'To set aside: Amount', 'Income tax by fiscal year: Income tax', 'Income tax by fiscal year: Not in the books yet', 'Movements: Balance', 'Open advances: Amount', 'Open advances: Open']);
});

test('the year on one page: a figure of today, the one of a year ago and the change open the same line three ways', () => {
  const html = part('YEAR');
  assert.deepEqual(texts(html), [[['Figure', 'Amount', THEN, 'Net change'], ['Income', '3,000.00', '1,200.00', '1,800.00'], ['Costs', '1,000.00', '1,300.00', '-300.00'], ['Profit before income tax', '2,000.00', '-100.00', '2,100.00'], ['Cash and bank at the end', '5,420.00', '4,000.00', '1,420.00'], ['Tax to set aside', '300.00', '0.00', '300.00']]]);
  const row = (n) => tables(html)[0][n].cells.flatMap((c) => links(c.inner));
  assert.deepEqual(row(3), ['', '&when=THEN', '&when=CHANGE'].map((w) => `${LAST}&compare=YEAR&line=PROFIT&col=v${w}`));
  assert.deepEqual(row(4)[0], `${BASE}/reports?report=BALANCE_SHEET&span=DAYS&from=2026-01-01&to=${TODAY}&compare=YEAR&line=CASH&col=v`);
  assert.deepEqual(row(5), [`${BASE}/reports?part=inside&of=TAX`]);
  has(plain(html), 'Profit before income tax 2,000.00 Income, costs and profit This period Earlier period Income 3,000.00 1,200.00', '1 check agrees');
  // a part of the year that has ended is asked by its name, a whole year by nothing at all
  const of = (span, compare) => links(part('YEAR', { report: { asks: { P: { report: 'PROFIT_LOSS', span, compare }, B: { report: 'BALANCE_SHEET', span, compare } } } })).find((x) => x.includes('line=INCOME'));
  assert.deepEqual([of('Q2', 'YEAR'), of('YEAR', 'BEFORE')], [`${BASE}/reports?report=PROFIT_LOSS&span=Q2&compare=YEAR&line=INCOME&col=v`, `${BASE}/reports?report=PROFIT_LOSS&compare=BEFORE&line=INCOME&col=v`]);
});

test('each part begins with its most important figure (17.4)', () => {
  const lead = (name) => plain(part(name).match(/<p class="lead-figure">[^]*?<\/p>/)[0]);
  assert.deepEqual(PARTS.map((x) => lead(x.part)), ['Profit before income tax 2,000.00', 'Month with the highest profit 900.00 2026-04', 'Largest change -500.00 Synthetic insurance', `Largest share of the income 60.0 % ${MAPLE}`, 'Lowest balance of the next 90 days -133.00 2026-08-14 to 2026-08-20',
    'Customers owe the company 1,695.00', 'To set aside 300.00', 'The owners owe the company 600.00', 'Entries and accounts to look at 4']);
  has(part('CUSTOMERS'), `<span translate="no">${MAPLE.replace('&', '&amp;').replace('<b>', '&lt;b&gt;')}</span>`);
});

test('the next 90 days: each week leads to its payments, and each payment to its record (17.28)', () => {
  const html = part('CASH');
  const [, weeks, days] = tables(html);
  // 5,420.00 today; each balance is the one before, plus what comes, less what goes
  let left = 542000;
  LEFT.forEach(([a, b, c], n) => { left += a - b; assert.equal(left, c, `week ${n}`); });
  assert.equal(Math.min(...LEFT.map((x) => x[2])), -13300);
  assert.deepEqual(LEFT.map(([a, b], n) => [a, b].map((v, i) => v === AHEAD.filter((x) => x[0] === n).reduce((s, x) => s + (x[4 + i] ?? 0), 0))), LEFT.map(() => [true, true]));
  assert.deepEqual(weeks.slice(2).map((r) => links(r.cells[3].inner)[0]), [0, 1, 2, 3, 4, 5, 6, 7, 7, 7, 7, 7, 7].map((n) => `#w${n}`), 'a quiet week shows the one that moved the balance last');
  const where = days.filter((r) => !r.row.includes('rh')).slice(1).map((r) => links(r.cells.map((c) => c.inner).join('')));
  const sheet = (k) => `${BASE}/reports?report=BALANCE_SHEET&span=DAYS&from=2026-01-01&to=${TODAY}&line=A%3A${k}&col=v`;
  assert.deepEqual(where.flat(), [sheet(id(677)), `${BASE}/accounts`, `${BASE}/reports?part=inside&of=TAX`, `${BASE}/transactions?id=431`, `${BASE}/transactions?id=428`, `${BASE}/transactions?id=421`, sheet(AT.CARD), `${BASE}/gst`, `${BASE}/payroll/${id(671)}`,
    `${BASE}/sales?kind=plans&id=${id(672)}`, `${BASE}/registers?item=${id(678)}#form`, `${BASE}/dividends?id=${id(673)}`, `${BASE}/payroll`, `${BASE}/transactions?id=422`, `${BASE}/registers`]);
  assert.deepEqual([aheadLink(BASE, 'WAGES'), aheadLink(BASE, 'WAGES', null), aheadLink(BASE, 'LOAN'), aheadLink(BASE, 'INVOICE'), aheadLink(BASE, 'BILL'), aheadLink(BASE, 'CARD', AT.CARD)], [`${BASE}/payroll`, `${BASE}/payroll`, `${BASE}/registers`, `${BASE}/reports?report=AR_AGING`, `${BASE}/reports?report=AP_AGING`, `${BASE}/reports?report=AP_AGING`]);
  has(plain(html), 'The cash flow counts money when it moves. It is the same by invoice and by payment.', 'An invoice that is overdue is taken to come in within 14 days', '1 check agrees The closing balance equals the bank and cash accounts. Closing balance 5,420.00');
  // a period that has ended has no days ahead
  const past = page(pastAnswer(), { span: 'Q2', of: 'CASH' });
  assert.equal(tables(past).length, 1);
  has(plain(past), 'Cash and bank at the end 5,420.00', 'The next 90 days stand in the report of the part of the fiscal year that is running.');
  hasNot(past, 'ct-weeks', 'Next 90 days by week');
});

test('the taxes, the owner and the unusual entries lead to the account, the entry or the whole report (17.29)', () => {
  const tax = tables(part('TAX'));
  assert.deepEqual(tax[0].slice(1).map((r) => links(r.cells[3].inner)[0]?.replace(BASE, '')), [`/reports?report=BALANCE_SHEET&span=DAYS&from=2026-01-01&to=${TODAY}&line=A%3A${AT.HST}&col=v`, '#y2026-12-31', `/reports?report=BALANCE_SHEET&span=DAYS&from=2026-01-01&to=${TODAY}&line=R%3A${id(674)}&col=v`, undefined,
    `/reports?report=BALANCE_SHEET&span=DAYS&from=2026-01-01&to=${TODAY}&line=R%3A${id(680)}&col=v`]);
  assert.ok(tax[1][1].row.includes('id="y2026-12-31"'));
  assert.deepEqual(links(tax[1][1].cells[2].inner), [`${LAST}&line=PROFIT&col=v`]);
  has(plain(part('TAX', {}, { lang: 'zh' })), '应付工资代扣款');
  const owner = tables(part('OWNER'));
  assert.deepEqual([owner[0][1].cells.flatMap((c) => links(c.inner)).map((x) => at(x).col), owner[1].slice(1).map((r) => r.cells.flatMap((c) => links(c.inner)).map((x) => x.replace(BASE, '')))],
    [['open', 'debit', 'credit', 'change', 'close'], [Array(2).fill('/transactions?id=403'), [`/reports?report=ACCOUNT_BALANCES&span=DAYS&from=2026-01-01&to=${TODAY}`]]]);
  has(plain(part('OWNER')), OWES, 'The CPA confirms the order, the exceptions and what is included in income; this report concludes nothing.');
  const odd = tables(part('ODD'));
  assert.deepEqual(odd[0][3].cells.flatMap((c) => links(c.inner)).map((x) => x.replace(BASE, '')), ['/transactions?id=410', '/transactions?id=408', '/transactions?id=410']);
  assert.equal(at(links(odd[1][1].cells[3].inner)[0]).line, `A:${AT.FEE}`);
});

// ------------------------------------------------------------------------------------------------------ the charts
test('the axis of a chart has round steps and holds zero and every value', () => {
  assert.deepEqual([scale([300000, -10000]), scale([0, 0]), scale([]), scale([1]), scale([400000, 542000])], [{ lo: -100000, hi: 300000, ticks: [-100000, 0, 100000, 200000, 300000] }, { lo: 0, hi: 10000, ticks: [0, 10000] }, { lo: 0, hi: 10000, ticks: [0, 10000] },
    { lo: 0, hi: 1, ticks: [0, 1] }, { lo: 0, hi: 600000, ticks: [0, 200000, 400000, 600000] }]);
  for (const values of [[7, 13], [-1, -99], [123456789, 5], [-4250, 99975], [250001], [-1]]) {
    const s = scale(values);
    assert.ok(s.lo <= Math.min(0, ...values) && s.hi >= Math.max(0, ...values) && s.ticks.length >= 2 && s.ticks.length <= 7, JSON.stringify([values, s]));
    assert.deepEqual([s.ticks[0], s.ticks.at(-1), s.ticks.includes(0), s.ticks.every(Number.isInteger), new Set(s.ticks.slice(1).map((t, i) => t - s.ticks[i])).size], [s.lo, s.hi, true, true, 1]);
  }
});

test('six parts have charts, each above the table with the same figures; nothing depends on a colour or a script (17.4)', () => {
  const of = Object.fromEntries(PARTS.map((x) => [x.part, part(x.part)]));
  assert.deepEqual(Object.fromEntries(Object.entries(of).map(([k, html]) => [k, charts(html).map((c) => plain(c.match(/<b>([^]*?)<\/b>/)[1]))])), { YEAR: ['Income, costs and profit'], MONTHS: ['Income, costs and profit by month'], COSTS: ['Costs'], CUSTOMERS: ['Income by customer'],
    CASH: ['Cash and bank at the end of each month', 'Cash and bank at the end of each week, next 90 days'], OPEN: ['Open amounts by age'], TAX: [], OWNER: [], ODD: [] });
  for (const [k, html] of Object.entries(of)) {
    assert.ok(!/ style=| on[a-z]+=|<script(?![^>]* src=)/.test(html), k);
    if (charts(html).length) assert.ok(html.lastIndexOf('</figure>') < html.indexOf('<table class="report'), k);
    for (const c of charts(html)) for (const [, name] of c.matchAll(/url\(#([^)]+)\)/g)) assert.ok(c.includes(`<pattern id="${name}"`), name);
  }
  const ids = Object.values(of).flatMap((html) => { const own = [...html.matchAll(/ id="([^"]+)"/g)].map((m) => m[1]); assert.equal(new Set(own).size, own.length); return own; });
  assert.ok(ids.includes('ct-months') && ids.includes('ct-costs'));
});

test('the months: a column for each amount, the costs hatched, the profit a line with a point for each month (17.4)', () => {
  const [c] = charts(part('MONTHS'));
  assert.deepEqual([...c.matchAll(/<li>[^]*?<\/svg>([^<]*)<\/li>/g)].map((m) => m[1]), ['Income', 'Costs', 'Profit before income tax']);
  const draw = c.slice(c.indexOf('<svg class="draw"'));
  // five months have income, seven have costs; the axis goes from -500.00 to 1,000.00 over 200 units, so the losses of February and July stand below the line of zero
  assert.deepEqual([count(draw, 'class="c1"'), count(draw, 'fill="url(#ct-months)"'), count(draw, '<circle'), count(draw, '<title>')], [5, 7, 7, 7]);
  assert.deepEqual([...draw.matchAll(/<circle cx="([^"]+)%" cy="([^"]+)"/g)].map((m) => Number(m[2])), [105.3, 165.3, 85.3, 25.3, 118.7, 102.7, 148]);
  assert.ok(draw.includes('<line x1="0" x2="100%" y1="145.3" y2="145.3" class="zero"/>'));
  has(back(draw), '<title>2026-02: Income 0.00, costs 150.00, profit before income tax -150.00</title>', '<title>2026-04: Income 1,000.00, costs 100.00, profit before income tax 900.00</title>');
  assert.deepEqual([...c.slice(0, c.indexOf('<svg class="draw"')).matchAll(/<text [^>]*>([^<]*)</g)].map((m) => m[1]), ['-500', '0', '500', '1,000']);
  assert.deepEqual([...draw.matchAll(/<text [^>]*>([^<]*)</g)].map((m) => m[1]), ['01', '2026', '02', '03', '04', '05', '06', '07']);
  const [month, week] = charts(part('CASH'));
  assert.deepEqual([count(month, '<circle'), count(week, '<title>'), month.includes('class="legend"')], [7, 13, false]);
  has(week, '<title>2026-08-14 to 2026-08-20: -133.00</title>');
  assert.deepEqual([...week.slice(week.indexOf('<svg class="draw"')).matchAll(/<text [^>]*>([^<]*)</g)].map((m) => m[1]), ['07-10', '07-31', '08-21', '09-11', '10-02']);
});

test('the bars carry their figures beside them; a loss goes the other way, and a long list is drawn for its first ten lines (17.4)', () => {
  const [year] = charts(part('YEAR'));
  assert.deepEqual([...year.matchAll(/<span class="who">([^]*?)<\/span><svg[^]*?<span class="sum">([^]*?)<\/span><\/li>/g)].map((m) => [plain(m[1]), plain(m[2])]), [['Income', '3,000.00 1,200.00'], ['Costs', '1,000.00 1,300.00'], ['Profit before income tax', '2,000.00 -100.00']]);
  // from -100.00 to 3,000.00: zero stands 100 of 3,100 from the left
  assert.ok(year.includes('<svg x="3.226%" y="0" width="96.774%"') && year.includes('<svg x="0%" y="18" width="3.226%"') && count(year, 'class="zero"') === 3);
  assert.deepEqual([...charts(part('OPEN'))[0].matchAll(/<span class="sum">([^]*?)<\/span><\/li>/g)].map((m) => plain(m[1])), ['565.00 300.00', '0.00 60.00', '1,130.00 0.00', '0.00 0.00', '0.00 0.00']);
  has(charts(part('COSTS'))[0], '<pattern id="ct-costs"', 'fill="url(#ct-costs)"', 'This period', 'Earlier period');
  // without an earlier period there is one series and nothing to tell apart
  const r = packAnswer('YEAR');
  r.report.sheets[0].columns.splice(2);
  r.report.sheets[0].rows = r.report.sheets[0].rows.map((x) => ({ ...x, c: x.c.slice(0, 2), l: x.l.slice(0, 2) }));
  hasNot(charts(page(r))[0], 'Earlier period', '<small>', 'class="legend"');
  const many = packAnswer('CUSTOMERS');
  const [one, , , total] = many.report.sheets[0].rows;
  many.report.sheets[0].rows = [...Array.from({ length: 12 }, (_, i) => ({ ...one, c: [`Synthetic customer ${i + 1}`, 1000, '8.3'] })), total];
  assert.deepEqual([count(charts(page(many))[0], '<li>'), tables(page(many))[0].length], [10, 14]);
  has(plain(page(many)), 'The chart shows the first ten lines of the table.');
  hasNot(plain(part('CUSTOMERS')), 'first ten lines');
  // amounts of nothing at all still give a page
  assert.ok(!/NaN|Infinity|undefined/.test(bars('x', 'Costs', [{ name: 'a', values: [0], shown: '0.00' }], [{ name: 'a', fill: 1 }]) + columns('y', 'Costs', [{ mark: '01', says: 'a', values: [0] }], [{ name: 'a', fill: 2 }]) + legend([{ name: 'a', fill: 1 }])));
});

test('a part without entries says so and draws nothing', () => {
  for (const x of PARTS) {
    const r = emptyAnswer(x.part);
    const html = page(r);
    assert.deepEqual([charts(html).length, tables(html).length, count(html, 'There is no entry for this table.')], [0, 0, r.report.sheets.length], x.part);
    hasNot(html, 'lead-figure', 'undefined', 'NaN');
  }
});

// ------------------------------------------------------------------------------------------------------ the checks
test('a check that does not agree stands above everything else with both amounts, an open point with its names (17.26)', () => {
  const html = part('CASH', { report: { checks: [{ says: 'The closing balance equals the bank and cash accounts.', ok: false, one: 'Closing balance', a: 542000, other: 'Bank and cash accounts', b: 541000 }, { says: 'The opening balance of these accounts is not known.', ok: false, names: 'Synthetic dollars <b>' }] } });
  has(plain(html), 'This check does not agree: The closing balance equals the bank and cash accounts. Closing balance 5,420.00 Bank and cash accounts 5,410.00 This point is open: The opening balance of these accounts is not known. Synthetic dollars <b>');
  assert.equal(count(html, 'role="alert"'), 2);
  assert.ok(html.indexOf('role="alert"') < html.indexOf('report-head') && html.indexOf('report-head') < html.indexOf('<figure'));
  hasNot(html, 'dollars <b>', 'class="agreed"');
});

// ------------------------------------------------------------------------------------------------------ the sentences
const comment = (html) => html.match(/<section class="comment record" id="comment">[^]*?<\/section>/)[0];
test('without a comment the page offers the words for the assistant and five empty sentences (17.27)', () => {
  const html = comment(part('COSTS'));
  has(plain(html), 'Comment No comment was written for this part. Your AI assistant can write it from these figures:', `Write the comments of the internal reports of ${COMPANY} for the fiscal year 2026 in TaxFinanceAI.`, 'Write a comment At most five sentences of 300 characters.');
  assert.deepEqual([form(html, 'release'), form(html, 'withdraw'), count(html, '<textarea'), html.includes('<details class="part" open>')], [undefined, undefined, 5, false]);
  assert.deepEqual([...sent(form(html, 'change'))], [['csrf', 't'], ['company_id', CID], ['span', 'YEAR'], ['of', 'COSTS'], ['fiscal_year', '2026'], ['period_end', '2026-12-31'], ['version_no', '0'], ...Array.from({ length: 5 }, (_, i) => [`sentences_${i + 1}`, ''])]);
  // the companies of a CPA have the AI of the system, and a user of a CPA has none
  for (const more of [{ store: true }, { client: true }]) hasNot(comment(part('COSTS', {}, more)), 'Your AI assistant', 'data-copy');
});

test('a draft, a released and a withdrawn comment each show their state, who wrote it, and the button that is possible (17.27)', () => {
  const of = (...a) => comment(part('COSTS', { text: textOf(...a) }));
  const buttons = (html) => INSIDE_STEPS.filter((s) => form(html, s));
  const draft = of('DRAFT');
  has(plain(draft), 'Comment Draft Written by AI Synthetic Robin 2026-07-10 10:00', ...SAYS, 'Change the comment');
  hasNot(draft, '300.00 <b>', 'Your AI assistant', 'No comment was written');
  const released = of('RELEASED', { origin: 'PERSON', version_no: 3 });
  has(plain(released), 'Released Written by a person', 'Take the release back');
  const taken = of('WITHDRAWN');
  has(plain(taken), 'Withdrawn Written by AI');
  assert.deepEqual([draft, released, taken].map(buttons), [['change', 'release'], ['change', 'withdraw'], ['change', 'release']]);
  assert.deepEqual([sent(form(released, 'withdraw')).get('version_no'), sent(form(draft, 'release')).get('version_no'), sent(form(draft, 'change')).get('sentences_2')], ['3', '2', SAYS[1]]);
  // the figures moved on: the sentence that lost its figure is named, and the whole comment is to be read again
  const stale = of('RELEASED', { stale: true, sentences: [{ says: SAYS[0] }, { says: SAYS[1], fault: 'The number 300.00 is in no figure of this part.' }] });
  has(plain(stale), 'The figures changed since this comment was written. Read it again.', `${SAYS[1]} The number 300.00 is in no figure of this part.`);
  has(plain(of('DRAFT', { refused: 1 })), 'The program left out 1 sentence of the AI, because a number in it stands in no figure of this part.');
  has(plain(comment(part('COSTS', { text: { ...NO_TEXT, version_no: 1, state: 'DRAFT', origin: 'AI', refused: 3 } }))), 'No comment was written for this part. The program left out 3 sentences of the AI', 'Your AI assistant can write it');
});

test('the buttons of the comment send the sentences, the part, the period and the version that was read (17.27, F-521)', async () => {
  const html = part('COSTS', { text: textOf('DRAFT') });
  const press = async (step, answer, button = null, change = {}) => { const k = recorder(answer); const f = sent(form(html, step), button); for (const [x, v] of Object.entries(change)) f.set(x, v); return [await packPost(step, f, CID, k), ...k.calls]; };
  const same = { company_id: CID, span: 'YEAR', fiscal_year: 2026, period_end: '2026-12-31', part: 'COSTS', version_no: 2 };
  const view = '?part=inside&of=COSTS#comment';
  const cases = [['change', 'SAVE', 'CHANGE', 'The comment is saved as a draft.'], ['change', 'RELEASE', 'RELEASE', 'The comment is released. It stands in the next PDF.'], ['release', null, 'RELEASE', 'The comment is released. It stands in the next PDF.']];
  for (const [step, button, action, says] of cases) {
    const [r, [tool, input]] = await press(step, { ok: true, outcome: 'RECORDED' }, button, step === 'change' ? { sentences_1: '' } : {});
    assert.deepEqual([tool, input], ['internal_report_text', { ...same, action, ...(step === 'change' ? { sentences: [SAYS[1]] } : {}) }]);
    assert.deepEqual(Object.keys(input).filter((x) => !(x in contract('internal_report_text').properties)), []);
    assert.deepEqual(r, { ok: true, text: says, view });
  }
  assert.equal((await press('change', { ok: true, outcome: 'UNCHANGED' }, 'SAVE'))[0].text, 'Nothing was changed.');
  const k = recorder({ ok: true, outcome: 'RECORDED' });
  const back3 = await packPost('withdraw', sent(form(part('COSTS', { text: textOf('RELEASED', { version_no: 3 }) }), 'withdraw')), CID, k);
  assert.deepEqual([back3.text, k.calls[0][1].action, k.calls[0][1].version_no, 'sentences' in k.calls[0][1]], ['The release is taken back. The comment does not stand in the next PDF.', 'WITHDRAW', 3, false]);
  for (const step of ['write', 'constructor', '']) assert.equal(await packPost(step, new FormData(), CID, never), null);
});

test('a sentence that is refused keeps what was typed and says beside it what is wrong (17.27, F-521)', async () => {
  const faults = [{ field: 'sentences_1', rule: 'F-521', says: 'The number 77.00 is in no figure of this part.' }];
  const f = sent(form(part('COSTS'), 'change'), 'SAVE');
  f.set('sentences_2', 'Synthetic costs rose to 77.00 <i>.');
  const r = await packPost('change', f, CID, recorder({ ok: false, code: 'E-FIELDS', faults }));
  assert.deepEqual([r.ok, r.text, r.view, r.typed], [false, 'Nothing was saved. Look at the marked fields.', '?part=inside&of=COSTS', { form: 'comment', values: { sentences_1: ['Synthetic costs rose to 77.00 <i>.'] }, faults }]);
  const html = comment(part('COSTS', {}, { typed: r.typed }));
  has(html, '<details class="part" open>', 'id="t-c-sentences_1" name="sentences_1" aria-invalid="true" aria-describedby="m-c-sentences_1"', '<span class="msg" id="m-c-sentences_1">The number 77.00 is in no figure of this part.</span>', 'Synthetic costs rose to 77.00 &lt;i&gt;.</textarea>');
  const says = async (step, answer) => { const x = await packPost(step, sent(form(part('COSTS', { text: textOf('DRAFT') }), step)), CID, recorder(answer)); return [x.ok, x.text, 'typed' in x]; };
  assert.deepEqual([await says('release', { ok: false, code: 'E-FIELDS', faults }), await says('release', { ok: false, code: 'E-STATE-TRANSITION', version_no: 3, state: 'RELEASED' }), await says('change', { ok: false, code: 'E-STATE-TRANSITION', version_no: 3 })],
    [[false, 'Nothing was released. Change the marked sentence first.', false], [false, 'Nothing was saved: the page showed an older comment. Look at it again.', false], [false, 'Nothing was saved: the page showed an older comment. Look at it again.', true]]);
});

// ------------------------------------------------------------------------------------------------------ the file
test('one button has the nine parts written as one PDF; its state stands beside it (17.4)', async () => {
  const of = (made) => page(packAnswer('CASH', made ? { made } : {}), { of: 'CASH' });
  const fresh = of(null);
  assert.deepEqual([...sent(form(fresh, 'make'))], [['csrf', 't'], ['company_id', CID], ['span', 'YEAR'], ['of', 'CASH'], ['fiscal_year', '2026'], ['period_end', '2026-12-31']]);
  has(plain(fresh), 'Save the nine parts as PDF The PDF holds the tables and the comments that are released.');
  hasNot(fresh, 'Open the PDF', 'data-poll');
  const waits = of(packMade('REQUESTED'));
  has(form(waits, 'make'), '<button disabled>');
  has(waits, `data-poll="${BASE}/reports?part=inside&amp;of=CASH"`, 'The files are being written. This page updates by itself.');
  const written = of(packMade('WRITTEN'));
  has(plain(written), 'Open the PDF 2026-07-10 11:02');
  hasNot(written, 'Open the CSV', 'data-poll', 'The figures changed since these files');
  for (const x of [{ changed: true }, { out_of_date: true }]) has(plain(of(packMade('WRITTEN', x))), 'The figures changed since these files were written. Press the button for new ones.');
  has(plain(of(packMade('FAILED'))), 'The files could not be written. Press the button once more.');
  const press = async (answer, span = 'YEAR') => { const k = recorder(answer); const r = await packPost('make', sent(form(page(packAnswer('CASH', { span })), 'make')), CID, k); assert.equal(k.calls.length, 1); return [r, k.calls[0]]; };
  const [r, [tool, input]] = await press({ ok: true, ...packMade('REQUESTED'), unchanged: false }, 'Q2');
  assert.deepEqual([tool, input, r.ok, r.text, r.view, r.more], ['internal_report_make', { company_id: CID, span: 'Q2', fiscal_year: 2026, period_end: '2026-12-31' }, true, 'The PDF is being written to the folder 50-Corp-Reports.', '?part=inside&span=Q2&of=CASH', undefined]);
  assert.deepEqual(Object.keys(input).filter((x) => !(x in contract('internal_report_make').properties)), []);
  assert.equal((await press({ ok: true, ...packMade('WRITTEN'), unchanged: true }))[0].text, 'These figures are in a PDF already. Nothing was written again.');
  assert.match(plain((await press({ ok: true, ...packMade('REQUESTED'), blocked: 'E-OUTPUT-NO-AGENT' }))[0].more), /^No automation agent is bound to this company/);
  assert.deepEqual([(await press({ ok: false, code: 'E-FIELDS', faults: [{ field: 'span', rule: 'F-512', says: 'This part of the fiscal year has not begun.' }] }))[0].text, (await press({ ok: false, code: 'E-BOOK-SOURCE', reason: 'NOT_OWN_BOOKS' }))[0].text],
    ['Nothing was written. This part of the fiscal year has not begun.', 'Nothing was written: the books of this company are not kept here.']);
});

// ------------------------------------------------------------------------------------------------------ who may, what is refused, and the languages
test('a user of a CPA is told where the released files are; a year on Wave leads to the change to own books (16.25, 17.26)', () => {
  const held = show({ ok: true, today: TODAY, held: true }, {}, { client: true });
  assert.equal(held.status, 200);
  has(plain(held.body), 'The CPA makes these reports and releases them. What is released stands on the part "Files that were made".');
  assert.deepEqual([links(held.body).includes(`${BASE}/reports?part=made`), held.body.includes('<form')], [true, false]);
  const wave = show(waveStop());
  has(plain(wave.body), 'The books of this year are kept in Wave. The internal reports need books that are kept here. Change to own books');
  assert.deepEqual([wave.status, links(wave.body).includes(`${BASE}/change`), wave.body.includes('<form')], [200, true, false]);
  const early = show(notBegun());
  assert.equal(early.status, 409);
  has(plain(early.body), 'This part of the fiscal year has not begun.');
  assert.ok(question(early.body) && !early.body.includes('action="/app/inside/') && !early.body.includes('<table'));
  const refused = show({ ok: false, code: 'E-INPUT', field: 'part' });
  assert.equal(refused.status, 409);
  has(plain(refused.body), 'Nothing can be shown: an entry is not right.');
  for (const x of [undefined, null, { ok: false }]) assert.ok(!/undefined|null/.test(plain(page(x))));
});

test('who may not write reads all nine parts; the buttons are grey, the question is not (16.25, R-276)', () => {
  for (const s of INSIDE_STEPS) assert.equal(clientMay(`/app/inside/${s}`), false, s);
  const html = part('COSTS', { text: textOf('DRAFT') });
  for (const x of [forClient(html), forRights(html, { reader: true })]) {
    for (const s of ['make', 'release', 'change']) assert.ok([...form(x, s).matchAll(/<button[^>]*>/g)].every((b) => / disabled/.test(b[0])), s);
    hasNot(question(x), 'disabled');
    assert.ok(links(x).includes(`${BASE}/reports?part=inside&of=ODD`));
  }
  // a suspended account may still have its reports written, but not change a comment
  const paused = forRights(html, { suspended: true });
  hasNot(form(paused, 'make'), 'disabled');
  assert.ok(/<button[^>]* disabled/.test(form(paused, 'release')));
});

test('every state of the page is in Chinese, and the names of the company stay as they are', () => {
  const states = [...PARTS.flatMap((x) => [[packAnswer(x.part)], [emptyAnswer(x.part)]]), [pastAnswer(), { span: 'Q2', of: 'CASH' }], ...['DRAFT', 'RELEASED', 'WITHDRAWN'].map((s) => [packAnswer('COSTS', { text: textOf(s, { refused: s === 'DRAFT' ? 1 : 3, stale: true, origin: s === 'DRAFT' ? 'AI' : 'PERSON', sentences: [{ says: SAYS[0], fault: 'The number 77.00 is in no figure of this part.' }] }) })]),
    ...['REQUESTED', 'WRITTEN', 'FAILED'].map((s) => [packAnswer('TAX', { made: packMade(s, { changed: true }) })]), [packAnswer('CASH', { report: { checks: [{ says: 'The opening balance of these accounts is not known.', ok: false, names: 'Synthetic dollars' }] } })], [waveStop()], [notBegun()], [{ ok: true, held: true }, {}, { client: true }], [{ ok: false, code: 'E-INPUT' }],
    [packAnswer('COSTS'), {}, { typed: { form: 'comment', values: { sentences_1: ['Synthetic'] }, faults: [{ field: 'sentences_1', says: 'At most 300 characters; 301 were typed.' }] } }]];
  for (const s of states) assert.deepEqual(untranslated(page(...s)), [], JSON.stringify(s).slice(0, 200));
  const zh = makeTranslator(ZH);
  assert.deepEqual(packLabels().filter((t) => zh(t) === null), []);
  has(plain(part('COSTS')), 'Synthetic insurance');
  has(plain(part('OPEN')), BIRCH, PAPER);
});

// the words of the nine parts come from the database; a new one there cannot stay English on the page
test('every text that the program writes into a part has its Chinese', () => {
  const zh = makeTranslator(ZH);
  const rules = new Set(PARTS.map((x) => x.rule));  // they stand on the sheet "How it was calculated" of the file
  const code = PACK_SQL.split('DO $do$')[0].replace(/^\s*--.*$|\s--\s.*$/gm, '');
  const all = new Set();
  for (const [, x] of code.matchAll(/'((?:[^'\n]|'')*)'/g)) if (/^[A-Z][A-Za-z0-9/]*[a-z]/.test(x) && !/\s$/.test(x) && !rules.has(x.replaceAll("''", "'"))) all.add(x.replaceAll("''", "'"));
  for (const [, x] of code.matchAll(/"([A-Z][a-z][^"\n]{2,400})"/g)) all.add(x);
  assert.ok(all.size > 80, String(all.size));
  assert.deepEqual([...all].filter((x) => zh(x) === null), []);
  const made = ['Income tax of the fiscal year 2026', 'The newest 200 of 312 entries are shown.', 'At most 300 characters; 301 were typed.', 'The number 77.00 is in no figure of this part.', '2026-07-10 to 2026-07-16'];
  assert.deepEqual(made.filter((x) => zh(x) === null), []);
});
