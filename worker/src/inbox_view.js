// WP-02 increment B: the Inbox view of the web application (FSD 1.0 FU-2 "Status", FU-11 item 0; OPS-001). It shows
// what intake_status returns for one company (the automation agent's binding, the Inbox and Processed roots and the
// root requests, the open or last intake request with the progress of each document, and the documents reported
// beside registration) and offers three buttons, each one K3 tool of the web channel: Process Inbox (intake_request,
// entry PROCESS_INBOX), Cancel (intake_cancel) and Set up this company (company_setup_request, OD-080). The forms carry no
// free text; a folder outside TaxFinanceAI is named through the drive_root_request tool (AI chat). Registration only: nothing
// is posted, paid or filed.
import { escapeHtml } from './util.js';
import { icon, when, words } from './look.js';

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;
const button = (action, csrf, cid, label, extra = '', ic = 'play', quiet = false) => `<form method="post" action="${action}">${hidden('csrf', csrf)}`
  + `${hidden('company_id', cid)}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${escapeHtml(label)}</button></form>`;
const OPEN = new Set(['REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL']);

const STATE_TEXT = {
  REQUESTED: 'requested; the automation agent is being woken',
  WAKE_SENT: 'the automation agent was woken and starts within about a minute',
  RUNNING: 'running',
  PARTIAL: 'paused at the time limit of a run; the agent goes on by itself',
  DONE: 'done',
  FAILED: 'failed',
  CANCELLED: 'cancelled',
};

// What a refused intake tool means for the user (the code is always shown as well).
export function intakeRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const text = {
    'E-INTAKE-NO-AGENT': 'no automation agent is bound to this company yet',
    'E-INTAKE-CLOSED': 'the request has already ended',
    'E-INPUT-AGENT': 'the installation has no single active automation agent to bind',
    'E-AGENT-BOUND': 'another automation agent is bound to this company',
    'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company',
    'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  }[code];
  return text ? `${text} (${code})` : code;
}

function rootsHtml(s) {
  const roots = s.roots ?? {};
  const link = (id) => (/^[A-Za-z0-9_-]{1,200}$/.test(id) ? `<a href="https://drive.google.com/drive/folders/${escapeHtml(id)}" `
    + `rel="noopener noreferrer" target="_blank">open in Google Drive</a>` : '');
  const found = (s.setup?.result?.folders ?? []).filter((f) => f.path);
  const path = (role) => {  // the names a set-up found or made; else only that the folder is registered
    const f = found.find((x) => x.role === role);
    return f ? `${escapeHtml(f.path)} (${escapeHtml(HOW_TEXT[f.how] ?? words(f.how))})` : 'Registered';
  };
  const row = (role, label) => {
    const r = roots[role];
    return `<dt>${label} folder</dt><dd>${r ? `${path(role)}, ${link(r.folder_id)}` : 'Not registered yet'}</dd>`;
  };
  const waiting = (s.root_requests ?? []).filter((q) => !roots[q.role] || q.folder_id !== roots[q.role].folder_id);
  const reqs = waiting.map((q) => `<li>${escapeHtml(words(q.role))}: ${escapeHtml(words(q.state))}`
    + `${q.code ? ` (${escapeHtml(q.code)})` : ''}</li>`).join('');
  return `<dl>${row('INBOX', 'Inbox')}${row('PROCESSED', 'Processed')}</dl>`
    + (reqs ? `<p>Folder requests, newest first:</p><ul>${reqs}</ul>` : '')
    + (roots.INBOX && roots.PROCESSED ? '' : '<p>Folders outside <em>TaxFinanceAI</em>: give your AI assistant their links; it registers them '
      + '(<code>drive_root_request</code>).</p>');
}

const ITEM_TEXT = {
  'E-INTAKE-FOLDER-DEPTH': 'This folder lies more than 6 levels below the Inbox and was not read. Move it up',
  'E-INTAKE-FOLDER-COUNT': 'This folder was not read: one request reads 200 folders. Join small folders',
  'E-INTAKE-FOLDER-PAYROLL': 'Left alone by an earlier version. Process the Inbox again: the folder is read now',
};
const KIND_TEXT = {
  BANKING: 'Bank and card statements', INVESTMENT: 'Investment statements', INVOICE_INCOME: 'Invoices to customers',
  INVOICE_EXPENSE: 'Invoices from suppliers', LEDGER_REPORT: 'Ledger reports', TIMESHEET_PAYROLL: 'Timesheets and payroll',
  CORPORATION: 'Company documents', CPA_REPORT: 'Reports from the CPA', CRA_REPORT: 'Letters and reports from CRA',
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
    + `${alone ? '<td>Folder</td><td>Left alone</td>' : `<td>${escapeHtml(words(i.step))}</td><td>${escapeHtml(words(i.state))}</td>`}`
    + `<td>${escapeHtml(ITEM_TEXT[i.error_code] ?? words(i.outcome ?? i.error_code ?? ''))}</td></tr>`;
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
  if (!r) return '<h2>Last intake</h2><p>No intake yet.</p>';
  const open = OPEN.has(r.state);
  return `<h2>${open ? 'Intake now' : 'Last intake'}</h2><p>Requested ${escapeHtml(when(r.requested_at))}: `
    + `${escapeHtml(STATE_TEXT[r.state] ?? r.state)}${r.last_error ? `, last error ${escapeHtml(r.last_error)}` : ''}. `
    + `${escapeHtml(r.files_seen)} documents seen, ${escapeHtml(r.files_done)} registered or matched, `
    + `${escapeHtml(r.files_failed)} failed.</p>`
    + (r.process_now ? '<p class="notice warn">Intake waiting: run <em>Process now</em> (<code>tfaiIntakeProcessNow</code>) in the automation agent\'s script editor.'
      + '</p>' : '')
    + documentsHtml(r.items ?? [], r.folders)
    + (open ? button('/app/intake/cancel', csrf, cid, 'Cancel this request', hidden('request_id', r.request_id), 'no', true) : '');
}

