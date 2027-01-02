// The areas for papers (TFAI-DEC-NEXT-006; R-219, R-220, R-225 to R-230): Banking, CRA, Tax slips received and Company reports as pages of
// the menu, the company documents on the page Company settings, and the papers of an earlier year in the CPA area. Each area is a view of the same
// index of files, chosen by kind: a paper exists once, is opened here and is uploaded with its kind preset. K3 decides; the page only forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, poll, unknown, when, words } from './look.js';
import { data, get, hidden, minor, select, text, field } from './invoice_view.js';
import { driveFile, openLink } from './files_view.js';
import { folderLink } from './inbox_view.js';
import { days } from './calendar_view.js';
import { dueHtml, noticesHtml } from './notice_view.js';
import { UPLOAD_CSP, uploadHtml } from './upload_view.js';
import { yearFields } from './years.js';

const STATE = { READ: 'Read', TO_READ: 'Not read yet', WAITING: 'Waiting for review', TAKING: 'Being processed', REJECTED: 'Rejected', CORRECTION: 'Correction requested' };
const CLASS = { READ: 'accepted', TO_READ: 'waiting', WAITING: 'waiting', TAKING: 'waiting' };
const ACCOUNT = { BANK: 'Bank accounts', CARD: 'Credit cards', OTHER_ASSET: 'Investment accounts', OTHER_LIABILITY: 'Loans' };
const PROBLEM = { BALANCE_MISMATCH: 'The lines do not add up to the closing balance', BALANCE_FAILED: 'The lines do not add up to the closing balance', CONTINUITY_GAP: 'The opening balance is not the closing balance of the statement before',
  STATEMENT_CHANGED: 'This statement differs from one that is there already', STATEMENT_OVERLAP: 'Its days overlap with another statement', COVERAGE_OVERLAP: 'Its days overlap with another statement' };
const DOCUMENT = { ARTICLES: 'Articles of incorporation', REGISTRATION: 'Registration', BUSINESS_NUMBER: 'Business number', MINUTES: 'Minutes and resolutions', CONTRACT: 'Contract', INSURANCE: 'Insurance', OTHER: 'Another document' };
const ROLE = { INCOME: 'Income', TAX: 'Tax paid', INFO: 'For information', COST: 'Cost', PROCEEDS: 'Proceeds' };
const GROUP = { '50-Corp-Reports': 'Reports of the company', '40-CPA-Worksheets': 'Papers and tax forms', OTHER: 'Payroll, sales tax and other papers' };
const FILE = { SHEET: 'Google Sheets', DOC: 'Google Docs', CSV: 'CSV', PDF: 'PDF', XLSX: 'Excel', JSON: 'JSON', TXT: 'Text' };
const MADE = { WRITTEN: 'Written', REQUESTED: 'Being written', FAILED: 'Not written', SUPERSEDED: 'Earlier version' };
const CODES = { 'E-NOT-FOUND': 'this document is not among the company documents any more', 'E-INPUT': 'choose the kind of the document', 'E-INPUT-DATE': 'this day is not possible', 'E-INPUT-TEXT': 'write the title in at most 200 characters',
  'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)', 'E-RELEASE-STATE': 'one of these versions is not written or not there any more', 'E-INPUT-MISSING': 'choose at least one report', 'E-NOTHING': 'choose at least one report' };
const FIELD = { day: 'date of the document', valid_to: 'valid until', title: 'title', kind: 'kind' };
export const areaLabels = () => [STATE, ACCOUNT, PROBLEM, DOCUMENT, ROLE, GROUP, MADE, CODES, FIELD].flatMap((x) => Object.values(x));
export const areaRefusal = (r) => `${CODES[r?.code] ?? unknown(r?.code)}${FIELD[r?.field] ? `: ${FIELD[r.field]}` : ''}`;

