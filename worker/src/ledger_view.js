// The page Ledger and comparison (Owner order of 2026-12-25; TFAI-NVR-002: R-087): the content of each report exported from Wave and
// read into the database, one after the other, read-only. The CPA accepts each one or marks it for correction. A report to correct is
// redone in Wave and put into the Inbox again; the new one replaces it here. Above them stands the reconciliation of the year
// (rec_view.js), and a day of the ledger opens from each of its differences. K3 decides.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor, text } from './invoice_view.js';
import { checkRefusal } from './check_view.js';
import { driveFile } from './files_view.js';
import { recHtml, recPost } from './rec_view.js';
import { yearName } from './years.js';

const KIND = { TRIAL_BALANCE: 'Trial balance', GL_DETAIL: 'General ledger detail', AR_AGING: 'Accounts receivable aging', AP_AGING: 'Accounts payable aging', CHART_OF_ACCOUNTS: 'Chart of accounts', JOURNAL_LINES: 'Journal entries' };
const MARK = { ACCEPTED: 'Accepted', CORRECT: 'To be corrected in Wave', NONE: 'Not reviewed yet', REPLACED: 'Replaced by a newer report' };
export const ledgerLabels = () => [KIND, MARK, ORIGIN].flatMap((x) => Object.values(x));

const COLUMNS = {
  AGING: [['day', 'Date'], ['name', 'Name'], ['account', 'Number'], ['due', 'Due'], ['balance', '#Open amount']],
  TRIAL_BALANCE: [['account', 'Account'], ['name', 'Name'], ['debit', '#Debit'], ['credit', '#Credit']],
  CHART_OF_ACCOUNTS: [['account', 'Account'], ['name', 'Name']],
  LINES: [['day', 'Date'], ['account', 'Account'], ['name', 'Description'], ['debit', '#Debit'], ['credit', '#Credit'], ['balance', '#Balance']],
};
const columnsOf = (kind) => COLUMNS[kind] ?? COLUMNS[kind.endsWith('_AGING') ? 'AGING' : 'LINES'];
const span = (q) => (q.from_day && q.to_day ? `<span>${e(q.from_day)} to ${e(q.to_day)}</span>` : q.as_of ? `<span>As of ${e(q.as_of)}</span>` : '');
const stateOf = (q) => (q.newer && q.mark !== 'ACCEPTED' ? 'REPLACED' : q.mark ?? 'NONE');
const stateHtml = (q) => `<span class="state ${{ ACCEPTED: 'accepted', CORRECT: 'rejected', NONE: 'waiting' }[stateOf(q)] ?? ''}">${MARK[stateOf(q)]}</span>${q.marked_at && stateOf(q) !== 'REPLACED' ? ` <small>${e(when(q.marked_at))}</small>` : ''}${q.note ? `<br>${data(q.note)}` : ''}`;

function marks(ctx, q) {
  const form = (mark, extra, label, ic, quiet) => `<form method="post" action="/app/ledger/mark">${ctx.head}${hidden('report_id', q.report_id)}${hidden('mark', mark)}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></form>`;
  return `<div class="row">${q.mark === 'ACCEPTED' ? '' : form('ACCEPTED', '', 'Accept', 'yes', false)}</div><details><summary>Correct</summary>${form('CORRECT', `<div class="fields">${text('note', 'What is wrong', { max: 400, hint: 'Correct it in Wave, export the report again and put it into the Inbox' })}</div>`, 'Mark for correction', 'refresh', true)}</details>`;
}

export function ledgerQuery(url) {
  const [report, after, day] = ['report', 'after', 'day'].map((k) => url.searchParams.get(k) ?? '');
  if (/^[12][0-9]{3}-[01][0-9]-[0-3][0-9]$/.test(day)) return { day };
  return { ...(UUID_RE.test(report) ? { report_id: report } : { content: true }), ...(/^[0-9]{1,8}$/.test(after) ? { after_line: Number(after) } : {}) };
}

const cell = (l, [k, h], cur) => (h.startsWith('#') ? `<td class="num">${minor(l[k], cur)}</td>` : `<td translate="no">${e(l[k] ?? '')}</td>`);
const linesTable = (cols, lines, cur) => `<table${cols.length > 4 ? ' class="wide"' : ''}><tr>${cols.map(([, h]) => (h.startsWith('#') ? `<th class="num">${h.slice(1)}</th>` : `<th>${h}</th>`)).join('')}</tr>${lines.map((l) => `<tr>${cols.map((c) => cell(l, c, cur)).join('')}</tr>`).join('')}</table>`;
const backLink = (ctx, to = '') => `<p><a class="button quiet" href="${ctx.at}${to}">${icon('back')}Back</a></p>`;

// one report with its lines, read-only
function reportHtml(ctx, r) {
  const q = r.report;
  return `${backLink(ctx)}<h2>${KIND[q.kind] ?? e(q.kind)}</h2><dl><dt>Period</dt><dd>${span(q)}</dd><dt>File</dt><dd>${driveFile(q.copy_file_id, q.name)}</dd>`
    + `<dt>Read</dt><dd>${e(when(q.imported_at))}</dd><dt>State</dt><dd>${stateHtml(q)}</dd></dl>${marks({ ...ctx, head: `${ctx.head}${hidden('open', q.report_id)}` }, q)}`
    + `${linesTable(columnsOf(q.kind), r.lines, q.currency ?? 'CAD')}${r.next ? `<p><a class="button quiet" href="${ctx.at}?report=${e(q.report_id)}&amp;after=${e(r.next)}">Next lines</a></p>` : ''}`;
}

