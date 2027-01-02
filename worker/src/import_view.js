// The page Import the year (TFAI-NVR-002: R-069 to R-072, R-075, R-169, R-170): one press for all papers of a fiscal year, the count
// of each kind, and the reports of Wave with their six checks. A report with text needs no confirmation when its checks pass; one
// that an AI read from a picture is confirmed once as a whole, its lines beside the original. K3 reads, checks and decides; the
// page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { filedYears, reasonAsk, reasonOf, reasonRefusal } from './reason_view.js';
import { driveFile, filesRefusal } from './files_view.js';
import { driveLink } from './review_view.js';
import { KIND_TEXT } from './inbox_view.js';
import { findYear, yearFields, yearName, yearOf } from './years.js';

export const REPORT = { GL_DETAIL: 'Account transactions', TRIAL_BALANCE: 'Trial balance', PROFIT_LOSS: 'Profit and loss', BALANCE_SHEET: 'Balance sheet', CASH_FLOW: 'Cash flow', SALES_TAX: 'Sales tax', PAYROLL: 'Payroll', PAYROLL_BENEFITS: 'Payroll benefits',
  INCOME_BY_CUSTOMER: 'Income by customer', AR_AGING: 'Accounts receivable aging', PURCHASES_BY_VENDOR: 'Purchases by vendor', AP_AGING: 'Accounts payable aging', CUSTOMER_CREDITS: 'Customer credits', ACCOUNT_BALANCES: 'Account balances', TAX_LINES: 'Tax lines' };
const STATE = { USED: 'Used', KEPT: 'Can be read and is compared', WAITING: 'Waits for one confirmation', STOPPED: 'Not imported', SAME: 'Already there', UNREAD: 'A picture: waits for the AI' };
const CLASS = { USED: 'accepted', KEPT: 'accepted', WAITING: 'waiting', STOPPED: 'rejected', UNREAD: 'waiting' };
const MEDIUM = { CSV: 'Read by the program from a table', PDF: 'Read by the program from the text', AI: 'Read by AI' };
const CHECK = { 0: 'Import', 1: 'Right report', 2: 'Complete', 3: 'Rows', 4: 'Accounts and days', 5: 'Whole report', 6: 'Second report' };
const RESULT = { PASS: 'Passed', FAIL: 'Failed', NONE: 'Not possible' };
const RULE = {
  COMPANY: 'The report is of another company', COMPANY_MISSING: 'The report names no company', PERIOD: 'The report does not cover this fiscal year', PERIOD_MISSING: 'The report names no period', YEAR_UNKNOWN: 'The folder does not belong to a fiscal year of the company',
  BASIS: 'The report is by payment instead of by invoice', PAGES: 'Pages are missing', PAGE_ROWS: 'Not every row of this page was read', ACCOUNT_NOT_ENDED: 'This account has no total', ACCOUNT_TWICE: 'This account stands twice in the report', NO_ROWS: 'The report has no rows',
  ROW_MISSING_OR_CHANGED: 'A row before this one is missing, or its amount was changed', BALANCE: 'The running balance does not follow from the row before', ACCOUNT_TOTAL: 'The rows do not add up to the total of the account', ACCOUNT_END: 'The balance at the end does not follow from the rows',
  DATE_OUTSIDE: 'The date lies outside the period of the report', DAY: 'Debits and credits of this day differ', WHOLE: 'All debits and all credits differ', WHOLE_TOTAL: 'The rows do not add up to the total of the report', SECOND: 'The trial balance shows another balance',
  UNREADABLE: 'This line cannot be read', COLUMNS: 'The columns of the report are not known', AMOUNT: 'This is not an amount', DATE: 'This is not a date', UNDATED: 'This row has no date', NO_ACCOUNT: 'This row belongs to no account',
  PICTURE: 'The file has no text', ENCRYPTED: 'The file is protected by a password', FORMAT: 'The file cannot be opened', SIZE: 'The file is too large',
};
const FILE = { PROCESSED: 'Processed', WAITING: 'Waiting', REFUSED: 'Refused' };
const CHANGE = { ADDED: 'Added', MISSING: 'Missing', CHANGED: 'Changed' };
const ANSWER = { YEAR: 'Counts in this year', OPENING: 'Counts as opening balance' };
const CODES = { 'E-VALUE-CHANGED': 'the reading changed after this page was opened; look at it again', 'E-EXTRACT-SUPERSEDED': 'a newer reading replaced this one', 'E-STATE-TRANSITION': 'the report does not wait for a confirmation any more',
  'E-CONFIRM-PERSON': 'only the CPA or the owner does this, on this page', 'E-REASON-MISSING': 'the return of this year is filed; choose the reason of the change', 'E-YEAR-LOCKED': 'the fiscal year is closed', 'E-NOT-FOUND': 'nothing to do was found' };
