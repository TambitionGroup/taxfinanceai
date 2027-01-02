// The parts of the Inbox page that speak of the automation agent (FSD 1.0 FU-2 "Status", FU-11 item 0; OPS-001, OD-080): the
// set-up of a company, the progress of the last run and the files that could not be read. The files themselves are listed by
// files_view.js. Each button is one K3 tool of the web channel, which decides. Nothing is posted, paid or filed.
import { escapeHtml } from './util.js';
import { icon, unknown, when, words } from './look.js';

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;
const button = (action, csrf, cid, label, extra = '', ic = 'play', quiet = false) => `<form method="post" action="${action}">${hidden('csrf', csrf)}`
  + `${hidden('company_id', cid)}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${escapeHtml(label)}</button></form>`;
export const OPEN = new Set(['REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL']);

const STATE_TEXT = {
  REQUESTED: 'The request is being passed to the automation agent',
  WAKE_SENT: 'The automation agent starts within about a minute',
  RUNNING: 'The Inbox is being processed',
  PARTIAL: 'Paused at the time limit of one run; it continues by itself',
  DONE: 'Completed',
  FAILED: 'Not completed',
  CANCELLED: 'Cancelled',
};

// What a refused intake tool means for the user
export function intakeRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const text = {
    'E-INTAKE-NO-AGENT': 'no automation agent is connected to this company yet',
    'E-INTAKE-CLOSED': 'the request has already ended',
    'E-INPUT-AGENT': 'no automation agent is ready to be connected',
    'E-AGENT-BOUND': 'another automation agent is connected to this company',
    'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company',
    'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  }[code];
  return text ?? unknown(code);
}

// a folder of the platform's Drive (pi_, pp_) has no address for anybody
export const folderLink = (id, label) => (/^(?!p[iph]_)[A-Za-z0-9_-]{1,200}$/.test(id ?? '') ? `<a class="button quiet" href="https://drive.google.com/drive/folders/${escapeHtml(id)}" `
  + `rel="noopener noreferrer" target="_blank">${icon('link')}${label}</a>` : '');
// the folders the company works with; a request for another folder stands here until the agent has checked it
function rootsHtml(s, csrf, cid) {
  const roots = s.roots ?? {};
  const found = (s.setup?.result?.folders ?? []).filter((f) => f.path);
  const row = (kind, label) => {
    const f = found.find((x) => x.role === kind);
    return `<dt>${label}</dt><dd>${roots[kind] ? `${f ? `<span translate="no">${escapeHtml(f.path)}</span>` : 'Connected'}` : 'Not connected yet'}</dd>`;
  };
  const waiting = (s.root_requests ?? []).filter((q) => !roots[q.role] || q.folder_id !== roots[q.role].folder_id);
  const reqs = waiting.map((q) => `<li><span>${q.role === 'INBOX' ? 'Inbox' : 'Processed'}</span>: <span>${ROOT_STATE[q.state] ?? escapeHtml(words(q.state))}</span></li>`).join('');
  return `<h3>Folders in Google Drive</h3><dl>${row('INBOX', 'Inbox')}${row('PROCESSED', 'Processed')}</dl>${reqs ? `<ul>${reqs}</ul>` : ''}`
    + `<details><summary>Use the Inbox folder that the client shared</summary><form method="post" action="/app/inbox/folder">${hidden('csrf', csrf)}${hidden('company_id', cid)}<div class="fields"><div class="field"><label for="inbox-link">Link of the folder</label>`
    + '<input type="text" id="inbox-link" name="link" maxlength="300" pattern="\\s*(https://drive[.]google[.]com/drive/(u/[0-9]+/)?folders/)?[A-Za-z0-9_\\-]{10,200}([\\/?#].*)?\\s*" required autocomplete="off" placeholder="https://drive.google.com/drive/folders/..."><span class="hint">In Google Drive: Share, Copy link. The client gives the account of the CPA the right to edit.</span></div></div>'
    + `<p><button>${icon('link')}Connect this folder</button></p></form></details>`;
}

