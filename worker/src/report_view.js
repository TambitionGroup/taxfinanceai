// The page "Company reports" (TFAI-DEC-NEXT-007; R-270, R-271; F-512): the list of the 15 reports, one report with its checks at the top, the entries behind one
// figure, the report of Wave for a year that is kept there, and the files that were made. Every figure, day and check is the database's; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, poll, when, words } from './look.js';
import { data, get, hidden, minor, original } from './invoice_view.js';
import { accountName, formTools, link } from './trade_view.js';
import { dateField } from './paper_view.js';
import { settleRefusal } from './settle_view.js';
import { entryLink } from './entry_view.js';
import { GROUPS, facts, tick } from './entry_form.js';
import { openLink } from './files_view.js';
import { reportsHtml } from './area_view.js';
import { BLOCKED } from './cpa_view.js';
import { yearOf } from './years.js';

const GROUP = { STATEMENTS: 'Financial statements', TAXES: 'Taxes', PARTIES: 'Customers and suppliers', DETAIL: 'Accounts and entries' };
const BASIS = { INVOICE: 'By invoice', PAYMENT: 'By payment' };
const THEN = { NONE: 'No comparison', BEFORE: 'The period before', YEAR: 'The same days a year earlier' };
const THEN_DAY = { NONE: 'No comparison', BEFORE: 'The end of the year before', YEAR: 'The same day a year earlier' };
const LINES = { ALL: 'All lines', SHORT: 'Totals only' };
const WAVE_BASIS = { ACCRUAL: 'By invoice', CASH: 'By payment' };
const FORMAT = { PDF: 'Open the PDF', CSV: 'Open the CSV' };
const ASK = { from: 'First day', to: 'Last day' };
const CODES = { line: 'this figure is not in the report any more', wave: 'this report of Wave is not there any more', report: 'there is no such report' };
const DONE = { NEW: 'The PDF and the CSV are being written to the folder 50-Corp-Reports.', SAME: 'These figures are in a PDF and a CSV already. Nothing was written again.' };
export const reportRefusal = (r) => (['E-NOT-FOUND', 'E-INPUT'].includes(r?.code) ? CODES[r.field] : null) ?? settleRefusal(r);
export const reportLabels = () => [GROUP, BASIS, THEN, THEN_DAY, LINES, FORMAT, ASK, CODES, DONE].flatMap((x) => Object.values(x));
const some = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v && v.length !== 0));

