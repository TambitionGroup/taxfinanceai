// R1a reset, archive and deletion pages: screen S12 (FSD 1.0 FU-11 item 0 "Reset, archive, delete: screen S12";
// FU-33 (b) steps 1 to 7, (c); fields F-130 to F-134), and the status view's backup sets and reset log (FU-11 item 0
// "Status": backup sets with their verification state, and the reset log; FU-7, FU-33). Server-rendered pages of the
// existing /app (WP-09a plan reading 3), not the PWA.
//
// The pages only show and forward: every step is a K3 tool of the web channel (reset_request, reset_status,
// reset_preview, reset_confirm, reset_cancel; backup_status), which checks the session's sign-in age, the scope, the
// field rules, the backup set, the preview hash and the typed name again and decides. Every input carries the rule ID
// of its field (data-rule) and is checked in the browser by the same code and rule file as the Worker
// (field_check.js, sent as /app/assets/reset.js). The scope F-131 is fixed to COMPANY: the page offers no other.
import { FIELD_RULES } from './field_rules.js';
import { makeFieldCheck, message } from './field_check.js';
import { escapeHtml } from './util.js';
import { SCRIPT_HEAD, icon, unknown, when, words } from './look.js';

const hidden = (k, v, rule) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}"${rule ? ` data-rule="${rule}"` : ''}>`;
const e = escapeHtml;

export const ACTIONS = {
  RESET: 'Reset: the company keeps its name; every other record of it is cleared after a verified backup.',
  ARCHIVE: 'Archive: nothing is cleared; the company becomes read-only and is hidden from the company list unless shown.',
  DELETE: 'Delete: the company\'s records are cleared as for a reset, then the company itself is removed.',
};
const STATES = {
  REQUESTED: 'waiting for the nightly backup',
  BACKED_UP: 'backed up; waiting for the trial restore of the backup',
  VERIFIED: 'the backup is verified; waiting for your second confirmation',
  CONFIRMED: 'confirmed and carried out',
  CANCELLED: 'cancelled',
  ABORTED_BACKUP_UNVERIFIED: 'stopped: the backup was not verified in time or did not verify',
  ABORTED_STALE: 'stopped: the company\'s data changed after the backup',
};
const OPEN = ['REQUESTED', 'BACKED_UP', 'VERIFIED'];

const CODES = {
  'E-RESET-NAME-MISMATCH': 'what you typed is not exactly the text asked for', 'E-RESET-NOT-VERIFIED': 'the backup is not verified yet', 'E-RESET-CONFIRM-EXPIRED': 'the 15 minutes for the confirmation are over; look at the preview again',
  'E-RESET-PREVIEW-CHANGED': 'the preview has changed; look at it again', 'E-RESET-STALE-BACKUP': 'the data of the company changed after the backup', 'E-RESET-CLOSED': 'this request has already ended', 'E-RESET-OPEN': 'a request is open already',
  'E-RESET-HOLDER-CHANGED': 'another person took over the company, so the request ended',
};
export const resetLabels = () => [ACTIONS, STATES, CODES].flatMap((x) => Object.values(x));

// A refusal in words: the field rule's message, a sign-in that is too old, or the code
export function resetRefusal(r) {
  if (r.code === 'E-SIGNIN-RECENT') return 'This step needs a sign-in of the last five minutes.';
  if (CODES[r.code]) return CODES[r.code];
  if (r.rule) return message(r.rule);
  return unknown(r.code);
}

export function signinAgain(r) {
  return r.code === 'E-SIGNIN-RECENT' || r.rule === 'F-134'
    ? '<p><a href="/app/signin">Sign in again</a>, then open the page again.</p>' : '';
}

function dailyLogText(d) {
  if (!d) return '';
  return d.appended_at ? `Daily Log: appended ${e(d.appended_at)}` : `Daily Log: entry ${e(d.entry_no)} waits for the `
    + 'backup agent to append it';
}

