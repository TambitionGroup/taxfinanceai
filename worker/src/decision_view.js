// R1B-REV-012: the web view Decisions. A decision reserved to the user (a year status step, a NOT_APPLICABLE mark, a
// bank line's classification, a match, a rate, a GIFI code, a CPA adjustment, a rule set...) that an AI host proposed
// waits here as a PENDING decision: the tool, the input, the subject it is bound to and the dry-run preview. The user
// confirms it with the hash shown (decision_confirm) or declines it (decision_decline); both are K3 tools of the web
// channel, which decide. A decision whose subject changed since it was proposed is refused (E-DECISION-STALE).
import { escapeHtml as e } from './util.js';
import { facts, icon, when, words } from './look.js';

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

const toolText = (t) => words(String(t).toUpperCase());

export function decisionsHtml(r, cid, csrf) {
  if (!r.ok) return { status: 409, body: `<p>${e(decisionRefusal(r))}</p>` };
  const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
  const rows = r.decisions.map((d) => `<section class="card"><h2>${e(toolText(d.tool))}</h2>`
    + `<p>Proposed ${e(when(d.proposed_at))} through ${e(words(d.proposed_via))}.`
    + `${d.subject_current === 'CHANGED' ? ' <strong class="rose">Its subject changed since: it can only be declined.</strong>' : ''}</p>`
    + `<h3>What it will do</h3>${facts(d.preview) || '<p>See the technical details.</p>'}<h3>What was asked</h3>${facts(d.input)}`
    + `<div class="row"><form method="post" action="/app/decision/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}${hidden('decision_sha256', d.decision_sha256)}`
    + `<button${d.subject_current === 'CHANGED' ? ' disabled' : ''}>${icon('yes')}Confirm</button></form>`
    + `<form method="post" action="/app/decision/decline" class="row">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('decision_id', d.decision_id)}<label>Reason (optional) <input name="reason" maxlength="400"></label> `
    + `<button class="quiet">${icon('no')}Decline</button></form></div>`
    + `<details><summary>Technical details</summary><h4>Tool</h4><p><code>${e(d.tool)}</code></p><h4>Request</h4>${json(d.input)}<h4>Bound to</h4>${json(d.subject)}`
    + `<h4>Dry run</h4>${json(d.preview)}<p>Decision SHA-256 <code>${e(d.decision_sha256)}</code></p></details></section>`).join('');
  return {
    status: 200,
    body: (rows || '<p>No decision waits for you.</p>')
      + '<p class="lead">Your AI assistant proposes these; only you decide them, here. Each one runs exactly as previewed.</p>',
  };
}

export function decisionInput(form) {
  const s = (k) => String(form.get(k) ?? '');
  const id = s('decision_id');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return { refused: 'E-INPUT' };
  return { id, sha: s('decision_sha256'), reason: s('reason').trim() };
}