// ------------------------------------------------------------------------------------------------------ the address
const SPAN = /^(YEAR|Q[1-4]|M(0[1-9]|1[0-2])|DAYS|CALENDAR|PAY:\d{4}-\d{2}-\d{2})$/;
const oneOf = (v, list) => (list.includes(v) ? v : '');
const askOf = (v, accounts) => {
  const day = (k) => v(k).slice(0, 30);
  let span = SPAN.test(v('span')) ? v('span') : '';
  // a day that was typed wins over the part of the year that stood there; another part wins over the days that stood there
  if (v('was_span') && span === v('was_span') && (day('from') !== v('was_from') || day('to') !== v('was_to'))) span = 'DAYS';
  const days = span === 'DAYS' || (!span && (v('from') || v('to')));
  return some({ report: v('report'), span: span === 'YEAR' ? '' : span, from: days && day('from'), to: days && day('to'), basis: oneOf(v('basis'), ['PAYMENT']), compare: oneOf(v('compare'), ['BEFORE', 'YEAR']), rows: oneOf(v('rows'), ['SHORT']),
    tag: v('tag').replace(/\s+/g, ' ').slice(0, 200), accounts: accounts.filter((x) => UUID_RE.test(x)).slice(0, 200).map((x) => x.toLowerCase()) });
};
export function reportQuery(url) {
  const v = (k) => (url.searchParams.get(k) ?? '').trim();
  if (v('part') === 'made') return { made: true };
  if (v('part') === 'inside') return { inside: true, ...some({ span: /^(Q[1-4]|M(0[1-9]|1[0-2]))$/.test(v('span')) ? v('span') : '', of: /^[A-Z]{3,12}$/.test(v('of')) ? v('of') : '' }) };
  if (!/^[A-Z_]{3,30}$/.test(v('report'))) return {};
  return { ...askOf(v, url.searchParams.getAll('account')), ...some({ line: v('line').slice(0, 260), col: /^[a-z0-9_]{1,12}$/.test(v('col')) ? v('col') : '', when: oneOf(v('when'), ['THEN', 'CHANGE']), offset: /^[1-9][0-9]{0,6}$/.test(v('offset')) ? v('offset') : '', wave: UUID_RE.test(v('wave')) ? v('wave').toLowerCase() : '' }) };
}
const ORDER = ['report', 'span', 'from', 'to', 'basis', 'compare', 'rows', 'tag'];
function address(q) {
  if (q.made) return '?part=made';
  if (q.inside) return `?${new URLSearchParams(some({ part: 'inside', span: q.span, of: q.of }))}`;
  const p = new URLSearchParams(ORDER.filter((k) => q[k]).map((k) => [k, q[k]]));
  for (const x of q.accounts ?? []) p.append('account', x);
  for (const k of ['line', 'col', 'when', 'offset', 'wave']) if (q[k]) p.set(k, q[k]);
  return p.size ? `?${p}` : '';
}
export const reportLink = (base, q = {}) => `${base}/reports${address(q)}`;
const asked = ({ rows, offset, ...q }) => ({ ...q, ...(rows ? { view: rows } : {}), ...(offset ? { offset: Number(offset) } : {}) });
// what the page asks the database: one report; the list of them with what was released, for a user of a CPA; or the files that were made
export function reportReads(url) {
  const q = reportQuery(url);
  if (q.made) return [['outputs', 'output_list', {}, 'LIST']];
  if (q.inside) return [['inside', 'internal_report', some({ span: q.span, part: q.of }), 'FY']];
  return [['report', 'book_report', asked(q), 'FY'], ...(q.report ? [] : [['outputs', 'output_list', {}, 'LIST']])];
}
// the question of an answer, as an address says it
const said = (f) => some({ report: f.report, span: f.span === 'YEAR' ? '' : f.span, from: f.span === 'DAYS' && f.from, to: f.span === 'DAYS' && f.to, basis: oneOf(f.basis, ['PAYMENT']), compare: oneOf(f.compare, ['BEFORE', 'YEAR']), rows: oneOf(f.view, ['SHORT']), tag: f.tag, accounts: f.accounts });

export const tabs = (cid, on) => `<nav class="parts" aria-label="Areas of this page">${[['books', 'Reports of the books', ''], ['inside', 'Internal reports', '?part=inside'], ['made', 'Files that were made', '?part=made']].map(([k, label, to]) => `<a href="/app/c/${e(cid)}/reports${to}"${k === on ? ' aria-current="page"' : ''}>${label}</a>`).join('')}</nav>`;

// ------------------------------------------------------------------------------------------------------ the list of the reports
function listHtml(ctx, r) {
  const wave = r.books === 'WAVE';
  const onFile = (x) => (x.what === 'PAY' ? '' : x.wave ? `<p class="hint">${x.wave.from ? `<span>Report of Wave on file: ${e(x.wave.from)} to ${e(x.wave.to)}</span>` : `<span>Report of Wave on file: ${e(x.wave.to)}</span>`}</p>` : '<p class="hint">No report of Wave on file</p>');
  const card = (x) => `<section class="card${r.held ? '' : ' open'}"><h3>${r.held ? `<span>${e(x.title)}</span>` : `<a href="${e(ctx.at({ report: x.report }))}">${e(x.title)}</a>`}</h3><p>${e(x.says)}</p>${wave ? onFile(x) : ''}</section>`;
  return `${!r.books && !r.held ? `<p class="notice warn"><span>The settings of the company have no fiscal year yet. The reports need one.</span> <a href="${ctx.base}/settings">Open the settings</a></p>` : ''}`
    + `${wave && !r.held ? '<p class="notice">The books of this fiscal year are kept in Wave. Its own reports are shown here; the two reports of wages are made here.</p>' : ''}`
    + Object.entries(GROUP).map(([g, name]) => [name, r.reports.filter((x) => x.group === g)]).filter(([, l]) => l.length).map(([name, l]) => `<h2>${name}</h2><div class="cards reports-of">${l.map(card).join('')}</div>`).join('');
}