const OTHER = 'Other papers';
export const importLabels = () => [REPORT, STATE, MEDIUM, CHECK, RESULT, RULE, FILE, CHANGE, ANSWER, CODES, { OTHER }].flatMap((x) => Object.values(x));
export const importRefusal = (r) => reasonRefusal(r) ?? CODES[r?.code] ?? (r?.code?.startsWith('E-INBOX') ? filesRefusal(r) : invoiceRefusal(r));

export function importQuery(url) {
  const [report, after] = ['report', 'after'].map((k) => url.searchParams.get(k) ?? '');
  return UUID_RE.test(report) ? { report_id: report, ...(/^[0-9]{1,8}$/.test(after) ? { after_line: Number(after) } : {}) } : {};
}

const amount = (v, cur) => (v === undefined || v === null ? '' : minor(v, cur));
const num = (v, cur) => `<td class="num">${amount(v, cur)}</td>`;
const COUNTS = new Set(['PAGES', 'PAGE_ROWS']);  // expected and found are numbers of pages or rows, not amounts
const FIGURE = /^[-($]*[0-9][0-9,]*[.][0-9]{2}[)]?$/;
const isPicture = (w) => w.unread === true;
const stateOf = (w) => (isPicture(w) ? 'UNREAD' : w.state);
const span = (w) => (w.from && w.to ? `<span>${e(w.from)} to ${e(w.to)}</span>` : w.to ? `<span>As of ${e(w.to)}</span>` : '');
const title = (w) => (REPORT[w.kind] ? `<span>${REPORT[w.kind]}</span>` : data(w.title ?? w.name));

function foundHtml(f, cur) {
  const at = [f.page !== undefined ? `<span>Page ${e(f.page)}</span>` : '', f.account ? `<span>Account</span> ${data(f.account)}` : '', f.row !== undefined ? `<span>Row ${e(f.row)}</span>` : '', f.day ? data(f.day) : '', f.rule === 'COMPANY' && f.found ? data(f.found) : ''].filter(Boolean).join(', ');
  const v = (x) => (COUNTS.has(f.rule) ? e(x) : minor(x, cur));
  const pair = f.expected !== undefined && f.found !== undefined ? ` <span>Expected</span> <b>${v(f.expected)}</b>, <span>found</span> <b>${v(f.found)}</b>` : '';
  return `<li><span>${e(RULE[f.rule] ?? importRefusal({ code: f.rule }))}</span>${at ? `: ${at}` : ''}${pair}</li>`;
}
const checksHtml = (w) => `<ul class="checks">${(w.checks ?? []).map((c) => `<li><span class="state ${{ PASS: 'accepted', FAIL: 'rejected' }[c.result] ?? ''}">${RESULT[c.result] ?? ''}</span> <b>${CHECK[c.no] ?? ''}</b>${c.found?.length ? `<ul>${c.found.map((f) => foundHtml(f, w.currency)).join('')}</ul>` : ''}</li>`).join('')}</ul>`;

