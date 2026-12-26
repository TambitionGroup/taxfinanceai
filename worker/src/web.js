// H-2 §13 web approval application under /app/ (D-06): Google sign-in (openid email) with single-use state,
// nonce and PKCE kept in PostgreSQL; a server-side session in PostgreSQL (8 h, revocable, ended by a new deployment
// epoch); cookie __Host-tfai_s (Secure, HttpOnly, SameSite=Strict), issued only after sign-in; POST only, with a
// same-origin check and a session-bound CSRF token; untrusted content HTML-escaped; CSP default-src 'self';
// no-store. Approval calls the same database tool (proposal_decide) with the exact version, lock and content hash,
// checked in PostgreSQL; the call is recorded with channel APP (§13, H-01 binding on every database action).
import { googleIdentity, googleRedirect } from './google.js';
import { escapeHtml, randomToken, sha256Hex, UUID_RE } from './util.js';
import { LOOKS, frame, icon, lookAsset, lookOf, pageScript, money, notice, unknown, words } from './look.js';
import { AI, GROUPS, groupHtml, heroHtml, homeHtml, homeScript, matters, onlyAi, yearOf } from './home_view.js';
import { areasHtml } from './areas_view.js';
import { CHIPS, answer } from './ask.js';
import { LANGS, formsScript, langOf, localize } from './lang.js';
import { recordsLocation, refusalText, settingsPage, settingsScript, submitSettings } from './settings_view.js';
import { backupStatusHtml, confirmedHtml, previewHtml, resetPage, resetRefusal, resetScript, signinAgain }
  from './reset_view.js';
import { OPEN as RUNNING, intakeRefusal } from './inbox_view.js';
import { backView, filesQuery, inboxPage, inboxPost, kindFilesHtml, processedPage } from './files_view.js';
import { answeredHtml, titleHtml, todoPost, todosHtml } from './todo_view.js';
import { checkHtml, checkPost, checkQuery } from './check_view.js';
import { ledgerHtml, ledgerPost, ledgerQuery } from './ledger_view.js';
import { clientsHtml, clientsPost } from './client_view.js';
import { forClient } from './role_view.js';
import { markPost, marksHtml, marksQuery } from './mark_view.js';
import { lockPost, papersHtml, papersPost, papersQuery } from './papers_view.js';
import { logHtml } from './log_view.js';
import { deviceAsset, deviceHtml } from './device_view.js';
import { CONFIRM_FRAME_SRC, attestInput, attestScript, confirmInput, confirmListHtml, confirmPageInput,
  confirmRecordHtml, confirmScript, exceptionsHtml, reviewRefusal, traceHtml, workpaperHtml, workpapersHtml } from './review_view.js';
import { valid as fieldValid, message as fieldMessage } from './field_check.js';
import { costsHtml, costsPost, costsQuery } from './costs_view.js';
import { gstHtml, gstPost, gstQuery } from './gst_view.js';
import { registerPost, registerQuery, registersHtml } from './register_view.js';
import { cpaPost } from './cpa_view.js';
import { tasksHtml, tasksPost, tasksRead } from './task_view.js';
import { calendarHtml, calendarPost } from './calendar_view.js';
import { invoicePost, invoiceQuery, invoicesHtml } from './invoice_view.js';
import { payrollHtml, payrollPost, periodHtml } from './payroll_view.js';
import { decisionInput, decisionRefusal, decisionsHtml, together } from './decision_view.js';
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
// Owner, 2026-12-25: the AI host the CPA works with, claude or chatgpt, kept the same way
const AI_COOKIE = '__Host-tfai_a';
const choiceCookie = (name, v) => ({ 'set-cookie': `${name}=${v}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=31536000` });
// the page a change of look or language comes back to: a page of this application, else Home
const BACK = /^\/app\/[a-z0-9/-]*(\?[a-z_]+=[A-Za-z0-9%._~+-]*(&[a-z_]+=[A-Za-z0-9%._~+-]*)*)?$/i;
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

