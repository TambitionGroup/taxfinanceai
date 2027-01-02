// The page for taking everything along (OD-173; R-231, R-168): the holder of a company in the storage of the platform downloads all its files and
// records; the user of a CPA can end the access after that. The confirmation is open only when every part was downloaded. K3 decides.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, get, hidden } from './invoice_view.js';

const CODES = { 'E-LEAVE-NOT-HERE': 'the files of this company do not lie in the storage of the platform, or another person holds the company', 'E-LEAVE-PARTS': 'download every part first', 'E-LEAVE-NEW': 'new files have arrived, or the download is older than 7 days. Prepare it again',
  'E-NOT-FOUND': 'this download is not there any more. Prepare it again', 'E-AUTH-ROLE': 'only the user of a CPA can leave here' };
const resetLink = (cid) => `To end everything, download all parts first and then delete the company on the page <a href="/app/c/${e(cid)}/reset">Reset, archive or delete</a>.`;
export const leaveLabels = () => Object.values(CODES);
export const leaveRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
const mb = (bytes) => `<span translate="no">${new Intl.NumberFormat('en-CA', { maximumFractionDigits: 1 }).format(Number(bytes ?? 0) / 1048576)} MB</span>`;

// to another installation go the papers, not the work on them (R-155)
const MOVE = '<p class="hint">If the company goes on in another installation of this program, its files and ledger reports are uploaded there and read again. Entries, reviews and numbers are not taken over.</p>';
export function leaveHtml(r, { csrf, cid }) {
  if (!r?.ok) return { status: 409, body: `<p>${e(leaveRefusal(r))}</p>` };
  if (!r.may) return { status: 200, body: `<p>The files of this company lie in the Google Drive of its owner, so there is nothing to download here. The records can be exported on the page <a href="/app/c/${e(cid)}/ledger">Ledger and comparison</a>.</p>${MOVE}` };
  const form = (action, body, label, ic, quiet = false) => `<form method="post" action="/app/leave/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
  const l = r.leave;
  const old = !l || l.confirmed_at || l.newer > 0;
  const parts = l && !l.confirmed_at ? `<table class="wide"><tr><th>Part</th><th class="num">Files</th><th class="num">Size</th><th>State</th><th></th></tr>${l.parts.map((p) => `<tr><td>${e(p.part)}</td><td class="num">${e(p.files)}</td><td class="num">${mb(p.bytes)}</td><td>${p.done ? '<span class="state accepted">Downloaded</span>' : '<span class="state waiting">Open</span>'}</td>`
    + `<td><a class="button quiet" download href="/app/c/${e(cid)}/leave/${e(l.leave_id)}/${e(p.part)}">${icon('file')}Download</a></td></tr>`).join('')}</table><p class="hint">Load the page again after a download to see its state. <a href="/app/c/${e(cid)}/leave">Load again</a></p>` : '';
  const gone = (l?.missing ?? []).length ? `<div class="notice warn"><p>These files could not be read and are not in the archive. The administrator has been notified.</p><ul>${l.missing.map((m) => `<li>${data(m.name)}</li>`).join('')}</ul></div>` : '';
  const end = !r.client ? `<section class="panel"><h2>Ending everything</h2><p>${resetLink(cid)}</p></section>`
    : `<section class="panel"><h2>Ending your access</h2><p>Your access to this company ends with this step. Your CPA keeps the documents for the time the law requires and deletes them after that. You cannot come back by yourself.</p>${l?.may_confirm
      ? form('confirm', `${hidden('leave_id', l.leave_id)}<p><label><input type="checkbox" name="sure" value="yes" required> <span>I have the files, and my access may end now</span></label></p>`, 'End my access', 'no')
      : '<p class="hint">This step opens when every part is downloaded and no newer file has arrived.</p>'}</section>`;
  return { status: 200, body: `<section class="panel"><h2>Everything of this company</h2><p>The archive holds the documents you uploaded, the filed copies, the reports, the records as tables, and a list with the fingerprint of each file.</p>${MOVE}<dl><dt>Files</dt><dd>${e(r.files.count)}</dd><dt>Size</dt><dd>${mb(r.files.bytes)}</dd></dl>`
    + `${l && !l.confirmed_at ? `<p><span>Prepared on</span> ${e(when(l.started_at))}</p>${l.newer ? `<p class="notice warn"><span>Files that arrived after that:</span> ${e(l.newer)}. <span>Prepare the download again.</span></p>` : ''}` : ''}${parts}${gone}${form('begin', '', old ? 'Prepare the download' : 'Prepare it again', 'file', !old)}</section>${end}` };
}

export async function leavePost(action, form, cid, { call }) {
  if (action === 'begin') {
    const r = await call('leave_begin', { company_id: cid });
    return r.ok ? { ok: true, text: 'The download is prepared. Take all parts.' } : { ok: false, text: `Not done: ${leaveRefusal(r)}.` };
  }
  if (action !== 'confirm') return null;
  if (get(form, 'sure') !== 'yes') return { ok: false, text: 'Not done: please tick that you have the files.' };
  const id = get(form, 'leave_id');
  const r = UUID_RE.test(id) ? await call('leave_confirm', { company_id: cid, leave_id: id }) : { ok: false, code: 'E-NOT-FOUND' };
  return r.ok ? { ok: true, left: true, text: 'Your access has ended.' } : { ok: false, text: `Not done: ${leaveRefusal(r)}.` };
}
