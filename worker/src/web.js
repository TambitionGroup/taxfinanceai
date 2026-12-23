// H-2 §13 web approval application under /app/ (D-06): Google sign-in (openid email) with single-use state,
// nonce and PKCE kept in PostgreSQL; a server-side session in PostgreSQL (8 h, revocable, ended by a new deployment
// epoch); cookie __Host-tfai_s (Secure, HttpOnly, SameSite=Strict), issued only after sign-in; POST only, with a
// same-origin check and a session-bound CSRF token; untrusted content HTML-escaped; CSP default-src 'self';
// no-store. Approval calls the same database tool (proposal_decide) with the exact version, lock and content hash,
// checked in PostgreSQL; the call is recorded with channel APP (§13, H-01 binding on every database action).
import { googleIdentity, googleRedirect } from './google.js';
import { escapeHtml, randomToken, sha256Hex, UUID_RE } from './util.js';
import { contentFromForm, recordsLocation, refusalText, settingsPage, settingsScript } from './settings_view.js';
import { backupStatusHtml, confirmedHtml, previewHtml, resetPage, resetRefusal, resetScript, signinAgain }
  from './reset_view.js';
import { inboxHtml, intakeRefusal } from './inbox_view.js';
import { CONFIRM_FRAME_SRC, attestInput, attestScript, confirmInput, confirmListHtml, confirmPageInput,
  confirmRecordHtml, confirmScript, exceptionsHtml, reviewRefusal, traceHtml, workpaperHtml, workpapersHtml } from './review_view.js';
import { valid as fieldValid, message as fieldMessage } from './field_check.js';
import { decisionInput, decisionRefusal, decisionsHtml } from './decision_view.js';
import { wakeRequestOf } from './intake.js';

const COOKIE = '__Host-tfai_s';
// REV-022 H2I-B06: the login state is bound to the browser that started sign-in. The value lives 10 minutes and
// is SameSite=Lax because Google's redirect back to /app/callback is a cross-site top-level navigation.
const LOGIN_COOKIE = '__Host-tfai_l';
const SESSION_SECONDS = 8 * 3600;
const HEADERS = {
  'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-frame-options': 'DENY',
  'content-security-policy': "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'",
  // D2-03: 'no-referrer' made browsers serialize the Origin of this application's own form POSTs as "null", so the
  // same-origin check below refused Sign out and every decision. 'same-origin' sends no referrer to any other site.
  'referrer-policy': 'same-origin', 'x-content-type-options': 'nosniff',
};

// WP-03 (FU-11 item 0, FU-3 item 2): the Confirmation page of one record frames Google Drive's preview of its Processed
// copy, shown by the user's own browser; no other page frames anything
const CONFIRM_CSP = `default-src 'self'; frame-src ${CONFIRM_FRAME_SRC}; frame-ancestors 'none'; form-action 'self'; `
  + "base-uri 'none'";

function html(title, body, status = 200, extra = {}) {
  return new Response(`<!doctype html><html><head><meta charset="utf-8"><title>${escapeHtml(title)}</title></head>`
    + `<body><h1>${escapeHtml(title)}</h1>${body}</body></html>`, { status, headers: { ...HEADERS, ...extra } });
}

function to(location, extra = {}) {
  return new Response(null, { status: 303, headers: { location, 'cache-control': 'no-store', ...extra } });
}

function cookieOf(request, name = COOKIE) {
  for (const part of (request.headers.get('cookie') ?? '').split(';')) {
    const [k, ...v] = part.trim().split('=');
    if (k === name) return v.join('=');
  }
  return '';
}
const clearLogin = `${LOGIN_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0`;

const csrfOf = (token) => sha256Hex(`csrf:${token}`);  // bound to the session token; only its hash is stored

