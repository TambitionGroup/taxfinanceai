// R1B-REV-012: the web view Decisions. A decision reserved to the user (a year status step, a NOT_APPLICABLE mark, a
// bank line's classification, a match, a rate, a GIFI code, a CPA adjustment, a rule set...) that an AI host proposed
// waits here as a PENDING decision: the tool, the input, the subject it is bound to and the dry-run preview. The user
// confirms it with the hash shown (decision_confirm) or declines it (decision_decline); both are K3 tools of the web
// channel, which decide. A decision whose subject changed since it was proposed is refused (E-DECISION-STALE).
import { escapeHtml as e } from './util.js';

const back = (cid) => `<p><a href="/app/c/${e(cid)}/decisions">Back to Decisions</a> · <a href="/app/">Home</a></p>`;

export function decisionRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const text = {
    'E-DECISION-STALE': 'what this decision is about changed after it was proposed; ask your AI assistant to propose '
      + 'it again',
    'E-DECISION-CHANGED': 'the decision shown is not the one recorded; open Decisions again',
    'E-STATE-TRANSITION': 'the decision was already confirmed or declined',
    'E-USER-ACTION-REQUIRED': 'only you can do this, in this web application',
    'E-NOT-FOUND': 'not found in this company',
  }[code];
  return text ? `${text} (${code})` : code;
}

const json = (v) => `<pre>${e(JSON.stringify(v ?? null, null, 2))}</pre>`;

export function decisionsHtml(r, cid, legalName, csrf) {
  if (!r.ok) return { status: 409, body: `<p>${e(decisionRefusal(r))}</p>${back(cid)}` };
  const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
  const rows = r.decisions.map((d) => `<section><h3>${e(d.tool)}</h3>`
    + `<p>Proposed ${e(d.proposed_at)} through ${e(d.proposed_via)}.`
    + `${d.subject_current === 'CHANGED' ? ' <strong>Its subject changed since: it can only be declined.</strong>' : ''}</p>`
    + `<h4>Request</h4>${json(d.input)}<h4>Bound to</h4>${json(d.subject)}<h4>What it will do (dry run)</h4>${json(d.preview)}`
    + `<p>Decision SHA-256 <code>${e(d.decision_sha256)}</code></p>`
    + `<form method="post" action="/app/decision/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}${hidden('decision_sha256', d.decision_sha256)}`
    + `<button${d.subject_current === 'CHANGED' ? ' disabled' : ''}>Confirm</button></form>`
    + `<form method="post" action="/app/decision/decline">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}<label>Reason (optional) <input name="reason" maxlength="400"></label> `
    + '<button>Decline</button></form></section>').join('');
  return {
    status: 200,
    body: `<h2>${e(legalName)}</h2>`
      + (rows || '<p>No decision waits for you.</p>')
      + '<p>Your AI assistant proposes these; only you decide them, here. Each one runs exactly as previewed, on the '
      + 'subject shown.</p>' + back(cid),
  };
}

export function decisionInput(form) {
  const s = (k) => String(form.get(k) ?? '');
  const id = s('decision_id');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return { refused: 'E-INPUT' };
  return { id, sha: s('decision_sha256'), reason: s('reason').trim() };
}