// the sixth check: with the trial balance of the last day, or the remark that it is missing
function secondHtml(s, cur) {
  if (!s) return '';
  if (s.state === 'NONE') return '<p class="notice warn">Checked without a second report. Put the trial balance of the last day of the year into the Inbox; this remark then disappears.</p>';
  const list = (rows, heads, cells) => `<table><tr>${heads.map((h, i) => `<th${i ? ' class="num"' : ''}>${h}</th>`).join('')}</tr>${rows.map((x) => `<tr><td>${data(x.account)}</td>${cells.map((k) => num(x[k], cur)).join('')}</tr>`).join('')}</table>`;
  return `${s.state === 'DIFFERS' ? `<p class="notice bad">The trial balance of ${e(s.day)} shows other balances.</p>${list(s.accounts, ['Account', 'General ledger', 'Trial balance'], ['ledger', 'trial'])}` : `<p>The balances agree with the trial balance of ${e(s.day)}.</p>`}`
    + `${s.absent?.length ? `<details><summary>Accounts that stand only in the trial balance (${s.absent.length})</summary>${list(s.absent, ['Account', 'Trial balance'], ['trial'])}</details>` : ''}`;
}
function compareHtml(c, cur) {
  if (!c || c.state === 'NONE') return '';
  if (c.state === 'NO_PERIOD') return '<p>The period of this report is not a fiscal year, so it is not compared.</p>';
  return c.state === 'SAME' ? '<p>Its totals agree with the account transactions.</p>'
    : `<p class="notice bad">These lines differ from the account transactions.</p><table><tr><th>Account</th><th class="num">This report</th><th class="num">General ledger</th></tr>${c.accounts.map((x) => `<tr><td>${data(x.account)}</td>${num(x.report, cur)}${num(x.ledger, cur)}</tr>`).join('')}</table>`;
}
function changesHtml(c, cur) {
  if (!c) return '';
  const n = c.added + c.missing + c.changed;
  if (!n) return '<p>A new version. The rows of the time that both versions cover are the same.</p>';
  return `<details open><summary>A new version: ${e(n)} rows differ from the earlier one</summary><table class="wide"><tr><th>Row</th><th>Date</th><th>Account</th><th>Description</th><th class="num">Earlier version</th><th class="num">This version</th></tr>`
    + `${c.rows.map((x) => `<tr><td><span>${CHANGE[x.what]}</span></td><td>${e(x.day ?? '')}</td><td>${data(x.account ?? '')}</td><td>${data(x.text ?? '')}</td>${num(x.before, cur)}${num(x.after, cur)}</tr>`).join('')}</table></details>`;
}
const leftHtml = (l) => (l ? `<div class="notice warn"><p>Days of a closed fiscal year were not taken from this report.</p><ul>${(l.parts ?? []).map((q) => `<li><span>${e(q.from)} to ${e(q.to)}</span>: <span>${e(q.rows)} rows</span></li>`).join('')}</ul></div>` : '');

function reportHtml(ctx, w) {
  const s = stateOf(w);
  const link = w.ledger_report_id ? `<a class="button quiet" href="/app/c/${e(ctx.cid)}/ledger?report=${e(w.ledger_report_id)}">${icon('file')}Show the lines</a>` : isPicture(w) || s === 'SAME' ? '' : `<a class="button quiet" href="${ctx.at}?report=${e(w.report_id)}">${icon('file')}${s === 'WAITING' ? 'Compare and confirm' : 'Show the lines'}</a>`;
  return `<section class="card"><h3>${title(w)}</h3><p><span class="state ${CLASS[s] ?? ''}">${STATE[s]}</span>${w.medium === 'AI' ? ` <span class="state">${MEDIUM.AI}</span>` : ''} ${span(w)}</p><p>${driveFile(w.copy_file_id, w.name)}${w.rows ? ` <span>${e(w.rows)} rows</span>` : ''}</p>`
    + `${isPicture(w) ? '<p>The file has no text that a program can read. The AI assistant reads it; nothing is lost if it does not answer at once.</p>' : ''}${secondHtml(w.second, w.currency)}${compareHtml(w.compare, w.currency)}${leftHtml(w.left_out)}${changesHtml(w.changes, w.currency)}`
    + `${isPicture(w) || !w.checks?.length ? '' : `<details${s === 'STOPPED' ? ' open' : ''}><summary>Checks</summary>${checksHtml(w)}</details>`}<div class="row">${link}</div></section>`;
}

