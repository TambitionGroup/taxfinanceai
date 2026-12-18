// WP-02 increment B: the Inbox view of the web application (FSD 1.0 FU-2 "Status", FU-11 item 0; OPS-001). It shows
// what intake_status returns for one company (the automation agent's binding, the Inbox and Processed roots and the
// root requests, the open or last intake request with the progress of each document, and the documents reported
// beside registration) and offers three buttons, each one K3 tool of the web channel: Process Inbox (intake_request,
// entry PROCESS_INBOX), Cancel (intake_cancel) and Bind the automation agent (agent_bind). The forms carry no free
// text: a Drive folder is named as a root through the drive_root_request tool (AI chat). Registration only: nothing
// is posted, paid or filed.
import { escapeHtml } from './util.js';

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;
const button = (action, csrf, cid, label, extra = '') => `<form method="post" action="${action}">${hidden('csrf', csrf)}`
  + `${hidden('company_id', cid)}${extra}<button>${escapeHtml(label)}</button></form>`;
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
  const row = (role, label) => {
    const r = roots[role];
    return `<li>${label}: ${r ? `folder <code>${escapeHtml(r.folder_id)}</code>, version ${escapeHtml(r.version)}`
      : 'not registered'}</li>`;
  };
  const reqs = (s.root_requests ?? []).map((q) => `<li>${escapeHtml(q.role)} folder <code>${escapeHtml(q.folder_id)}</code>: `
    + `${escapeHtml(q.state)}${q.code ? ` (${escapeHtml(q.code)})` : ''}</li>`).join('');
  return `<h2>Drive folders</h2><ul>${row('INBOX', 'Inbox')}${row('PROCESSED', 'Processed')}</ul>`
    + (reqs ? `<p>Folder requests (newest first):</p><ul>${reqs}</ul>` : '')
    + '<p>To name a folder, ask your AI assistant to call <code>drive_root_request</code> with the folder\'s Drive id; '
    + 'the automation agent checks the folder and registers it at its next run.</p>';
}

function requestHtml(r, csrf, cid) {
  if (!r) return '<h2>Intake</h2><p>No intake request yet.</p>';
  const items = (r.items ?? []).map((i) => `<tr><td>${escapeHtml(i.name || i.file_id)}</td><td>${escapeHtml(i.kind)}</td>`
    + `<td>${escapeHtml(i.step)}</td><td>${escapeHtml(i.state)}</td>`
    + `<td>${escapeHtml(i.outcome ?? i.error_code ?? '')}</td></tr>`).join('');
  const open = OPEN.has(r.state);
  return `<h2>Intake</h2><p>Request of ${escapeHtml(r.requested_at)} (${escapeHtml(r.scope)}): `
    + `${escapeHtml(STATE_TEXT[r.state] ?? r.state)}${r.last_error ? `, last error ${escapeHtml(r.last_error)}` : ''}.</p>`
    + `<p>Documents seen ${escapeHtml(r.files_seen)}, registered or matched ${escapeHtml(r.files_done)}, `
    + `failed ${escapeHtml(r.files_failed)}; runs ${escapeHtml(r.run_count)}.</p>`
    + (r.process_now ? '<p><strong>Intake waiting: run <em>Process now</em> (<code>tfaiIntakeProcessNow</code>) in the automation agent\'s script editor.'
      + '</strong></p>' : '')
    + (items ? '<table><tr><th>Document</th><th>Kind</th><th>Step</th><th>State</th><th>Outcome or error</th></tr>'
      + `${items}</table>` : '<p>No document listed yet.</p>')
    + `<p>Registration only. Extraction: ${escapeHtml(r.capabilities?.extraction ?? '')}; proposals: `
    + `${escapeHtml(r.capabilities?.proposal ?? '')}.</p>`
    + (open ? button('/app/intake/cancel', csrf, cid, 'Cancel this request', hidden('request_id', r.request_id)) : '');
}

function reportsHtml(s) {
  const rows = (s.reports ?? []).map((p) => `<li>${escapeHtml(p.code)}: ${escapeHtml(p.name || p.file_id)} `
    + `(${escapeHtml(p.reported_at)})</li>`).join('');
  return rows ? `<h2>Reported, not registered</h2><ul>${rows}</ul>` : '';
}

// The page body for one company; `s` is intake_status's result.
export function inboxHtml(s, csrf, cid, legalName) {
  if (!s.ok) return { status: 409, body: `<p>${escapeHtml(intakeRefusal(s))}</p>` };
  const bound = s.binding;
  const agent = bound
    ? `<p>Automation agent bound${bound.webapp_registered ? '' : '; its web app is not registered yet, so a request '
      + 'waits for the agent\'s own run or <em>Process now</em>'}.</p>`
    : `<p>No automation agent is bound to this company.</p>${button('/app/intake/bind', csrf, cid, 'Bind the automation agent')}`;
  const open = s.request && OPEN.has(s.request.state);
  return {
    status: 200,
    body: `<h2>${escapeHtml(legalName)}</h2>${agent}${rootsHtml(s)}${requestHtml(s.request, csrf, cid)}`
      + (bound && !open ? button('/app/intake/request', csrf, cid, 'Process Inbox') : '')
      + reportsHtml(s)
      + '<p>Process Inbox registers the documents you put in the company\'s Drive Inbox folder, with a verified copy in '
      + 'the Processed folder. Nothing is posted, paid or filed.</p>'
      + `<p><a href="/app/c/${escapeHtml(cid)}/inbox">Refresh</a> · <a href="/app/">Back</a></p>`,
  };
}