const ROOT_STATE = { PENDING: 'being checked by the automation agent', REGISTERED: 'connected', REFUSED: 'not accepted', SUPERSEDED: 'replaced by a later request' };
const ITEM_TEXT = {
  'E-INTAKE-FOLDER-DEPTH': 'Not read: the folder lies more than 6 levels below the Inbox',
  'E-INTAKE-FOLDER-COUNT': 'Not read: one run reads at most 200 folders',
  'E-INTAKE-FOLDER-PAYROLL': 'Not read yet: read the Inbox again',
  'E-VERIFY-UNREADABLE': 'Google Drive did not give the file. It is tried again with the next run', 'E-VERIFY-CHAIN': 'The file changed while it was read. It is tried again with the next run',
  'E-VERIFY-METADATA': 'The file changed while it was read. It is tried again with the next run', 'E-VERIFY-FILE-MISMATCH': 'The file changed while it was read. It is tried again with the next run',
  'E-VERIFY-TYPE': 'This type of file is not accepted', 'E-FMT-SIZE': 'The file is too large', 'E-EXPORT-LIMIT': 'The document is too large to be read from Google Drive. Save it as a PDF in the Inbox',
};
const STEP_TEXT = { LISTED: 'Found in the Inbox', COPIED: 'Being copied', VERIFIED: 'Copy checked', REGISTERED: 'In Processed' };
const ITEM_STATE = { PENDING: 'In progress', DONE: 'Completed', FAILED: 'Not completed', SKIPPED_REGISTERED: 'Processed before', HELD: 'Not accepted yet' };
// a code without words of its own stands only as the reference for the administrator
const faultText = (code) => ITEM_TEXT[code] ?? (/^E-/.test(code) ? `Not completed; it is tried again with the next run (reference ${code})` : words(code));
export const KIND_TEXT = {
  BANKING: 'Bank and card statements', INVESTMENT: 'Investment statements', INVOICE_INCOME: 'Invoices to customers',
  INVOICE_EXPENSE: 'Invoices from suppliers', LEDGER_REPORT: 'Ledger reports', TIMESHEET_PAYROLL: 'Timesheets and payroll',
  CORPORATION: 'Company documents', CPA_REPORT: 'Reports from the CPA', CRA_REPORT: 'Letters from the CRA',
  TAX_SLIP: 'Tax slips received',
};