// one report with its lines; a reading of the AI stands beside its original and is confirmed once
function oneHtml(ctx, r) {
  const w = r.report;
  const cur = w.currency;
  const s = stateOf(w);
  const cells = r.lines.reduce((n, l) => Math.max(n, l.cells?.length ?? 0), 0);
  const table = cells ? `<table class="wide">${r.lines.map((l) => `<tr>${Array.from({ length: cells }, (_, i) => `<td translate="no"${FIGURE.test(l.cells[i] ?? '') ? ' class="num"' : ''}>${e(l.cells[i] ?? '')}</td>`).join('')}</tr>`).join('')}</table>`
    : w.kind === 'TRIAL_BALANCE' ? `<table class="wide"><tr><th>Account</th><th>Name</th><th class="num">Debit</th><th class="num">Credit</th></tr>${r.lines.map((l) => `<tr><td>${data(l.account ?? '')}</td><td>${data(l.name ?? '')}</td>${num(l.dr, cur)}${num(l.cr, cur)}</tr>`).join('')}</table>`
      : `<table class="wide"><tr><th>Page</th><th>Date</th><th>Account</th><th>Description</th><th class="num">Debit</th><th class="num">Credit</th><th class="num">Balance</th></tr>${r.lines.map((l) => `<tr><td>${e(l.page ?? '')}</td><td>${e(l.date ?? '')}</td><td>${data(l.account ?? '')}</td><td>${data(l.text ?? '')}</td>${num(l.dr, cur)}${num(l.cr, cur)}${num(l.bal, cur)}</tr>`).join('')}</table>`;
  const totals = r.accounts?.length ? `<details open><summary>Accounts and their totals (${r.accounts.length})</summary><table class="wide"><tr><th>Account</th><th class="num">Opening</th><th class="num">Debit</th><th class="num">Credit</th><th class="num">Balance at the end</th></tr>${r.accounts.map((a) => `<tr><td>${data(a.name ?? a.key)}</td>${num(a.open, cur)}${num(a.dr, cur)}${num(a.cr, cur)}${num(a.end, cur)}</tr>`).join('')}</table></details>` : '';
  const view = w.medium === 'AI' ? driveLink(w.copy_file_id, 'preview') : null;
  const confirm = s === 'WAITING' ? `<section class="panel"><h2>Confirm the whole report</h2><p>Compare the rows with the original. Two amounts that were exchanged leave every total right, so the checks alone do not show it. Until the confirmation no figure of this report is used.</p>`
    + (r.next ? `<p>The report has more lines. The button to confirm stands under its last lines.</p><p><a class="button quiet" href="${ctx.at}?report=${e(w.report_id)}&amp;after=${e(r.next)}">Next lines</a></p></section>` : `<form method="post" action="/app/import/confirm">${ctx.head}${hidden('report_id', w.report_id)}${hidden('content_sha256', w.content_sha256)}<button>${icon('yes')}Confirm the report</button></form></section>`) : '';
  const next = r.next ? `<p><a class="button quiet" href="${ctx.at}?report=${e(w.report_id)}&amp;after=${e(r.next)}">Next lines</a></p>` : '';
  const body = `${totals}${table}${next}`;
  return `<p><a class="button quiet" href="${ctx.at}">${icon('back')}Import the year</a></p><h2>${title(w)}</h2><dl><dt>Company on the report</dt><dd>${data(w.company ?? '')}</dd><dt>Period</dt><dd>${span(w)}</dd><dt>File</dt><dd>${driveFile(w.copy_file_id, w.name)}</dd><dt>Read</dt><dd>${e(when(w.read_at))} <span>${MEDIUM[w.medium] ?? ''}</span></dd>`
    + `<dt>State</dt><dd><span class="state ${CLASS[s] ?? ''}">${STATE[s]}</span></dd></dl>${checksHtml(w)}${view ? `<div class="review"><div class="document"><iframe src="${e(view)}" title="The original" width="640" height="820" sandbox="allow-scripts allow-same-origin allow-popups" referrerpolicy="no-referrer"></iframe></div><div>${body}</div></div>` : body}${confirm}`;
}

