// The part "Internal reports" of the page "Company reports" (TFAI-DEC-NEXT-007; R-272; F-521): nine parts of a fiscal year, a quarter or a month, each with its charts, the same figures as
// tables, its checks and at most five sentences that a person releases. Every figure, check and link comes from the database (pack_run.sql); the page draws them and counts nothing.
import { escapeHtml as e } from './util.js';
import { icon, poll, when, words } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { accountName, formTools, link } from './trade_view.js';
import { entryLink } from './entry_view.js';
import { facts } from './entry_form.js';
import { openLink } from './files_view.js';
import { handover } from './home_view.js';
import { INSIDE_STEPS } from './role_view.js';
import { MARK, agreed, daysOf, failed, partsOf, reportLink, reportRefusal, tabs } from './report_view.js';
import { bars, columns } from './chart.js';
import { BLOCKED } from './cpa_view.js';
import { yearOf } from './years.js';

const TEXT = { DRAFT: ['Draft', 'waiting'], RELEASED: ['Released', 'accepted'], WITHDRAWN: ['Withdrawn', ''] };
const WROTE = { AI: 'Written by AI', PERSON: 'Written by a person' };
const ONE = { now: 'This period', then: 'Earlier period' };
const DONE = { NEW: 'The PDF is being written to the folder 50-Corp-Reports.', SAME: 'These figures are in a PDF already. Nothing was written again.', CHANGE: 'The comment is saved as a draft.', RELEASE: 'The comment is released. It stands in the next PDF.', WITHDRAW: 'The release is taken back. The comment does not stand in the next PDF.', NONE: 'Nothing was changed.' };
const CODES = { 'E-STATE-TRANSITION': 'the page showed an older comment. Look at it again' };
export const packLabels = () => [WROTE, ONE, DONE, CODES].flatMap((o) => Object.values(o)).concat(Object.values(TEXT).map((x) => x[0]));
const LIMIT = 300;
const MOST = 5;
const SHOWN = 10;  // the lines of a table that a chart of names shows

// ------------------------------------------------------------------------------------------------------ where a figure leads
// the page that shows what will be paid or come in: the kind of a payment that is still ahead and the number of its record
export function aheadLink(base, kind, ref = '') {
  const id = encodeURIComponent(ref ?? '');
  const pages = { WAGES: id ? `/payroll/${id}` : '/payroll', REMITTANCE: '/payroll', HST: '/gst', LOAN: id ? `/registers?item=${id}#form` : '/registers', RECURRING: '/registers', PLAN: `/sales?kind=plans&id=${id}`, DIVIDEND: `/dividends?id=${id}`, STAFF: '/accounts' };
  return pages[kind] ? `${base}${pages[kind]}` : reportLink(base, kind === 'TAX' ? { inside: true, of: 'TAX' } : { report: kind === 'INVOICE' ? 'AR_AGING' : 'AP_AGING' });
}
function goes(ctx, p, l) {
  if (!l) return null;
  if (l.a) {
    const { view, span, ...q } = p.asks[l.a] ?? {};
    return reportLink(ctx.base, { ...q, span: span === 'YEAR' ? '' : span, rows: view, ...(l.k ? { line: l.k, col: l.c, when: l.w } : {}) });
  }
  if (l.e) return entryLink(ctx.base, { id: String(l.e) });
  if (l.h) return `#${l.h}`;
  if (l.t) return ctx.at({ of: l.t });
  return l.kind === 'TAX' ? ctx.at({ of: 'TAX' }) : aheadLink(ctx.base, l.kind, l.ref);
}