// OPS-013 (FSD 1.0 FU-26): the status view shows where the Daily Log is, by its Drive path. The link to the Doc is the
// installation's configuration (Worker secret DAILY_LOG_URL), read at run time; the repository holds neither the link
// nor the Doc's identifier. The Worker never fetches the Doc: the link is for the signed-in user's browser.
export const DAILY_LOG_PATH = ['TaxFinanceAI', '00-Operations', 'TaxFinanceAI Daily Log'];
const DAILY_LOG_ORIGIN = 'https://docs.google.com';
export function dailyLogLink(value) {
  let u;
  try {
    u = new URL(String(value ?? ''));
  } catch {
    return null;
  }
  return u.origin === DAILY_LOG_ORIGIN && /^\/document\/d\/[A-Za-z0-9_-]{20,}(\/[A-Za-z0-9_/-]*)?$/.test(u.pathname)
    && !u.username && !u.password ? u.href : null;
}

export async function handleWeb(request, { db, env, fetchImpl, origin, wake }) {
  const url = new URL(request.url);
  const path = url.pathname;
  if (request.method === 'GET' && path === '/app/signin') {
    const state = randomToken(32);
    const browser = randomToken(32);
    const g = await googleRedirect(env, origin, state, '/app/callback');
    const r = await db.webLoginBegin(await sha256Hex(state), await sha256Hex(browser), g.nonce, g.verifier);
    if (!r.ok) return html('Unavailable', '<p>TaxFinanceAI is being updated. Try again later.</p>', 503);
    return to(g.url, { 'set-cookie': `${LOGIN_COOKIE}=${browser}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600` });
  }
  if (request.method === 'GET' && path === '/app/callback') {
    const state = url.searchParams.get('state') ?? '';
    const l = await db.webLoginTake(await sha256Hex(state), await sha256Hex(cookieOf(request, LOGIN_COOKIE)));
    if (!l.ok) {
      return html('Sign-in refused', '<p>The sign-in request is unknown, expired or from another browser. Start again.</p>',
        l.code === 'E-MAINTENANCE' ? 503 : 403, { 'set-cookie': clearLogin });
    }
    const id = await googleIdentity(env, origin, url.searchParams.get('code'),
      { verifier: l.verifier, nonce: l.nonce, path: '/app/callback' }, fetchImpl);
    if (id.error) return html('Sign-in refused', '<p>Google sign-in could not be verified.</p>', 403, { 'set-cookie': clearLogin });
    const token = randomToken(32);
    const s = await db.webSessionOpen(id.subjectSha256, await sha256Hex(token), await sha256Hex(await csrfOf(token)));
    if (!s.ok && s.code === 'E-SIGNIN-UNBOUND') {
      return html('Not linked yet', '<p>Give this identifier and your e-mail address to the Owner, then sign in again:</p>'
        + `<p><code>${escapeHtml(id.subject)}</code></p>`, 403, { 'set-cookie': clearLogin });
    }
    if (!s.ok) return html('Sign-in refused', `<p>${escapeHtml(s.code)}</p>`, 403, { 'set-cookie': clearLogin });
    // D2-02: this response ends a navigation that Google started (cross-site). A browser does not send a SameSite=Strict
    // cookie on a redirect in that chain, so a 303 to /app/ arrived without the new session and showed the sign-in page
    // again. A same-origin page that opens /app/ itself starts a new, same-site navigation that carries the cookie; the
    // session cookie stays SameSite=Strict.
    const h = new Headers(HEADERS);
    h.append('set-cookie', `${COOKIE}=${token}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${SESSION_SECONDS}`);
    h.append('set-cookie', clearLogin);
    return new Response('<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=/app/">'
      + '<title>Signed in</title></head><body><h1>Signed in</h1><p><a href="/app/">Continue to TaxFinanceAI approvals</a></p>'
      + '</body></html>', { status: 200, headers: h });
  }

  if (request.method === 'GET' && path === '/app/assets/settings.js') {
    // FU-11 item 0: the field rule check of the Settings view (the rule file and check code; no company data)
    return new Response(settingsScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  if (request.method === 'GET' && path === '/app/assets/reset.js') {
    // FU-11 item 0, S12: the field rule check of the reset, archive and deletion forms (no company data)
    return new Response(resetScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  if (request.method === 'GET' && path === '/app/assets/confirm.js') {
    // FU-11 item 0, S06: the field rule check of the Confirmation view's F-077 box (no company data)
    return new Response(confirmScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }
  if (request.method === 'GET' && path === '/app/assets/attest.js') {
    // FU-32, R1A2-REV-007: the field rule check of the Trace view's attestation reason, F-157 (no company data)
    return new Response(attestScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  const token = cookieOf(request);
  const session = token ? await db.webSessionGet(await sha256Hex(token)) : { ok: false };
  if (!session.ok) {
    if (request.method !== 'GET') return html('Signed out', '<p>Sign in again.</p>', 403);
    return html('TaxFinanceAI approvals', '<p><a href="/app/signin">Sign in with Google</a></p>');
  }
  const tokenSha = await sha256Hex(token);
  const call = (tool, input) => db.webCall(tokenSha, tool, input);  // identity from the session, re-checked per call
  // WP-02 (FU-2 step 1): an intake request, or a status view that finds one due, wakes the agent after the response
  const wakeAfter = (tool, r) => {
    const id = wakeRequestOf(tool, r);
    if (id && typeof wake === 'function') wake(id);
  };
  const csrf = await csrfOf(token);

  if (request.method === 'POST') {
    // same origin only (a cross-site form or fetch is refused before anything else), then the session's CSRF token
    const site = request.headers.get('sec-fetch-site');
    if (request.headers.get('origin') !== origin || (site && site !== 'same-origin')) {
      return html('Refused', '<p>Cross-site request refused.</p>', 403);
    }
    let form;
    try {
      form = await request.formData();
    } catch {
      return html('Refused', '<p>Malformed request.</p>', 400);
    }
    if (await sha256Hex(String(form.get('csrf') ?? '')) !== session.csrf_sha256) {
      return html('Refused', '<p>The form has expired. Reload the page.</p>', 403);
    }
    if (path === '/app/signout') {
      await db.webSessionClose(await sha256Hex(token));
      return to('/app/', { 'set-cookie': `${COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0` });
    }
    if (path === '/app/decide') {
      const decision = form.get('decision');
      if (!['APPROVE', 'REJECT'].includes(decision)) return html('Refused', '<p>Unknown decision.</p>', 400);
      const r = await call('proposal_decide', {
        company_id: String(form.get('company_id') ?? ''), proposal_id: String(form.get('proposal_id') ?? ''),
        lock_version: Number(form.get('lock_version')), version_no: Number(form.get('version_no')),
        content_sha256: String(form.get('content_sha256') ?? ''), decision });
      if (!r.ok) {
        return html('Not recorded', `<p>The decision was not recorded (${escapeHtml(r.code)}). The proposal may have `
          + 'changed; open it again.</p><p><a href="/app/">Back</a></p>', 409);
      }
      return html('Recorded', `<p>${escapeHtml(decision)} recorded: ${escapeHtml(r.status)}.</p><p><a href="/app/">Back</a></p>`);
    }
    const cid = String(form.get('company_id') ?? '');
    const back = `<p><a href="/app/c/${escapeHtml(cid)}/settings">Back to Settings</a></p>`;
    if (path === '/app/settings/submit') {
      // FU-4: the whole content as a new version from the version the page showed (E-SETTINGS-STALE otherwise)
      const st = await call('settings_get', { company_id: cid });
      if (!st.ok) return html('Not found', `<p>${escapeHtml(st.code)}</p>`, 404);
      const { content, unresolved } = contentFromForm(form, (st.pending ?? st.accepted)?.content);
      const r = await call('settings_submit', { company_id: cid, base_version_no: Number(form.get('base_version_no')),
        content, unresolved });
      if (!r.ok) return html('Not saved', `<p>The settings were not saved: ${escapeHtml(refusalText(r))}.</p>${back}`, 409);
      const v = r.settings;
      return html('Saved', `<p>Version ${escapeHtml(v.version_no)}: ${v.unchanged ? 'nothing changed'
        : v.state === 'ACCEPTED' ? 'saved; it is not material and applies now' : 'waits for your confirmation'}.</p>${back}`);
    }
    if (path === '/app/settings/confirm') {
      const r = await call('settings_confirm', { company_id: cid, version_no: Number(form.get('version_no')),
        content_sha256: String(form.get('content_sha256') ?? '') });
      if (!r.ok) {
        return html('Not confirmed', `<p>The version was not confirmed (${escapeHtml(refusalText(r))}). It may have `
          + `changed; open Settings again.</p>${back}`, 409);
      }
      return html('Confirmed', `<p>Version ${escapeHtml(r.version_no)} is now the company's settings.</p>${back}`);
    }
    if (path === '/app/settings/skill') {
      const r = await call('skill_activate', { company_id: cid, skill_version_id: String(form.get('skill_version_id') ?? ''),
        delta_sha256: String(form.get('delta_sha256') ?? '') });
      return r.ok ? html('Activated', `<p>The Skill version is active for this company.</p>${back}`)
        : html('Not activated', `<p>${escapeHtml(refusalText(r))}</p>${back}`, 409);
    }
    if (path === '/app/settings/report') {
      const r = await call('workpaper_template_activate', { company_id: cid, template_id: String(form.get('template_id') ?? ''),
        template_sha256: String(form.get('template_sha256') ?? '') });
      return r.ok ? html('Chosen', `<p>The report is chosen for this company.</p>${back}`)
        : html('Not chosen', `<p>${escapeHtml(refusalText(r))}</p>${back}`, 409);
    }
    // S12 (FU-33 (b), (c)): each step is the K3 tool of the web channel, which decides; the page only forwards
    const rback = `<p><a href="/app/c/${escapeHtml(cid)}/reset">Back</a></p>`;
    const rid = String(form.get('request_id') ?? '');
    if (path === '/app/reset/request') {
      const r = await call('reset_request', { company_id: cid, action: String(form.get('action') ?? ''),
        scope: String(form.get('scope') ?? '') });
      if (!r.ok) {
        return html('Not started', `<p>The request was not started: ${escapeHtml(resetRefusal(r))}</p>${signinAgain(r)}`
          + rback, 409);
      }
      return html('Request started', '<p>The company takes no changes until the request ends. The next nightly backup '
        + `records its snapshot.</p>${rback}`);
    }
    if (path === '/app/reset/preview') {
      const r = await call('reset_preview', { company_id: cid, request_id: rid });
      if (!r.ok) return html('No preview', `<p>${escapeHtml(resetRefusal(r))}</p>${signinAgain(r)}${rback}`, 409);
      return html('What will be cleared', previewHtml(cid, csrf, rid, r)
        + '<script type="module" src="/app/assets/reset.js"></script>');
    }
    if (path === '/app/reset/confirm') {
      const r = await call('reset_confirm', { company_id: cid, request_id: rid, set_id: String(form.get('set_id') ?? ''),
        preview_sha256: String(form.get('preview_sha256') ?? ''), typed_name: String(form.get('typed_name') ?? ''),
        confirm: form.get('confirm') === 'true' });
      if (!r.ok) {
        const stopped = r.code === 'E-RESET-STALE-BACKUP' ? ' The company\'s data changed after the backup: the request '
          + 'is stopped and nothing was cleared. Start a new request.' : '';
        return html('Not confirmed', `<p>The confirmation was refused: ${escapeHtml(resetRefusal(r))}.${stopped}</p>`
          + `${signinAgain(r)}${rback}`, 409);
      }
      return html('Confirmed', confirmedHtml(cid, r));
    }
    if (path === '/app/reset/cancel') {
      const r = await call('reset_cancel', { company_id: cid, request_id: rid });
      if (!r.ok) return html('Not cancelled', `<p>${escapeHtml(resetRefusal(r))}</p>${rback}`, 409);
      return html('Cancelled', `<p>The request is cancelled; the company takes changes again.</p>${rback}`);
    }
    // WP-02 (FU-1 step 3, FU-2): the Inbox view's buttons; each is the K3 tool of the web channel, which decides
    const iback = `<p><a href="/app/c/${escapeHtml(cid)}/inbox">Back to the Inbox</a></p>`;
    if (path === '/app/intake/request') {
      const r = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
      if (!r.ok) return html('Not requested', `<p>Intake was not requested: ${escapeHtml(intakeRefusal(r))}.</p>${iback}`, 409);
      wakeAfter('intake_request', r);
      return html('Intake requested', `<p>${r.coalesced ? 'An intake request for the Inbox is already open; it goes on.'
        : 'The automation agent registers the Inbox files; this page shows the progress.'}</p>${iback}`);
    }
    if (path === '/app/intake/cancel') {
      const r = await call('intake_cancel', { company_id: cid, request_id: rid });
      if (!r.ok) return html('Not cancelled', `<p>${escapeHtml(intakeRefusal(r))}</p>${iback}`, 409);
      return html('Cancelled', `<p>The request is cancelled; files already registered stay registered.</p>${iback}`);
    }
    if (path === '/app/intake/bind') {
      const r = await call('agent_bind', { company_id: cid });
      if (!r.ok) return html('Not bound', `<p>${escapeHtml(intakeRefusal(r))}</p>${iback}`, 409);
      return html('Bound', `<p>The automation agent is bound to this company.</p>${iback}`);
    }
    // WP-03 (FU-3 item 2, INT-015, F-077): the Confirmation view's decision on one value, bound to the value hash shown
    // or, REL-R1-USE-005, on all the values one document page showed
    if (path === '/app/extraction/confirm' || path === '/app/extraction/confirm-page') {
      const whole = path === '/app/extraction/confirm-page';
      const cback = `<p><a href="/app/c/${escapeHtml(cid)}/confirm/${escapeHtml(String(form.get('record_id') ?? ''))}">`
        + 'Back to the record</a></p>';
      const c = whole ? confirmPageInput(form, fieldValid) : confirmInput(form, fieldValid);
      if (c.refused) {
        return html('Not recorded', `<p>${escapeHtml(c.refused === 'F-077' ? fieldMessage('F-077') : c.refused)}</p>${cback}`,
          400);
      }
      const r = await call('extraction_confirm', { company_id: cid, ...c.input });
      if (!r.ok) return html('Not recorded', `<p>The decision was not recorded: ${escapeHtml(reviewRefusal(r))}.</p>${cback}`, 409);
      if (whole) {
        return html('Recorded', `<p>${escapeHtml(c.input.decisions.length)} values are confirmed and may be used.</p>${cback}`);
      }
      const d = c.input.decisions[0].decision;
      return html('Recorded', `<p>${d === 'CONFIRM' ? 'The value is confirmed and may be used.'
        : 'The value is rejected; ask your AI assistant to read the document again.'}</p>${cback}`);
    }
    // R1B-REV-012: the Decisions view's buttons; each is the K3 tool of the web channel, which decides
    if (path === '/app/decision/confirm' || path === '/app/decision/decline') {
      const dback = `<p><a href="/app/c/${escapeHtml(cid)}/decisions">Back to Decisions</a></p>`;
      const d = decisionInput(form);
      if (d.refused) return html('Not recorded', `<p>${escapeHtml(d.refused)}</p>${dback}`, 400);
      if (path === '/app/decision/confirm') {
        const r = await call('decision_confirm', { company_id: cid, decision_id: d.id, decision_sha256: d.sha });
        if (!r.ok) return html('Not confirmed', `<p>The decision was not confirmed: ${escapeHtml(decisionRefusal(r))}.</p>${dback}`, 409);
        return html('Confirmed', `<p>The decision is confirmed and done.</p>${dback}`);
      }
      const r = await call('decision_decline', { company_id: cid, decision_id: d.id, ...(d.reason ? { reason: d.reason } : {}) });
      if (!r.ok) return html('Not declined', `<p>${escapeHtml(decisionRefusal(r))}</p>${dback}`, 409);
      return html('Declined', `<p>The decision is declined; nothing was done.</p>${dback}`);
    }
    // FU-32, R1A2-REV-007: the user's attestation of an entered figure, bound to the trace, value and currency shown
    if (path === '/app/trace/attest') {
      const tback = `<p><a href="/app/c/${escapeHtml(cid)}/trace/${escapeHtml(String(form.get('line_id') ?? ''))}">`
        + 'Back to the trace</a></p>';
      const a = attestInput(form, fieldValid);
      if (a.refused) {
        return html('Not attested', `<p>${escapeHtml(a.refused === 'F-157' ? fieldMessage('F-157') : a.refused)}</p>${tback}`,
          400);
      }
      const r = await call('figure_attest', { company_id: cid, ...a.input });
      if (!r.ok) return html('Not attested', `<p>The figure was not attested: ${escapeHtml(reviewRefusal(r))}.</p>${tback}`, 409);
      return html('Attested', `<p>The entered figure is attested; the workpaper can be exported with it.</p>${tback}`);
    }
    return html('Not found', '', 404);
  }

  if (request.method === 'GET' && path === '/app/status') {
    const link = dailyLogLink(env.DAILY_LOG_URL);
    const where = DAILY_LOG_PATH.map(escapeHtml).join(' &rsaquo; ');
    // NFR-017: each company's books-and-records location from its accepted settings
    let records = '';
    const cos = await call('company_list', {});
    for (const c of (cos.ok ? cos.companies : [])) {
      const st = await call('settings_get', { company_id: c.company_id });
      const loc = recordsLocation(st.ok ? st.accepted?.content : null);
      records += `<h3>${escapeHtml(c.legal_name)}</h3><ul>${loc.items.map(([k, v]) => `<li>${escapeHtml(k)}: `
        + `${escapeHtml(v)}</li>`).join('')}</ul>${loc.required ? '<p><strong>CRA records arrangement required.</strong></p>'
        : loc.arrangement ? `<p>CRA records arrangement: ${escapeHtml(loc.arrangement)}</p>` : ''}`;
    }
    return html('TaxFinanceAI status', `<h2>Daily Log</h2><p>Google Drive &rsaquo; ${where}</p>`
      + (link ? `<p><a href="${escapeHtml(link)}" rel="noopener noreferrer">Open the Daily Log</a></p>`
        : '<p>The link to the Daily Log is not configured for this installation (Worker secret DAILY_LOG_URL).</p>')
      + '<p>Each work session reads the Daily Log at its start and appends a dated entry at its end.</p>'
      + `<h2>Books and records location</h2>${records || '<p>No company.</p>'}`
      + backupStatusHtml(await call('backup_status', {}))
      + '<p><a href="/app/">Back</a></p>');
  }
  if (request.method === 'GET' && (path === '/app/' || path === '/app')) {
    // FU-33 (c): an archived company is hidden from the list unless shown (company_list include_archived)
    const archived = url.searchParams.get('archived') === '1';
    const cos = await call('company_list', archived ? { include_archived: true } : {});
    if (!cos.ok) return html('Unavailable', `<p>${escapeHtml(cos.code)}</p>`, 503);
    let body = '';
    for (const c of cos.companies.filter((x) => x.role === 'OWNER')) {
      const links = `<p><a href="/app/c/${escapeHtml(c.company_id)}/settings">Settings</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/inbox">Inbox</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/exceptions">Worklist and exceptions</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/confirm">Confirmation</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/decisions">Decisions</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/workpapers">Workpapers and trace</a> · `
        + `<a href="/app/c/${escapeHtml(c.company_id)}/reset">Reset, archive or delete</a></p>`;
      if (c.archived) {
        body += `<h2>${escapeHtml(c.legal_name)} (archived, read-only)</h2>${links}`;
        continue;
      }
      const ps = await call('proposal_list', { company_id: c.company_id, status: 'PENDING_APPROVAL' });
      const items = (ps.ok ? ps.proposals : []).map((p) => `<li><a href="/app/p/${escapeHtml(c.company_id)}/`
        + `${escapeHtml(p.proposal_id)}">${escapeHtml(p.kind)} ${escapeHtml(p.content?.memo ?? '')}</a></li>`).join('');
      body += `<h2>${escapeHtml(c.legal_name)}</h2>${links}`
        + `${items ? `<ul>${items}</ul>` : '<p>Nothing waits for approval.</p>'}`;
    }
    return html('TaxFinanceAI approvals', `${body || '<p>No company where you are the Owner.</p>'}`
      + (archived ? '<p><a href="/app/">Hide archived companies</a></p>'
        : '<p><a href="/app/?archived=1">Show archived companies</a></p>')
      + '<p><a href="/app/status">Status</a></p>'
      + `<form method="post" action="/app/signout"><input type="hidden" name="csrf" value="${escapeHtml(csrf)}">`
      + '<button>Sign out</button></form>');
  }
  const sm = path.match(/^\/app\/c\/([^/]+)\/settings$/);
  if (request.method === 'GET' && sm && UUID_RE.test(sm[1])) {
    const cos = await call('company_list', {});
    const co = (cos.ok ? cos.companies : []).find((x) => x.company_id === sm[1]);
    if (!co) return html('Not found', '<p>E-NOT-FOUND</p>', 404);
    const page = await settingsPage(call, sm[1], csrf, co.legal_name);
    return html('Company settings', page.body, page.status);
  }
  const rm = path.match(/^\/app\/c\/([^/]+)\/reset$/);
  if (request.method === 'GET' && rm && UUID_RE.test(rm[1])) {
    const cos = await call('company_list', { include_archived: true });
    const co = (cos.ok ? cos.companies : []).find((x) => x.company_id === rm[1] && x.role === 'OWNER');
    if (!co) return html('Not found', '<p>E-NOT-FOUND</p>', 404);
    const page = await resetPage(call, rm[1], csrf, co);
    return html('Reset, archive or delete', page.body, page.status);
  }
  const im = path.match(/^\/app\/c\/([^/]+)\/inbox$/);
  if (request.method === 'GET' && im && UUID_RE.test(im[1])) {
    const cos = await call('company_list', {});
    const co = (cos.ok ? cos.companies : []).find((x) => x.company_id === im[1] && x.role === 'OWNER');
    if (!co) return html('Not found', '<p>E-NOT-FOUND</p>', 404);
    const st = await call('intake_status', { company_id: im[1] });
    wakeAfter('intake_status', st);
    const page = inboxHtml(st, csrf, im[1], co.legal_name);
    return html('Inbox', page.body, page.status);
  }
  // WP-03 (FU-11 item 0): Confirmation, Worklist and exceptions, Trace; the company must be one where the user is Owner
  const viewMatch = { confirm: path.match(/^\/app\/c\/([^/]+)\/confirm$/),
    record: path.match(/^\/app\/c\/([^/]+)\/confirm\/([^/]+)$/), exceptions: path.match(/^\/app\/c\/([^/]+)\/exceptions$/),
    workpapers: path.match(/^\/app\/c\/([^/]+)\/workpapers$/), wp: path.match(/^\/app\/c\/([^/]+)\/wp\/([^/]+)$/),
    trace: path.match(/^\/app\/c\/([^/]+)\/trace\/([^/]+)$/),
    decisions: path.match(/^\/app\/c\/([^/]+)\/decisions$/) };
  const hit = request.method === 'GET' ? Object.entries(viewMatch).find(([, x]) => x) : undefined;
  if (hit && UUID_RE.test(hit[1][1])) {
    const [view, [, cid, id]] = hit;
    if (id !== undefined && !UUID_RE.test(id)) return html('Not found', '', 404);
    const cos = await call('company_list', {});
    const co = (cos.ok ? cos.companies : []).find((x) => x.company_id === cid && x.role === 'OWNER');
    if (!co) return html('Not found', '<p>E-NOT-FOUND</p>', 404);
    if (view === 'confirm') {
      const page = confirmListHtml(await call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' }), cid,
        co.legal_name);
      return html('Confirmation', page.body, page.status);
    }
    if (view === 'record') {
      const page = confirmRecordHtml(await call('extraction_get', { company_id: cid, record_id: id }), csrf, cid,
        co.legal_name);
      return html('Confirmation', page.body, page.status, page.status === 200 ? { 'content-security-policy': CONFIRM_CSP } : {});
    }
    if (view === 'exceptions') {
      const open = await call('exception_list', { company_id: cid, status: 'OPEN' });
      const disp = await call('exception_list', { company_id: cid, status: 'DISPOSITIONED' });
      const conf = await call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' });
      const page = exceptionsHtml(open, disp, conf, cid, co.legal_name);
      return html('Worklist and exceptions', page.body, page.status);
    }
    if (view === 'decisions') {
      const page = decisionsHtml(await call('decision_list', { company_id: cid }), cid, co.legal_name, csrf);
      return html('Decisions', page.body, page.status);
    }
    if (view === 'workpapers') {
      const page = workpapersHtml(await call('workpaper_list', { company_id: cid }), cid, co.legal_name);
      return html('Workpapers and trace', page.body, page.status);
    }
    if (view === 'wp') {
      const page = workpaperHtml(await call('workpaper_get', { company_id: cid, workpaper_id: id }), cid);
      return html('Workpaper', page.body, page.status);
    }
    const page = traceHtml(await call('figure_trace', { company_id: cid, line_id: id }), cid, csrf);
    return html('Trace', page.body, page.status);
  }
  const m = path.match(/^\/app\/p\/([^/]+)\/([^/]+)$/);
  if (request.method === 'GET' && m && UUID_RE.test(m[1]) && UUID_RE.test(m[2])) {
    const p = await call('proposal_get', { company_id: m[1], proposal_id: m[2] });
    if (!p.ok) return html('Not found', `<p>${escapeHtml(p.code)}</p>`, 404);
    // amounts are shown in minor units exactly as stored; the approval binds the content hash shown below
    const lines = (p.content?.lines ?? []).map((l) => `<tr><td>${escapeHtml(l.account)}</td><td>${escapeHtml(l.side)}</td>`
      + `<td>${escapeHtml(l.amount_minor)}</td><td>${escapeHtml(l.currency)}</td><td>${escapeHtml(l.tax_code)}</td></tr>`).join('');
    const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;
    return html(`${p.kind} proposal`, `<p>Status: ${escapeHtml(p.status)}</p><p>Memo: ${escapeHtml(p.content?.memo ?? '')}</p>`
      + `<p>Date: ${escapeHtml(p.content?.entry_date ?? '')}</p>`
      + `<table><tr><th>Account</th><th>Side</th><th>Amount (minor units)</th><th>Currency</th><th>Tax code</th></tr>${lines}</table>`
      + `<p>Version ${escapeHtml(p.version_no)}, content SHA-256 <code>${escapeHtml(p.content_sha256)}</code></p>`
      + `<form method="post" action="/app/decide">${hidden('csrf', csrf)}${hidden('company_id', m[1])}`
      + `${hidden('proposal_id', m[2])}${hidden('lock_version', p.lock_version)}${hidden('version_no', p.version_no)}`
      + `${hidden('content_sha256', p.content_sha256)}<button name="decision" value="APPROVE">Approve this version</button> `
      + '<button name="decision" value="REJECT">Reject</button></form><p><a href="/app/">Back</a></p>');
  }
  return html('Not found', '', 404);
}