function earlyHtml(ctx, rows) {
  if (!rows.length) return '';
  const open = rows.filter((x) => !x.answer);
  const button = (v, quiet, box) => `<button name="answer" value="${v}"${quiet ? ' class="quiet"' : ''}${box ? ' data-some="row all"' : ''}>${ANSWER[v]}</button>`;
  const table = (list, box) => `<table class="wide"><tr>${box ? '<th>Choose</th>' : ''}<th>Date</th><th>Account</th><th>Description</th><th class="num">Debit</th><th class="num">Credit</th>${box ? '' : '<th>Answer</th>'}</tr>${list.map((x) => `<tr>${box ? `<td><input type="checkbox" name="row" value="${e(x.key)}" aria-label="Choose this row"></td>` : ''}<td>${e(x.day)}</td><td>${data(x.account)}</td><td>${data(x.text ?? '')}</td>${num(x.debit, 'CAD')}${num(x.credit, 'CAD')}${box ? '' : `<td><span>${ANSWER[x.answer]}</span></td>`}</tr>`).join('')}</table>`;
  const why = ctx.filed ? reasonAsk() : '';
  return `<section class="panel" id="early"><h2>Rows before the first fiscal year</h2><p>These rows of the account transactions are dated before the first day of the first fiscal year. Decide whether they count in this year or belong to the opening balance.</p>${rows.length >= 1000 ? '<p class="notice">At most 1,000 rows are shown here, those without an answer first. The others follow after the answer.</p>' : ''}`
    + `${open.length ? `<form method="post" action="/app/import/early">${ctx.head}${table(open, true)}${why}<p><label><input type="checkbox" name="all" value="true" data-marks="row"> All rows without an answer</label></p><div class="row">${button('YEAR', false, true)}${button('OPENING', true, true)}</div></form>` : '<p>Every row has its answer.</p>'}`
    + `${rows.length > open.length ? `<details><summary>Answered rows (${rows.length - open.length})</summary>${table(rows.filter((x) => x.answer), false)}<form method="post" action="/app/import/early">${ctx.head}${rows.filter((x) => x.answer).slice(0, 1000).map((x) => hidden('row', x.key)).join('')}${why}<p>Change the answer of all these rows</p><div class="row">${button('YEAR', true)}${button('OPENING', true)}</div></form></details>` : ''}</section>`;
}