// a client gets the same page; what only the CPA can do is grey (role_view.js), and K3 refuses it as well
function page(title, body, status, extra, ctx) {
  const own = ctx.client ? forClient : (x) => x;
  const seen = ctx.hero ? { ...ctx, hero: { ...ctx.hero, html: own(ctx.hero.html ?? '') } } : ctx;
  return new Response(localize(frame(title, own(onlyAi(body, ctx.ai)), seen), ctx.lang), { status, headers: { ...HEADERS, ...extra } });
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
  const [conf, exc, dec, todo] = await Promise.all([call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' }),
    call('exception_list', { company_id: cid, status: 'OPEN' }), call('decision_list', { company_id: cid }), call('todo_list', { company_id: cid })]);
  const open = todo.open ?? [];
  const answered = open.filter((t) => t.state === 'ANSWERED').length;
  return { confirm: conf.records?.length ?? 0, exceptions: exc.exceptions?.length ?? 0, decisions: dec.decisions?.length ?? 0, inbox: todo.inbox ?? 0, areas: todo.areas ?? 0, todo: open.filter((t) => t.state === 'OPEN').length, answered, conf, exc, dec, todos: todo };
}
// the numbers beside the names of the menu: for the CPA what waits for the CPA, for a client the to-dos
const badges = (n, client) => (client ? { confirm: n.todo } : { inbox: n.inbox, costs: n.areas, confirm: n.confirm + n.exceptions, decisions: n.decisions + n.answered });

// a refused sign-in in words; E-SIGNIN-UNBOUND of a person who is no client shows the identifier that the Owner needs
const SIGNIN = { 'E-CLIENT-LIMIT': 'The hours of use of this month are used up. You can come in again next month, or as soon as your CPA raises the limit.',
  'E-CLIENT-DISABLED': 'This account is disabled. Please contact your CPA.', 'E-CLIENT-BOUND': 'This e-mail address now belongs to another Google account. Please ask your CPA to enter your address again.',
  'E-COMPANY-ARCHIVED': 'This company is archived. Please contact your CPA.', 'E-COMPANY-FROZEN': 'This company is being changed by the CPA. Please try again later.' };
export const signinRefusal = (code) => SIGNIN[code] ?? 'This Google account cannot sign in. Please contact your CPA.';
export const signinLabels = () => Object.values(SIGNIN);
const SUPPORT = '<p>Questions: <a href="mailto:support@tambition.com" translate="no">support@tambition.com</a></p>';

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
async function companyHome(call, c, csrf, { on, end, ask, foot, client, ai, look }) {
  const company_id = c.company_id;
  const [n, st, ps, intake, wl, pay] = await Promise.all([waiting(call, company_id), call('settings_get', { company_id }),
    call('proposal_list', { company_id, status: 'PENDING_APPROVAL' }), call('intake_status', { company_id }), call('worklist', { company_id }),
    call('payroll_status', { company_id })]);
  if (!wl.ok) return { n, body: notice(`The overview is not available: ${unknown(wl.code)}.`, 'bad') + foot };
  const o = wl.overview;
  // a row with a name of its own shows data; the others show a word of the page
  const years = o.years.map((y) => ({ ...y, rows: y.rows.map((r) => ({ name: r.name ?? YEAR_NAMES[r.kind] ?? words(r.kind), data: !!r.name,
    months: r.slots.map((s) => ({ month: s.end.slice(0, 7), state: s.state })) })) }));
  const d = { client, st, n, docs: o.documents, years, accounts: o.accounts, intake, night_backup: o.night_backup, proposals: ps.proposals ?? [],
    // the remittances to the CRA are among the deadlines already
    deadlines: o.deadlines ?? [], invoices: o.invoices ?? [], payroll: (pay.open ?? []).filter((x) => !x.code.startsWith('REMITTANCE')) };
  const list = matters(d);
  const mine = list.filter((m) => m.mine !== false);
  const current = mine.find((m) => m.key === on) ?? mine[0];
  const x = { exceptions: n.exc, decision: n.dec, todos: client && n.todos.ok ? `<ul>${n.todos.open.filter((t) => t.state === 'OPEN').slice(0, 5).map((t) => `<li>${titleHtml(t)}</li>`).join('')}</ul>` : '' };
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
  return { n, list, hero: heroHtml(c, d, list, current, undefined, look), body: homeHtml({ c, d, list, current, x, csrf, q, foot, ai }),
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
    + `<p>An approval posts nothing. The entry is made in the ledger by hand.</p><details><summary>Technical details</summary><p>Content SHA-256 <code>${escapeHtml(p.content_sha256)}</code></p></details>` };
}