const pill = (state) => `<span class="state ${CLASS[state] ?? 'rejected'}">${STATE[state] ?? e(words(state))}</span>`;
const sum = (n, cur) => `<span translate="no">${minor(n, cur)}${cur && cur !== 'CAD' ? ` ${e(cur)}` : ''}</span>`;
const span = (x) => `<span>${e(x.from)} to ${e(x.to)}</span>`;
// the state of a file and the way to go on with it
const stateOf = (cid, f) => `${pill(f.state)}${f.reason ? `<br>${data(f.reason)}` : ''}${f.inbox ? `<br><a href="/app/c/${e(cid)}/inbox?year=all&amp;state=${e(f.state === 'TAKING' ? 'ACCEPTED' : f.state)}">Show it in the Inbox</a>` : ''}`;
const fileRow = (cid, f) => `<tr><td>${driveFile(f.file_id, f.name)}</td><td>${e(f.year ?? '')}</td><td>${e(f.day ?? '')}</td><td>${e(f.got ?? '')}</td><td>${stateOf(cid, f)}</td></tr>`;
const filesTable = (cid, files, none) => (files.length ? `<table class="wide"><tr><th>File</th><th>Fiscal year</th><th>Date of the document</th><th>Received</th><th>State</th></tr>${files.map((f) => fileRow(cid, f)).join('')}</table>` : `<p>${none}</p>`);
// where a new paper of this area goes in: the upload box with the kind preset, or the folder of the owner's own Drive
function wayIn(ctx, kind) {
  if (ctx.store === 'READY') return uploadHtml(ctx.csrf, ctx.cid, { years: ctx.years, y: ctx.all ? null : ctx.y, kind });
  if (ctx.store) return '';
  return `<p class="hint">New files are put into the Inbox folder in Google Drive. ${ctx.own ? folderLink(ctx.inbox, 'Open the Inbox in Google Drive') : ''} <a href="/app/c/${e(ctx.cid)}/inbox">Go to the page Inbox</a></p>`;
}
// a page with the box may send to Google; ctx: { csrf, cid, client, store, own, inbox, years, y, all }
const page = (ctx, body) => ({ status: 200, body, ...(ctx.store === 'READY' ? { headers: { 'content-security-policy': UPLOAD_CSP } } : {}) });
const refused = (r) => ({ status: 409, body: `<p>${e(areaRefusal(r))}</p>` });