const TECHNICAL = new Set(['Backup set', 'Drive location', 'Snapshot SHA-256', 'Verification record SHA-256', 'Readable copy', 'Preview SHA-256', 'Code', 'Reason', 'Daily Log']);
// One request as a definition list
export function requestHtml(q) {
  const rows = [
    ['Action', words(q.action)], ['State', STATES[q.state] ?? words(q.state)],
    ['Requested', when(q.requested_at)], ['Backup due by', when(q.backup_due)], ['Backup set', q.set_id],
    ['Drive location', q.drive_location], ['Snapshot SHA-256', q.snapshot_sha256], ['Backed up', when(q.backed_up_at)],
    ['Verification due by', when(q.verification_due)], ['Restore verified', when(q.verified_at)],
    ['Verification record SHA-256', q.verification_sha256],
    ['Readable copy', q.readable_copy ? `${q.readable_copy.location} (${q.readable_copy.bytes} bytes, SHA-256 `
      + `${q.readable_copy.sha256})` : null],
    ['Preview SHA-256', q.preview_sha256], ['Confirm by', when(q.confirm_by)], ['Confirmed', when(q.confirmed_at)],
    ['Closed', when(q.closed_at)], ['Overdue', q.overdue ? 'yes' : null], ['Code', q.code], ['Reason', q.reason],
    ['Rows cleared', q.cleared_total], ['Daily Log', q.daily_log ? dailyLogText(q.daily_log) : null],
  ].filter(([, v]) => v !== null && v !== undefined && v !== '');
  const dl = (list) => `<dl>${list.map(([k, v]) => `<dt>${e(k)}</dt><dd>${k === 'Daily Log' ? v : e(v)}</dd>`).join('')}</dl>`;
  return `${dl(rows.filter(([k]) => !TECHNICAL.has(k)))}<details><summary>Technical details</summary>${dl(rows.filter(([k]) => TECHNICAL.has(k)))}</details>`;
}

function cancelForm(csrf, cid, rid) {
  return `<form method="post" action="/app/reset/cancel">${hidden('csrf', csrf)}${hidden('company_id', cid, 'F-132')}`
    + `${hidden('request_id', rid)}<button class="quiet">${icon('no')}Cancel this request</button></form>`;
}

// S12: the company's requests and, when none is open, the request form (F-130, F-131 fixed, F-132)
export async function resetPage(call, cid, csrf, company) {
  const st = await call('reset_status', { company_id: cid });
  if (!st.ok) return { status: 404, body: `<p>${e(resetRefusal(st))}</p>` };
  let body = '';
  if (st.archived) body += '<p><strong>Archived:</strong> the company is read-only. Only a deletion can be requested.</p>';
  const open = st.requests.find((q) => OPEN.includes(q.state));
  if (open) {
    body += `<section><h3>Open request</h3>${requestHtml(open)}`;
    body += '<p>The company takes no changes until the request ends.</p>';
    if (open.state === 'VERIFIED') {
      body += `<form method="post" action="/app/reset/preview">${hidden('csrf', csrf)}${hidden('company_id', cid, 'F-132')}`
        + `${hidden('request_id', open.request_id)}<button>Show what will be cleared</button></form>`;
    }
    body += `${cancelForm(csrf, cid, open.request_id)}</section>`;
  } else {
    const actions = st.archived ? ['DELETE'] : FIELD_RULES.rules['F-130'].values;
    body += '<h3>New request</h3><form method="post" action="/app/reset/request" id="reset-request" novalidate>'
      + `${hidden('csrf', csrf)}${hidden('company_id', cid, 'F-132')}${hidden('scope', 'COMPANY', 'F-131')}`
      + '<p><label for="action">Action</label> <select name="action" id="action" data-rule="F-130">'
      + `<option value=""></option>${actions.map((a) => `<option value="${e(a)}">${e(words(a))}</option>`).join('')}</select> `
      + '<span class="msg" data-for="action"></span></p>'
      + '<p>This applies to this company only.</p>'
      + `<ul>${actions.map((a) => `<li>${e(ACTIONS[a])}</li>`).join('')}</ul>`
      + '<p>The request needs a sign-in of the last five minutes. The company takes no changes from the request until '
      + 'it ends. The next nightly backup is verified by a trial restore; '
      + 'then you see what will be cleared and confirm a second time by typing the full legal name of the company. The preview and the confirmation need such a sign-in again.</p>'
      + '<p>Only the person who holds the company can do this, and the right is checked again at every step.</p>'
      + '<p><button>Start the request</button></p></form>';
  }
  const done = st.requests.filter((q) => !OPEN.includes(q.state));
  if (done.length) body += `<h3>Earlier requests</h3>${done.map(requestHtml).join('')}`;
  body += '<script type="module" src="/app/assets/reset.js"></script>';
  return { status: 200, body };
}