function reportsHtml(s) {
  const rows = (s.reports ?? []).map((p) => `<tr><td translate="no">${escapeHtml(p.name || p.file_id)}</td><td>${escapeHtml(words(p.code))}</td>`
    + `<td>${escapeHtml(when(p.reported_at))}</td></tr>`).join('');
  return rows ? `<h2>Reported, not registered</h2><table><tr><th>Document</th><th>Why</th><th>When</th></tr>${rows}</table>` : '';
}

const SETUP_TEXT = {
  NO_TOP_FOLDER: 'My Drive has no folder named TaxFinanceAI. Make one, then set up the company again.',
  SEVERAL_TOP_FOLDERS: 'My Drive has more than one folder named TaxFinanceAI. Keep one of that name, then set up the company again.',
  FOLDER_GONE: 'The folder you chose is no longer in the folder TaxFinanceAI. Set up the company again.',
  SEVERAL: 'The folder of this company has more than one Inbox or Processed folder. Nothing was registered. Rename the ones not in use, then set up the company again.',
  OTHER_COMPANY: 'A folder found for this company is registered for another company. Nothing was registered.',
  REFUSED: 'The folders were found, but not accepted.',
  CREATING: 'The missing folders are being made.',
  REGISTERING: 'The folders are being registered. If this stays for some minutes, set up the company again.',
  CHOOSE: 'No folder in TaxFinanceAI carries exactly the name of this company, or more than one does. Which folder belongs to it?',
  READY: 'The company is set up.',
};
const OLD_SCRIPT = 'The automation agent did not look for the folders: its script is older than this step. Put the current script into the '
  + 'Apps Script project, then set up the company again.';
const HOW_TEXT = { CREATED: 'made now', FOUND: 'found', BEFORE: 'registered before', SEVERAL: 'one of several', REGISTERING: 'being registered' };

// The set-up of the company (OD-080): one button, then what the agent found and, when it needs one, the user's choice
function setupHtml(s, csrf, cid) {
  const roots = s.roots ?? {};
  if (s.binding && roots.INBOX && roots.PROCESSED) return '';
  const u = s.setup;
  const go = (label, extra = '', quiet = false) => button('/app/intake/setup', csrf, cid, label, extra, 'company', quiet);
  if (u && OPEN.has(u.state)) {
    return `<section class="panel"><h2>Set-up</h2><p>${u.process_now ? 'Waiting: run <em>Process now</em> (<code>tfaiIntakeProcessNow</code>) in the '
      + 'automation agent\'s script editor.' : 'The automation agent is looking for the folders of this company. Refresh this page in about a minute.'}</p></section>`;
  }
  // a request closed without any finding: a script from before this step took it
  const r = u ? u.result ?? {} : {};
  const old = u?.state === 'DONE' && !r.state;
  const list = (r.folders ?? []).filter((f) => f.path).map((f) => `<li>${escapeHtml(f.path)}: ${escapeHtml(HOW_TEXT[f.how] ?? words(f.how))}</li>`).join('');
  const choose = r.state === 'CHOOSE' ? `<div class="row">${(r.choices ?? []).map((c) => go(`Use ${c.name}`, hidden('folder_id', c.folder_id))).join('')}`
    + `${go(r.choices?.length ? 'None of these, make new folders' : 'Make new folders', hidden('new_folders', 'true'), true)}</div>` : '';
  const said = u ? `<p class="notice">${escapeHtml(old ? OLD_SCRIPT : SETUP_TEXT[r.state] ?? (u.last_error ? `The set-up ended with ${u.last_error}.` : `The set-up is ${words(u.state)}.`))}`
    + `${r.code ? ` (${escapeHtml(r.code)})` : ''}</p>${list ? `<ul>${list}</ul>` : ''}` : '';
  return `<section class="panel"><h2>Set up this company</h2>${said}${choose || `<p>One press connects the automation agent, finds the company\'s Inbox and Processed `
    + 'folders in the Google Drive folder <em>TaxFinanceAI</em>, makes the missing ones and registers both. No document is registered by it, and no '
    + `folder is renamed, moved or removed.</p>${go('Set up this company')}`}</section>`;
}

// The page body for one company; `s` is intake_status's result.
export function inboxHtml(s, csrf, cid) {
  if (!s.ok) return { status: 409, body: `<p>${escapeHtml(intakeRefusal(s))}</p>` };
  const bound = s.binding;
  const open = s.request && OPEN.has(s.request.state);
  const act = !bound || open ? '' : button('/app/intake/request', csrf, cid, 'Process Inbox');
  return {
    status: 200,
    body: `${setupHtml(s, csrf, cid)}<section class="panel"><div class="row">${act}<a class="button quiet" href="/app/c/${escapeHtml(cid)}/inbox">${icon('refresh')}Refresh</a></div>`
      + `<p>${bound ? `The automation agent is connected${bound.webapp_registered ? '' : '; its web app is not registered yet, so a request '
        + 'waits for the agent\'s own run or <em>Process now</em>'}.` : 'No automation agent is connected to this company yet.'} `
      + 'Process Inbox registers the documents in the company\'s Inbox folder and all folders below it, and keeps a verified copy in the Processed folder.</p>'
      + `${rootsHtml(s)}</section>${requestHtml(s.request, csrf, cid)}${reportsHtml(s)}`,
  };
}