// ----------------------------------------------------------------------------------------------------- Banking
function accountHtml(ctx, a) {
  const waiting = a.statements.reduce((n, s) => n + (s.waiting ?? 0), 0);
  const row = (s) => `<tr><td>${span(s)}</td><td class="num">${sum(s.opening_minor, a.currency)}</td><td class="num">${sum(s.closing_minor, a.currency)}</td><td class="num">${e(s.lines)}</td>`
    + `<td>${s.problem ? `<span class="state rejected">${PROBLEM[s.problem] ?? e(words(s.problem))}</span>` : s.waiting ? `<span class="state waiting">${s.waiting === 1 ? '1 line to confirm' : `${e(s.waiting)} lines to confirm`}</span>` : '<span class="state accepted">Confirmed</span>'}${s.others_waiting ? `<br><span class="state waiting">${s.others_waiting === 1 ? '1 line of another year to confirm' : `${e(s.others_waiting)} lines of another year to confirm`}</span>` : ''}</td><td>${openLink(s.file_id, 'Original') || data(s.name ?? '')}</td></tr>`;
  return `<section class="card account"><h3>${data(a.name)}</h3><p>${[a.institution, a.identifier].filter(Boolean).map(data).join(', ')}${a.status !== 'ACTIVE' ? ' <span class="state rejected">Closed</span>' : ''}</p>`
    + `<dl class="tally"><dt>Last balance</dt><dd>${a.last ? `<strong>${sum(a.last.balance_minor, a.currency)}</strong>` : '<span>No statement yet</span>'}</dd>${a.last ? `<dt>As of</dt><dd>${e(a.last.day)}</dd>` : ''}<dt>Statements</dt><dd>${e(a.statements.length)}</dd></dl>`
    + (a.missing.length ? `<p class="notice warn"><span>Statements are missing for:</span> ${a.missing.slice(0, 8).map(span).join('; ')}${a.missing.length > 8 ? ' …' : ''}</p>` : '')
    + (waiting ? `<p><a class="button quiet" href="/app/c/${e(ctx.cid)}/bookkeeping">${icon('yes')}${ctx.client ? 'Show the lines' : 'Confirm the lines'}</a></p>` : '')
    + `${a.statements.length ? `<details${a.statements.length <= 13 ? ' open' : ''}><summary>Statements (${a.statements.length})</summary><table class="wide"><tr><th>Period</th><th class="num">Opening balance</th><th class="num">Closing balance</th><th class="num">Lines</th><th>State</th><th>Statement</th></tr>${a.statements.map(row).join('')}</table></details>` : ''}</section>`;
}
export function bankingHtml(r, ctx) {
  if (!r?.ok) return refused(r);
  const invest = (a) => ['OTHER_ASSET'].includes(a.kind);
  const part = (title, list, none) => `<h2>${title}</h2>${list.length ? `<div class="cards wide">${list.map((a) => accountHtml(ctx, a)).join('')}</div>` : `<p>${none}</p>`}`;
  const groups = Object.keys(ACCOUNT).filter((k) => k !== 'OTHER_ASSET');
  const bank = r.accounts.filter((a) => !invest(a));
  return page(ctx, `${bank.length ? groups.map((k) => [k, bank.filter((a) => a.kind === k)]).filter(([, l]) => l.length).map(([k, l]) => part(ACCOUNT[k], l, '')).join('') : part(ACCOUNT.BANK, [], 'No bank account is entered yet. The accounts stand in the company settings.')}`
    + part(ACCOUNT.OTHER_ASSET, r.accounts.filter(invest), 'No investment account is entered yet. The accounts stand in the company settings.')
    + `<p><a href="/app/c/${e(ctx.cid)}/settings">${icon('settings')}Go to the accounts in the company settings</a></p>`
    + `<h2 id="files">Files that are not a statement of an account yet</h2>${filesTable(ctx.cid, r.files, 'Every file of the folders for bank and investment statements belongs to an account.')}${wayIn(ctx, 'BANKING')}`);
}

// --------------------------------------------------------------------------------------------------------- CRA
// n: cra_notice_list, r: area_files of the CRA
export function craHtml(n, r, ctx) {
  if (!r?.ok) return refused(r);
  const list = noticesHtml(n, ctx.csrf, ctx.cid, ctx.client, 'cra');
  // what is still to be settled stands first, the nearest day at the top
  const due = (n?.years ?? []).flatMap((y) => y.notices).filter((x) => x.due_on && !x.done_on).sort((a, b) => (a.due_on < b.due_on ? -1 : 1)).map((x) => ({ ...x, days: Math.round((Date.parse(x.due_on) - Date.parse(n.today)) / 864e5) }));
  return page(ctx, `${due.length ? `<section class="panel" id="due"><h2>To settle</h2>${dueHtml(due, days)}</section>` : ''}${list || '<section class="panel" id="notices"><h2>Notices of the CRA</h2><p>No notice is confirmed yet. A letter of the CRA appears here with its amount and due date as soon as it was read and confirmed.</p></section>'}`
    + `<h2 id="files">All papers of the CRA</h2>${filesTable(ctx.cid, r.files, 'No paper of the CRA is there for this selection.')}${wayIn(ctx, 'CRA_REPORT')}`
    + '<p class="hint">Nothing is paid, answered or filed here. A payment to the CRA is made at your bank.</p>');
}