// Step 4: the preview, then the second confirmation form (F-133 typed name, F-134 recent sign-in) bound to the
// request, the backup set and the preview hash
// OD-164: the full legal name confirms every one of the three; the short code of the company does not
export function previewHtml(cid, csrf, rid, p) {
  const v = p.preview;
  const effect = (t) => `<tr><td>${e(t.table)}</td><td>${e(t.class)}</td><td>${e(t.rows)}</td><td>${e(t.effect)}</td></tr>`;
  const clears = Object.entries(v.clears ?? {}).map(([k, n]) => `<li>${e(k)}: ${e(n)} rows</li>`).join('');
  return `<h2 translate="no">${e(v.legal_name)}</h2><p>Action: <strong>${e(words(v.action))}</strong></p><p>The backup is verified by a trial restore.</p>`
    + (v.clears_records ? `<p>Rows that will be cleared: <strong>${e(v.clears_total)}</strong></p><ul>${clears}</ul>`
      : '<p>Nothing is cleared.</p>')
    + (v.removes_company ? '<p>The company is then removed; its backup and the reset log remain.</p>' : '')
    + (v.read_only_after ? '<p>The company becomes read-only and is hidden from the company list.</p>' : '')
    + '<p>Kept in every case: the originals in Google Drive, the backup sets, the reset log, and the audit events '
    + 'after the snapshot.</p>'
    + `<details><summary>Technical details</summary><dl><dt>Backup set</dt><dd translate="no">${e(v.set_id)}</dd><dt>Drive location</dt><dd translate="no">${e(v.drive_location)}</dd><dt>Verification record SHA-256</dt><dd><code>${e(v.verification_sha256)}</code></dd>`
    + `<dt>Preview SHA-256</dt><dd><code>${e(p.preview_sha256)}</code></dd></dl><table translate="no"><tr><th>Table</th><th>Record class</th><th>Rows</th><th>Effect</th></tr>${(v.tables ?? []).map(effect).join('')}</table></details>`
    + `<p>Confirm by ${e(when(p.confirm_by))}.</p>`
    + '<form method="post" action="/app/reset/confirm" id="reset-confirm" novalidate>'
    + `${hidden('csrf', csrf)}${hidden('company_id', cid, 'F-132')}${hidden('request_id', rid)}${hidden('set_id', v.set_id)}`
    + `${hidden('preview_sha256', p.preview_sha256)}`
    + `<p><label for="typed_name">Type the legal name of the company exactly:</label> <strong translate="no">${e(v.legal_name)}</strong> `
    + '<input type="text" name="typed_name" id="typed_name" data-rule="F-133" autocomplete="off" value=""> '
    + '<span class="msg" data-for="typed_name"></span></p>'
    + '<p>The confirmation needs a sign-in of the last five minutes.</p>'
    + `<p><button name="confirm" value="true" id="confirm" data-rule="F-134">Confirm the ${e(String(v.action).toLowerCase())}</button></p>`
    + `</form><p><a href="/app/c/${e(cid)}/reset">Back</a></p>`;
}

export function confirmedHtml(cid, r) {
  const q = r.request ?? {};
  const back = r.company_state === 'DELETED' ? '<p><a href="/app/">Back</a></p>'
    : `<p><a href="/app/c/${e(cid)}/reset">Back</a></p>`;
  return `<p>The ${e(String(r.action).toLowerCase())} is done: ${e(r.cleared_total ?? 0)} rows cleared`
    + `${r.archived ? '; the company is archived and read-only' : ''}${r.company_state === 'DELETED'
      ? '; the company is removed' : ''}.</p>${requestHtml(q)}<p>The reset log keeps every step of the request.</p>` + back;
}