// The documents of one intake under the year and the folder they lie in (OD-079, OD-113). The counts are K3's; every
// document stands in exactly one folder. A folder is closed until the user opens it, except one with a document that
// was refused or failed, and the only folder there is. A year is the first part of the path, as K3 reads it.
const countText = (f) => {
  const bad = Number(f.refused) + Number(f.failed);
  return `${f.files} ${Number(f.files) === 1 ? 'file' : 'files'}, ${f.registered} registered, ${bad} refused or failed`;
};
function countsOf(items) {
  const n = (fn) => items.filter(fn).length;
  return { files: items.length, registered: n((i) => i.state === 'SKIPPED_REGISTERED' || ['REGISTERED', 'DUPLICATE'].includes(i.outcome)),
    refused: n((i) => i.outcome === 'REJECTED'), failed: n((i) => i.state === 'FAILED') };
}
function itemRow(i) {
  const alone = i.error_code === 'E-INTAKE-FOLDER-PAYROLL' && i.revision === 'folder';
  return `<tr><td translate="no">${escapeHtml(i.name || i.file_id)}</td>`
    + `${alone ? '<td>Folder</td><td>Left alone</td>' : `<td>${escapeHtml(STEP_TEXT[i.step] ?? words(i.step))}</td><td>${escapeHtml(ITEM_STATE[i.state] ?? words(i.state))}</td>`}`
    + `<td>${escapeHtml(ITEM_TEXT[i.error_code] ?? (i.outcome ? words(i.outcome) : i.error_code ? faultText(i.error_code) : ''))}</td></tr>`;
}
function documentsHtml(items, told) {
  const by = new Map((told ?? []).map((f) => [f.folder, { ...f, items: [] }]));
  for (const i of items) {
    const folder = i.folder ?? '';
    if (!by.has(folder)) by.set(folder, { folder, items: [], derived: true });
    by.get(folder).items.push(i);
  }
  if (!by.size) return '<p>No document listed yet.</p>';
  const all = [...by.values()].map((f) => (f.derived ? { ...f, ...countsOf(f.items) } : f));
  const years = [...new Set(all.map((f) => f.year ?? null))].sort((a, b) => (b ?? 0) - (a ?? 0));
  const group = (f) => {
    const name = f.year && f.folder.startsWith(`${f.year}/`) ? f.folder.slice(5) : f.folder;
    const open = all.length === 1 || Number(f.refused) + Number(f.failed) > 0;
    return `<details class="group"${open ? ' open' : ''}><summary><b${name ? ' translate="no"' : ''}>${escapeHtml(name || 'Directly in the Inbox')}</b>`
      + `<span>${escapeHtml(KIND_TEXT[f.kind] ?? '')}</span><span>${f.not_read ? 'Not read' : countText(f)}</span></summary>`
      + `${f.items.length ? `<table><tr><th>Document</th><th>Step</th><th>State</th><th>Result</th></tr>${f.items.map(itemRow).join('')}</table>` : ''}</details>`;
  };
  return years.map((y) => `${y ? `<h3 translate="no">${escapeHtml(y)}</h3>` : years.length > 1 ? '<h3>No year in the folder name</h3>' : ''}`
    + all.filter((f) => (f.year ?? null) === y).sort((a, b) => (a.folder < b.folder ? -1 : 1)).map(group).join('')).join('')
    + '<p>The year and the kind come from the folder names. Each document itself decides its period and its type. A timesheet or a pay slip in the payroll folder goes to the page Payroll.</p>';
}

function requestHtml(r, csrf, cid) {
  if (!r) return '<h2>Last run</h2><p>The Inbox has not been read yet.</p>';
  const open = OPEN.has(r.state);
  return `<h2>${open ? 'Current run' : 'Last run'}</h2><p><span>${escapeHtml(STATE_TEXT[r.state] ?? words(r.state))}.</span> <span>Requested ${escapeHtml(when(r.requested_at))}.</span> `
    + `<span>${escapeHtml(r.files_seen)} files read, ${escapeHtml(r.files_done)} processed, ${escapeHtml(r.files_failed)} not completed.</span></p>`
    + (r.process_now ? '<p class="notice warn">The automation agent does not answer. Open its project in Google Apps Script and run the function <code>tfaiIntakeProcessNow</code>.</p>' : '')
    + documentsHtml(r.items ?? [], r.folders)
    + (open ? button('/app/intake/cancel', csrf, cid, 'Cancel this request', hidden('request_id', r.request_id), 'no', true) : '');
}

// what the automation agent reports about a file, and what follows from it
const REPORT_TEXT = {
  UNASSIGNED: 'The file belongs to no company.',
  COPY_DUPLICATES: 'The folder Processed holds more than one copy of this file. The oldest one is used.',
  EXPORT_UNANCHORED: 'This file in the folder Processed looks like the export of a document, but the system did not make it. It is not used.',
  EXPORT_ORPHAN: 'This export belongs to a document that is not there any more. It is not used.',
};
function reportsHtml(s) {
  const rows = (s.reports ?? []).map((p) => `<tr><td translate="no">${escapeHtml(p.name || p.file_id)}</td><td>${escapeHtml(REPORT_TEXT[p.code] ?? words(p.code))}</td>`
    + `<td>${escapeHtml(when(p.reported_at))}</td></tr>`).join('');
  return rows ? `<h2>Files that the automation agent reports</h2><table><tr><th>File</th><th>Reason</th><th>Time</th></tr>${rows}</table>` : '';
}