// ------------------------------------------------------------------------------------------------------ the question
const utc = (iso) => new Date(`${iso}T00:00:00Z`);
const iso = (d) => d.toISOString().slice(0, 10);
const later = (day, months) => { const d = utc(day); const t = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + months, 1)); t.setUTCDate(Math.min(d.getUTCDate(), new Date(Date.UTC(t.getUTCFullYear(), t.getUTCMonth() + 1, 0)).getUTCDate())); return iso(t); };
const before = (day) => iso(new Date(utc(day) - 86400000));
// the parts of a fiscal year, counted from its first day as the database counts them: [key, name, number, first day, last day]
export function partsOf(from, to) {
  const out = [['YEAR', 'Fiscal year', '', from, to]];
  for (const [mark, name, months, count] of [['Q', 'Quarter', 3, 4], ['M', 'Month', 1, 12]]) {
    for (let n = 1; n <= count; n += 1) {
      const first = later(from, months * (n - 1));
      const last = before(later(from, months * n));
      if (first <= to) out.push([mark === 'Q' ? `Q${n}` : `M${String(n).padStart(2, '0')}`, name, ` ${n}`, first, n === count || last > to ? to : last]);
    }
  }
  return out;
}
function spans(r) {
  const f = r.form;
  const day = r.what === 'DAY';
  const until = (a, b) => (r.today >= a && r.today <= b ? r.today : b);  // the balances of today, not of a day that is still to come
  const year = f.year_from ? partsOf(f.year_from, f.year_to).map(([k, name, n, a, b]) => [k, day ? `${name}${n}, up to ${until(a, b)}` : `${name}${n}, ${a} to ${b}`]) : [];
  const pay = r.what === 'PAY' ? [...(f.fiscal_year ? [['CALENDAR', `Calendar year ${f.fiscal_year}`]] : []), ...(f.paydays ?? []).map((d) => [`PAY:${d}`, `Payday ${d}`])] : [];
  return [...year, ...pay, ['DAYS', day ? 'Any other day' : 'Other days']];
}
function accountsField(ctx, r, t) {
  const on = new Set(r.form.accounts ?? []);
  const fault = t.fault.get('accounts');
  const list = Object.entries(GROUPS).map(([g, name]) => [name, r.form.choices.filter((a) => a.grp === g)]).filter(([, l]) => l.length);
  return `<details class="wide accounts-of"${fault ? ' open' : ''}><summary><span>Accounts:</span> ${on.size ? `<span>${on.size === 1 ? '1 account is chosen' : `${on.size} accounts are chosen`}</span>` : '<span>All accounts</span>'}</summary>${fault ? `<p class="msg">${e(fault)}</p>` : ''}<p class="hint">Without a mark the report holds all accounts.</p>`
    + `<div class="cols">${list.map(([name, l]) => `<div><h4>${name}</h4>${l.map((a) => tick('account', on.has(a.id), `${a.code ? `${a.code} ` : ''}${accountName(a, ctx.lang)}`, a.id, true)).join('')}</div>`).join('')}</div></details>`;
}
function askHtml(ctx, r) {
  const f = r.form;
  const t = formTools({ faults: r.faults }, { span: f.span, from: f.from ?? '', to: f.to ?? '', basis: f.basis, compare: f.compare, rows: f.view, tag: f.tag ?? '' }, 'q-');
  const own = r.books !== 'WAVE';
  const day = r.what === 'DAY';
  const pairs = (o) => Object.entries(o);
  return `<section class="record report-ask"><form method="get" action="${ctx.base}/reports" class="fields" data-form="ask" novalidate>${hidden('report', f.report)}${hidden('was_span', f.span)}${hidden('was_from', day ? '' : f.from ?? '')}${hidden('was_to', f.to ?? '')}`
    + t.choose('span', 'Period', spans(r))
    + (day ? dateField(t, 'to', 'Day', { check: 'NEED:day' }) : dateField(t, 'from', ASK.from, { check: 'NEED:day' }) + dateField(t, 'to', ASK.to, { check: 'NEED:day ORDER', follow: 'from' }))
    + (r.what === 'PAY' ? '' : t.choose('basis', 'Basis', pairs(BASIS)))
    + (own && f.report !== 'GL_DETAIL' ? t.choose('compare', 'Compare with', pairs(day ? THEN_DAY : THEN)) : '')
    + (own && r.short ? t.choose('rows', 'Detail', pairs(LINES)) : '')
    + (own && r.tags ? `${t.line('tag', 'Tag', 60, { list: 'tags-of' })}<datalist id="tags-of">${(f.tags ?? []).map((x) => `<option value="${e(x)}"></option>`).join('')}</datalist>` : '')
    + `<div class="field go"><button class="quiet">${icon('refresh')}Show</button></div>`
    + (own && f.choices ? accountsField(ctx, r, t) : '')
    + '</form></section>';
}