const USED_UP = new Error('E-CLIENT-LIMIT');
export async function handleWeb(request, deps) {
  try {
    return await answerWeb(request, deps);
  } catch (x) {
    if (x !== USED_UP) throw x;
    return page('Monthly limit reached', `<p>${signinRefusal('E-CLIENT-LIMIT')}</p>${SUPPORT}`, 403, {}, { look: cookieOf(request, LOOK_COOKIE), lang: pageLang(request), here: '/app/' });
  }
}
async function answerWeb(request, { db, env, fetchImpl, origin, wake, seal, sync, notifyKey }) {
  let ctx = {};  // the signed-in user's page frame: the menu, the company shown and what waits in it
  const look = cookieOf(request, LOOK_COOKIE);
  const lang = pageLang(request);
  const ai = Object.hasOwn(AI, cookieOf(request, AI_COOKIE)) ? cookieOf(request, AI_COOKIE) : '';
  let here = '/app/';  // the page a change of the look comes back to
  const html = (title, body, status = 200, extra = {}) => page(title, body, status, extra, { ...ctx, look, lang, here, ai });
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
    const s = await db.webSessionOpen(id.subjectSha256, await sha256Hex(token), await sha256Hex(await csrfOf(token)), id.email ?? '');
    if (!s.ok && s.code === 'E-SIGNIN-UNBOUND') {
      return html('No access yet', `<p>This Google account has no access to TaxFinanceAI. If you are a client, ask your CPA to enter exactly the address you sign in with${id.email ? ':' : '.'}</p>${id.email ? `<p><strong translate="no">${escapeHtml(id.email)}</strong></p>` : ''}`
        + `<p><a class="button" href="/app/signin">${icon('signout')}Sign in with another account</a></p><details><summary>For the CPA</summary><p>Identifier of this Google account: <code>${escapeHtml(id.subject)}</code></p></details>${SUPPORT}`, 403, { 'set-cookie': clearLogin });
    }
    if (!s.ok) return html('Sign-in refused', `<p>${signinRefusal(s.code)}</p>${SUPPORT}`, 403, { 'set-cookie': clearLogin });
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
    // the installed application: manifest, icons, the device's worker and the page script (no company data)
    const own = deviceAsset(path, /^zh/i.test(url.searchParams.get('lang') ?? '') ? 'zh' : 'en');
    if (own) return own;
  }
  if (request.method === 'GET' && path === '/app/assets/page.js') {
    // R-029: the reaction to a press, on every page (no company data)
    return new Response(pageScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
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
  let denied = false;  // the last step was refused because it is the CPA's
  const call = async (tool, input) => {  // identity from the session, re-checked per call
    const r = await db.webCall(tokenSha, tool, input);
    denied = r?.code === 'E-AUTH-ROLE';
    if (r?.code === 'E-CLIENT-LIMIT') throw USED_UP;  // the hours of the month ended in the middle of the work; K3 has closed the session
    return r;
  };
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
    if (denied && note.kind === 'bad') note = { ...note, text: 'Only the CPA can do this.' };
    const top = notice(note.text, note.kind ?? 'ok') + (note.next ? `<p><a class="button quiet" href="/app/?company=${note.next}">${icon('home')}What waits next</a></p>` : '');
    const shown = (co) => ({ id: co.company_id, name: co.legal_name, code: co.code, archived: !!co.archived });
    // the companies of the user: all of them for the CPA, one for a client
    const seat = async (view, archived = false) => {
      const cos = await call('company_list', archived ? { include_archived: true } : {});
      const mine = (cos.ok ? cos.companies : []).filter((x) => x.role === 'OWNER' || x.role === 'CLIENT');
      ctx = { csrf, view, client: mine.length > 0 && mine.every((x) => x.role === 'CLIENT'), companies: mine.map(shown) };
      return { cos, mine };
    };
    const owned = async (cid, view, archived = false) => {
      // read together, to save one round trip on every page; the database checks the company in each call, and nothing of the
      // second read is shown unless the company is the user's
      const [{ mine }, n] = await Promise.all([seat(view, archived), waiting(call, cid)]);
      const co = mine.find((x) => x.company_id === cid);
      if (!co) return null;
      ctx = { ...ctx, company: shown(co), n, counts: badges(n, ctx.client) };
      return co;
    };
    const cpaOnly = (title) => html(title, `<p>This page is for the CPA.</p><p><a class="button" href="/app/">${icon('home')}Home</a></p>`, 403);
    const missing = () => html('Not found', '<p>This page or record does not exist, or it belongs to another company.</p>'
      + `<p><a class="button" href="/app/">${icon('home')}Home</a></p>`, 404);
    const viewed = (title, r) => html(title, top + r.body, note.status ?? r.status, r.headers ?? {});
    if (path === '/app/status') {
      const { mine } = await seat('status');
      const co = mine.find((x) => x.company_id === url.searchParams.get('company')) ?? await firstCompany(call, mine);
      if (co) ctx = { ...ctx, company: shown(co), counts: badges(await waiting(call, co.company_id), ctx.client) };
      const [st, log, backups] = await Promise.all([co ? call('settings_get', { company_id: co.company_id }) : {}, co ? call('log_list', { company_id: co.company_id, limit: 100 }) : {}, ctx.client ? null : call('backup_status', {})]);
      denied = false;
      const link = ctx.client ? null : dailyLogLink(env.DAILY_LOG_URL);
      // NFR-017: the company's books-and-records location from its accepted settings
      const loc = recordsLocation(st.ok ? st.accepted?.content : null);
      const records = co ? `<h2>Where the records are kept</h2><dl>${loc.items.map(([k, v]) => `<dt>${escapeHtml(k)}</dt><dd>${escapeHtml(words(v))}</dd>`).join('')}</dl>`
        + `${loc.required ? '<p><strong>CRA records arrangement required.</strong></p>' : loc.arrangement ? `<p><span>CRA permission</span>: <span translate="no">${escapeHtml(loc.arrangement)}</span></p>` : ''}` : '<p>No company.</p>';
      return html('Status', `${top}${co ? logHtml(log) : ''}`
        + (link ? `<p><a class="button quiet" href="${escapeHtml(link)}" rel="noopener noreferrer" target="_blank">${icon('link')}Open the Daily Log of the project</a></p>` : '')
        + `${ctx.client ? '' : backupStatusHtml(backups)}${records}`, status);
    }
    if (path === '/app/clients') {  // Owner order of 2026-12-25: one line for each company and its client
      const { mine } = await seat('clients');
      const co = mine.find((x) => x.company_id === url.searchParams.get('company'));
      if (ctx.client) return cpaOnly('Companies and clients');
      if (co) ctx = { ...ctx, company: shown(co), counts: badges(await waiting(call, co.company_id), false) };
      const r = clientsHtml(await call('client_list', {}), csrf);
      return html('Companies and clients', top + r.body, note.status ?? r.status);
    }
    if (path === '/app/device') {  // Owner order of 2026-12-25: installation and notifications, for both kinds of users
      const co = await firstCompany(call, (await seat('device')).mine.filter((x) => !x.archived));
      if (co) ctx = { ...ctx, company: shown(co), counts: badges(await waiting(call, co.company_id), ctx.client) };
      return html('App and notifications', top + deviceHtml(notifyKey, csrf), status);
    }
    if (path === '/app/' || path === '/app') {
      // FU-33 (c): an archived company is hidden from the list unless shown (company_list include_archived)
      const archived = url.searchParams.get('archived') === '1';
      const { cos, mine } = await seat('home', archived);
      if (!cos.ok) return html('Unavailable', `<p>TaxFinanceAI is not available now: ${unknown(cos.code)}.</p>`, 503);
      const live = mine.filter((c) => !c.archived);
      // the company asked for, else the one last worked on; the selector at the top of the menu shows the others
      const c = live.find((x) => x.company_id === url.searchParams.get('company')) ?? await firstCompany(call, live);
      const gone = mine.filter((x) => x.archived).map((x) => `<li><span translate="no">${escapeHtml(x.legal_name)}</span> <small>archived, read-only</small> <a href="/app/c/${escapeHtml(x.company_id)}/reset">Reset, archive or delete</a></li>`).join('');
      const foot = ctx.client ? '' : `<section>${archived ? `<h2>Archived companies</h2>${gone ? `<ul>${gone}</ul>` : '<p>No archived company.</p>'}` : ''}<p>${archived
        ? '<a href="/app/">Hide archived companies</a>' : '<a href="/app/?archived=1">Show archived companies</a>'}</p></section>`;
      if (!c) return html('Home', `${top}${ctx.client ? '<p>No company is open to this account. Please contact your CPA.</p>' : `<p>No company yet.</p><p><a class="button" href="/app/clients">${icon('company')}Add a company</a></p>`}${foot}`, status);
      const home = await companyHome(call, c, csrf, { on: url.searchParams.get('on'), end: url.searchParams.get('end'), ask: note.ask, foot, client: ctx.client, ai, look: lookOf(look) });
      const group = url.searchParams.get('window');
      if (home.list && Object.hasOwn(GROUPS, group)) {
        ctx = { ...ctx, company: shown(c), counts: badges(home.n, ctx.client) };
        return html(GROUPS[group][0], top + groupHtml(c.company_id, home.list, group), status);
      }
      ctx = { ...ctx, company: shown(c), counts: badges(home.n, ctx.client), hero: home.hero };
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
      processed: path.match(/^\/app\/c\/([^/]+)\/processed$/),
      ledger: path.match(/^\/app\/c\/([^/]+)\/ledger$/),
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
    const MENU_OF = { record: 'confirm', exceptions: 'confirm', workpapers: 'cpa', wp: 'cpa', trace: 'cpa', period: 'payroll' };
    const co = await owned(cid, MENU_OF[name] ?? name, name === 'reset');
    if (!co) return missing();
    const owner = !ctx.client;
    if (!owner && (name === 'reset' || name === 'tasks')) return cpaOnly(name === 'reset' ? 'Reset, archive or delete' : 'AI tasks');
    if (name === 'settings') return viewed('Settings', await settingsPage(call, cid, csrf, note.entry, co.code));
    if (name === 'reset') return viewed('Reset, archive or delete', await resetPage(call, cid, csrf, co));
    if (name === 'inbox') {
      const q = filesQuery(url);
      let st = await call('intake_status', { company_id: cid });
      // Owner, 2026-12-25: a client may put or replace a file at any time, so each visit looks for new files, at most once in 15 minutes
      if (st.ok && st.binding && !RUNNING.has(st.request?.state) && !(Date.now() - Date.parse(st.request?.requested_at ?? 0) < 900000)) {
        const r = await call('inbox_recheck', { company_id: cid });
        denied = false;
        if (r.ok) {
          wakeAfter('inbox_recheck', r);
          st = await call('intake_status', { company_id: cid });
        }
      }
      const files = await call('inbox_list', { company_id: cid, ...q });
      wakeAfter('intake_status', st);
      return viewed('Inbox', inboxPage(st, files, csrf, cid, q, { client: ctx.client }));
    }
    if (name === 'processed') {
      const q = filesQuery(url);
      return viewed('Processed', processedPage(await call('processed_list', { company_id: cid, ...q }), csrf, cid, q));
    }
    if (name === 'ledger') {
      const papers = await call('ledger_papers', { company_id: cid, ...ledgerQuery(url) });
      const fy = papers.fiscal_year;
      const check = papers.ok && !papers.report && fy ? await call('check_list', { company_id: cid, ...checkQuery('ledger', url, fy) }) : null;
      return viewed('Ledger Reports', ledgerHtml(papers, check, csrf, cid, { fy, owner }));
    }
    // WP-03 (FU-11 item 0): Confirmation, Worklist and exceptions, Trace
    // R-031: one page for what needs an answer: the readings, the to-dos and the open exceptions. The former address of the
    // Worklist shows the same page, so that links, notifications and the return after a to-do stay where they are.
    if (name === 'confirm' || name === 'exceptions') {
      const [reads, open, disp, wl] = await Promise.all([call('extraction_get', { company_id: cid, review: 'NEEDS_CONFIRMATION' }),
        call('exception_list', { company_id: cid, status: 'OPEN' }), call('exception_list', { company_id: cid, status: 'DISPOSITIONED' }), call('worklist', { company_id: cid })]);
      const list = confirmListHtml(reads, cid);
      const rest = exceptionsHtml(open, disp, ctx.n, wl, cid, owner);
      return viewed('Confirmation', { status: Math.max(list.status ?? 200, rest.status), body: list.body + todosHtml(ctx.n.todos, csrf, cid, owner) + rest.body });
    }
    if (name === 'record') {
      const r = confirmRecordHtml(await call('extraction_get', { company_id: cid, record_id: id }), csrf, cid);
      return viewed('Confirmation', { ...r, headers: r.status === 200 ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'decisions') {
      const r = decisionsHtml(ctx.n.dec, cid, csrf);
      return viewed('Decisions', { ...r, body: answeredHtml(ctx.n.todos, csrf, cid) + r.body });
    }
    // WP-14 (FU-40 to FU-46): payroll, one fiscal year or one pay period
    if (name === 'payroll') {
      const y = url.searchParams.get('year');
      const st = await call('payroll_status', { company_id: cid, ...(/^2[01][0-9]{2}$/.test(y ?? '') ? { year: Number(y) } : {}) });
      const spans = st.fiscal_years ?? [];
      const [seen, sheets] = await Promise.all([call('intake_status', { company_id: cid }), call('inbox_list', { company_id: cid, kind: 'TIMESHEET' })]);
      const files = kindFilesHtml(seen, sheets, csrf, cid, { back: 'payroll', title: 'Timesheets in the Inbox', none: 'No timesheet in the Inbox.', done: true, keep: { year: st.year },
        says: 'Only an accepted timesheet is used. Its pay slip is then calculated and written to the folder Processed.' });
      const check = spans.length ? checkHtml('payroll', await call('check_list', { company_id: cid, ...checkQuery('payroll', url, st.year) }), csrf, cid, { fy: st.year, end: spans.at(-1).end_date, owner }) : '';
      return viewed('Payroll', payrollHtml(st, csrf, cid, files + check));
    }
    if (name === 'period') return viewed('Pay period', periodHtml(await call('payroll_status', { company_id: cid, period_id: id }), csrf, cid));
    if (name === 'invoices') {  // WP-13 (FU-47 to FU-50)
      const q = invoiceQuery(url);
      const m = marksQuery(url);
      const [docs, st, seen, files] = await Promise.all([call('invoice_documents', { company_id: cid, ...m.input }), call('invoice_list', { company_id: cid, ...q }), call('intake_status', { company_id: cid }), call('inbox_list', { company_id: cid, kind: 'INVOICE' })]);
      const fy = st.sides?.[0]?.fiscal_year;
      const check = fy ? checkHtml('invoices', await call('check_list', { company_id: cid, ...checkQuery('invoices', url, fy) }), csrf, cid, { fy, owner }) : '';
      const r = invoicesHtml(st, csrf, cid, q.side);
      const news = kindFilesHtml(seen, files, csrf, cid, { back: 'invoices', title: 'New invoices in the Inbox', none: 'No new invoice.', keep: { side: q.side, ...(m.all ? {} : { year: m.input.fiscal_year }) },
        says: 'Only an accepted invoice is copied to the folder Processed under its standard name and counts in the reports.' });
      return viewed('Invoices', { ...r, body: marksHtml(docs, m, csrf, cid, q.side) + news + check + r.body });
    }
    if (name === 'costs') {  // WP-17 (FU-51 to FU-54)
      const [costs, offices] = await Promise.all([call('cost_list', { company_id: cid, ...costsQuery(url) }), call('office_area_list', { company_id: cid })]);
      return viewed('Office and vehicle', costsHtml(costs, csrf, cid, { areas: offices.areas ?? [], client: ctx.client }));
    }
    if (name === 'gst') return viewed('GST/HST', gstHtml(await call('gst_list', { company_id: cid, ...gstQuery(url) }), csrf, cid));  // WP-18 (FU-55 to FU-59)
    if (name === 'calendar') return viewed('Calendar', calendarHtml(await call('calendar_list', { company_id: cid, details: true, all: true }), csrf, cid));  // WP-11 (FU-60 to FU-63)
    if (name === 'registers') {  // WP-15 (FU-64 to FU-72); after a refusal the form shows what was typed (note.typed)
      const { q, input } = registerQuery(url);
      return viewed('Registers', registersHtml(await call('register_list', { company_id: cid, ...input }), csrf, cid, q, note.typed ?? null));
    }
    if (name === 'tasks') return viewed('AI tasks', tasksHtml(await tasksRead(url, cid, call), csrf, cid));  // WP-07 (FU-6, FU-12, FU-22, FU-23)
    if (name === 'cpa' || name === 'workpapers') {  // the CPA area; its old second address still works
      const [list, tax] = await Promise.all([call('workpaper_list', { company_id: cid }), call('tax_worksheets', { company_id: cid, ...papersQuery(url) })]);
      const fy = Number(tax.fiscal_year);
      const [out, check, lock] = fy ? await Promise.all([call('output_list', { company_id: cid, fiscal_year: fy }), call('check_list', { company_id: cid, ...checkQuery('cra', url, fy) }), call('year_lock_list', { company_id: cid, fiscal_year: fy, period_end: tax.period_end })]) : [];
      return viewed('CPA area', papersHtml({ tax, out, check, lock }, workpapersHtml(list, cid).body, csrf, cid, { owner }));
    }
    if (name === 'wp') return viewed('Working paper', workpaperHtml(await call('workpaper_get', { company_id: cid, workpaper_id: id }), cid));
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
    if (path === '/app/ai') {
      const v = String(form.get('ai') ?? '');
      return to(backOf(url), Object.hasOwn(AI, v) ? choiceCookie(AI_COOKIE, v) : {});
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
          'The decision was not recorded. The proposal may have changed; check it as it is now.');
      }
      return done('/app/', `${decision === 'APPROVE' ? 'Approved' : 'Rejected'}: the decision is recorded.`);
    }
    const people = path.match(/^\/app\/clients\/([a-z]+)$/);
    if (people) {  // the page Clients; a new company has no identifier yet
      const r = await clientsPost(people[1], form, { call });
      if (r) return show('/app/clients', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) });
    }
    if (path === '/app/device/notify') {
      // the page's own script asks; the answer is read by it, not shown
      const r = await call('device_set', { endpoint: String(form.get('endpoint') ?? ''), on: String(form.get('on') ?? '') });
      return new Response(null, { status: r.ok ? 204 : 409, headers: { 'cache-control': 'no-store' } });
    }
    const cid = String(form.get('company_id') ?? '');
    if (!UUID_RE.test(cid)) return html('Refused', '<p>Malformed request.</p>', 400);
    const at = (view) => `/app/c/${cid}/${view}`;
    const land = (view, r) => show(at(view), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, new URL(at(view), origin)));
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
      if (r.missing) return html('Not found', `<p>${escapeHtml(unknown(r.missing))}</p>`, 404);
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
      const own = (await call('company_list', {})).companies?.find((x) => x.company_id === cid);
      return html('What will be cleared', previewHtml(cid, csrf, rid, r, own?.code)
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
      const page = ['processed', 'invoices', 'payroll'].find((k) => k === form.get('back')) ?? 'inbox';
      const r = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
      if (r.ok) wakeAfter('intake_request', r);
      return land(page, { view: backView(form), ok: r.ok, text: !r.ok ? `Not started: ${intakeRefusal(r)}.` : r.coalesced ? 'The Inbox is being processed already.' : 'The Inbox is being processed. The files appear here within a few minutes.' });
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
    // Owner order of 2026-12-25: the forms of the pages Inbox, Worklist, Ledger Reports and Working papers, and the four checks
    const file = path.match(/^\/app\/inbox\/([a-z]+)$/);
    if (file) {
      const r = await inboxPost(file[1], form, cid, { call });
      if (r?.woke) wakeAfter(r.woke.tool, r.woke.r);
      if (r) return land(r.page ?? 'inbox', r);
    }
    const task = path.match(/^\/app\/todo\/([a-z]+)$/);
    if (task) {
      const r = await todoPost(task[1], form, cid, { call });
      if (r) return r.ok ? done(at(r.view), r.text) : refused(at(r.view), r.text);
    }
    const check = path.match(/^\/app\/check\/([a-z]+)$/);
    if (check) {
      const r = await checkPost(check[1], form, cid, { call });
      if (r) return land(r.page, r);
    }
    const book = path.match(/^\/app\/ledger\/([a-z]+)$/);
    if (book) {
      const r = await ledgerPost(book[1], form, cid, { call });
      if (r) return land('ledger', r);
    }
    if (path === '/app/papers/generate') return land('cpa', await papersPost(form, cid, { call }));
    if (path === '/app/papers/lock') return land('cpa', await lockPost(form, cid, { call }));
    if (path === '/app/invoices/mark') return land('invoices', await markPost(form, cid, { call }));
    // WP-03 (FU-3 item 2, INT-015, F-077): the Confirmation view's decision on one value, bound to the value hash shown
    // or, REL-R1-USE-005, on all the values one document page showed
    if (path === '/app/extraction/confirm' || path === '/app/extraction/confirm-page') {
      const whole = path === '/app/extraction/confirm-page';
      const rec = String(form.get('record_id') ?? '');
      const here = UUID_RE.test(rec) ? at(`confirm/${rec}`) : at('confirm');
      const c = whole ? confirmPageInput(form, fieldValid) : confirmInput(form, fieldValid);
      if (c.refused) return refused(here, c.refused === 'F-077' ? fieldMessage('F-077') : unknown(c.refused), 400);
      const r = await call('extraction_confirm', { company_id: cid, ...c.input });
      if (!r.ok) return refused(here, `The decision was not recorded: ${reviewRefusal(r)}.`);
      return done(here, whole ? `${c.input.decisions.length} values are confirmed and may be used.`
        : c.input.decisions[0].decision === 'CONFIRM' ? 'The value is confirmed and may be used.'
          : 'The value is rejected. The document must be read again.');
    }
    // R1B-REV-012: the Decisions view's buttons; each is the K3 tool of the web channel, which decides
    // R-046: the marked decisions, each confirmed on its own with the hash that was shown; invoices are never among them
    if (path === '/app/decision/together') {
      const picked = form.getAll('pick').map((x) => String(x).split(':'));
      const list = await call('decision_list', { company_id: cid });
      if (!list.ok) return refused(at('decisions'), `The decision was not confirmed: ${decisionRefusal(list)}.`);
      const allowed = new Set(list.decisions.filter((d) => together(d.tool)).map((d) => d.decision_id));
      if (!picked.length || picked.some(([id]) => !allowed.has(id))) return refused(at('decisions'), 'Mark at least one decision.');
      let n = 0;
      for (const [id, sha] of picked) {
        const r = await call('decision_confirm', { company_id: cid, decision_id: id, decision_sha256: String(sha ?? '') });
        if (!r.ok) return refused(at('decisions'), `Confirmed: ${n}. The next one was not confirmed: ${decisionRefusal(r)}.`);
        n += 1;
      }
      return done(at('decisions'), `Confirmed: ${n}.`);
    }
    if (path === '/app/decision/confirm' || path === '/app/decision/decline') {
      const d = decisionInput(form);
      if (d.refused) return refused(at('decisions'), unknown(d.refused), 400);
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
      const here = UUID_RE.test(line) ? at(`trace/${line}`) : at('cpa');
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
