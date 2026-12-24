// WP-02 increment B: the Inbox view of the web application (FSD 1.0 FU-2 "Status", FU-11 item 0; OPS-001). It shows
// what intake_status returns for one company (the automation agent's binding, the Inbox and Processed roots and the
// root requests, the open or last intake request with the progress of each document, and the documents reported
// beside registration) and offers three buttons, each one K3 tool of the web channel: Process Inbox (intake_request,
// entry PROCESS_INBOX), Cancel (intake_cancel) and Bind the automation agent (agent_bind). The forms carry no free
// text: a Drive folder is named as a root through the drive_root_request tool (AI chat). Registration only: nothing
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
  const row = (role, label) => {
    const r = roots[role];
    return `<dt>${label} folder</dt><dd>${r ? `Registered, ${link(r.folder_id)}` : 'Not registered yet'}</dd>`;
  };
  const waiting = (s.root_requests ?? []).filter((q) => !roots[q.role] || q.folder_id !== roots[q.role].folder_id);
  const reqs = waiting.map((q) => `<li>${escapeHtml(words(q.role))}: ${escapeHtml(words(q.state))}`
    + `${q.code ? ` (${escapeHtml(q.code)})` : ''}</li>`).join('');
  return `<dl>${row('INBOX', 'Inbox')}${row('PROCESSED', 'Processed')}</dl>`
    + (reqs ? `<p>Folder requests, newest first:</p><ul>${reqs}</ul>` : '')
    + (roots.INBOX && roots.PROCESSED ? '' : '<p>Give your AI assistant the links of the two folders; it registers them '
      + '(<code>drive_root_request</code>) and the automation agent checks them at its next run.</p>');
}

function requestHtml(r, csrf, cid) {
  if (!r) return '<h2>Last intake</h2><p>No intake yet.</p>';
  const items = (r.items ?? []).map((i) => `<tr><td>${escapeHtml(i.name || i.file_id)}</td>`
    + `<td>${escapeHtml(words(i.step))}</td><td>${escapeHtml(words(i.state))}</td>`
    + `<td>${escapeHtml(words(i.outcome ?? i.error_code ?? ''))}</td></tr>`).join('');
  const open = OPEN.has(r.state);
  return `<h2>${open ? 'Intake now' : 'Last intake'}</h2><p>Requested ${escapeHtml(when(r.requested_at))}: `
    + `${escapeHtml(STATE_TEXT[r.state] ?? r.state)}${r.last_error ? `, last error ${escapeHtml(r.last_error)}` : ''}. `
    + `${escapeHtml(r.files_seen)} documents seen, ${escapeHtml(r.files_done)} registered or matched, `
    + `${escapeHtml(r.files_failed)} failed.</p>`
    + (r.process_now ? '<p class="notice warn">Intake waiting: run <em>Process now</em> (<code>tfaiIntakeProcessNow</code>) in the automation agent\'s script editor.'
      + '</p>' : '')
    + (items ? '<table><tr><th>Document</th><th>Step</th><th>State</th><th>Result</th></tr>'
      + `${items}</table>` : '<p>No document listed yet.</p>')
    + (open ? button('/app/intake/cancel', csrf, cid, 'Cancel this request', hidden('request_id', r.request_id), 'no', true) : '');
}

function reportsHtml(s) {
  const rows = (s.reports ?? []).map((p) => `<tr><td>${escapeHtml(p.name || p.file_id)}</td><td>${escapeHtml(words(p.code))}</td>`
    + `<td>${escapeHtml(when(p.reported_at))}</td></tr>`).join('');
  return rows ? `<h2>Reported, not registered</h2><table><tr><th>Document</th><th>Why</th><th>When</th></tr>${rows}</table>` : '';
}

// The page body for one company; `s` is intake_status's result.
export function inboxHtml(s, csrf, cid) {
  if (!s.ok) return { status: 409, body: `<p>${escapeHtml(intakeRefusal(s))}</p>` };
  const bound = s.binding;
  const open = s.request && OPEN.has(s.request.state);
  const act = !bound ? button('/app/intake/bind', csrf, cid, 'Connect the automation agent', '', 'link')
    : open ? '' : button('/app/intake/request', csrf, cid, 'Process Inbox');
  return {
    status: 200,
    body: `<section class="panel"><div class="row">${act}<a class="button quiet" href="/app/c/${escapeHtml(cid)}/inbox">${icon('refresh')}Refresh</a></div>`
      + `<p>${bound ? `The automation agent is connected${bound.webapp_registered ? '' : '; its web app is not registered yet, so a request '
        + 'waits for the agent\'s own run or <em>Process now</em>'}.` : 'No automation agent is connected to this company yet.'} `
      + 'Process Inbox registers the documents in the company\'s Inbox folder and keeps a verified copy in the Processed folder.</p>'
      + `${rootsHtml(s)}</section>${requestHtml(s.request, csrf, cid)}${reportsHtml(s)}`,
  };
}
