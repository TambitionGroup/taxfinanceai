// The page Ledger Reports (Owner order of 2026-12-25): the reports exported from Wave and read into the database, read-only.
// The CPA accepts each one or marks it for correction. A report to correct is redone in Wave and put into the Inbox again; the
// new one replaces it here. The check of the reports over the whole fiscal year stands on this page as well. K3 decides.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor, text } from './invoice_view.js';
import { checkHtml, checkRefusal } from './check_view.js';
import { driveFile } from './files_view.js';

const KIND = { TRIAL_BALANCE: 'Trial balance', GL_DETAIL: 'General ledger detail', AR_AGING: 'Accounts receivable aging', AP_AGING: 'Accounts payable aging', CHART_OF_ACCOUNTS: 'Chart of accounts', JOURNAL_LINES: 'Journal entries' };
const MARK = { ACCEPTED: 'Accepted', CORRECT: 'To be corrected in Wave', NONE: 'Not reviewed yet', REPLACED: 'Replaced by a newer report' };
export const ledgerLabels = () => [KIND, MARK].flatMap((x) => Object.values(x));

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
  const [year, report, after] = ['year', 'report', 'after'].map((k) => url.searchParams.get(k) ?? '');
  return { ...(/^2[01][0-9]{2}$/.test(year) ? { fiscal_year: Number(year) } : {}), ...(UUID_RE.test(report) ? { report_id: report } : {}), ...(/^[0-9]{1,8}$/.test(after) ? { after_line: Number(after) } : {}) };
}

// one report with its lines, read-only
function reportHtml(ctx, r) {
  const q = r.report;
  const cols = columnsOf(q.kind);
  const cur = q.currency ?? 'CAD';
  const cell = (l, [k, h]) => (h.startsWith('#') ? `<td class="num">${minor(l[k], cur)}</td>` : `<td translate="no">${e(l[k] ?? '')}</td>`);
  return `<p><a class="button quiet" href="${ctx.at}?year=${e(q.fiscal_year ?? '')}">${icon('back')}Ledger Reports</a></p><h2>${KIND[q.kind] ?? e(q.kind)}</h2><dl><dt>Period</dt><dd>${span(q)}</dd><dt>File</dt><dd>${driveFile(q.copy_file_id, q.name)}</dd>`
    + `<dt>Read</dt><dd>${e(when(q.imported_at))}</dd><dt>State</dt><dd>${stateHtml(q)}</dd></dl>${marks({ ...ctx, head: `${ctx.head}${hidden('open', q.report_id)}` }, q)}`
    + `<table${cols.length > 4 ? ' class="wide"' : ''}><tr>${cols.map(([, h]) => (h.startsWith('#') ? `<th class="num">${h.slice(1)}</th>` : `<th>${h}</th>`)).join('')}</tr>${r.lines.map((l) => `<tr>${cols.map((c) => cell(l, c)).join('')}</tr>`).join('')}</table>`
    + `${r.next ? `<p><a class="button quiet" href="${ctx.at}?report=${e(q.report_id)}&amp;after=${e(r.next)}">Next lines</a></p>` : ''}`;
}

// r: ledger_papers; check: check_list of the ledger for the year of the page
export function ledgerHtml(r, check, csrf, cid, { fy, owner }) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(checkRefusal(r))}</p>` };
  const ctx = { at: `/app/c/${e(cid)}/ledger`, head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}${fy ? hidden('fiscal_year', fy) : ''}` };
  if (r.report) return { status: 200, body: reportHtml(ctx, r) };
  const years = [...new Set([...r.years, ...(fy ? [fy] : [])])].sort((a, b) => b - a);
  const nav = `<p class="row" role="group" aria-label="Year">${years.map((y) => (y === fy ? `<strong class="pill">Fiscal year ${y}</strong>` : `<a class="button quiet" href="${ctx.at}?year=${y}">${y}</a>`)).join('')}</p>`;
  const wrong = r.reports.filter((q) => stateOf(q) === 'CORRECT').length;
  const row = (q) => `<tr><td><a href="${ctx.at}?report=${e(q.report_id)}">${KIND[q.kind] ?? e(q.kind)}</a>${q.account_code ? ` ${data(q.account_code)}` : ''}</td><td>${span(q)}</td><td class="num">${e(q.rows)}</td><td>${driveFile(q.copy_file_id, q.name)}</td><td>${stateHtml(q)}</td><td class="acts">${stateOf(q) === 'REPLACED' ? '' : marks(ctx, q)}</td></tr>`;
  const table = (list) => `<table class="wide"><tr><th>Report</th><th>Period</th><th class="num">Lines</th><th>File</th><th>State</th><th>Review</th></tr>${list.map(row).join('')}</table>`;
  const now = r.reports.filter((q) => stateOf(q) !== 'REPLACED');
  const old = r.reports.filter((q) => stateOf(q) === 'REPLACED');
  const open = r.not_imported.length ? `<section class="panel"><h2>Not read into the database yet</h2><ul>${r.not_imported.map((f) => `<li>${driveFile(f.copy_file_id, f.name)}</li>`).join('')}</ul><p>The AI assistant of the CPA reads them. They appear in the list below afterwards.</p></section>` : '';
  return { status: 200, body: `<p class="lead">The reports exported from Wave, as they were read. This page changes nothing in them. A report marked for correction is corrected in Wave, exported again and put into the Inbox; it then takes the place of the earlier one.</p>${nav}`
    + `${wrong ? `<p class="notice warn">${wrong === 1 ? '1 report waits for its correction' : `${wrong} reports wait for their correction`}. Company reports and tax forms of this year are generated again after that.</p>` : ''}${open}`
    + `<h2>Reports of the fiscal year</h2>${now.length ? table(now) : '<p>No ledger report of this year has been read yet. Put the exports from Wave into the Inbox, in the folder of the year.</p>'}`
    + `${old.length ? `<details><summary>Earlier versions (${old.length})</summary>${table(old)}</details>` : ''}${checkHtml('ledger', check, csrf, cid, { fy, owner })}` };
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function ledgerPost(action, form, cid, { call }) {
  if (action !== 'mark') return null;
  const id = get(form, 'report_id');
  const year = get(form, 'fiscal_year');
  const view = UUID_RE.test(get(form, 'open')) ? `?report=${get(form, 'open')}` : /^2[01][0-9]{2}$/.test(year) ? `?year=${year}` : '?year=';
  const r = UUID_RE.test(id) ? await call('ledger_mark', { company_id: cid, report_id: id, mark: get(form, 'mark'), ...(get(form, 'note') ? { note: get(form, 'note') } : {}) }) : { code: 'E-NOT-FOUND' };
  if (!r.ok) return { view, ok: false, text: `Not done: ${checkRefusal(r)}.` };
  return { view, ok: true, text: r.mark === 'ACCEPTED' ? 'The report is accepted.' : 'The report is marked for correction. Correct it in Wave, export it again and put it into the Inbox.' };
}