// ------------------------------------------------------------------------------------------------------ the tables
const isNumber = (c) => c.type === 'MONEY' || c.type === 'DECIMAL';
const named = (title) => title === 'Account' || title === 'Cost';  // the columns that hold the name of an account
function cellHtml(ctx, p, c, row, i, name) {
  const v = row.c[i];
  if (v === null || v === undefined) return isNumber(c) ? '<td class="num"></td>' : '<td></td>';
  const to = goes(ctx, p, row.l?.[i]);
  const own = row.d || c.d || c.type !== 'TEXT' || (row.n && i === name);
  const shown = e(c.type === 'MONEY' ? minor(v, 'CAD') : row.n && i === name && c.type === 'TEXT' ? accountName({ name: v, names: row.n }, ctx.lang) : v);
  return `<td${isNumber(c) ? ' class="num"' : ''}${own ? ' translate="no"' : ''}>${to ? `<a href="${e(to)}">${shown}</a>` : own ? shown : `<span>${shown}</span>`}</td>`;
}
function tableHtml(ctx, p, sheet, title) {
  if (!sheet.rows.length) return `${title ? `<h3>${e(sheet.name)}</h3>` : ''}<p class="notice">There is no entry for this table.</p>`;
  const name = Math.max(sheet.columns.findIndex((c) => named(c.title)), 0);  // the name of the account stands in its own column, without one in the first
  const row = (r) => `<tr${MARK[r.m] ? ` class="${MARK[r.m]}"` : ''}${r.h ? ` id="${e(r.h)}"` : ''}>${sheet.columns.map((c, i) => cellHtml(ctx, p, c, r, i, name)).join('')}</tr>`;
  return `${title ? `<h3>${e(sheet.name)}</h3>` : ''}<table class="report${sheet.columns.length > 4 ? ' wide' : ''}"><tr>${sheet.columns.map((c) => `<th${isNumber(c) ? ' class="num"' : ''}>${e(c.title)}</th>`).join('')}</tr>${sheet.rows.map(row).join('')}</table>`;
}

// ------------------------------------------------------------------------------------------------------ the charts: the figures of the tables below them, drawn
const column = (sheet, title) => sheet.columns.findIndex((c) => c.title === title);
const sheetOf = (p, name) => p.sheets.find((s) => s.name === name);
const plain = (sheet) => sheet.rows.filter((r) => !MARK[r.m]);
const cents = (v) => Number(v ?? 0);
const shownOf = (now, then) => `<span translate="no">${minor(now, 'CAD')}${then === undefined || then === null ? '' : `<small>${minor(then, 'CAD')}</small>`}</span>`;
const few = (n) => (n > SHOWN ? '<p class="hint">The chart shows the first ten lines of the table.</p>' : '');
// the months of a table: two digits below each, and the year where it begins
const month = (label, n) => ({ mark: label.slice(5, 7), ...(n === 0 || label.slice(5, 7) === '01' ? { under: label.slice(0, 4) } : {}) });
const CHARTS = {
  YEAR(ctx, p) {
    const s = p.sheets[0];
    const then = s.columns.length > 2 && s.rows.some((r) => cents(r.c[2]) !== 0);
    const rows = s.rows.filter((r) => ['Income', 'Cost of sales', 'Costs', 'Profit before income tax'].includes(r.c[0]));
    return bars('ct-year', 'Income, costs and profit', rows.map((r) => ({ name: `<span>${e(r.c[0])}</span>`, values: [cents(r.c[1]), ...(then ? [cents(r.c[2])] : [])], shown: shownOf(r.c[1], then ? r.c[2] : null) })), [{ name: ONE.now, fill: 1 }, ...(then ? [{ name: ONE.then, fill: 4 }] : [])]);
  },
  MONTHS(ctx, p) {
    const s = p.sheets[0];
    const at = ['Income', 'Cost of sales', 'Costs', 'Profit before income tax'].map((t) => [t, column(s, t)]).filter(([, i]) => i >= 0);
    const fill = { Income: 1, 'Cost of sales': 4, Costs: 2, 'Profit before income tax': 3 };
    const says = (r) => { const v = Object.fromEntries(at.map(([t, i]) => [t, minor(r.c[i], 'CAD')])); return `${r.c[0]}: Income ${v.Income}, ${v['Cost of sales'] ? `cost of sales ${v['Cost of sales']}, ` : ''}costs ${v.Costs}, profit before income tax ${v['Profit before income tax']}`; };
    return columns('ct-months', 'Income, costs and profit by month', plain(s).map((r, n) => ({ ...month(r.c[0], n), says: says(r), values: at.map(([, i]) => cents(r.c[i])) })), at.map(([t]) => ({ name: t, fill: fill[t], line: t === 'Profit before income tax' })));
  },
  COSTS(ctx, p) {
    const s = p.sheets[0];
    const rows = plain(s);
    const [name, now] = [column(s, 'Cost'), column(s, 'Amount')];
    const then = column(s, 'Net change') >= 0 ? now + 1 : -1;
    return bars('ct-costs', 'Costs', rows.slice(0, SHOWN).map((r) => ({ name: `<span translate="no">${e(accountName({ name: r.c[name], names: r.n }, ctx.lang))}</span>`, values: [cents(r.c[now]), ...(then > 0 ? [cents(r.c[then])] : [])], shown: shownOf(r.c[now], then > 0 ? r.c[then] : null) })), [{ name: ONE.now, fill: 2 }, ...(then > 0 ? [{ name: ONE.then, fill: 4 }] : [])]) + few(rows.length);
  },
  CUSTOMERS(ctx, p) {
    const rows = plain(p.sheets[0]);
    return bars('ct-customers', 'Income by customer', rows.slice(0, SHOWN).map((r) => ({ name: r.d ? data(r.c[0]) : `<span>${e(r.c[0])}</span>`, values: [cents(r.c[1])], shown: shownOf(r.c[1]) })), [{ name: 'Income', fill: 1 }]) + few(rows.length);
  },
  CASH(ctx, p) {
    const line = [{ name: 'Cash and bank', fill: 1, line: true }];
    const [past, next] = [sheetOf(p, 'Cash by month'), sheetOf(p, 'Next 90 days by week')];
    const draw = (id, title, s, t, mark, o) => { const i = column(s, t); return columns(id, title, plain(s).map((r, n) => ({ ...mark(r.c[0], n), says: `${r.c[0]}: ${minor(r.c[i], 'CAD')}`, values: [cents(r.c[i])] })), line, o); };
    return (past && plain(past).length ? draw('ct-cash', 'Cash and bank at the end of each month', past, 'Cash and bank at the end', month) : '')
      + (next ? draw('ct-weeks', 'Cash and bank at the end of each week, next 90 days', next, 'Balance', (label) => ({ mark: label.slice(5, 10) }), { every: 3 }) : '');
  },
  OPEN(ctx, p) {
    const two = [['Aged receivables', 'Customers owe the company', 1], ['Aged payables', 'The company owes suppliers', 2]].map(([name, says, fill]) => [sheetOf(p, name), says, fill]).filter(([s]) => s).map(([s, says, fill]) => ({ s, says, fill, total: s.rows.find((r) => r.m === 'T') })).filter((x) => x.total);
    if (!two.length) return '';
    return bars('ct-open', 'Open amounts by age', ['Not due', '1 to 30 days', '31 to 60 days', '61 to 90 days', 'Over 90 days'].map((t) => { const v = two.map((x) => cents(x.total.c[column(x.s, t)])); return { name: `<span>${t}</span>`, values: v, shown: shownOf(v[0], v[1]) }; }), two.map((x) => ({ name: x.says, fill: x.fill })));
  },
};
const chartOf = (ctx, p) => (p.sheets.some((s) => plain(s).length || s.rows.some((r) => r.m === 'T')) ? CHARTS[p.part]?.(ctx, p) ?? '' : '');