const SETUP_TEXT = {
  NO_TOP_FOLDER: 'My Drive has no folder named TaxFinanceAI. Create one, then set up the company again.',
  SEVERAL_TOP_FOLDERS: 'My Drive has more than one folder named TaxFinanceAI. Keep one of that name, then set up the company again.',
  FOLDER_GONE: 'The folder you chose is no longer in the folder TaxFinanceAI. Set up the company again.',
  SEVERAL: 'The folder of this company has more than one Inbox or Processed folder. Nothing was connected. Rename the ones not in use, then set up the company again.',
  OTHER_COMPANY: 'A folder found for this company belongs to another company. Nothing was connected.',
  REFUSED: 'The folders were found, but not accepted.',
  CREATING: 'The missing folders are being created.',
  REGISTERING: 'The folders are being connected. If this takes more than a few minutes, set up the company again.',
  CHOOSE: 'No folder in TaxFinanceAI carries exactly the name of this company, or more than one does. Which folder belongs to it?',
  READY: 'The company is set up.',
};
const OLD_SCRIPT = 'The automation agent did not look for the folders because its script is out of date. Install the current script in Google Apps Script, then set up the company again.';
const HOW_TEXT = { CREATED: 'created now', FOUND: 'found', BEFORE: 'connected before', SEVERAL: 'one of several', REGISTERING: 'being connected' };

// The set-up of the company (OD-080): one button, then what the agent found and, when it needs one, the user's choice
export function setupHtml(s, csrf, cid) {
  const roots = s.roots ?? {};
  if (s.binding && roots.INBOX && roots.PROCESSED) return '';
  const u = s.setup;
  const go = (label, extra = '', quiet = false) => button('/app/intake/setup', csrf, cid, label, extra, 'company', quiet);
  if (u && OPEN.has(u.state)) {
    return `<section class="panel"><h2>Set-up</h2><p>${u.process_now ? 'The automation agent does not answer. Open its project in Google Apps Script and run the function <code>tfaiIntakeProcessNow</code>.'
      : 'The automation agent is looking for the folders of this company. Refresh this page in about a minute.'}</p></section>`;
  }
  // a request closed without any finding: a script from before this step took it
  const r = u ? u.result ?? {} : {};
  const old = u?.state === 'DONE' && !r.state;
  const list = (r.folders ?? []).filter((f) => f.path).map((f) => `<li>${escapeHtml(f.path)}: ${escapeHtml(HOW_TEXT[f.how] ?? words(f.how))}</li>`).join('');
  const choose = r.state === 'CHOOSE' ? `<div class="row">${(r.choices ?? []).map((c) => go(`Use ${c.name}`, hidden('folder_id', c.folder_id))).join('')}`
    + `${go(r.choices?.length ? 'None of these, create new folders' : 'Create new folders', hidden('new_folders', 'true'), true)}</div>` : '';
  const said = u ? `<p class="notice">${escapeHtml(old ? OLD_SCRIPT : SETUP_TEXT[r.state] ?? (u.last_error ? `The set-up was not completed. Set up the company again (reference ${u.last_error}).` : `The set-up is ${words(u.state)}.`))}`
    + `</p>${list ? `<ul>${list}</ul>` : ''}` : '';
  return `<section class="panel"><h2>Set up this company</h2>${said}${choose || `<p>This connects the automation agent, finds the Inbox and Processed folders of the company in Google Drive and creates the ones that are missing. `
    + `No folder is renamed, moved or deleted.</p>${go('Set up this company')}`}</section>`;
}

// The run of the automation agent under the list of files; `s` is intake_status's result.
export function inboxProgress(s, csrf, cid, stored = false) {
  const open = s.request && OPEN.has(s.request.state);
  return `<details class="run"${open ? ' open' : ''}><summary>${stored ? 'Last runs' : 'Runs and folders'}</summary>${s.binding || stored ? '' : '<p>No automation agent is connected to this company yet.</p>'}`
    + `${requestHtml(s.request, csrf, cid)}${reportsHtml(s)}${stored ? '' : rootsHtml(s, csrf, cid)}</details>`;
}