// ---------------------------------------------------------------------------------------------- Tax slips received
export function slipsHtml(r, ctx) {
  if (!r?.ok) return refused(r);
  const used = new Set(r.slips.map((s) => s.source_id).filter(Boolean));
  const uses = (s) => [...new Set((s.boxes ?? []).map((b) => b.role).filter(Boolean))].map((x) => `<span>${ROLE[x] ?? e(words(x))}</span>`).join(', ') || 'Not used';
  const row = (s) => `<tr><td><strong translate="no">${e(s.type)}</strong></td><td>${data(s.issuer ?? '')}</td><td>${(s.boxes ?? []).map((b) => `<span translate="no">${e(b.box)}</span>${b.title ? ` <span>${e(b.title)}</span>` : ''}: <strong>${data(typeof b.value === 'number' ? minor(b.value, s.currency) : String(b.value))}</strong>${s.currency && s.currency !== 'CAD' ? ` ${data(s.currency)}` : ''}`).join('<br>')}</td>`
    + `<td>${uses(s)}</td><td>${openLink(s.file_id, 'Original') || '<span>No original</span>'}</td></tr>`;
  const years = [...Map.groupBy(r.slips, (s) => s.tax_year)].sort((a, b) => b[0] - a[0]);
  const waiting = r.files.filter((f) => !used.has(f.source_id));
  return page(ctx, `<p>The slips that the company received, by calendar year: T4, T5, T3, T5008 and others. The slips that the company issues stand on the pages Payroll and CPA area.</p>`
    + `${years.length ? years.map(([y, list]) => `<h2>${e(y)}</h2><table class="wide"><tr><th>Slip</th><th>Issued by</th><th>Amounts</th><th>Use in the T2 draft</th><th>Original</th></tr>${list.map(row).join('')}</table>`).join('') : '<section class="panel"><p>No slip is entered yet.</p></section>'}`
    + `<p><a class="button${ctx.client ? ' quiet' : ''}" href="/app/c/${e(ctx.cid)}/registers${ctx.client ? '' : '?new=SLIP'}">${icon('edit')}${ctx.client ? 'Show the register of slips' : 'Enter or correct a slip'}</a></p>`
    + `<h2 id="files">Files of slips that are not entered yet</h2>${filesTable(ctx.cid, waiting, 'Every file of a slip is entered.')}${wayIn(ctx, 'TAX_SLIP')}`);
}