// r: year_import_list; y: the fiscal year of the page
export function importHtml(r, csrf, cid, { y, years = [] } = {}) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(importRefusal(r))}</p>` };
  const ctx = { cid, at: `/app/c/${e(cid)}/import`, head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}`, filed: y ? filedYears(years).has(Number(y.year)) : false };
  if (r.report) return { status: 200, frame: r.report.medium === 'AI', body: oneHtml(ctx, r) };
  const kind = (k) => KIND_TEXT[k] ?? OTHER;
  const sum = (k) => r.files.reduce((n, f) => n + f[k], 0);
  const names = (f) => `<details><summary>${kind(f.kind)}</summary><ul>${f.names.map((x) => `<li>${data(x.name)} <span class="state ${{ PROCESSED: 'accepted', REFUSED: 'rejected' }[x.state] ?? 'waiting'}">${FILE[x.state]}</span>${x.reason ? ` ${data(x.reason)}` : ''}</li>`).join('')}</ul></details>`;
  const files = r.files.length ? `<table class="wide"><tr><th>Kind</th><th class="num">Found</th><th class="num">Processed</th><th class="num">Waiting</th><th class="num">Refused</th></tr>${r.files.map((f) => `<tr><td>${names(f)}</td>${['found', 'processed', 'waiting', 'refused'].map((k) => `<td class="num">${e(f[k])}</td>`).join('')}</tr>`).join('')}`
    + `<tr><th>All papers</th>${['found', 'processed', 'waiting', 'refused'].map((k) => `<th class="num">${e(sum(k))}</th>`).join('')}</tr></table>` : '<p>The Inbox has no paper of this fiscal year. Put the papers into the folder of the year.</p>';
  const press = r.locked ? '<p>The fiscal year is closed.</p>' : `<form method="post" action="/app/import/start">${ctx.head}${y ? yearFields(y) : ''}${ctx.filed ? reasonAsk() : ''}<button>${icon('play')}Import the year</button></form>`;
  const reading = r.reading?.files ? `<p class="notice warn">${Number(r.reading.files) === 1 ? '1 paper waits for the AI assistant' : `${e(r.reading.files)} papers wait for the AI assistant`}. They are read as soon as it answers.${r.reading.since ? ` <span>Waiting since ${e(when(r.reading.since))}</span>` : ''} <a href="/app/c/${e(cid)}/tasks">AI tasks</a></p>` : '';
  const reports = r.reports.length ? r.reports.map((w) => reportHtml(ctx, w)).join('') : '<p>No report of Wave of this year was read yet.</p>';
  const other = r.not_known.length ? `<details open><summary>Ledger files that no program recognised (${r.not_known.length})</summary><ul>${r.not_known.map((f) => `<li>${driveFile(f.copy_file_id, f.name)}</li>`).join('')}</ul><p>The AI assistant reads them, and you see the result on the page Ledger and comparison.</p></details>` : '';
  const o = r.early_open;  // the rows are answered in the first fiscal year, wherever the page stands
  const first = o ? findYear(years, o.fiscal_year, o.period_end)?.name ?? o.fiscal_year : '';
  const before = o ? `<p class="notice warn"><span>${Number(o.rows) === 1 ? '1 row of the ledger is dated before the first fiscal year and waits for an answer.' : `${e(o.rows)} rows of the ledger are dated before the first fiscal year and wait for an answer.`}</span> <a href="${ctx.at}?year=${e(first)}#early">Show the rows</a></p>` : '';
  return { status: 200, body: `<p class="lead">One press takes in every paper that lies in the Inbox folder of this fiscal year. What is processed already stays as it is; after an interruption the import goes on with the rest.</p>${y ? `<p>${yearName(y)}</p>` : ''}${before}`
    + `<section class="panel">${press}${reading}${files}</section>${earlyHtml(ctx, r.early ?? [])}<h2>Reports of Wave</h2>${reports}${other}<p><a class="button quiet" href="/app/c/${e(cid)}/ledger">${icon('file')}Ledger and comparison</a></p>` };
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function importPost(action, form, cid, { call }) {
  const no = (r, view = '') => ({ view, ok: false, text: `Not done: ${importRefusal(r)}.`, why: r });
  if (action === 'start') {
    const r = await call('year_import', { company_id: cid, ...yearOf(form), ...reasonOf(form) });
    if (!r.ok) return no(r);
    const parts = [r.files === 1 ? '1 paper is accepted and is being processed.' : r.files ? `${r.files} papers are accepted and are being processed.` : 'No new paper waits in the Inbox.'];
    if (r.again) parts.push(`Reports checked again: ${r.again}, of these taken: ${r.solved}.`);
    return { view: '', ok: true, text: parts.join(' ') };
  }
  if (action === 'confirm') {
    const id = get(form, 'report_id');
    const r = UUID_RE.test(id) ? await call('ledger_reading_confirm', { company_id: cid, report_id: id, content_sha256: get(form, 'content_sha256') }) : { code: 'E-NOT-FOUND' };
    if (!r.ok) return no(r, UUID_RE.test(id) ? `?report=${id}` : '');
    return r.state === 'STOPPED' ? { view: `?report=${id}`, ok: false, text: 'The report was confirmed, but a check stopped its import.' } : { view: '', ok: true, text: 'The report is confirmed, and its figures are used.' };
  }
  if (action === 'early') {
    const rows = form.getAll('row').map(String).filter((x) => x.length <= 200).slice(0, 2000);
    const r = await call('early_row_answer', { company_id: cid, answer: get(form, 'answer'), ...(get(form, 'all') === 'true' ? { all: true } : { rows }), ...reasonOf(form) });
    return r.ok ? { view: '#early', ok: true, text: r.rows === 1 ? '1 row is answered.' : `${r.rows} rows are answered.` } : no(r.code === 'E-INPUT-MISSING' ? { code: 'E-NOT-FOUND' } : r, '#early');
  }
  return null;
}
