// H-2 §13 web approval application under /app/ (D-06): Google sign-in (openid email) with single-use state,
// nonce and PKCE kept in PostgreSQL; a server-side session in PostgreSQL (8 h, revocable, ended by a new deployment
// epoch); cookie __Host-tfai_s (Secure, HttpOnly, SameSite=Strict), issued only after sign-in; POST only, with a
// same-origin check and a session-bound CSRF token; untrusted content HTML-escaped; CSP default-src 'self';
// no-store. Approval calls the same database tool (proposal_decide) with the exact version, lock and content hash,
// checked in PostgreSQL; the call is recorded with channel APP (§13, H-01 binding on every database action).
import { googleIdentity, googleRedirect } from './google.js';
import { escapeHtml, randomToken, sha256Hex, UUID_RE } from './util.js';
import { LOOKS, frame, icon, lookAsset, money, notice, words } from './look.js';
import { heroHtml, homeHtml, homeScript, matters, yearOf } from './home_view.js';
import { areasHtml } from './areas_view.js';
import { CHIPS, answer } from './ask.js';
import { LANGS, formsScript, langOf, localize } from './lang.js';
import { recordsLocation, refusalText, settingsPage, settingsScript, submitSettings } from './settings_view.js';
import { backupStatusHtml, confirmedHtml, previewHtml, resetPage, resetRefusal, resetScript, signinAgain }
  from './reset_view.js';
import { inboxHtml, intakeRefusal } from './inbox_view.js';
import { CONFIRM_FRAME_SRC, attestInput, attestScript, confirmInput, confirmListHtml, confirmPageInput,
  confirmRecordHtml, confirmScript, exceptionsHtml, reviewRefusal, traceHtml, workpaperHtml, workpapersHtml } from './review_view.js';
import { valid as fieldValid, message as fieldMessage } from './field_check.js';
import { costsHtml, costsPost, costsQuery } from './costs_view.js';
import { gstHtml, gstPost, gstQuery } from './gst_view.js';
import { registerPost, registerQuery, registersHtml } from './register_view.js';
import { cpaHtml, cpaPost, cpaQuery } from './cpa_view.js';
import { tasksHtml, tasksPost, tasksRead } from './task_view.js';
import { calendarHtml, calendarPost } from './calendar_view.js';
import { invoicePost, invoiceQuery, invoicesHtml } from './invoice_view.js';
import { payrollHtml, payrollPost, periodHtml } from './payroll_view.js';
import { decisionInput, decisionRefusal, decisionsHtml } from './decision_view.js';
import { wakeRequestOf } from './intake.js';

const COOKIE = '__Host-tfai_s';
// REV-022 H2I-B06: the login state is bound to the browser that started sign-in. The value lives 10 minutes and
// is SameSite=Lax because Google's redirect back to /app/callback is a cross-site top-level navigation.
const LOGIN_COOKIE = '__Host-tfai_l';
const SESSION_SECONDS = 8 * 3600;
// OD-083: the look the user picked, 1, 2 or 3, kept in this browser for a year; no company data and no identity
const LOOK_COOKIE = '__Host-tfai_v';
// OD-072, OD-110: the language the user picked, en or zh, kept the same way
const LANG_COOKIE = '__Host-tfai_g';
const choiceCookie = (name, v) => ({ 'set-cookie': `${name}=${v}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=31536000` });
// the page a change of look or language comes back to: a page of this application, else Home
const BACK = /^\/app\/([a-z0-9/-]*(\?[a-z]+=[a-z0-9-]+)?|\?company=[0-9a-f-]{36}&(on=[a-z]+|end=[0-9-]{10}))$/i;
const backOf = (url) => (BACK.test(url.searchParams.get('back') ?? '') ? url.searchParams.get('back') : '/app/');
const HEADERS = {
  'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-frame-options': 'DENY',
  'content-security-policy': "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'",
  // D2-03: 'no-referrer' made browsers serialize the Origin of this application's own form POSTs as "null", so the
  // same-origin check below refused Sign out and every decision. 'same-origin' sends no referrer to any other site.
  'referrer-policy': 'same-origin', 'x-content-type-options': 'nosniff',
};

// WP-03 (FU-11 item 0, FU-3 item 2): the Confirmation page of one record, and Home while a reading waits (FU-80), frame
// Google Drive's preview of the Processed copy, shown by the user's own browser; no other page frames anything
const CONFIRM_CSP = `default-src 'self'; frame-src ${CONFIRM_FRAME_SRC}; frame-ancestors 'none'; form-action 'self'; `
  + "base-uri 'none'";

