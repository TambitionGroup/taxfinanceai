// WP-02 increment B: the Worker's part of on-demand intake (FSD 1.0 FU-1, FU-2; Annex B §§2, 3).
//
// 1. The signed agent tools of the intake module. K4 calls POST /agent/v1/<tool> exactly as for the backup tools (the
//    same headers and FU-1 string to sign; backup.js); the module passes the build binding, the envelope and the body
//    text, unparsed, to tfai_bk.agent_intake on the tfai_backup login, where the FU-1 check runs in its order.
// 2. The wake-up (FU-2 step 1). After an intake request (or an intake status call that finds a request waiting), the
//    Worker asks K3 whether the company's open request is due a wake-up. When it is, K3 records the attempt and returns
//    the agent's registered web-app URL and the signed body {agent_id, ts, nonce, sig}; the Worker POSTs it and reports
//    SENT or FAILED. The body carries no file data and no instruction: K4 verifies the signature, then runs the
//    intake that K3 hands it (agent_run_requests). The URL must be a Google Apps Script web app
//    (https://script.google.com/macros/s/<id>/exec), the only origin this module adds to the egress allowlist.
//    The redirect Apps Script answers with is not followed: a 2xx or 302 means the script received the request.
//    A wake-up that fails changes nothing else: the agent's time-driven run picks the request up (FU-2 "No wake-up").
export const INTAKE_TOOLS = ['agent_roots', 'agent_run_requests', 'agent_intake_progress', 'agent_source_register',
  'agent_native_export_record', 'agent_native_source_register', 'agent_report_exception',
  // WP-03 E (FU-3): the text of an agent CSV or TXT file, derived sources and containers
  'agent_parse_source', 'agent_derived_register', 'agent_container_close',
  'agent_setup',  // the set-up of a company (OD-080)
  'agent_desk_next', 'agent_desk_ack', 'agent_mail'];  // WP-12: folders, log lines and reports for the Owner's Drive; TFAI-DEC-R1C-001: the invoices that arrive by e-mail
export const INTAKE_STATEMENT = 'SELECT tfai_bk.agent_intake($1, $2::jsonb, $3::jsonb, $4) AS r';
const WAKE_STATEMENT = 'SELECT tfai_bk.intake_wake($1::jsonb, $2::uuid, $3) AS r';
const DESK_STATEMENT = 'SELECT tfai_bk.desk_wake($1::jsonb, $2) AS r';
export const WEBAPP_RE = /^https:\/\/script\.google\.com\/(a\/[A-Za-z0-9.-]{1,100}\/)?macros\/s\/[A-Za-z0-9_-]{10,200}\/exec$/;
export const WAKE_TIMEOUT_MS = 10_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// The request an intake tool result names for a wake-up: intake_request's own, the intake request a parse request
// opened or joined (parse_request, WP-03 E), the set-up of a company (company_setup_request, OD-080), the press Match invoices (invoice_collect, OD-201), or the open
// request intake_status shows as due (wake_due). Any other tool: none.
export function wakeRequestOf(tool, r) {
  if (!r || r.ok !== true) return null;
  const id = ['intake_request', 'parse_request', 'company_setup_request', 'inbox_recheck', 'invoice_collect'].includes(tool) ? r.request_id
    : tool === 'intake_status' && r.wake_due === true ? r.wake_request_id ?? r.request?.request_id : null;
  return typeof id === 'string' && UUID.test(id) ? id : null;
}

// WP-12: a tool that may have made a log line, a requirement or a report order; K3 decides whether the agent is woken
// (tfai_desk_wake: at once for an order or a requirement, else at most once in ten minutes). Reading tools: no.
const READS = /(^|_)(list|get|status|report|history|trace|preview|candidates|coverage|worklist|worksheets|instructions|delta|checklist|ontario|papers|documents)$/;
export const deskWakeOf = (tool, r) => !!r && r.ok === true && !READS.test(tool);

// One wake-up of one request. query: the tfai_backup login's (text, params) -> rows; fetchImpl: the egress-guarded
// fetch. Returns 'NOT_DUE' | 'SENT' | 'FAILED' | 'UNAVAILABLE'; never throws.
// requestId null: the wake-up for the orders that are no intake request (WP-12).
export async function sendWake(query, binding, requestId, fetchImpl) {
  const ask = (report) => (requestId === null ? query(DESK_STATEMENT, [JSON.stringify(binding), report])
    : query(WAKE_STATEMENT, [JSON.stringify(binding), requestId, report]));
  let w;
  try {
    w = (await ask(null))[0].r;
  } catch {
    return 'UNAVAILABLE';
  }
  if (!w || w.ok !== true || w.result?.due !== true) return 'NOT_DUE';
  const { url, body } = w.result;
  let outcome = 'FAILED';
  if (WEBAPP_RE.test(String(url))) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), WAKE_TIMEOUT_MS);
    try {
      const res = await fetchImpl(url, { method: 'POST', redirect: 'manual', signal: ctl.signal,
        headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
      if ((res.status >= 200 && res.status < 300) || res.status === 302) outcome = 'SENT';
    } catch { /* refused by the allowlist, unreachable or timed out */ }
    clearTimeout(timer);
  }
  try {
    await ask(outcome);
  } catch { /* the attempt stays PENDING; the next status call or the agent's own run goes on */ }
  return outcome;
}