// --------------------------------------------------------------------------------------------------- Company reports
const groupOf = (folder) => Object.keys(GROUP).find((k) => String(folder ?? '').startsWith(k)) ?? 'OTHER';
// r: output_list; ctx.release: the reader may release versions to the client of a CPA
export function reportsHtml(r, ctx, bare = false) {
  if (!r?.ok) return refused(r);
  const title = new Map(r.reports.map((k) => [k.report, k.title]));
  const links = (v) => (v.files ?? []).map((f) => openLink(f.file_id, `<span translate="no">${e(FILE[f.format] ?? f.format ?? 'File')}</span>`)).filter(Boolean).join(' ');
  const release = (v) => (v.released === undefined || v.state !== 'WRITTEN' && !v.released ? '' : v.released ? '<br><small>Released to the client</small>' : ctx.client ? '<br><small>Not released by the CPA yet</small>'
    : ctx.release ? `<br><label><input type="checkbox" form="release" name="output" value="${e(v.output_id)}"> <span>Release to the client</span></label>` : '');
  const says = (v) => `${MADE[v.state] ?? e(words(v.state))}${v.out_of_date ? '<br><small class="rose">Out of date: figures changed after it was written</small>' : ''}${release(v)}${ctx.client && v.released && groupOf(v.folder) === '40-CPA-Worksheets' ? '<br><small>Draft, not filed</small>' : ''}`;
  const row = ([name, list]) => { const [now, ...old] = list; return `<tr><td>${title.get(now.report) ? `<span>${e(title.get(now.report))}</span>` : data(name)}</td><td class="num">${e(now.version)}</td><td>${e(when(now.closed_at ?? now.requested_at))}</td><td>${says(now)}</td><td>${links(now)}</td>`
    + `<td>${old.length ? `<details><summary>${old.length}</summary><ul>${old.map((v) => `<li><span>Version ${e(v.version)}, ${e(when(v.closed_at ?? v.requested_at))}</span> ${v.released ? '<small>Released to the client</small> ' : ''}${links(v)}</li>`).join('')}</ul></details>` : ''}</td></tr>`; };
  const years = [...Map.groupBy(r.versions, (v) => v.year_name ?? v.fiscal_year)];
  const body = years.map(([y, list]) => `<h2><span>Fiscal year</span> <span translate="no">${e(y)}</span></h2>${Object.keys(GROUP).map((g) => [g, list.filter((v) => groupOf(v.folder) === g)]).filter(([, l]) => l.length).map(([g, l]) => `<h3>${GROUP[g]}</h3><table class="wide"><tr><th>Report</th><th class="num">Version</th><th>Written</th><th>State</th><th>Files</th><th>Earlier versions</th></tr>${
    [...Map.groupBy(l, (v) => (title.has(v.report) ? v.report : String(v.name ?? v.report).replace(/ v[0-9]+$/, '')))].map(row).join('')}</table>`).join('')}`).join('');
  const open = ctx.release && r.versions.some((v) => v.released === false && v.state === 'WRITTEN');
  const html = (body || '<section class="panel"><p>No report was written yet for this selection.</p></section>')
    + (open ? `<form method="post" action="/app/reports/release" id="release">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${ctx.y && !ctx.all ? yearFields(ctx.y) : ''}<p class="save"><button>${icon('yes')}Release the chosen reports to the client</button></p><p class="hint">The client can open and download a released version, marked as a draft. A later version is not shown before it is released as well.</p></form>` : '')
    + (r.versions.some((v) => v.state === 'REQUESTED') ? poll(`/app/c/${ctx.cid}/reports?part=made`) : '');
  if (bare) return { status: 200, body: html };
  return { status: 200, body: `<p>Every file that the system wrote, by fiscal year and kind. Papers of the year-end are ordered in the CPA area.</p>${html}<p class="row"><a class="button quiet" href="/app/c/${e(ctx.cid)}/cpa#reports">${icon('cpa')}Go to the CPA area</a></p>` };
}
export async function reportsPost(action, form, cid, { call }) {
  if (action !== 'release') return null;
  const ids = form.getAll('output').map(String).filter((x) => UUID_RE.test(x));
  if (!ids.length) return { ok: false, text: `Not done: ${CODES['E-NOTHING']}.`, view: '?part=made' };
  const r = await call('result_release', { company_id: cid, output_ids: ids });
  if (!r.ok) return { ok: false, text: `Not done: ${areaRefusal(r)}.`, view: '?part=made' };
  return { ok: true, text: r.released === 1 ? '1 report is released to the client.' : `${r.released} reports are released to the client.`, view: '?part=made' };
}