function page(title, body, status, extra, ctx) {
  return new Response(localize(frame(title, body, ctx), ctx.lang), { status, headers: { ...HEADERS, ...extra } });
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
// the language of the pages of this request (also for the sign-in pages of app.js)
export const pageLang = (request) => langOf(cookieOf(request, LANG_COOKIE), request.headers.get('accept-language'));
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

// What waits for the user in one company, for the menu and the Home page
async function waiting(call, cid) {
  const [conf, exc, dec] = await Promise.all([call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' }),
    call('exception_list', { company_id: cid, status: 'OPEN' }), call('decision_list', { company_id: cid })]);
  return { confirm: conf.records?.length ?? 0, exceptions: exc.exceptions?.length ?? 0, decisions: dec.decisions?.length ?? 0, conf, exc, dec };
}

const YEAR_NAMES = { AR_AGING: 'Accounts receivable aging', AP_AGING: 'Accounts payable aging',
  TRIAL_BALANCE: 'Trial balance', GL_DETAIL: 'General ledger detail', CHART_OF_ACCOUNTS: 'Chart of accounts' };

// Without a choice Home shows the company whose settings were accepted most often, so a trial company stays below (UL-041)
async function firstCompany(call, live) {
  if (live.length < 2) return live[0];
  const v = await Promise.all(live.map(async (c) => (await call('settings_get', { company_id: c.company_id })).accepted?.version_no ?? 0));
  return live[v.indexOf(Math.max(...v))];
}

// The Home page of one company (UL-031, OD-110): what the tools answer, the matters in their order, the one asked for
// (on) or the first, and the answer to a question ({ key, text })
async function companyHome(call, c, csrf, { on, end, ask, foot }) {
  const company_id = c.company_id;
  const [n, st, ps, intake, wl, pay] = await Promise.all([waiting(call, company_id), call('settings_get', { company_id }),
    call('proposal_list', { company_id, status: 'PENDING_APPROVAL' }), call('intake_status', { company_id }), call('worklist', { company_id }),
    call('payroll_status', { company_id })]);
  if (!wl.ok) return { n, body: notice(`The overview is not available (${wl.code}).`, 'bad') + foot };
  const o = wl.overview;
  // a row with a name of its own shows data; the others show a word of the page
  const years = o.years.map((y) => ({ ...y, rows: y.rows.map((r) => ({ name: r.name ?? YEAR_NAMES[r.kind] ?? words(r.kind), data: !!r.name,
    months: r.slots.map((s) => ({ month: s.end.slice(0, 7), state: s.state })) })) }));
  const d = { st, n, docs: o.documents, years, accounts: o.accounts, intake, night_backup: o.night_backup, proposals: ps.proposals ?? [],
    // the remittances to the CRA are among the deadlines already
    deadlines: o.deadlines ?? [], invoices: o.invoices ?? [], payroll: (pay.open ?? []).filter((x) => !x.code.startsWith('REMITTANCE')) };
  const list = matters(d);
  const current = list.find((m) => m.key === on) ?? list[0];
  const x = { exceptions: n.exc, decision: n.dec };
  // OD-115: the six areas show one fiscal year, the one asked for, else the year at the top of the page
  const year = years.find((y) => y.end === end) ?? yearOf(d);
  const [costs, tax, outputs] = year ? await Promise.all([call('cost_list', { company_id, fiscal_year: Number(year.end.slice(0, 4)), period_end: year.end }),
    call('tax_worksheets', { company_id, fiscal_year: Number(year.end.slice(0, 4)), period_end: year.end }), call('output_list', { company_id, fiscal_year: Number(year.end.slice(0, 4)) })]) : [];
  x.areas = areasHtml({ c, d, year, costs, tax, outputs, pay, csrf });
  if (current?.key === 'readings') x.record = await call('extraction_get', { company_id, record_id: n.conf.records[0].record_id });
  if (current?.key === 'proposals') {
    const [first, ...more] = d.proposals;
    const p = await call('proposal_get', { company_id, proposal_id: first.proposal_id });
    x.proposalBody = (p.ok ? `<h3>${escapeHtml(words(p.kind))} proposal</h3>${proposalHtml(p, csrf, company_id, first.proposal_id).body}` : '')
      + (more.length ? `<h3>The others</h3><ul>${more.map((q) => `<li><a href="/app/p/${escapeHtml(company_id)}/${escapeHtml(q.proposal_id)}">${escapeHtml(words(q.kind))}</a> `
        + `<span translate="no">${escapeHtml(q.content?.memo ?? '')}</span></li>`).join('')}</ul>` : '');
  }
  const free = ask?.key === 'free';
  const q = { chips: CHIPS, ...(ask ? { free, asked: free ? ask.text : CHIPS.find(([k]) => k === ask.key)[1], answer: answer(ask.key, ask.text, { c, d, list, x }) } : {}) };
  return { n, hero: heroHtml(c, d, list, current), body: homeHtml({ c, d, list, current, x, csrf, q, foot }),
    headers: x.record?.ok ? { 'content-security-policy': CONFIRM_CSP } : {} };
}

// One proposal: the approval binds the content hash shown under the technical details
function proposalHtml(p, csrf, cid, pid) {
  const lines = (p.content?.lines ?? []).map((l) => `<tr><td translate="no">${escapeHtml(l.account)}</td><td>${escapeHtml(words(l.side))}</td>`
    + `<td class="num">${escapeHtml(money(l.amount_minor, l.currency))}</td><td>${escapeHtml(l.tax_code)}</td></tr>`).join('');
  const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;
  return { status: 200, body: `<dl><dt>Status</dt><dd>${escapeHtml(words(p.status))}</dd><dt>Memo</dt><dd translate="no">${escapeHtml(p.content?.memo ?? '')}</dd>`
    + `<dt>Date</dt><dd>${escapeHtml(p.content?.entry_date ?? '')}</dd><dt>Version</dt><dd>${escapeHtml(p.version_no)}</dd></dl>`
    + `<table><tr><th>Account</th><th>Side</th><th class="num">Amount</th><th>Tax code</th></tr>${lines}</table>`
    + `<form method="post" action="/app/decide" class="row">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
    + `${hidden('proposal_id', pid)}${hidden('lock_version', p.lock_version)}${hidden('version_no', p.version_no)}`
    + `${hidden('content_sha256', p.content_sha256)}<button name="decision" value="APPROVE">${icon('yes')}Approve this version</button> `
    + `<button class="quiet" name="decision" value="REJECT">${icon('no')}Reject</button></form>`
    + `<p>Approval posts nothing; you enter it in the ledger yourself.</p><details><summary>Technical details</summary><p>Content SHA-256 <code>${escapeHtml(p.content_sha256)}</code></p></details>` };
}

export async function handleWeb(request, { db, env, fetchImpl, origin, wake, seal, sync }) {
  let ctx = {};  // the signed-in user's page frame: the menu, the company shown and what waits in it
  const look = cookieOf(request, LOOK_COOKIE);
  const lang = pageLang(request);
  let here = '/app/';  // the page a change of the look comes back to
  const html = (title, body, status = 200, extra = {}) => page(title, body, status, extra, { ...ctx, look, lang, here });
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
    return new Response(localize(frame('Signed in', '<p><a href="/app/">Continue to TaxFinanceAI</a></p>', { look, lang }), lang)
      .replace('</title>', '</title><meta http-equiv="refresh" content="0;url=/app/">'), { status: 200, headers: h });
  }

  if (request.method === 'GET') {
    // OD-078, OD-081: the style sheet, typefaces and background engraving of every page (no company data)
    const asset = lookAsset(path);
    if (asset) return asset;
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

  if (request.method === 'GET' && (path === '/app/assets/home.js' || path === '/app/assets/zh.js')) {
    // OD-110: the Home page's copy button, and the Chinese texts of the form messages (no company data)
    return new Response(path === '/app/assets/home.js' ? homeScript() : formsScript(), { status: 200, headers: {
      'content-type': 'text/javascript; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  // same origin only: a cross-site form or fetch is refused before anything else
  const site = request.headers.get('sec-fetch-site');
  const crossSite = request.headers.get('origin') !== origin || (site && site !== 'same-origin');
  if (request.method === 'POST' && path === '/app/language') {
    // the language of the pages, for a visitor who is not signed in too: it needs no session and touches no record
    if (crossSite) return html('Refused', '<p>Cross-site request refused.</p>', 403);
    const v = String((await request.formData().catch(() => null))?.get('lang') ?? '');
    return to(backOf(url), Object.hasOwn(LANGS, v) ? choiceCookie(LANG_COOKIE, v) : {});
  }

  const token = cookieOf(request);
  const session = token ? await db.webSessionGet(await sha256Hex(token)) : { ok: false };
  if (!session.ok) {
    if (request.method !== 'GET') return html('Signed out', '<p>Sign in again.</p>', 403);
    return html('TaxFinanceAI', '<p>Your companies, their documents and what waits for you.</p>'
      + `<p><a class="button" href="/app/signin">${icon('signout')}Sign in with Google</a></p>`);
  }
  const tokenSha = await sha256Hex(token);
  const call = (tool, input) => db.webCall(tokenSha, tool, input);  // identity from the session, re-checked per call
  // WP-02 (FU-2 step 1): an intake request, or a status view that finds one due, wakes the agent after the response
  const wakeAfter = (tool, r) => {
    const id = wakeRequestOf(tool, r);
    if (id && typeof wake === 'function') wake(id);
  };
  const csrf = await csrfOf(token);
  ctx = { csrf };

  // One page of the application. After a decision or a refusal the same page comes back with a line on top, so that
  // nobody has to find the way back (UL-035): note = { text, kind: ok | bad, status, entry }
  const show = async (path, note = {}, url = new URL(origin)) => {
    const status = note.status ?? 200;
    here = path + url.search;
    const top = notice(note.text, note.kind ?? 'ok') + (note.next ? `<p><a class="button quiet" href="/app/?company=${note.next}">${icon('home')}What waits next</a></p>` : '');
    const owned = async (cid, view, archived = false) => {
      const cos = await call('company_list', archived ? { include_archived: true } : {});
      const co = (cos.ok ? cos.companies : []).find((x) => x.company_id === cid && x.role === 'OWNER');
      if (!co) return null;
      ctx = { csrf, view, company: { id: cid, name: co.legal_name, archived: !!co.archived }, counts: await waiting(call, cid) };
      return co;
    };
    const missing = () => html('Not found', '<p>This page or record is not in your companies (E-NOT-FOUND).</p>'
      + `<p><a class="button" href="/app/">${icon('home')}Home</a></p>`, 404);
    const viewed = (title, r) => html(title, top + r.body, note.status ?? r.status, r.headers ?? {});
    if (path === '/app/status') {
      ctx = { csrf, view: 'status' };
      const link = dailyLogLink(env.DAILY_LOG_URL);
      const where = DAILY_LOG_PATH.map(escapeHtml).join(' &rsaquo; ');
      // NFR-017: each company's books-and-records location from its accepted settings
      let records = '';
      const cos = await call('company_list', {});
      for (const c of (cos.ok ? cos.companies : [])) {
        const st = await call('settings_get', { company_id: c.company_id });
        const loc = recordsLocation(st.ok ? st.accepted?.content : null);
        records += `<h3 translate="no">${escapeHtml(c.legal_name)}</h3><dl>${loc.items.map(([k, v]) => `<dt>${escapeHtml(k.replace('Records location: ', ''))}</dt>`
          + `<dd>${escapeHtml(words(v))}</dd>`).join('')}</dl>${loc.required ? '<p><strong>CRA records arrangement required.</strong></p>'
          : loc.arrangement ? `<p>CRA records arrangement: ${escapeHtml(loc.arrangement)}</p>` : ''}`;
      }
      return html('Status', `${top}<h2>Daily Log</h2><p>Google Drive &rsaquo; ${where}</p>`
        + (link ? `<p><a href="${escapeHtml(link)}" rel="noopener noreferrer">Open the Daily Log</a></p>`
          : '<p>The link to the Daily Log is not configured for this installation (Worker secret DAILY_LOG_URL).</p>')
        + '<p>Each work session reads the Daily Log at its start and appends a dated entry at its end.</p>'
        + backupStatusHtml(await call('backup_status', {}))
        + `<h2>Books and records location</h2>${records || '<p>No company.</p>'}`, status);
    }
    if (path === '/app/' || path === '/app') {
      ctx = { csrf, view: 'home' };
      // FU-33 (c): an archived company is hidden from the list unless shown (company_list include_archived)
      const archived = url.searchParams.get('archived') === '1';
      const cos = await call('company_list', archived ? { include_archived: true } : {});
      if (!cos.ok) return html('Unavailable', `<p>${escapeHtml(cos.code)}</p>`, 503);
      const mine = cos.companies.filter((x) => x.role === 'OWNER');
      const live = mine.filter((c) => !c.archived);
      // the company asked for, else the one last worked on; the others are one line each
      const c = live.find((x) => x.company_id === url.searchParams.get('company')) ?? await firstCompany(call, live);
      const others = mine.filter((x) => x !== c).map((x) => `<li>${x.archived
        ? `<span translate="no">${escapeHtml(x.legal_name)}</span> (archived, read-only) <a href="/app/c/${escapeHtml(x.company_id)}/reset">Reset, archive or delete</a>`
        : `<a href="/app/?company=${escapeHtml(x.company_id)}" translate="no">${escapeHtml(x.legal_name)}</a>`}</li>`).join('');
      const foot = `<section>${others ? `<h2>Other companies</h2><ul>${others}</ul>` : ''}<p>${archived
        ? '<a href="/app/">Hide archived companies</a>' : '<a href="/app/?archived=1">Show archived companies</a>'}</p></section>`;
      if (!c) return html('Home', `${top}<p>No company yet. Ask your AI assistant to create one; you then complete its settings here.</p>${foot}`, status);
      const home = await companyHome(call, c, csrf, { on: url.searchParams.get('on'), end: url.searchParams.get('end'), ask: note.ask, foot });
      ctx = { ...ctx, company: { id: c.company_id, name: c.legal_name }, counts: home.n, hero: home.hero };
      return html('Home', top + home.body, status, home.headers);
    }
    const pm = path.match(/^\/app\/p\/([^/]+)\/([^/]+)$/);
    if (pm) {
      const [, cid, pid] = pm;
      if (!UUID_RE.test(cid) || !UUID_RE.test(pid) || !await owned(cid, 'home')) return missing();
      const p = await call('proposal_get', { company_id: cid, proposal_id: pid });
      return p.ok ? viewed(`${words(p.kind)} proposal`, proposalHtml(p, csrf, cid, pid)) : missing();
    }
    // one literal pattern for each view, so that the scope guard sees every route (WP00-REV-002)
    const views = {
      settings: path.match(/^\/app\/c\/([^/]+)\/settings$/),
      inbox: path.match(/^\/app\/c\/([^/]+)\/inbox$/),
      reset: path.match(/^\/app\/c\/([^/]+)\/reset$/),
      confirm: path.match(/^\/app\/c\/([^/]+)\/confirm$/),
      record: path.match(/^\/app\/c\/([^/]+)\/confirm\/([^/]+)$/),
      exceptions: path.match(/^\/app\/c\/([^/]+)\/exceptions$/),
      decisions: path.match(/^\/app\/c\/([^/]+)\/decisions$/),
      workpapers: path.match(/^\/app\/c\/([^/]+)\/workpapers$/),
      wp: path.match(/^\/app\/c\/([^/]+)\/wp\/([^/]+)$/),
      payroll: path.match(/^\/app\/c\/([^/]+)\/payroll$/),
      period: path.match(/^\/app\/c\/([^/]+)\/payroll\/([^/]+)$/),
      invoices: path.match(/^\/app\/c\/([^/]+)\/invoices$/),
      costs: path.match(/^\/app\/c\/([^/]+)\/costs$/),
      gst: path.match(/^\/app\/c\/([^/]+)\/gst$/),
      calendar: path.match(/^\/app\/c\/([^/]+)\/calendar$/),
      registers: path.match(/^\/app\/c\/([^/]+)\/registers$/),
      cpa: path.match(/^\/app\/c\/([^/]+)\/cpa$/),
      tasks: path.match(/^\/app\/c\/([^/]+)\/tasks$/),
      trace: path.match(/^\/app\/c\/([^/]+)\/trace\/([^/]+)$/),
    };
    const name = Object.keys(views).find((k) => views[k]);
    if (!name) return missing();
    const [, cid, id] = views[name];
    if (!UUID_RE.test(cid) || (id !== undefined && !UUID_RE.test(id))) return missing();
    const MENU_OF = { record: 'confirm', wp: 'workpapers', trace: 'workpapers', period: 'payroll' };
    const co = await owned(cid, MENU_OF[name] ?? name, name === 'reset');
    if (!co) return missing();
    if (name === 'settings') return viewed('Settings', await settingsPage(call, cid, csrf, note.entry));
    if (name === 'reset') return viewed('Reset, archive or delete', await resetPage(call, cid, csrf, co));
    if (name === 'inbox') {
      const st = await call('intake_status', { company_id: cid });
      wakeAfter('intake_status', st);
      return viewed('Inbox', inboxHtml(st, csrf, cid));
    }
    // WP-03 (FU-11 item 0): Confirmation, Worklist and exceptions, Trace
    if (name === 'confirm') {
      return viewed('Confirmation', confirmListHtml(await call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' }), cid));
    }
    if (name === 'record') {
      const r = confirmRecordHtml(await call('extraction_get', { company_id: cid, record_id: id }), csrf, cid);
      return viewed('Confirmation', { ...r, headers: r.status === 200 ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'exceptions') {
      const [open, disp, wl] = await Promise.all([call('exception_list', { company_id: cid, status: 'OPEN' }),
        call('exception_list', { company_id: cid, status: 'DISPOSITIONED' }), call('worklist', { company_id: cid })]);
      return viewed('Worklist', exceptionsHtml(open, disp, ctx.counts, wl, cid));
    }
    if (name === 'decisions') return viewed('Decisions', decisionsHtml(await call('decision_list', { company_id: cid }), cid, csrf));
    // WP-14 (FU-40 to FU-46): payroll, one calendar year or one pay period
    if (name === 'payroll') {
      const y = url.searchParams.get('year');
      return viewed('Payroll', payrollHtml(await call('payroll_status', { company_id: cid, ...(/^2[01][0-9]{2}$/.test(y ?? '') ? { year: Number(y) } : {}) }), csrf, cid));
    }
    if (name === 'period') return viewed('Pay period', periodHtml(await call('payroll_status', { company_id: cid, period_id: id }), csrf, cid));
    if (name === 'invoices') {  // WP-13 (FU-47 to FU-50)
      const q = invoiceQuery(url);
      return viewed('Invoices', invoicesHtml(await call('invoice_list', { company_id: cid, ...q }), csrf, cid, q.side));
    }
    if (name === 'costs') return viewed('Office and vehicle', costsHtml(await call('cost_list', { company_id: cid, ...costsQuery(url) }), csrf, cid));  // WP-17 (FU-51 to FU-54)
    if (name === 'gst') return viewed('GST/HST', gstHtml(await call('gst_list', { company_id: cid, ...gstQuery(url) }), csrf, cid));  // WP-18 (FU-55 to FU-59)
    if (name === 'calendar') return viewed('Calendar', calendarHtml(await call('calendar_list', { company_id: cid, details: true, all: true }), csrf, cid));  // WP-11 (FU-60 to FU-63)
    if (name === 'registers') {  // WP-15 (FU-64 to FU-72); after a refusal the form shows what was typed (note.typed)
      const { q, input } = registerQuery(url);
      return viewed('Registers', registersHtml(await call('register_list', { company_id: cid, ...input }), csrf, cid, q, note.typed ?? null));
    }
    if (name === 'cpa') return viewed('CPA', cpaHtml(await call('tax_worksheets', { company_id: cid, ...cpaQuery(url) }), csrf, cid));  // WP-16 (FU-73 to FU-79)
    if (name === 'tasks') return viewed('AI tasks', tasksHtml(await tasksRead(url, cid, call), csrf, cid));  // WP-07 (FU-6, FU-12, FU-22, FU-23)
    if (name === 'workpapers') return viewed('Workpapers', workpapersHtml(await call('workpaper_list', { company_id: cid }), cid));
    if (name === 'wp') return viewed('Workpaper', workpaperHtml(await call('workpaper_get', { company_id: cid, workpaper_id: id }), cid));
    return viewed('Trace', traceHtml(await call('figure_trace', { company_id: cid, line_id: id }), cid, csrf));
  };
  let from = null;  // { cid, on }: the step was taken on the Home page and goes on there
  const done = (path, text) => (from ? show('/app/', { text }, new URL(`/app/?company=${from.cid}&on=${from.on}`, origin))
    : show(path, { text, next: path.match(/^\/app\/c\/([0-9a-f-]{36})\//i)?.[1] }));
  const refused = (path, text, code = 409) => show(path, { text, kind: 'bad', status: code });

  if (request.method === 'POST') {
    // same origin only, then the session's CSRF token
    if (crossSite) return html('Refused', '<p>Cross-site request refused.</p>', 403);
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
    if (path === '/app/look') {
      const v = String(form.get('look') ?? '');
      return to(backOf(url), Object.hasOwn(LOOKS, v) ? choiceCookie(LOOK_COOKIE, v) : {});
    }
    if (UUID_RE.test(String(form.get('company_id') ?? '')) && /^[a-z]{1,20}$/.test(String(form.get('from') ?? ''))) {
      from = { cid: String(form.get('company_id')), on: String(form.get('from')) };
    }
    if (path === '/app/decide') {
      const decision = form.get('decision');
      const cid = String(form.get('company_id') ?? '');
      const pid = String(form.get('proposal_id') ?? '');
      if (!['APPROVE', 'REJECT'].includes(decision)) return html('Refused', '<p>Unknown decision.</p>', 400);
      const r = await call('proposal_decide', { company_id: cid, proposal_id: pid,
        lock_version: Number(form.get('lock_version')), version_no: Number(form.get('version_no')),
        content_sha256: String(form.get('content_sha256') ?? ''), decision });
      if (!r.ok) {
        return refused(UUID_RE.test(cid) && UUID_RE.test(pid) ? `/app/p/${cid}/${pid}` : '/app/',
          `The decision was not recorded (${r.code}). The proposal may have changed; check it as it is now.`);
      }
      return done('/app/', `${decision === 'APPROVE' ? 'Approved' : 'Rejected'}: the decision is recorded.`);
    }
    const cid = String(form.get('company_id') ?? '');
    if (!UUID_RE.test(cid)) return html('Refused', '<p>Malformed request.</p>', 400);
    const at = (view) => `/app/c/${cid}/${view}`;
    if (path === '/app/ask') {
      // OD-110: a question to the Home page, answered by fixed rules (ask.js); it is neither stored nor logged
      const key = String(form.get('ask') ?? '');
      const text = String(form.get('q') ?? '').trim().slice(0, 300);
      const known = CHIPS.some(([k]) => k === key) || (key === 'free' && text);
      return show('/app/', known ? { ask: { key, text } } : {}, new URL(`/app/?company=${cid}`, origin));
    }
    if (path === '/app/settings/submit') {
      // FU-4: the whole content as a new version from the version the page showed (E-SETTINGS-STALE otherwise)
      const r = await submitSettings(call, cid, form);
      if (r.missing) return html('Not found', `<p>${escapeHtml(r.missing)}</p>`, 404);
      if (r.entry) return show(at('settings'), { text: r.entry.notice, kind: 'bad', status: 409, entry: r.entry });
      const v = r.settings;
      return done(at('settings'), `Version ${v.version_no}: ${v.unchanged ? 'nothing changed'
        : v.state === 'ACCEPTED' ? 'saved; it is not material and applies now' : 'saved; it waits for your confirmation below'}.`);
    }
    if (path === '/app/settings/confirm') {
      const r = await call('settings_confirm', { company_id: cid, version_no: Number(form.get('version_no')),
        content_sha256: String(form.get('content_sha256') ?? '') });
      return r.ok ? done(at('settings'), `Confirmed: version ${r.version_no} is now the company's settings.`)
        : refused(at('settings'), `The version was not confirmed: ${refusalText(r)}. This is the version as it is now.`);
    }
    if (path === '/app/settings/skill') {
      const r = await call('skill_activate', { company_id: cid, skill_version_id: String(form.get('skill_version_id') ?? ''),
        delta_sha256: String(form.get('delta_sha256') ?? '') });
      return r.ok ? done(at('settings'), 'Activated: the Skill version is active for this company.')
        : refused(at('settings'), `Not activated: ${refusalText(r)}`);
    }
    if (path === '/app/settings/report') {
      const r = await call('workpaper_template_activate', { company_id: cid, template_id: String(form.get('template_id') ?? ''),
        template_sha256: String(form.get('template_sha256') ?? '') });
      return r.ok ? done(at('settings'), 'The report is chosen for this company.')
        : refused(at('settings'), `Not chosen: ${refusalText(r)}`);
    }
    // S12 (FU-33 (b), (c)): each step is the K3 tool of the web channel, which decides; the page only forwards. Their
    // refusals keep their own page: they can need a new sign-in.
    ctx = { csrf, view: 'reset' };
    const rback = `<p><a class="button quiet" href="${at('reset')}">${icon('back')}Back</a></p>`;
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
    if (path === '/app/intake/request') {
      const r = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
      if (!r.ok) return refused(at('inbox'), `Intake was not requested: ${intakeRefusal(r)}.`);
      wakeAfter('intake_request', r);
      return done(at('inbox'), r.coalesced ? 'An intake request for the Inbox is already open; it goes on.'
        : 'The automation agent registers the Inbox files; this page shows the progress.');
    }
    if (path === '/app/intake/cancel') {
      const r = await call('intake_cancel', { company_id: cid, request_id: rid });
      return r.ok ? done(at('inbox'), 'The request is cancelled; files already registered stay registered.')
        : refused(at('inbox'), `Not cancelled: ${intakeRefusal(r)}.`);
    }
    // OD-080: one press sets the company up; the choice of a folder, or new folders, comes back through the same step
    if (path === '/app/intake/setup') {
      const args = { company_id: cid };
      if (form.get('folder_id')) args.folder_id = String(form.get('folder_id'));
      if (form.get('new_folders') === 'true') args.new_folders = true;
      const r = await call('company_setup_request', args);
      if (!r.ok) return refused(at('inbox'), `Not set up: ${intakeRefusal(r)}.`);
      wakeAfter('company_setup_request', r);
      return done(at('inbox'), r.state === 'READY' ? 'This company is already set up.'
        : 'The automation agent looks for the folders of this company; this page shows the result in about a minute.');
    }
    if (path === '/app/intake/bind') {
      const r = await call('agent_bind', { company_id: cid });
      return r.ok ? done(at('inbox'), 'The automation agent is connected to this company.')
        : refused(at('inbox'), `Not connected: ${intakeRefusal(r)}.`);
    }
    // WP-03 (FU-3 item 2, INT-015, F-077): the Confirmation view's decision on one value, bound to the value hash shown
    // or, REL-R1-USE-005, on all the values one document page showed
    if (path === '/app/extraction/confirm' || path === '/app/extraction/confirm-page') {
      const whole = path === '/app/extraction/confirm-page';
      const rec = String(form.get('record_id') ?? '');
      const here = UUID_RE.test(rec) ? at(`confirm/${rec}`) : at('confirm');
      const c = whole ? confirmPageInput(form, fieldValid) : confirmInput(form, fieldValid);
      if (c.refused) return refused(here, c.refused === 'F-077' ? fieldMessage('F-077') : c.refused, 400);
      const r = await call('extraction_confirm', { company_id: cid, ...c.input });
      if (!r.ok) return refused(here, `The decision was not recorded: ${reviewRefusal(r)}.`);
      return done(here, whole ? `${c.input.decisions.length} values are confirmed and may be used.`
        : c.input.decisions[0].decision === 'CONFIRM' ? 'The value is confirmed and may be used.'
          : 'The value is rejected; ask your AI assistant to read the document again.');
    }
    // R1B-REV-012: the Decisions view's buttons; each is the K3 tool of the web channel, which decides
    if (path === '/app/decision/confirm' || path === '/app/decision/decline') {
      const d = decisionInput(form);
      if (d.refused) return refused(at('decisions'), d.refused, 400);
      if (path === '/app/decision/confirm') {
        const r = await call('decision_confirm', { company_id: cid, decision_id: d.id, decision_sha256: d.sha });
        return r.ok ? done(at('decisions'), 'The decision is confirmed and done.')
          : refused(at('decisions'), `The decision was not confirmed: ${decisionRefusal(r)}.`);
      }
      const r = await call('decision_decline', { company_id: cid, decision_id: d.id, ...(d.reason ? { reason: d.reason } : {}) });
      return r.ok ? done(at('decisions'), 'The decision is declined; nothing was done.')
        : refused(at('decisions'), `Not declined: ${decisionRefusal(r)}.`);
    }
    // WP-14: one form of the Payroll pages; each is one K3 tool of the web channel, which decides
    const pay = path.match(/^\/app\/payroll\/([a-z]+)$/);
    if (pay) {
      const r = await payrollPost(pay[1], form, cid, { call, seal });
      if (r) return r.ok ? done(at(r.view), r.text) : refused(at(r.view), r.text);
    }
    // WP-13: one form of the Invoices page; each is one K3 tool of the web channel, which decides
    const bill = path.match(/^\/app\/invoices\/([a-z]+)$/);
    if (bill) {
      const r = await invoicePost(bill[1], form, cid, { call });
      if (r) return show(at('invoices'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-17: one form of the page Office and vehicle; each is one K3 tool of the web channel, which decides
    const cost = path.match(/^\/app\/costs\/([a-z]+)$/);
    if (cost) {
      const r = await costsPost(cost[1], form, cid, { call });
      if (r) return show(at('costs'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-18: one form of the GST/HST page; each is one K3 tool of the web channel, which decides
    const gst = path.match(/^\/app\/gst\/([a-z]+)$/);
    if (gst) {
      const r = await gstPost(gst[1], form, cid, { call });
      if (r) return show(at('gst'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-15: one form of the Registers page; each is one K3 tool of the web channel, which decides
    const reg = path.match(/^\/app\/registers\/([a-z]+)$/);
    if (reg) {
      const r = await registerPost(reg[1], form, cid, { call });
      if (r) return show(at('registers'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409, typed: r.typed }) }, new URL(r.view, origin));
    }
    // WP-16: the two orders of the CPA page; K3 decides
    const cpa = path.match(/^\/app\/cpa\/([a-z]+)$/);
    if (cpa) {
      const r = await cpaPost(cpa[1], form, cid, { call });
      if (r) return show(at('cpa'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-07: one form of the page AI tasks; K3 decides
    const work = path.match(/^\/app\/tasks\/([a-z]+)$/);
    if (work) {
      const r = await tasksPost(work[1], form, cid, { call });
      if (r) return show(at('tasks'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-11: one form of the Calendar page; "Sync now" runs the sync after K3 took the user's update
    const cal = path.match(/^\/app\/calendar\/([a-z]+)$/);
    if (cal) {
      const r = await calendarPost(cal[1], form, cid, { call, sync });
      if (r) return r.ok ? done(at('calendar'), r.text) : refused(at('calendar'), r.text);
    }
    // FU-32, R1A2-REV-007: the user's attestation of an entered figure, bound to the trace, value and currency shown
    if (path === '/app/trace/attest') {
      const line = String(form.get('line_id') ?? '');
      const here = UUID_RE.test(line) ? at(`trace/${line}`) : at('workpapers');
      const a = attestInput(form, fieldValid);
      if (a.refused) return refused(here, a.refused === 'F-157' ? fieldMessage('F-157') : a.refused, 400);
      const r = await call('figure_attest', { company_id: cid, ...a.input });
      return r.ok ? done(here, 'The entered figure is attested; the workpaper can be exported with it.')
        : refused(here, `The figure was not attested: ${reviewRefusal(r)}.`);
    }
    return html('Not found', '', 404);
  }
  if (request.method === 'GET') return show(path, {}, url);
  return html('Not found', '', 404);
}