// ------------------------------------------------------------------------------------------------------ one part
function leadHtml(ctx, l) {
  if (!l) return '';
  const value = l.type === 'MONEY' ? minor(l.value, 'CAD') : l.type === 'DECIMAL' ? `${l.value} %` : String(l.value);
  const name = l.name === undefined || l.name === null ? '' : l.names ? data(accountName({ name: l.name, names: l.names }, ctx.lang)) : l.d ? data(l.name) : `<span>${e(l.name)}</span>`;
  return `<p class="lead-figure"><span>${e(l.says)}</span> <b translate="no">${e(value)}</b>${name ? ` ${name}` : ''}</p>`;
}
const LEFT = (n) => (n === 1 ? 'The program left out 1 sentence of the AI, because a number in it stands in no figure of this part.' : `The program left out ${n} sentences of the AI, because a number in them stands in no figure of this part.`);
function commentHtml(ctx, r, p) {
  const x = p.text;
  const typed = ctx.typed?.form === 'comment' ? ctx.typed : null;
  const stored = Object.fromEntries(x.sentences.map((s, i) => [`sentences_${i + 1}`, s.says]));
  const t = formTools(typed, stored, 'c-');
  const [says, cls] = TEXT[x.state] ?? [];
  const head = (action, more = '') => `<form method="post" action="/app/inside/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${hidden('span', r.form.span)}${hidden('of', p.part)}${hidden('fiscal_year', r.form.fiscal_year)}${hidden('period_end', r.form.year_to)}${hidden('version_no', x.version_no)}`;
  const count = x.sentences.length;
  const list = count ? `<p class="row">${says ? `<span class="state ${cls}">${says}</span>` : ''}<span>${WROTE[x.origin] ?? ''}</span>${x.by ? ` ${data(x.by)}` : ''}${x.at ? ` <small translate="no">${e(when(x.at))}</small>` : ''}</p>`
    + `<ul>${x.sentences.map((s) => `<li>${data(s.says)}${s.fault ? `<small>${e(s.fault)}</small>` : ''}</li>`).join('')}</ul>` : '<p>No comment was written for this part.</p>';
  const stale = count && x.stale ? '<p class="notice warn">The figures changed since this comment was written. Read it again. A sentence with a number that is no longer in the figures is marked and does not stand in the PDF.</p>' : '';
  const acts = (count && x.state !== 'RELEASED' ? `${head('release')}<button>${icon('yes')}Release</button></form>` : '') + (x.state === 'RELEASED' ? `${head('withdraw')}<button class="quiet">${icon('back')}Take the release back</button></form>` : '');
  const edit = `<details class="part"${typed ? ' open' : ''}><summary><h3>${count ? 'Change the comment' : 'Write a comment'}</h3></summary>${head('change', ' data-form="comment" novalidate')}<p class="hint">At most five sentences of 300 characters. Every number in them must stand in the figures of this part, as it is written there.</p><div class="fields">`
    + `${Array.from({ length: MOST }, (_, i) => t.area(`sentences_${i + 1}`, `Sentence ${i + 1}`, LIMIT, { rows: 2 })).join('')}</div><div class="row"><button name="then" value="SAVE">${icon('save')}Save as a draft</button><button class="quiet" name="then" value="RELEASE">${icon('yes')}Save and release</button></div></form></details>`;
  const ai = ctx.store || ctx.client || count ? '' : `<p>Your AI assistant can write it from these figures:</p>${handover(`Write the comments of the internal reports of ${ctx.company} for the fiscal year ${ctx.year} in TaxFinanceAI.`)}`;
  return `<section class="comment record" id="comment"><h3>Comment</h3>${list}${x.refused ? `<p class="hint">${LEFT(Number(x.refused))}</p>` : ''}${stale}${acts ? `<div class="row acts">${acts}</div>` : ''}${ai}${edit}</section>`;
}
function partHtml(ctx, r) {
  const p = r.report;
  const bad = p.checks.filter((x) => !x.ok);
  const rest = p.sheets.length > 1;
  return `${bad.map(failed).join('')}<section class="record report-head"><h2>${e(p.title)}</h2><p class="lead">${e(p.says)}</p>${facts([['Period', daysOf(r.form.from, r.form.end)], ['Counted up to', r.form.running && r.form.to !== r.form.end ? data(r.form.to) : '']], 'facts-of')}${leadHtml(ctx, p.lead)}</section>`
    + `${chartOf(ctx, p)}${p.sheets.map((s) => tableHtml(ctx, p, s, rest)).join('')}${agreed(p.checks.filter((x) => x.ok))}${p.notes.map((x) => `<p class="hint"><span>${e(x)}</span></p>`).join('')}${commentHtml(ctx, r, p)}`;
}