// ------------------------------------------------------------------------------------------------------ one report
export const MARK = { H: 'rh', S: 'rs', T: 'rt' };
const isNumber = (c) => Boolean(c.col || c.pct || c.type === 'MONEY' || c.type === 'DECIMAL');
// the heading of a column: the four digits of a CRA code need little room, and a period may take two lines, each with one day that does not break
const PERIOD = /^([0-9]{4}-[0-9]{2}-[0-9]{2} to) ([0-9]{4}-[0-9]{2}-[0-9]{2})$/;
export const headHtml = (c, number) => {
  const days = number ? c.title.match(PERIOD) : null;
  if (days) return `<th class="num"><span class="nb">${days[1]}</span> <span>${days[2]}</span></th>`;
  return `<th${number ? ' class="num"' : c.title === 'CRA code' ? ' class="code"' : ''}>${e(c.title)}</th>`;
};
// where a figure leads: to the entries behind it, to the entry itself, or to the paper that says it
function figure(ctx, r, row, c, shown) {
  if (row.e) return `<a href="${e(entryLink(ctx.base, { id: String(row.e) }))}">${shown}</a>`;
  if (!row.k) { const to = original(r.table.originals, row.ref?.source_id); return to ? to.replace('>Original<', () => `>${shown}<`) : shown; }
  return `<a href="${e(ctx.at({ ...ctx.q, line: row.k, col: row.at && c.col === 'close' ? row.at : c.col, when: c.then ? 'THEN' : c.diff ? 'CHANGE' : '', offset: '' }))}">${shown}</a>`;
}
function rowHtml(ctx, r, cols, row) {
  const at = (title) => cols.findIndex((c) => c.title === title);
  const cells = cols.map((c, i) => {
    const v = row.c[i];
    if (v === null || v === undefined) return isNumber(c) ? '<td class="num"></td>' : '<td></td>';
    if (isNumber(c)) {
      const shown = e(c.type === 'MONEY' ? minor(v, c.col === 'foreign' ? String(row.c[at('Currency')] ?? 'CAD') : 'CAD') : v);
      return `<td class="num" translate="no">${c.pct ? shown : figure(ctx, r, row, c, shown)}</td>`;
    }
    if (c.type === 'INT') return `<td translate="no">${row.e ? figure(ctx, r, row, c, e(v)) : e(v)}</td>`;
    const name = row.n && i === at('Account') ? accountName({ name: v, names: row.n }, ctx.lang) : v;
    return row.d || c.type === 'DATE' ? `<td translate="no">${e(name)}</td>` : `<td><span>${e(name)}</span></td>`;
  });
  return `<tr${MARK[row.m] ? ` class="${MARK[row.m]}"` : ''}>${cells.join('')}</tr>`;
}
const tableHtml = (ctx, r, sheet, named) => (sheet.rows.length ? `${named ? `<h3>${e(sheet.name)}</h3>` : ''}<table class="report${sheet.columns.length > 4 ? ' wide' : ''}"><tr>${sheet.columns.map((c) => headHtml(c, isNumber(c))).join('')}</tr>${sheet.rows.map((x) => rowHtml(ctx, r, sheet.columns, x)).join('')}</table>` : '');
const cad = (n) => `<b translate="no">${minor(n, 'CAD')}</b>`;
export const failed = (x) => `<div class="notice bad" role="alert"><p>${x.names ? '<b>This point is open:</b>' : '<b>This check does not agree:</b>'} <span>${e(x.says)}</span></p>${x.names ? `<p translate="no">${e(x.names)}</p>` : `<p><span>${e(x.one)}</span> ${cad(x.a)}</p><p><span>${e(x.other)}</span> ${cad(x.b)}</p>`}</div>`;
export const agreed = (list) => (list.length ? `<details class="agreed"><summary>${list.length === 1 ? '1 check agrees' : `${list.length} checks agree`}</summary><ul>${list.map((x) => `<li><span>${e(x.says)}</span>${x.one ? ` <span>${e(x.one)}</span> ${cad(x.a)}` : ''}</li>`).join('')}</ul></details>` : '');
export const daysOf = (from, to) => (from && from !== to ? `<span>${e(from)} to ${e(to)}</span>` : data(to));