// The status view's sections: the installation's backup sets and the reset log of the user's own requests, with
// each request's Daily Log entry
export function backupStatusHtml(b) {
  if (!b || !b.ok) return `<h2>Backups</h2><p>The state of the backups is not available now.</p>`;
  const set = (s) => `<tr><td>${e(s.set_id)}</td><td>${e(words(s.state))}</td><td>${e(when(s.created_at))}</td>`
    + `<td>${e(when(s.drive_verified_at))}</td><td>${e(when(s.restore_verified_at))}</td>`
    + `<td>${e(s.pruned_at ? when(s.pruned_at) : s.prune_authorized_at ? `authorized ${when(s.prune_authorized_at)}, not yet trashed` : '')}</td>`
    + `<td>${e(s.pruned_at ? '' : s.drive_location)}</td></tr>`;
  const sets = b.sets.length ? '<table><tr><th>Backup set</th><th>State</th><th>Created</th><th>Verified in Drive</th>'
    + `<th>Restore verified</th><th>Pruned</th><th>Drive location</th></tr>${b.sets.map(set).join('')}</table>`
    : `<p>${b.sets_shown === false ? 'The backups cover the whole installation. The administrator can view them.' : 'No backup set.'}</p>`;
  // a hash by its first characters; the whole one is its title
  const hash = (h) => (h ? `<code title="${e(h)}">${e(String(h).slice(0, 12))}</code>` : '');
  const log = (l) => `<tr><td>${e(when(l.at))}</td><td translate="no">${e(l.legal_name)}</td><td>${e(words(l.action))}</td><td>${e(words(l.step))}</td>`
    + `<td>${e(l.set_id ?? '')}</td><td>${e(l.drive_location ?? '')}</td><td>${hash(l.manifest_sha256)}</td>`
    + `<td>${hash(l.verification_sha256)}</td><td>${e(l.detail?.cleared_total ?? '')}</td></tr>`;
  const entries = b.reset_log.length ? '<table><tr><th>Time</th><th>Company</th><th>Action</th><th>Step</th>'
    + '<th>Backup set</th><th>Drive location</th><th>Manifest SHA-256</th><th>Verification SHA-256</th>'
    + `<th>Rows cleared</th></tr>${b.reset_log.map(log).join('')}</table>` : '<p>No reset, archive or deletion request.</p>';
  const d = b.daily_log;
  const dl = d.entries.map((x) => `<li>Request ${e(x.request_id)}: ${x.appended_at ? `appended ${e(when(x.appended_at))}`
    : 'waits for the backup agent'}<pre>${e(x.entry)}</pre></li>`).join('');
  return `<h2>Backups</h2>${sets}<h2>Reset log</h2>${entries}`
    + `<h3>Daily Log entries of the reset log</h3><p>${e(d.appended)} appended, ${e(d.pending)} waiting.</p>`
    + (dl ? `<ul>${dl}</ul>` : '');
}

// The browser part: the same check code and rule file, bound to every input of the two forms that names a rule
function bindResetForms(FC) {
  for (const id of ['reset-request', 'reset-confirm']) {
    const form = document.getElementById(id);
    if (!form) continue;
    const check = (el) => {
      if (el.type === 'hidden') return FC.valid(el.dataset.rule, el.value);
      const value = el.tagName === 'BUTTON' ? el.value === 'true' : el.value;
      const ok = FC.valid(el.dataset.rule, value);
      const msg = form.querySelector(`.msg[data-for="${CSS.escape(el.id)}"]`);
      if (msg) msg.textContent = ok ? '' : FC.message(el.dataset.rule);
      el.setAttribute('aria-invalid', ok ? 'false' : 'true');
      return ok;
    };
    form.addEventListener('change', (ev) => { if (ev.target.dataset?.rule) check(ev.target); });
    form.addEventListener('submit', (ev) => {
      let ok = true;
      for (const el of form.querySelectorAll('[data-rule]')) ok = check(el) && ok;
      if (!ok) ev.preventDefault();
    });
  }
}

export function resetScript() {
  return `${SCRIPT_HEAD}const FC = (${makeFieldCheck.toString()})(${JSON.stringify(FIELD_RULES)});\n`
    + `(${bindResetForms.toString()})(FC);\n`;
}