// -------------------------------------------------------------------------------- Company documents (page Company settings)
export function documentsPanel(r, ctx) {
  if (!r?.ok) return '';
  const today = r.today;
  const form = (f) => { const d = f.document ?? {}; return `<details><summary>${f.document ? 'Change the entry' : 'Say what it is'}</summary><form method="post" action="/app/documents/set">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${hidden('source_id', f.source_id)}<div class="fields">`
    + `${select('kind', 'Kind', `<option value="">Choose</option>${Object.entries(DOCUMENT).map(([k, t]) => `<option value="${k}"${k === d.kind ? ' selected' : ''}>${t}</option>`).join('')}`)}${text('title', 'Title', { max: 200, optional: true, value: d.title ?? '' })}`
    + `${['day', 'valid_to'].map((k) => field(k === 'day' ? 'Date of the document' : 'Valid until', (id) => `<input type="date" id="${id}" name="${k}" value="${e(d[k] ?? '')}">`, '', true)).join('')}</div><p><button>${icon('save')}Save</button></p></form></details>`; };
  const row = (f) => { const d = f.document ?? {}; return `<tr><td>${d.kind ? DOCUMENT[d.kind] : '<span class="state waiting">Not described yet</span>'}</td><td>${driveFile(f.file_id, d.title || f.name)}${d.title ? `<br><small translate="no">${e(f.name)}</small>` : ''}</td><td>${e(d.day ?? f.day ?? '')}</td>`
    + `<td>${d.valid_to ? `${e(d.valid_to)}${d.valid_to < today ? '<br><span class="state rejected">No longer valid</span>' : Date.parse(d.valid_to) - Date.parse(today) <= 60 * 864e5 ? '<br><span class="state waiting">Ends soon</span>' : ''}` : ''}</td><td>${f.inbox ? stateOf(ctx.cid, f) : ctx.client ? '' : form(f)}</td></tr>`; };
  const order = Object.keys(DOCUMENT);
  const list = [...r.files].sort((a, b) => (order.indexOf(a.document?.kind) + 1 || 99) - (order.indexOf(b.document?.kind) + 1 || 99));
  return `<section class="panel" id="documents"><h2>Company documents</h2><p>Articles, registrations, business number, minutes, contracts and insurance, each with its original.</p>`
    + `${list.length ? `<table class="wide"><tr><th>Kind</th><th>Document</th><th>Date</th><th>Valid until</th><th></th></tr>${list.map(row).join('')}</table>` : '<p>No company document is there yet.</p>'}</section>${wayIn(ctx, 'CORPORATION')}`;
}
export async function documentPost(action, form, cid, { call }) {
  if (action !== 'set') return null;
  if (!UUID_RE.test(get(form, 'source_id'))) return { ok: false, text: `Not done: ${CODES['E-NOT-FOUND']}.` };
  const r = await call('company_document_set', { company_id: cid, source_id: get(form, 'source_id'), kind: get(form, 'kind'), ...Object.fromEntries(['title', 'day', 'valid_to'].map((k) => [k, get(form, k)]).filter(([, v]) => v)) });
  return r.ok ? { ok: true, text: 'The document is described.' } : { ok: false, text: `Not done: ${areaRefusal(r)}.` };
}

// ---------------------------------------------------------------------------------- Papers of an earlier year (CPA area)
const PLACE = [['T2', 'Filed T2 return', /(^|[^a-z0-9])t2([^a-z0-9]|$)|corporation (income )?tax return/i, 'CPA_REPORT'], ['PAPERS', 'Working papers of the CPA', null, 'CPA_REPORT'], ['NOTICE', 'Notice of assessment', null, 'CRA_REPORT']];
// r: area_files of the CPA for the year of the page. The place of a paper follows from its folder and, for the return, from its name or its reading
export function earlierHtml(r, ctx) {
  if (!r?.ok) return '';
  const t2 = (f) => f.kind === 'CPA_REPORT' && (/T2/.test(f.registered ?? '') || PLACE[0][2].test(f.name ?? ''));
  const of = { T2: r.files.filter(t2), PAPERS: r.files.filter((f) => f.kind === 'CPA_REPORT' && !t2(f)), NOTICE: r.files.filter((f) => f.kind === 'CRA_REPORT') };
  const card = ([k, title]) => `<section class="card"><h3>${title}</h3>${of[k].length ? `<ul class="files">${of[k].map((f) => `<li>${driveFile(f.file_id, f.name)} ${stateOf(ctx.cid, f)}</li>`).join('')}</ul>` : '<p class="hint">Not there yet for this year.</p>'}</section>`;
  return `<section class="panel" id="earlier"><h2>Papers of an earlier year</h2><p>If this year was already filed with other software, put in here what the CPA made: the T2 return, the working papers and the notice of assessment. They are read and compared line by line with the figures of this program.</p>`
    + `<div class="cards">${PLACE.map(card).join('')}</div><p class="row"><a class="button quiet" href="#compared">${icon('cpa')}Compare with the filed return</a>${ctx.client ? '' : `<a class="button quiet" href="/app/c/${e(ctx.cid)}/import">${icon('inbox')}Import the year</a>`}</p></section>${wayIn(ctx, 'CPA_REPORT')}`;
}