// the files of exactly this question, and the button that has them written
function filesHtml(ctx, r) {
  const m = r.made;
  const q = ctx.q;
  const f = r.form;
  const fields = ORDER.filter((k) => q[k]).map((k) => hidden(k, q[k])).join('') + (q.accounts ?? []).map((x) => hidden('account', x)).join('') + (f.fiscal_year ? hidden('fiscal_year', f.fiscal_year) + hidden('period_end', f.year_to) : '');
  const open = (m?.state === 'WRITTEN' ? m.files ?? [] : []).map((x) => openLink(x.file_id, FORMAT[x.format] ?? e(words(x.format)))).filter(Boolean).join(' ');
  const waits = m?.state === 'REQUESTED';
  const state = waits ? '<p class="notice">The files are being written. This page updates by itself.</p>' : m?.state === 'FAILED' ? '<p class="notice warn">The files could not be written. Press the button once more.</p>'
    : m?.changed || m?.out_of_date ? '<p class="notice warn">The figures changed since these files were written. Press the button for new ones.</p>' : '';
  return `<div class="kept-as"><div class="row"><form method="post" action="/app/reports/make">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${fields}<button${waits ? ' disabled' : ''}>${icon('save')}Save as PDF and CSV</button></form>${open ? `${open} <small>${e(when(m.closed_at ?? m.requested_at))}</small>` : ''}</div>${state}${waits ? poll(ctx.at(q)) : ''}</div>`;
}
function reportPage(ctx, r) {
  const b = r.table;
  const bad = b.checks.filter((x) => !x.ok);
  const rest = b.accounts?.length > 3 ? ` <span>and ${b.accounts.length - 3} more</span>` : '';
  const head = facts([['Company', data(b.company)], [r.what === 'DAY' ? 'Day' : 'Period', daysOf(b.from, b.to)], ['Basis', b.basis ? BASIS[b.basis] : ''], ['Compared with', b.then_says ? `<span>${e(b.then_says)}</span>` : ''], ['Tag', b.tag ? data(b.tag) : ''],
    ['Accounts', b.accounts ? `${data(b.accounts.slice(0, 3).join(', '))}${rest}` : ''], ...b.head.map(([k, v]) => [e(k), `<span>${e(v)}</span>`]), ['Made on', data(b.made)]], 'facts-of');
  const many = b.sheets.length > 1;
  const more = [b.offset ? link(ctx.at({ ...ctx.q, offset: b.offset > 500 ? String(b.offset - 500) : '' }), 'The lines before', 'back') : '', b.next ? link(ctx.at({ ...ctx.q, offset: String(b.next) }), 'The next 500 lines', 'refresh') : ''].join('');
  return `${bad.map(failed).join('')}<section class="record report-head"><h2>${e(r.title)}</h2><p class="lead">${e(r.says)}</p>${head}${agreed(b.checks.filter((x) => x.ok))}${filesHtml(ctx, r)}</section>`
    + `${b.empty ? `<p class="notice"><span>${e(b.empty)}</span></p>` : ''}${b.sheets.map((s) => tableHtml(ctx, r, s, many)).join('')}${more ? `<p class="row">${more}</p>` : ''}${b.notes.map((x) => `<p class="hint"><span>${e(x)}</span></p>`).join('')}`;
}