// ------------------------------------------------------------------------------------------------------ the page
function askHtml(ctx, r) {
  const f = r.form;
  const t = formTools({ faults: r.faults }, { span: f.span, of: f.part }, 'q-');
  const spans = f.year_from ? partsOf(f.year_from, f.year_to).filter(([, , , a]) => a <= r.today).map(([k, name, n, a, b]) => [k, `${name}${n}, ${a} to ${b}`]) : [[f.span, 'Fiscal year']];
  return `<section class="record report-ask"><form method="get" action="${ctx.base}/reports" class="fields" data-form="ask" novalidate>${hidden('part', 'inside')}${t.choose('span', 'Period', spans)}${t.choose('of', 'Report', (r.parts ?? []).map((x) => [x.part, x.title]))}`
    + `<div class="field go"><button class="quiet">${icon('refresh')}Show</button></div></form></section>`;
}
function fileHtml(ctx, r) {
  const m = r.made;
  const f = r.form;
  const open = (m?.state === 'WRITTEN' ? m.files ?? [] : []).map((x) => openLink(x.file_id, 'Open the PDF')).filter(Boolean).join(' ');
  const waits = m?.state === 'REQUESTED';
  const state = waits ? '<p class="notice">The files are being written. This page updates by itself.</p>' : m?.state === 'FAILED' ? '<p class="notice warn">The files could not be written. Press the button once more.</p>'
    : m?.changed || m?.out_of_date ? '<p class="notice warn">The figures changed since these files were written. Press the button for new ones.</p>' : '';
  return `<div class="kept-as"><div class="row"><form method="post" action="/app/inside/make">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${hidden('span', f.span)}${hidden('of', f.part)}${hidden('fiscal_year', f.fiscal_year)}${hidden('period_end', f.year_to)}<button${waits ? ' disabled' : ''}>${icon('save')}Save the nine parts as PDF</button></form>${open ? `${open} <small>${e(when(m.closed_at ?? m.requested_at))}</small>` : ''}</div>`
    + `<p class="hint">The PDF holds the tables and the comments that are released.</p>${state}${waits ? poll(ctx.at({ of: f.part })) : ''}</div>`;
}
const listHtml = (ctx, r) => `<nav class="list" aria-label="Parts of the report"><ul class="part-list">${r.parts.map((x) => { const [says, cls] = TEXT[x.text] ?? []; return `<li><a href="${e(ctx.at({ of: x.part }))}"${x.part === r.form.part ? ' aria-current="page"' : ''}><b>${e(x.title)}</b><small>${e(x.says)}</small>${says ? ` <span class="state ${cls}"><span>Comment:</span> <span>${says}</span></span>` : ''}</a></li>`; }).join('')}</ul></nav>`;