// the entries of one day, as they count: the way from a difference to its side in the ledger
const ORIGIN = { OWN: 'Entry of this system', CPA: 'Adjusting entry of the CPA' };
const DAY = [['account', 'Account'], ['name', 'Description'], ['debit', '#Debit'], ['credit', '#Credit']];
function dayHtml(ctx, r) {
  const from = (l) => (l.origin ? `<span>${ORIGIN[l.origin] ?? ''}</span>${l.entry ? ` ${data(l.entry)}` : ''}` : '<span>Report of the ledger</span>');
  return `${backLink(ctx, '#reconcile')}<h2>Entries in the ledger on ${e(r.day)}</h2>${r.entries.length ? `<table class="wide"><tr>${DAY.map(([, h]) => (h.startsWith('#') ? `<th class="num">${h.slice(1)}</th>` : `<th>${h}</th>`)).join('')}<th>Source</th></tr>`
    + `${r.entries.map((l) => `<tr>${DAY.map((c) => cell(l, c)).join('')}<td>${from(l)}</td></tr>`).join('')}</table>` : '<p>The ledger has no entry on this day.</p>'}`;
}

// r: ledger_papers; rec: reconcile_list; y: the fiscal year of the page; asked: what the address asked of the reconciliation
export function ledgerHtml(r, rec, csrf, cid, { y, client = false, asked = {} } = {}) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(checkRefusal(r))}</p>` };
  const ctx = { at: `/app/c/${e(cid)}/ledger`, head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}` };
  if (r.report) return { status: 200, body: reportHtml(ctx, r) };
  if (r.day) return { status: 200, body: dayHtml(ctx, r) };
  const wrong = r.reports.filter((q) => stateOf(q) === 'CORRECT').length;
  // the content of a report: its first lines, and the way to all of them
  const content = (q) => `<section class="panel" id="r-${e(q.report_id)}"><h3><span>${KIND[q.kind] ?? e(q.kind)}</span>${q.account_code ? ` ${data(q.account_code)}` : ''}</h3><p>${span(q)} ${driveFile(q.copy_file_id, q.name)} ${stateHtml(q)}</p>`
    + `${q.lines?.length ? linesTable(columnsOf(q.kind), q.lines, q.currency ?? 'CAD') : ''}${Number(q.rows) > (q.lines?.length ?? 0) ? `<p><a href="${ctx.at}?report=${e(q.report_id)}">All lines (${e(q.rows)})</a></p>` : ''}${marks(ctx, q)}</section>`;
  const row = (q) => `<tr><td><a href="${ctx.at}?report=${e(q.report_id)}">${KIND[q.kind] ?? e(q.kind)}</a>${q.account_code ? ` ${data(q.account_code)}` : ''}</td><td>${span(q)}</td><td class="num">${e(q.rows)}</td><td>${driveFile(q.copy_file_id, q.name)}</td><td>${stateHtml(q)}</td></tr>`;
  const table = (list) => `<table class="wide"><tr><th>Report</th><th>Period</th><th class="num">Lines</th><th>File</th><th>State</th></tr>${list.map(row).join('')}</table>`;
  const now = r.reports.filter((q) => stateOf(q) !== 'REPLACED');
  const old = r.reports.filter((q) => stateOf(q) === 'REPLACED');
  const open = r.not_imported.length ? `<section class="panel"><h2>Not read into the database yet</h2><ul>${r.not_imported.map((f) => `<li>${driveFile(f.copy_file_id, f.name)}</li>`).join('')}</ul><p>The AI assistant of the CPA reads them. They appear in the list below afterwards.</p></section>` : '';
  const jump = now.length > 1 ? `<ul class="jump">${now.map((q) => `<li><a href="#r-${e(q.report_id)}">${KIND[q.kind] ?? e(q.kind)}</a>${q.account_code ? ` ${data(q.account_code)}` : ''} ${span(q)}</li>`).join('')}</ul>` : '';
  return { status: 200, body: `<p class="lead">The reports of the ledger as they were read, and their reconciliation with the documents. This page changes nothing in them. A report marked for correction is corrected in Wave, exported again and put into the Inbox; it then takes the place of the earlier one. <a href="${ctx.at.replace(/ledger$/, 'import')}">Import the year</a></p>`
    + `${wrong ? `<p class="notice warn">${wrong === 1 ? '1 report waits for its correction' : `${wrong} reports wait for their correction`}. Company reports and tax forms of this year are generated again after that.</p>` : ''}${recHtml(rec, csrf, cid, { y, client, asked })}${open}`
    + `<h2>Reports of the fiscal year</h2>${y ? `<p>${yearName(y)}</p>` : ''}${now.length ? `${jump}${now.map(content).join('')}` : '<p>No ledger report of this year has been read yet. Put the exports from Wave into the Inbox, in the folder of the year.</p>'}`
    + `${old.length ? `<details><summary>Earlier versions (${old.length})</summary>${table(old)}</details>` : ''}` };
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function ledgerPost(action, form, cid, { call }) {
  if (action !== 'mark') return recPost(action, form, cid, { call });
  const id = get(form, 'report_id');
  const view = UUID_RE.test(get(form, 'open')) ? `?report=${get(form, 'open')}` : '';
  const r = UUID_RE.test(id) ? await call('ledger_mark', { company_id: cid, report_id: id, mark: get(form, 'mark'), ...(get(form, 'note') ? { note: get(form, 'note') } : {}) }) : { code: 'E-NOT-FOUND' };
  if (!r.ok) return { view, ok: false, text: `Not done: ${checkRefusal(r)}.` };
  return { view, ok: true, text: r.mark === 'ACCEPTED' ? 'The report is accepted.' : 'The report is marked for correction. Correct it in Wave, export it again and put it into the Inbox.' };
}