// ------------------------------------------------------------------------------------------------------ the entries behind one figure
function figureHtml(ctx, r) {
  const x = r.figure;
  const show = (n) => (x.type === 'INT' ? e(n) : minor(n, x.col === 'foreign' ? x.texts?.at(-1) : 'CAD'));
  const was = x.when === 'CHANGE';
  const name = x.d ? data((x.names ? [...(x.texts ?? []).slice(0, -1), accountName({ name: x.texts?.at(-1), names: x.names }, ctx.lang)] : x.texts ?? []).join(' ')) : `<span>${(x.texts ?? []).map(e).join('</span> <span>')}</span>`;
  const opens = (y) => (y.entry_no ? `<a href="${e(entryLink(ctx.base, { id: String(y.entry_no) }))}" translate="no">${e(y.entry_no)}</a>`
    : y.ref?.period_id ? `<a href="${ctx.base}/payroll/${e(y.ref.period_id)}">Pay run</a>` : r.what === 'PAY' ? `<a href="${ctx.base}/payroll">Payroll</a>`
      : original(x.originals, y.ref?.source_id) || (y.ref ? `<a href="${ctx.base}/cpa">CPA area</a>` : `<a href="${e(ctx.at({ report: 'TRIAL_BALANCE', span: 'DAYS', to: y.day, basis: ctx.q.basis }))}">Trial balance</a>`));
  const own = (y) => y.entry_no || (y.ref && !y.ref.period_id && !y.ref.employee_id);  // the words of a person; the others are of the program
  const row = (y) => `<tr><td translate="no">${e(y.day ?? '')}</td><td>${opens(y)}</td><td${own(y) ? ' translate="no"' : ''}><span>${e(y.says ?? '')}</span></td><td translate="no">${e(y.party ?? '')}</td>${was ? `<td>${y.was ? 'Earlier period' : 'This period'}</td>` : ''}<td class="num" translate="no">${show(y.amount)}</td></tr>`;
  const heads = ['Day', 'Opens', 'Description', 'Name', ...(was ? ['Period'] : [])];
  const from = Number(ctx.q.offset ?? 0);
  return `<section class="record report-head"><h2>${e(r.title)}</h2>${facts([['Line', name], ['Column', `<span>${e(x.title)}</span>`], ['Figure', `<b translate="no">${show(x.figure)}</b>`], ['Entries', data(x.count)]], 'facts-of')}<p class="row">${link(ctx.at({ ...ctx.q, line: '', col: '', when: '', offset: '' }), 'Back to the report', 'back')}</p></section>`
    + (x.figure === x.sum ? '' : `<div class="notice bad" role="alert"><p><b>These entries do not add up to the figure.</b></p><p><span>Figure</span> <b translate="no">${show(x.figure)}</b></p><p><span>Entries</span> <b translate="no">${show(x.sum)}</b></p></div>`)
    + (x.rows.length ? `<table class="report wide"><tr>${heads.map((h) => `<th>${h}</th>`).join('')}<th class="num">Amount</th></tr>${x.rows.map(row).join('')}${x.next ? '' : `<tr class="rt"><td></td><td></td><td><span>Total</span></td><td></td>${was ? '<td></td>' : ''}<td class="num" translate="no">${show(x.sum)}</td></tr>`}</table>` : '<p class="notice">No entry stands behind this figure. It is 0.00.</p>')
    + (from || x.next ? `<p class="row">${from ? link(ctx.at({ ...ctx.q, offset: from > 500 ? String(from - 500) : '' }), 'The lines before', 'back') : ''}${x.next ? link(ctx.at({ ...ctx.q, offset: String(x.next) }), 'The next 500 lines', 'refresh') : ''}</p>` : '');
}