// r: the answer of internal_report; q: the address; area: { csrf, cid, lang, client, store, company, year } of the page; typed: what stood in the form that was refused
export function packHtml(r, q, area) {
  const base = `/app/c/${e(area.cid)}`;
  const ctx = { ...area, base, at: (x) => reportLink(base, { inside: true, span: q.span, ...x }) };
  const top = tabs(area.cid, 'inside');
  const end = '<script type="module" src="/app/assets/form.js"></script>';
  if (!r?.ok) return { status: 409, body: `${top}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(reportRefusal(r))}.</span></p>` };
  if (r.held) return { status: 200, body: `${top}<p class="notice">The CPA makes these reports and releases them. What is released stands on the part "Files that were made".</p><p class="row">${link(reportLink(base, { made: true }), 'Files that were made', 'file')}</p>` };
  if (r.stop) return { status: 200, body: `${top}<p class="notice"><span>${e(r.stop)}</span> <a href="${base}/change">Change to own books</a></p>` };
  if (r.faults?.length) return { status: 409, body: `${top}${askHtml(ctx, r)}<p class="notice warn"><span>${e(r.faults[0].says)}</span></p>${end}` };
  ctx.year = r.form.fiscal_year;
  return { status: 200, body: `${top}${askHtml(ctx, r)}${fileHtml(ctx, r)}<div class="split parted">${listHtml(ctx, r)}<div>${partHtml(ctx, r)}</div></div>${end}<script type="module" src="/app/assets/home.js"></script>` };
}

// ------------------------------------------------------------------------------------------------------ actions
const refusal = (r) => CODES[r?.code] ?? reportRefusal(r);
export async function packPost(step, form, cid, { call }) {
  if (!INSIDE_STEPS.includes(step)) return null;
  const [span, of] = [get(form, 'span'), get(form, 'of')];
  const view = reportLink('', { inside: true, span: span === 'YEAR' ? '' : span, of }).replace(/^\/reports/, '');
  const ask = { company_id: cid, span, ...yearOf(form) };
  if (step === 'make') {
    const r = await call('internal_report_make', ask);
    if (r.ok) return { ok: true, text: r.unchanged ? DONE.SAME : DONE.NEW, ...(r.blocked ? { more: `<p class="notice warn">${BLOCKED[r.blocked] ?? e(words(r.blocked))}</p>` } : {}), view };
    return { ok: false, text: r.code === 'E-FIELDS' ? `Nothing was written. ${r.faults?.[0]?.says ?? ''}` : `Nothing was written: ${refusal(r)}.`, view };
  }
  const given = Array.from({ length: MOST }, (_, i) => get(form, `sentences_${i + 1}`)).filter(Boolean);
  const action = step === 'change' && get(form, 'then') === 'RELEASE' ? 'RELEASE' : step.toUpperCase();
  const r = await call('internal_report_text', { ...ask, action, part: of, version_no: Number(get(form, 'version_no')), ...(step === 'change' ? { sentences: given } : {}) });
  if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' ? DONE.NONE : DONE[action], view: `${view}#comment` };
  return { ok: false, text: r.code === 'E-FIELDS' ? step === 'change' ? 'Nothing was saved. Look at the marked fields.' : 'Nothing was released. Change the marked sentence first.' : `Nothing was saved: ${refusal(r)}.`, view,
    ...(step === 'change' ? { typed: { form: 'comment', values: Object.fromEntries(given.map((s, i) => [`sentences_${i + 1}`, [s]])), faults: r.faults ?? [] } } : {}) };
}