// ------------------------------------------------------------------------------------------------------ a year that is kept in Wave
function waveHtml(ctx, r) {
  const w = r.wave;
  const named = (x) => `${x.from && x.from !== x.to ? `<span>${e(x.from)} to ${e(x.to)}</span>` : data(x.to ?? '')}${x.basis ? ` <span>${WAVE_BASIS[x.basis] ?? ''}</span>` : ''}`;
  const others = w.others?.length ? `<details><summary>Other reports of this kind on file (${w.others.length})</summary><ul>${w.others.map((x) => `<li><a href="${e(ctx.at({ ...ctx.q, offset: '', wave: x.report_id }))}">${named(x)}</a></li>`).join('')}</ul></details>` : '';
  const title = `<h2>${e(r.title)}</h2><p class="lead">${e(r.says)}</p>`;
  if (w.state === 'MISSING') return `<section class="record report-head">${title}<p class="notice"><span>The books of these days are kept in Wave, and no report of this kind is on file.</span> <a href="${ctx.base}/import">Import the year</a></p>${others}</section>`;
  const f = w.file;
  const amount = (v) => /^[-\u2212(]?\$?[0-9][0-9,]*\.[0-9]{2}\)?$/.test(String(v ?? '').trim());
  const cols = Math.max(0, ...w.rows.map((x) => x.length));
  const head = facts([['File', `${data(f.name ?? '')} ${original(w.originals, f.source_id)}`], ['Period', named({ from: f.from, to: f.to })], ['Basis', f.basis ? WAVE_BASIS[f.basis] ?? '' : ''], ['Read at', f.read_at ? data(when(f.read_at)) : '']], 'facts-of');
  const from = Number(ctx.q.offset ?? 0);
  const more = [from ? link(ctx.at({ ...ctx.q, offset: from > 500 ? String(from - 500) : '' }), 'The lines before', 'back') : '', w.next ? link(ctx.at({ ...ctx.q, offset: String(w.next) }), 'The next 500 lines', 'refresh') : ''].join('');
  return `<section class="record report-head">${title}<p class="notice">These are the figures of Wave, as its report was read.</p>${w.exact ? '' : '<p class="notice warn">There is no report of Wave for exactly these days. This one is the nearest of the fiscal year.</p>'}${w.other_basis ? '<p class="notice warn">This report of Wave counts on the other basis.</p>' : ''}${head}${others}</section>`
    + `<table class="report${cols > 4 ? ' wide' : ''}">${w.columns ? `<tr>${w.columns.map((c) => `<th${['Debit', 'Credit', 'Balance', 'Total'].includes(c) ? ' class="num"' : ''}>${e(c)}</th>`).join('')}</tr>` : ''}${w.rows.map((x) => `<tr>${Array.from({ length: cols }, (_, i) => `<td${amount(x[i]) ? ' class="num"' : ''} translate="no">${e(x[i] ?? '')}</td>`).join('')}</tr>`).join('')}</table>`
    + (more ? `<p class="row">${more}</p>` : '');
}

// r: the answers of the page; q: its address; ctx: { csrf, cid, lang, client, years, y, all, release } of the page
export function reportHtml({ report: r, outputs }, q, area) {
  const base = `/app/c/${e(area.cid)}`;
  const ctx = { ...area, base, at: (x) => reportLink(base, x), q };
  const made = tabs(area.cid, 'made');
  const books = tabs(area.cid, 'books');
  if (q.made) { const x = reportsHtml(outputs, area); return { ...x, body: `${made}${x.body}` }; }
  if (!r?.ok) return { status: 409, body: `${books}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(reportRefusal(r))}.</span></p><p class="row">${link(ctx.at({}), 'All reports', 'back')}</p>` };
  if (r.view === 'LIST') {
    const notes = r.held ? `<p class="notice">The CPA makes these reports and releases them. What is released stands here and can be opened.</p>${outputs?.ok ? reportsHtml(outputs, area, true).body : `<p class="row">${link(ctx.at({ made: true }), 'Files that were made', 'file')}</p>`}` : '';
    return { status: 200, body: `${books}${notes}${listHtml(ctx, r)}` };
  }
  ctx.q = { ...said(r.form), ...some({ line: q.line, col: q.col, when: q.when, offset: q.offset, wave: q.wave }) };
  const shown = r.figure ? figureHtml(ctx, r) : `${askHtml(ctx, r)}${r.table ? reportPage(ctx, r) : r.wave ? waveHtml(ctx, r) : ''}`;
  return { status: r.faults?.length ? 409 : 200, body: `${books}<p class="row back-of"><a href="${e(ctx.at({}))}">${icon('back')}All reports</a></p>${shown}<script type="module" src="/app/assets/form.js"></script>` };
}

// ------------------------------------------------------------------------------------------------------ actions
export async function reportPost(step, form, cid, { call }) {
  if (step !== 'make') return null;
  const q = askOf((k) => get(form, k), form.getAll('account').map(String));
  const r = await call('book_report_make', { company_id: cid, ...asked(q), ...yearOf(form) });
  const view = address(q);
  if (r.ok) return { ok: true, text: r.unchanged ? DONE.SAME : DONE.NEW, ...(r.blocked ? { more: `<p class="notice warn">${BLOCKED[r.blocked] ?? e(words(r.blocked))}</p>` } : {}), view };
  return { ok: false, text: r.code === 'E-FIELDS' ? `Nothing was written. ${r.faults?.[0]?.says ?? ''}` : `Nothing was written: ${reportRefusal(r)}.`, view };
}
