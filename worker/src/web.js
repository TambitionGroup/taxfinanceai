// H-2 §13 web approval application under /app/ (D-06): Google sign-in (openid email) with single-use state,
// nonce and PKCE kept in PostgreSQL; a server-side session in PostgreSQL (8 h, revocable, ended by a new deployment
// epoch); cookie __Host-tfai_s (Secure, HttpOnly, SameSite=Strict), issued only after sign-in; POST only, with a
// same-origin check and a session-bound CSRF token; untrusted content HTML-escaped; CSP default-src 'self';
// no-store. Approval calls the same database tool (proposal_decide) with the exact version, lock and content hash,
// checked in PostgreSQL; the call is recorded with channel APP (§13, H-01 binding on every database action).
import { googleIdentity, googleRedirect } from './google.js';
import { escapeHtml, randomToken, sha256Hex, storedFiles, UUID_RE } from './util.js';
import { LOOKS, frame, icon, lookAsset, lookOf, onward, pageScript, money, notice, supportLink, unknown, when, words } from './look.js';
import { AI, GROUPS, groupHtml, heroHtml, homeHtml, homeScript, matters, onlyAi } from './home_view.js';
import { areasHtml } from './areas_view.js';
import { CHIPS, answer } from './ask.js';
import { formState, reasonIn } from './form_state.js';
import { LANGS, formsScript, langOf, localize, textIn } from './lang.js';
import { fillPost, numberPost } from './settings_papers_view.js';
import { recordsLocation, refusalText, settingsPage, settingsScript, submitSettings } from './settings_view.js';
import { backupStatusHtml, confirmedHtml, previewHtml, resetPage, resetRefusal, resetScript, signinAgain }
  from './reset_view.js';
import { OPEN as RUNNING, intakeRefusal } from './inbox_view.js';
import { bankingHtml, craHtml, documentPost, documentsPanel, earlierHtml, reportsPost, slipsHtml } from './area_view.js';
import { reportHtml, reportPost, reportQuery } from './report_view.js';
import { packHtml, packPost } from './pack_view.js';
import { DIVIDEND_TITLE, dividendHtml, dividendPost, dividendQuery } from './dividend_view.js';
import { aiUseHtml, aiUsePost } from './ai_view.js';
import { leaveHtml, leavePost } from './leave_view.js';
import { messagePost, messagesHtml } from './message_view.js';
import { offerPost, offersHtml, peopleHtml, peoplePost } from './people_view.js';
import { overviewHtml } from './overview_view.js';
import { outlineHtml, outlineTitle } from './outline_view.js';
import { SIGNUP_CODES, signupHtml, signupInput, signupRefusal, termsHtml } from './signup_view.js';
import { backView, filesQuery, inboxPage, inboxPost, kindFilesHtml, processedPage, renamePost } from './files_view.js';
import { answeredHtml, titleHtml, todoPost, todosHtml } from './todo_view.js';
import { checkHtml, checkPost } from './check_view.js';
import { ledgerHtml, ledgerPost } from './ledger_view.js';
import { outlookBegin, outlookCard, outlookCompany, outlookCsp, outlookEnd, outlookFinish } from './outlook_view.js';
import { recQuery } from './rec_view.js';
import { clientsHtml, clientsPost } from './client_view.js';
import { adminHtml, adminPost, driveBegin, driveFinish, driveReturn } from './admin_view.js';
import { forClient, forRights } from './role_view.js';
import { marksHtml, marksQuery } from './mark_view.js';
import { lockPost, papersHtml, papersPost } from './papers_view.js';
import { logHtml } from './log_view.js';
import { deviceAsset, deviceHtml } from './device_view.js';
import { UPLOAD_CSP, storeNotice, uploadPost, uploadScript, uploadStop } from './upload_view.js';
import { CONFIRM_FRAME_SRC, attestInput, attestScript, chooseInput, confirmInput, confirmListHtml, confirmPageInput,
  confirmRecordHtml, exceptionsHtml, heldPaper, reviewRefusal, traceHtml, workpaperHtml, workpapersHtml } from './review_view.js';
import { valid as fieldValid, message as fieldMessage } from './field_check.js';
import { costsHtml, costsPost } from './costs_view.js';
import { gstHtml, gstPost } from './gst_view.js';
import { ratesHtml, ratesPost } from './rates_view.js';
import { reviewHtml, reviewPost, reviewQuery } from './invoice_review_view.js';
import { matchHtml, matchPanel, matchPost, matchQuery } from './match_view.js';
import { formScript } from './form_script.js';
import { saleFile, saleHtml, salePost, salePreview, saleQuery, saleTitle } from './sale_view.js';
import { partsHtml, tradeFile, tradeHtml, tradePart, tradePost, tradeQuery, tradeTitle } from './trade_view.js';
import { accountHtml, settleHtml, settleLive, settlePost, settleQuery, settleTitle } from './settle_view.js';
import { billHtml, billLive, billPost, billQuery, billStrip, billTitle } from './bill_view.js';
import { importHtml, importPost } from './import_view.js';
import { noticePost, noticesHtml } from './notice_view.js';
import { entryHtml, entryLive, entryPost, entryQuery, entryTitle } from './entry_view.js';
import { accountsHtml, accountsLive, accountsPost, accountsQuery, accountsTitle } from './accounts_view.js';
import { compareHtml } from './compare_view.js';
import { CHANGE_TITLE, changeHtml, changePost, changeQuery } from './change_view.js';
import { yearEndPost } from './yearend_view.js';
import { bankFilePost } from './bankfile_view.js';
import { bookkeepingHtml, bookkeepingQuery, linesPost } from './bookkeeping_view.js';
import { registerPost, registerQuery, registersHtml } from './register_view.js';
import { setPost } from './cpa_papers_view.js';
import { cpaPost } from './cpa_view.js';
import { yearPost } from './cpa_year_view.js';
import { tasksHtml, tasksPost, tasksRead } from './task_view.js';
import { calendarHtml, calendarPost } from './calendar_view.js';
import { invoicePost, invoiceQuery, invoicesHtml } from './invoice_view.js';
import { payrollHtml, payrollPost, periodHtml } from './payroll_view.js';
import { decisionInput, decisionRefusal, decisionsHtml, together } from './decision_view.js';
import { wakeRequestOf } from './intake.js';
import { pageAnswer, pageRequest, waitingOf } from './page_reads.js';
import { YEAR_NAME, keepYear, keptYears, yearOfUrl } from './years.js';

const COOKIE = '__Host-tfai_s';
// REV-022 H2I-B06: the login state is bound to the browser that started sign-in. The value lives 10 minutes and
// is SameSite=Lax because Google's redirect back to /app/callback is a cross-site top-level navigation.
const LOGIN_COOKIE = '__Host-tfai_l';
// R-224: the page asked for before the sign-in, 10 minutes; Lax for the same reason. It holds the address of a page and nothing else
const NEXT_COOKIE = '__Host-tfai_n';
// step 6 (OD-170): a registration that was begun by a sign-in, 15 minutes; it opens the one page on which the person finishes it
const REGISTER_COOKIE = '__Host-tfai_r';
const SESSION_SECONDS = 8 * 3600;
// OD-083: the look the user picked, 1, 2 or 3, kept in this browser for a year; no company data and no identity
const LOOK_COOKIE = '__Host-tfai_v';
// OD-072, OD-110: the language the user picked, en, zh or zht, kept the same way
const LANG_COOKIE = '__Host-tfai_g';
// Owner, 2026-12-25: the AI host the CPA works with, claude or chatgpt, kept the same way
const AI_COOKIE = '__Host-tfai_a';
// R-033: the fiscal year the user chose, for each company, kept the same way; it holds no company data but the company's identifier
const YEAR_COOKIE = '__Host-tfai_y';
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

// The page of an address, one literal pattern for each, so that the scope guard sees every route (WP00-REV-002); null: there is none
function viewOf(path) {
  if (path === '/app/' || path === '/app') return { name: 'home' };
  if (path === '/app/status') return { name: 'status' };
  if (path === '/app/clients') return { name: 'clients' };
  if (path === '/app/device') return { name: 'device' };
  if (path === '/app/admin') return { name: 'admin' };
  if (path === '/app/overview') return { name: 'overview' };
  if (path === '/app/ai-use') return { name: 'aiuse' };
  const views = {
    proposal: path.match(/^\/app\/p\/([^/]+)\/([^/]+)$/),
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
    rates: path.match(/^\/app\/c\/([^/]+)\/rates$/),
    review: path.match(/^\/app\/c\/([^/]+)\/review$/),
    match: path.match(/^\/app\/c\/([^/]+)\/match$/),
    records: path.match(/^\/app\/c\/([^/]+)\/records$/), sales: path.match(/^\/app\/c\/([^/]+)\/sales$/), payments: path.match(/^\/app\/c\/([^/]+)\/payments$/), bills: path.match(/^\/app\/c\/([^/]+)\/bills$/), entries: path.match(/^\/app\/c\/([^/]+)\/transactions$/), accounts: path.match(/^\/app\/c\/([^/]+)\/accounts$/), compare: path.match(/^\/app\/c\/([^/]+)\/reconcile$/), change: path.match(/^\/app\/c\/([^/]+)\/change$/),
    wave: path.match(/^\/app\/c\/([^/]+)\/import$/),
    book: path.match(/^\/app\/c\/([^/]+)\/bookkeeping$/),
    calendar: path.match(/^\/app\/c\/([^/]+)\/calendar$/),
    registers: path.match(/^\/app\/c\/([^/]+)\/registers$/),
    cpa: path.match(/^\/app\/c\/([^/]+)\/cpa$/),
    tasks: path.match(/^\/app\/c\/([^/]+)\/tasks$/),
    banking: path.match(/^\/app\/c\/([^/]+)\/banking$/),
    cra: path.match(/^\/app\/c\/([^/]+)\/cra$/),
    slips: path.match(/^\/app\/c\/([^/]+)\/slips$/),
    reports: path.match(/^\/app\/c\/([^/]+)\/reports$/),
    dividends: path.match(/^\/app\/c\/([^/]+)\/dividends$/),
    messages: path.match(/^\/app\/c\/([^/]+)\/messages$/),
    people: path.match(/^\/app\/c\/([^/]+)\/people$/),
    leave: path.match(/^\/app\/c\/([^/]+)\/leave$/),
    trace: path.match(/^\/app\/c\/([^/]+)\/trace\/([^/]+)$/),
  };
  const name = Object.keys(views).find((k) => views[k]);
  const [, cid, id] = views[name] ?? [];
  return name && UUID_RE.test(cid) && (id === undefined || UUID_RE.test(id)) ? { name, cid, id } : null;
}
// the entry of the menu that a page belongs to, and the pages whose list holds all years or can show only one
const MENU_OF = { proposal: 'home', record: 'confirm', exceptions: 'confirm', workpapers: 'cpa', wp: 'cpa', trace: 'cpa', period: 'payroll', rates: 'invoices', review: 'invoices', match: 'invoices', records: 'invoices', sales: 'invoices', payments: 'invoices', bills: 'invoices', book: 'bookkeeping', entries: 'bookkeeping', accounts: 'bookkeeping', compare: 'bookkeeping', change: 'bookkeeping', leave: 'people' };
const EVERY_YEAR = new Set(['confirm', 'exceptions', 'decisions', 'tasks', 'calendar', 'banking', 'cra', 'slips', 'reports', 'entries']);
const ONE_YEAR = new Set(['ledger', 'book', 'wave', 'payroll', 'invoices', 'review', 'match', 'costs', 'gst', 'rates', 'registers', 'cpa', 'workpapers', 'accounts', 'compare']);

// The forms of a page carry the year it shows, so that the page that follows a step shows the same one
const withYear = (body, y) => (y ? body.replace(/<input type="hidden" name="csrf" value="[^\x22]*">/g, (x) => `${x}<input type="hidden" name="page_year" value="${escapeHtml(y)}">`) : body);
// everybody gets the same page; what a person cannot do in this company is grey (role_view.js), and K3 refuses it as well
function page(title, text, status, extra, ctx) {
  const own = ctx.client ? forClient : (x) => forRights(x, ctx.rights);
  const body = withYear(text, ctx.years?.all ? 'all' : ctx.years?.year?.name);
  const seen = ctx.hero ? { ...ctx, hero: { ...ctx.hero, html: own(ctx.hero.html ?? '') } } : ctx;
  return new Response(localize(storedFiles(frame(title, own(onlyAi(body, ctx.ai)), seen), ctx.company?.id), ctx.lang, undefined, !!ctx.store), { status, headers: { ...HEADERS, ...extra } });
}

// A file as the browser shows it: a PDF or a picture on the page, everything else as a download. It may run nothing and stands in no
// page but this application's
const SHOWN = new Set(['application/pdf', 'image/jpeg', 'image/png']);
function fileAnswer(f) {
  const shown = SHOWN.has(f.media_type);
  const plain = String(f.name).replace(/[^\x20-\x7e]|["\\%;]/g, '_');
  return new Response(f.bytes, { status: 200, headers: { 'content-type': shown ? f.media_type : 'application/octet-stream', 'content-length': String(f.bytes.length),
    'content-disposition': `${shown ? 'inline' : 'attachment'}; filename="${plain}"; filename*=UTF-8''${encodeURIComponent(f.name).replace(/['()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)}`,
    'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; object-src 'self'; frame-ancestors 'self'", 'x-frame-options': 'SAMEORIGIN',
    'cache-control': 'private, no-store', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', 'cross-origin-resource-policy': 'same-origin' } });
}
// Step 7 (R-255): the finished paper for a customer, for a frame of this application. It loads nothing: its logo stands in it
const paperAnswer = (html, status = 200) => new Response(html, { status, headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'private, no-store', 'x-frame-options': 'SAMEORIGIN',
  'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'; frame-ancestors 'self'", 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', 'cross-origin-resource-policy': 'same-origin' } });
const FILE_AWAY = { 'E-FILE-MISSING': 'The original is not available at present. The administrator has been notified. The record and its figures are unchanged.',
  'E-STORE-ENDED': 'The storage of the platform is not available at present: files cannot be uploaded or opened. The administrator has been notified. Nothing is lost.',
  'E-STORE-BUSY': 'The storage does not answer at present. Please try again in a few minutes.' };
export const fileLabels = () => Object.values(FILE_AWAY);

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
const clearNext = `${NEXT_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0`;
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

// the numbers beside the names of the menu: for the CPA what waits for the CPA, for a client the to-dos
const badges = (n, client, unread = 0) => (client ? { confirm: n.todo, messages: unread } : { messages: unread, inbox: n.inbox, bookkeeping: n.lines, costs: n.areas, confirm: n.confirm + n.exceptions, decisions: n.decisions + n.answered });

// a refused sign-in in words; E-SIGNIN-UNBOUND of a person who is no client shows the identifier that the Owner needs
const SIGNIN = { 'E-CLIENT-LIMIT': 'The hours of use of this month are used up. You can come in again next month, or as soon as your CPA raises the limit.',
  'E-CLIENT-DISABLED': 'This account is disabled. Please contact your CPA.', 'E-CLIENT-BOUND': 'This e-mail address now belongs to another Google account. Please ask your CPA to enter your address again.',
  'E-COMPANY-ARCHIVED': 'This company is archived. Please contact your CPA.', 'E-COMPANY-FROZEN': 'This company is being changed by the CPA. Please try again later.' };
export const signinRefusal = (code) => SIGNIN[code] ?? 'This Google account cannot sign in. Please contact your CPA.';
export const signinLabels = () => Object.values(SIGNIN);
const SUPPORT = `<p>Questions: ${supportLink}</p>`;

const YEAR_NAMES = { AR_AGING: 'Accounts receivable aging', AP_AGING: 'Accounts payable aging',
  TRIAL_BALANCE: 'Trial balance', GL_DETAIL: 'General ledger detail', CHART_OF_ACCOUNTS: 'Chart of accounts' };

// The Home page of one company (UL-031, OD-110): what the tools answer (a: page_reads.js), the matters in their order, the one
// asked for (on) or the first, and the answer to a question ({ key, text })
async function companyHome(a, c, n, csrf, { on, ask, foot, client, ai, look }) {
  const company_id = c.company_id;
  const [st, ps, intake, wl, pay] = ['settings', 'proposals', 'intake', 'worklist', 'payroll'].map((k) => a.got(k));
  if (!wl.ok) return { body: notice(`The overview is not available: ${unknown(wl.code)}.`, 'bad') + foot };
  const o = wl.overview;
  // the year chosen at the top of the page; "All" shows the papers of the two newest. A row with a name of its own shows data; the others show a word of the page
  const years = (a.all || !o.year ? o.years : [o.year]).map((y) => ({ ...y, rows: y.rows.map((r) => ({ name: r.name ?? YEAR_NAMES[r.kind] ?? words(r.kind), data: !!r.name,
    months: r.slots.map((s) => ({ month: s.end.slice(0, 7), state: s.state })) })) }));
  const d = { client, store: c.store ?? '', unread: c.unread ?? 0, st, n, docs: o.documents, years, year: a.year, all: a.all, accounts: o.accounts, intake, night_backup: o.night_backup, proposals: ps.proposals ?? [],
    // the remittances to the CRA are among the deadlines already
    deadlines: o.deadlines ?? [], notices: o.notices ?? [], letters: o.letters ?? 0, sales: { drafts: o.sale_drafts ?? 0, reminders: o.sale_reminders ?? 0 }, bills: o.bills_wait ?? 0, clarify: o.lines_clarify ?? 0, files: o.bank_files ?? 0, dividends: o.dividends ?? [], invoices: (o.invoices ?? []).filter((x) => a.all || x.period_end === a.year?.end), payroll: (pay.open ?? []).filter((x) => !x.code.startsWith('REMITTANCE')) };
  const list = matters(d);
  const mine = list.filter((m) => m.mine !== false);
  const current = mine.find((m) => m.key === on) ?? mine[0];
  const x = { exceptions: n.exc, decision: n.dec, years: a.years, todos: client && n.todos.ok ? `<ul>${n.todos.open.filter((t) => t.state === 'OPEN').slice(0, 5).map((t) => `<li>${titleHtml(t)}</li>`).join('')}</ul>` : '' };
  x.notices = noticesHtml(a.got('notices'), csrf, company_id, client);
  // OD-115: the six areas show one fiscal year, the one chosen, else the present one
  x.areas = areasHtml({ c, d, year: a.year, costs: a.got('costs'), tax: a.got('tax'), outputs: a.got('outputs'), pay, csrf });
  if (current?.key === 'readings') x.record = await a.call('extraction_get', { company_id, record_id: n.conf.records[0].record_id });
  if (current?.key === 'proposals') {
    const [first, ...more] = d.proposals;
    const p = await a.call('proposal_get', { company_id, proposal_id: first.proposal_id });
    x.proposalBody = (p.ok ? `<h3>${escapeHtml(words(p.kind))} proposal</h3>${proposalHtml(p, csrf, company_id, first.proposal_id).body}` : '')
      + (more.length ? `<h3>The others</h3><ul>${more.map((q) => `<li><a href="/app/p/${escapeHtml(company_id)}/${escapeHtml(q.proposal_id)}">${escapeHtml(words(q.kind))}</a> `
        + `<span translate="no">${escapeHtml(q.content?.memo ?? '')}</span></li>`).join('')}</ul>` : '');
  }
  const free = ask?.key === 'free';
  const q = { chips: CHIPS, ...(ask ? { free, asked: free ? ask.text : CHIPS.find(([k]) => k === ask.key)[1], answer: answer(ask.key, ask.text, { c, d, list, x }) } : {}) };
  return { list, hero: heroHtml(c, d, list, current, undefined, look), body: homeHtml({ c, d, list, current, x, csrf, q, foot, ai }),
    headers: x.record?.ok ? { 'content-security-policy': CONFIRM_CSP } : {} };
}

// One proposal: the approval binds the content hash shown under the technical details
function proposalHtml(p, csrf, cid, pid) {
  if (p.held) return heldPaper(cid);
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
// the steps of the upload are read by a script, not shown: each stop answers it in its own form (upload_view.js)
const uploading = (request) => request.method === 'POST' && new URL(request.url).pathname.startsWith('/app/upload/');
export async function handleWeb(request, deps) {
  try {
    return await answerWeb(request, deps);
  } catch (x) {
    if (x !== USED_UP) throw x;
    if (uploading(request)) return uploadStop('E-CLIENT-LIMIT', pageLang(request));
    return page('Monthly limit reached', `<p>${signinRefusal('E-CLIENT-LIMIT')}</p>${SUPPORT}`, 403, {}, { look: cookieOf(request, LOOK_COOKIE), lang: pageLang(request), here: '/app/' });
  }
}
async function answerWeb(request, { db, env, fetchImpl, origin, wake, seal, sync, notifyKey, store, permit, sealKey, aiReady, outlook }) {
  let ctx = {};  // the signed-in user's page frame: the menu, the company shown and what waits in it
  const look = cookieOf(request, LOOK_COOKIE);
  const lang = pageLang(request);
  const ai = Object.hasOwn(AI, cookieOf(request, AI_COOKIE)) ? cookieOf(request, AI_COOKIE) : '';
  let here = '/app/';  // the page a change of the look comes back to
  let refusedForm = null;  // full pass (R-289): what the person had sent when the last step was refused; the form of the page gets it back
  const html = (title, body, status = 200, extra = {}) => page(title, refusedForm ? formState(body, refusedForm) : body, status, extra, { ...ctx, look, lang, here, ai });
  const lead = (next, set = []) => onward(next, { lang, look: lookOf(look), link: textIn('Continue', lang), cookies: set });
  const url = new URL(request.url);
  const path = url.pathname;
  if (request.method === 'GET' && path === '/app/signin') {
    const state = randomToken(32);
    const browser = randomToken(32);
    const g = await googleRedirect(env, origin, state, '/app/callback');
    const r = await db.webLoginBegin(await sha256Hex(state), await sha256Hex(browser), g.nonce, g.verifier);
    if (!r.ok) return html('Unavailable', '<p>TaxFinanceAI is being updated. Try again later.</p>', 503);
    const out = to(g.url, { 'set-cookie': `${LOGIN_COOKIE}=${browser}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600` });
    const next = url.searchParams.get('to') ?? '';
    if (BACK.test(next) && next !== '/app/') out.headers.append('set-cookie', `${NEXT_COOKIE}=${encodeURIComponent(next)}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600`);
    else if (cookieOf(request, NEXT_COOKIE)) out.headers.append('set-cookie', clearNext);
    return out;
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
    // step 6 (OD-170): an unknown Google account while registration is open; the page of the registration has a cookie of its own and no session
    if (!s.ok && s.code === 'E-REGISTER-OPEN') return lead('/app/register', [`${REGISTER_COOKIE}=${token}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=900`, clearLogin, clearNext]);
    if (!s.ok && SIGNUP_CODES.has(s.code)) return html('No access yet', `<p>${signupRefusal(s)}</p>${SUPPORT}`, 403, { 'set-cookie': clearLogin });
    if (!s.ok && s.code === 'E-SIGNIN-UNBOUND') {
      return html('No access yet', `<p>This Google account has no access to TaxFinanceAI. If you are a client, ask your CPA to enter exactly the address you sign in with${id.email ? ':' : '.'}</p>${id.email ? `<p><strong translate="no">${escapeHtml(id.email)}</strong></p>` : ''}`
        + `<p><a class="button" href="/app/signin">${icon('signout')}Sign in with another account</a></p><details><summary>For the CPA</summary><p>Identifier of this Google account: <code>${escapeHtml(id.subject)}</code></p></details>${SUPPORT}`, 403, { 'set-cookie': clearLogin });
    }
    if (!s.ok) return html('Sign-in refused', `<p>${signinRefusal(s.code)}</p>${SUPPORT}`, 403, { 'set-cookie': clearLogin });
    // D2-02: this response ends a navigation that Google started (cross-site). A browser does not send a SameSite=Strict
    // cookie on a redirect in that chain, so a 303 to /app/ arrived without the new session and showed the sign-in page
    // again. A same-origin page that opens /app/ itself starts a new, same-site navigation that carries the cookie; the
    // session cookie stays SameSite=Strict.
    // R-224: that page shows nothing and leads straight to the page that was asked for
    let next = '';
    try {
      next = decodeURIComponent(cookieOf(request, NEXT_COOKIE));
    } catch {
      next = '';
    }
    return lead(BACK.test(next) ? next : '/app/', [`${COOKIE}=${token}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${SESSION_SECONDS}`, clearLogin, clearNext]);
  }

  if (request.method === 'GET') {
    // OD-078, OD-081: the style sheet, typefaces and background engraving of every page (no company data)
    const asset = lookAsset(path);
    if (asset) return asset;
    // the installed application: manifest, icons, the device's worker and the page script (no company data)
    const own = deviceAsset(path, langOf('', url.searchParams.get('lang')));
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

  if (request.method === 'GET' && path === '/app/assets/upload.js') {
    // step 6: the script of the box that takes files (no company data)
    return new Response(uploadScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  if (request.method === 'GET' && path === '/app/assets/attest.js') {
    // FU-32, R1A2-REV-007: the field rule check of the Trace view's attestation reason, F-157 (no company data)
    return new Response(attestScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  if (request.method === 'GET' && path === '/app/assets/form.js') {
    // step 7 (R-250; F-468 to F-478): the checks of the forms for customers, suppliers, products and taxes, while they are typed (no company data)
    return new Response(formScript(), { status: 200, headers: { 'content-type': 'text/javascript; charset=utf-8',
      'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
  }

  if (request.method === 'GET' && (path === '/app/assets/home.js' || path === '/app/assets/zh.js' || path === '/app/assets/zht.js')) {
    // OD-110: the Home page's copy button, and the Chinese texts of the form messages (no company data)
    return new Response(path === '/app/assets/home.js' ? homeScript() : formsScript(path === '/app/assets/zht.js' ? 'zht' : 'zh'), { status: 200, headers: {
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

  // step 6 (OD-170): the terms of the platform, for everybody, and the one page on which a registration is finished
  if (request.method === 'GET' && path === '/app/terms') {
    here = path;
    return html('Terms and privacy', termsHtml((await db.webTerms()).terms));
  }
  if (path === '/app/register') {
    const begun = cookieOf(request, REGISTER_COOKIE);
    if (!begun) return to('/app/');
    const over = `${REGISTER_COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0`;
    const ended = (r) => html('No access yet', `<p>${signupRefusal(r)}</p><p><a class="button" href="/app/signin">${icon('signout')}Sign in with Google</a></p>`, 403, { 'set-cookie': over });
    const begunSha = await sha256Hex(begun);
    const shown = async (r) => {
      const f = await db.webRegisterForm(begunSha);
      if (!f.ok) return ended(f);
      here = path;
      return html('Create an account', (r ? notice(signupRefusal(r), 'bad') : '') + signupHtml(f, await csrfOf(begun)), r ? 409 : 200);
    };
    if (request.method === 'GET') return shown();
    if (request.method !== 'POST' || crossSite) return html('Refused', '<p>Cross-site request refused.</p>', 403);
    const form = await request.formData().catch(() => null);
    if (!form || String(form.get('csrf') ?? '') !== await csrfOf(begun)) return html('Refused', '<p>The form has expired. Reload the page.</p>', 403);
    const input = signupInput(form);
    if (!input) return shown({ code: 'E-INPUT' });
    const fresh = randomToken(32);
    const r = await db.webRegister(begunSha, await sha256Hex(fresh), await sha256Hex(await csrfOf(fresh)), input);
    if (!r.ok) return SIGNUP_CODES.has(r.code) ? ended(r) : shown(r);
    return lead('/app/clients', [`${COOKIE}=${fresh}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${SESSION_SECONDS}`, over]);
  }

  const token = cookieOf(request);
  // R-224: after the sign-in the browser goes on to the page of this address
  const wanted = path + url.search;
  const asked = request.method === 'GET' && wanted !== '/app/' && BACK.test(wanted) && (viewOf(path) || path === '/app/') ? `?to=${escapeHtml(encodeURIComponent(wanted))}` : '';
  const signIn = () => html('TaxFinanceAI', '<p>Your companies, their documents and what waits for you.</p>'
    + `<p><a class="button" href="/app/signin${asked}">${icon('signout')}Sign in with Google</a></p>`);
  if (!token && request.method === 'GET') return signIn();
  const tokenSha = await sha256Hex(token);
  const cookies = [];
  let denied = false;  // the last step was refused because it is the CPA's
  let sent = null;  // the form that arrived with this request
  let refusal = null;  // the last answer of the database, when it was a refusal
  const call = async (tool, input) => {  // identity from the session, re-checked per call
    const r = await db.webCall(tokenSha, tool, input);
    refusal = r?.ok === false ? r : null;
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
  let formYear;  // the year of the page a form came from

  // One page of the application, with one request to the database for everything it shows (R-030). After a decision or a refusal
  // the same page comes back with a line on top, so that nobody has to find the way back (UL-035): note = { text, kind: ok | bad,
  // status, entry, more: the finished part of a page that explains the line }
  const show = async (path, note = {}, url = new URL(origin)) => {
    const status = note.status ?? 200;
    here = path + url.search;
    if (denied && note.kind === 'bad') note = { ...note, text: 'Only the CPA can do this.' };
    refusedForm = sent && note.kind === 'bad' && !denied ? { action: new URL(request.url).pathname, form: sent, refusal: note.why ?? refusal, says: reasonIn(textIn(note.text, lang)) } : null;
    const top = notice(note.text, note.kind ?? 'ok') + (note.next ? `<p><a class="button quiet" href="/app/?company=${note.next}">${icon('home')}What waits next</a></p>` : '') + (note.more ?? '');
    const shown = (co) => ({ id: co.company_id, name: co.legal_name, code: co.code, archived: !!co.archived, marked: co.test_company === true });
    const cpaOnly = (view) => html(outlineTitle(view), outlineHtml(view), 403);  // R-219: readable, grey and without any record
    const missing = () => html('Not found', '<p>This page or record does not exist, or it belongs to another company.</p>'
      + `<p><a class="button" href="/app/">${icon('home')}Home</a></p>`, 404);
    const v = viewOf(path);
    if (!v) return request.method === 'GET' && !(await db.webSessionGet(tokenSha)).ok ? signIn() : missing();
    const kept = keptYears(cookieOf(request, YEAR_COOKIE));
    const chosen = yearOfUrl(url) ?? formYear;
    const answered = await db.webPage(tokenSha, { ...pageRequest(v, url), years: kept, ...(chosen ? { year: chosen } : {}),
      ...(request.method === 'GET' && request.headers.get('x-tfai-poll') === '1' ? { auto: true } : {}) });
    if (!answered.ok) {
      if (['E-WEB-SESSION', 'E-BINDING-MISMATCH'].includes(answered.code)) return signIn();
      if (answered.code === 'E-CLIENT-LIMIT') throw USED_UP;
      if (answered.code === 'E-PAGE-IDLE') return new Response(null, { status: 409, headers: { 'cache-control': 'no-store' } });  // read by the page's own script, not shown
      return html('Unavailable', `<p>TaxFinanceAI is not available now: ${unknown(answered.code)}.</p>`, 503);
    }
    const a = pageAnswer(answered, call);
    const { got, company: co, year: y } = a;
    const { name, cid, id } = v;
    const mine = a.companies.filter((x) => ['OWNER', 'CPA', 'CLIENT'].includes(x.role));  // all companies of the CPA, one of a client
    const n = waitingOf(got);
    ctx = { csrf, view: MENU_OF[name] ?? name, client: a.client ?? (mine.length > 0 && mine.every((x) => x.role === 'CLIENT')), companies: mine.map(shown),
      mayOpen: !a.account || !!a.account.may_open, rights: { holder: co?.holder !== false, cpaDoes: co?.cpa_does === true, suspended: a.account?.suspended === true, reader: co?.role === 'ADMIN' }, admin: a.account?.administrator === true && a.account.edition === 'PLATFORM' };
    const oneReport = name === 'reports' && !reportQuery(url).made;  // a report is of one fiscal year; the files that were made are listed for all
    if (co) {
      ctx = { ...ctx, store: co.store ?? '', company: shown(co), counts: badges(n, ctx.client, name === 'messages' ? 0 : co.unread ?? 0), years: { years: a.years, year: y, all: a.all, every: EVERY_YEAR.has(name) && !oneReport, one: a.all && (ONE_YEAR.has(name) || oneReport) } };
      // a year that the user named in the address stays for this company
      if (request.method === 'GET' && yearOfUrl(url) && (a.all || y?.name === chosen)) cookies.push(choiceCookie(YEAR_COOKIE, keepYear(kept, co.company_id, chosen))['set-cookie']);
    }
    // step 6: the files of this company lie in the platform's Drive; its waiting jobs go on while somebody works, and an ended storage is said on every page
    if (co?.store) store?.wanted();
    const stored = (co?.store === 'ENDED' ? storeNotice('ENDED') : '')
      + (co?.role === 'ADMIN' ? `<p class="notice warn"><span>Open for reading until</span> ${escapeHtml(when(co.until))}. <span>Each page you open is listed for the CPA.</span></p>` : '');
    const viewed = (title, r) => html(title, stored + top + r.body, note.status ?? r.status, r.headers ?? (r.body.includes(' data-upload ') ? { 'content-security-policy': UPLOAD_CSP } : {}));
    const owner = !ctx.client;
    // step 6: what the pages of the areas need to know of the company and its reader
    const area = () => ({ csrf, cid, client: ctx.client, store: co.store ?? '', own: ctx.rights.holder, inbox: got('intake')?.roots?.INBOX?.folder_id, years: a.years, y, all: a.all, release: owner && !!co.store && co.role === 'CPA' && ctx.rights.holder });
    if (name === 'status') {
      const link = owner ? dailyLogLink(env.DAILY_LOG_URL) : null;
      // NFR-017: the company's books-and-records location from its accepted settings
      const st = got('settings');
      const loc = recordsLocation(st?.ok ? st.accepted?.content : null);
      const records = co ? `<h2>Where the records are kept</h2><dl>${loc.items.map(([k, x]) => `<dt>${escapeHtml(k)}</dt><dd>${escapeHtml(words(x))}</dd>`).join('')}</dl>`
        + `${loc.required ? '<p><strong>CRA records arrangement required.</strong></p>' : loc.arrangement ? `<p><span>CRA permission</span>: <span translate="no">${escapeHtml(loc.arrangement)}</span></p>` : ''}` : '<p>No company.</p>';
      return html('Status', `${top}${co ? logHtml(got('log')) : ''}`
        + (link ? `<p><a class="button quiet" href="${escapeHtml(link)}" rel="noopener noreferrer" target="_blank">${icon('link')}Open the Daily Log of the project</a></p>` : '')
        + `${owner ? backupStatusHtml(got('backups')) : ''}${records}`, status);
    }
    if (name === 'clients') {  // Owner order of 2026-12-25: one line for each company and its client
      if (!owner) return cpaOnly('clients');
      const r = clientsHtml(got('clients'), csrf, { mayOpen: ctx.mayOpen, companies: mine });
      return viewed('Companies and clients', { ...r, body: offersHtml(got('offers'), csrf) + r.body });
    }
    if (name === 'overview') return owner ? viewed('Overview', overviewHtml(got('overview'))) : cpaOnly(name);
    if (name === 'aiuse') return owner ? viewed('AI use', aiUseHtml(got('costs'), csrf)) : cpaOnly(name);
    if (name === 'admin') {  // step 6 (R-221): only the administrator of the platform; nobody else learns that the page exists
      const platform = got('platform');
      return platform?.ok ? viewed('Administration', adminHtml({ platform, cpas: got('cpas'), access: got('access'), aiReady }, csrf)) : missing();
    }
    // Owner order of 2026-12-25: installation and notifications, for both kinds of users
    if (name === 'device') return html('App and notifications', top + deviceHtml(notifyKey, csrf), status);
    if (name === 'home') {
      // FU-33 (c): an archived company is hidden from the list unless shown (company_list include_archived)
      const archived = url.searchParams.get('archived') === '1';
      const gone = mine.filter((x) => x.archived).map((x) => `<li><span translate="no">${escapeHtml(x.legal_name)}</span> <small>archived, read-only</small> <a href="/app/c/${escapeHtml(x.company_id)}/reset">Reset, archive or delete</a></li>`).join('');
      const foot = !owner ? '' : `<section>${archived ? `<h2>Archived companies</h2>${gone ? `<ul>${gone}</ul>` : '<p>No archived company.</p>'}` : ''}<p>${archived
        ? '<a href="/app/">Hide archived companies</a>' : '<a href="/app/?archived=1">Show archived companies</a>'}</p></section>`;
      if (!co) return html('Home', `${top}${owner && ctx.mayOpen ? `<p>No company yet.</p><p><a class="button" href="/app/clients">${icon('company')}Add a company</a></p>` : '<p>No company is open to this account. Please contact your CPA.</p>'}${foot}`, status);
      const home = await companyHome(a, co, n, csrf, { on: url.searchParams.get('on'), ask: note.ask, foot, client: ctx.client, ai, look: lookOf(look) });
      const group = url.searchParams.get('window');
      if (home.list && Object.hasOwn(GROUPS, group)) return html(GROUPS[group][0], top + groupHtml(co.company_id, home.list, group), status);
      ctx = { ...ctx, hero: home.hero };
      return html('Home', stored + top + home.body, status, home.headers);
    }
    if (!co) return missing();
    if (name === 'proposal') {
      const p = got('proposal');
      return p.ok ? viewed(`${words(p.kind)} proposal`, proposalHtml(p, csrf, cid, id)) : missing();
    }
    if (!owner && (name === 'reset' || name === 'tasks')) return cpaOnly(name);
    if (name === 'settings') {
      const r = await settingsPage(a.call, cid, csrf, note.entry, co.code, { client: ctx.client, url });
      const card = ctx.rights.holder ? outlookCard(got('mail'), outlook, { csrf, cid }) : '';  // step 7 (OD-206): the owner's own mailbox
      const body = r.body + card + documentsPanel(got('documents'), area());
      return viewed('Settings', { ...r, body, ...(card ? { headers: { 'content-security-policy': outlookCsp(body.includes(' data-upload ') ? UPLOAD_CSP : HEADERS['content-security-policy']) } } : {}) });
    }
    // step 6: the areas that the Owner asked for on 2026-12-28 (R-226 to R-230), the people of a company, messages and leaving
    if (name === 'banking') return viewed('Banking', bankingHtml(got('banking'), area()));
    if (name === 'cra') return viewed('CRA', craHtml(got('notices'), got('files'), area()));
    if (name === 'slips') return viewed('Tax slips received', slipsHtml(got('files'), area()));
    if (name === 'reports') {
      const q = reportQuery(url);
      if (!q.inside) return viewed('Company reports', reportHtml({ report: got('report'), outputs: got('outputs') }, q, { ...area(), lang }));
      return viewed('Company reports', packHtml(got('inside'), q, { ...area(), lang, company: co.legal_name, typed: note.typed }));
    }
    if (name === 'messages') {
      const r = got('messages');
      if (r?.ok && r.unread) await call('message_seen', { company_id: cid });
      return viewed('Messages', messagesHtml(r, { csrf, cid }));
    }
    if (name === 'people') return viewed('People', peopleHtml({ people: got('people'), offers: got('offers'), access: got('access'), change: got('change') }, { csrf, cid, client: ctx.client, admin: ctx.admin, marked: co.test_company === true, platform: a.account?.edition === 'PLATFORM', store: !!co.store }));
    if (name === 'leave') return viewed('Download everything or leave', leaveHtml(got('leave'), { csrf, cid }));
    if (name === 'reset') return viewed('Reset, archive or delete', await resetPage(a.call, cid, csrf, co));
    if (name === 'inbox') {
      let st = got('intake');
      // Owner, 2026-12-25: a client may put or replace a file at any time, so each visit looks for new files, at most once in 15
      // minutes; a page that only asks again by itself is not a visit
      if (st.ok && st.binding && !ctx.rights.suspended && !ctx.rights.reader && request.headers.get('x-tfai-poll') !== '1' && !RUNNING.has(st.request?.state) && !(Date.now() - Date.parse(st.request?.requested_at ?? 0) < 900000)) {
        const r = await call('inbox_recheck', { company_id: cid });
        denied = false;
        if (r.ok) {
          wakeAfter('inbox_recheck', r);
          st = await call('intake_status', { company_id: cid });
        }
      }
      wakeAfter('intake_status', st);
      return viewed('Inbox', inboxPage(st, got('files'), csrf, cid, filesQuery(url), { client: ctx.client, y, all: a.all, years: a.years, store: co.store ?? '', own: ctx.rights.holder }));
    }
    if (name === 'processed') return viewed('Processed', processedPage(got('files'), csrf, cid, filesQuery(url), { y, all: a.all, own: ctx.client || ctx.rights.holder }));
    if (name === 'ledger') return viewed('Ledger and comparison', ledgerHtml(got('papers'), got('rec'), csrf, cid, { y, client: ctx.client, asked: recQuery(url) }));
    // WP-03 (FU-11 item 0): Confirmation, Worklist and exceptions, Trace
    // R-031: one page for what needs an answer: the readings, the to-dos and the open exceptions. The former address of the
    // Worklist shows the same page, so that links, notifications and the return after a to-do stay where they are.
    if (name === 'confirm' || name === 'exceptions') {
      const list = confirmListHtml(n.conf, cid);
      const rest = exceptionsHtml(n.exc, got('disp'), n, got('worklist'), cid, owner);
      return viewed('Confirmation', { status: Math.max(list.status ?? 200, rest.status), body: list.body + todosHtml(n.todos, csrf, cid, owner, co.store ?? '') + rest.body });
    }
    if (name === 'record') {
      const r = confirmRecordHtml(got('record'), csrf, cid);
      return viewed('Confirmation', { ...r, headers: r.status === 200 ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'decisions') {
      const r = decisionsHtml(n.dec, cid, csrf, a.years);
      return viewed('Decisions', { ...r, body: answeredHtml(n.todos, csrf, cid) + r.body });
    }
    // WP-14 (FU-40 to FU-46): payroll, one fiscal year or one pay period
    if (name === 'payroll') {
      const files = kindFilesHtml(got('intake'), got('files'), csrf, cid, { back: 'payroll', title: 'Timesheets in the Inbox', none: 'No timesheet in the Inbox.', done: true, years: a.years,
        says: 'Only an accepted timesheet is used. Its pay slip is then calculated and written to the folder Processed.' });
      return viewed('Payroll', payrollHtml(got('payroll'), csrf, cid, files + checkHtml('payroll', got('check'), csrf, cid, { y, owner }), y));
    }
    if (name === 'period') return viewed('Pay period', periodHtml(got('payroll'), csrf, cid));
    if (name === 'invoices') {  // WP-13 (FU-47 to FU-50)
      const { side } = invoiceQuery(url);
      const r = invoicesHtml(got('invoices'), csrf, cid, side, y);
      const news = kindFilesHtml(got('intake'), got('files'), csrf, cid, { back: 'invoices', title: 'New invoices in the Inbox', none: 'No new invoice.', keep: { side }, years: a.years,
        says: 'Only an accepted invoice is copied to the folder Processed under its standard name and counts in the reports.' });
      ctx.part = side;
      return viewed(side === 'EXPENSE' ? 'Purchases' : 'Sales and payments', { ...r, body: partsHtml(cid, side, 'invoices') + billStrip(got('bills'), cid, side) + matchPanel(csrf, cid, side, y, a.years) + marksHtml(got('documents'), marksQuery(url), cid, side, ctx.client) + news + checkHtml('invoices', got('check'), csrf, cid, { y, owner }) + r.body });
    }
    if (name === 'records') {  // next version, step 7 (R-250, R-251): customers, suppliers, products, sales taxes, look and texts
      const q = tradeQuery(url);
      ctx.part = tradePart(q.kind);
      return viewed(tradeTitle(q.kind), tradeHtml({ trade: got('trade'), record: got('record'), account: accountHtml(got('account'), cid) }, csrf, cid, q, { lang, typed: note.typed }));
    }
    if (name === 'sales') {  // next version, step 7 (R-253 to R-257): invoices, quotes and recurring invoices that are made here
      const q = saleQuery(url);
      ctx.part = 'INCOME';
      return viewed(saleTitle(q.kind), saleHtml({ sale: got('sale'), record: got('record') }, csrf, cid, q, { lang, typed: note.typed }));
    }
    if (name === 'payments') {  // next version, step 7 (R-258 to R-262): payments of both sides, credits, refunds, write-offs, bank lines, statements of account
      const q = settleQuery(url);
      ctx.part = q.side ?? 'INCOME';
      return viewed(settleTitle(q), settleHtml({ settle: got('settle'), record: got('record'), statement: got('statement') }, csrf, cid, q, { lang, typed: note.typed }));
    }
    if (name === 'bills') {  // next version, step 7 (R-262, R-266): the bills in the books, what is to be paid, and the papers that wait
      const q = billQuery(url);
      ctx.part = got('record')?.side ?? q.side ?? 'EXPENSE';
      return viewed(billTitle(q), billHtml({ bills: got('bills'), record: got('record') }, csrf, cid, q, { lang, typed: note.typed }));
    }
    if (name === 'entries') {  // next version, step 7 (R-263 to R-265): all transactions, entered by a person or booked from invoices, bills and bank lines
      const q = entryQuery(url);
      ctx.part = 'bookkeeping';
      return viewed(entryTitle(q), entryHtml({ entries: got('entries'), record: got('record'), choices: got('choices') }, csrf, cid, q, { lang, typed: note.typed, years: a.years }));
    }
    if (name === 'accounts') {  // next version, step 7 (R-267): the accounts of the books with balance, CRA code and number of entries
      const q = accountsQuery(url);
      ctx.part = 'bookkeeping';
      return viewed(accountsTitle(q), accountsHtml({ accounts: got('accounts'), record: got('record') }, csrf, cid, q, { lang, typed: note.typed }));
    }
    if (name === 'compare') {  // next version, step 7 (R-267, R-274): the books against the last statement of each account
      ctx.part = 'bookkeeping';
      return viewed('Reconcile', compareHtml(got('compare'), cid, { lang, csrf, typed: note.typed }));
    }
    if (name === 'change') {  // next version, step 7 (R-269): the change from the earlier books to own books on the first day of a fiscal year
      ctx.part = 'bookkeeping';
      return viewed(CHANGE_TITLE, changeHtml(got('change'), cid, changeQuery(url), { lang, csrf, typed: note.typed, years: a.years }));
    }
    // next version, step 7 (R-273): what the company can give to its shareholders, the plan of a dividend, and what was declared
    if (name === 'dividends') return viewed(DIVIDEND_TITLE, dividendHtml(got('dividends'), cid, dividendQuery(url), { csrf, typed: note.typed }));
    if (name === 'match') {  // next version, step 7 (OD-200 to OD-206): the press for the invoices of the Inbox and their list
      const q = matchQuery(url);
      ctx.part = q.side ?? 'EXPENSE';
      return viewed('Match invoices', matchHtml(got('match'), csrf, cid, q, { y, years: a.years, client: ctx.client, store: !!co.store, company: co.legal_name, intake: got('intake'), typed: note.typed, left: note.refusal?.left }));
    }
    if (name === 'costs') {  // WP-17 (FU-51 to FU-54)
      const r = costsHtml(got('costs'), csrf, cid, { areas: got('areas')?.areas ?? [], client: ctx.client, y, years: a.years, original: url.searchParams.get('original') ?? '' });
      return viewed('Office and vehicle', { ...r, headers: r.frame ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'gst') return viewed('GST/HST', gstHtml(got('gst'), csrf, cid));  // WP-18 (FU-55 to FU-59)
    if (name === 'review') {  // next version, step 4: the review of the invoices, one after the other
      if (ctx.client) return cpaOnly(name);
      const { source_id: asked } = reviewQuery(url);
      // an invoice that was made here (R-254) is not a file to review: its own page opens
      if (asked && got('review')?.ok && got('review').review?.invoice?.source_id !== asked && (await a.call('sale_list', { company_id: cid, kind: 'INVOICE', id: asked })).ok) return to(`/app/c/${cid}/sales?kind=invoices&id=${asked}`);
      const r = reviewHtml(got('review'), csrf, cid, reviewQuery(url), y, note);
      return viewed('Review of the invoices', { ...r, headers: r.status === 200 ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'wave') {  // next version, step 4: the import of a whole year
      if (ctx.client) return cpaOnly(name);
      const r = importHtml(got('wave'), csrf, cid, { y, years: a.years });
      return viewed('Import the year', { ...r, headers: r.frame ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'book') {  // next version, step 4: the lines of the statements and their one confirmation (OD-161)
      const r = bookkeepingHtml(got('book'), csrf, cid, bookkeepingQuery(url), { y, years: a.years, docs: got('docs')?.documents ?? [], bad: note.bad ?? [], typed: note.typed });
      return viewed('Bookkeeping', { ...r, headers: r.frame ? { 'content-security-policy': CONFIRM_CSP } : {} });
    }
    if (name === 'rates') return viewed('Exchange rates', ratesHtml(got('rates'), csrf, cid));  // next version, step 4 (OD-160)
    if (name === 'calendar') return viewed('Calendar', calendarHtml(got('calendar'), csrf, cid));  // WP-11 (FU-60 to FU-63)
    if (name === 'registers') return viewed('Registers', registersHtml(got('registers'), csrf, cid, registerQuery(url).q, note.typed ?? null, y));  // WP-15 (FU-64 to FU-72); after a refusal the form shows what was typed (note.typed)
    if (name === 'tasks') return viewed('AI tasks', tasksHtml({ ...await tasksRead(url, cid, a.call), steps: got('steps') }, csrf, cid, co.legal_name));  // WP-07 (FU-6, FU-12, FU-22, FU-23)
    if (name === 'cpa' || name === 'workpapers') {  // the CPA area; its old second address still works
      return viewed('CPA area', papersHtml({ tax: got('tax'), out: got('outputs'), check: got('check'), lock: got('lock'), set: got('set'), compare: got('compare'), review: got('review'), letters: got('letters') }, workpapersHtml(got('papers'), cid).body, csrf, cid, { owner, y, typed: note.typed, refusal: note.refusal, earlier: earlierHtml(got('earlier'), area()) }));
    }
    if (name === 'wp') return viewed('Working paper', workpaperHtml(got('paper'), cid));
    return viewed('Trace', traceHtml(got('trace'), cid, csrf));
  };
  // Step 6 (R-213): one file of the platform's Drive. The database gives a ticket for exactly this file and this person; it is used at once here and
  // never leaves the server. The bytes pass through and are not kept. What does not exist, belongs to another company or is not released
  // gives one and the same answer.
  const file = path.match(/^\/app\/c\/([^/]+)\/file\/([^/]+)$/);
  if (request.method === 'GET' && file) {
    const inFrame = { 'x-frame-options': 'SAMEORIGIN', 'content-security-policy': HEADERS['content-security-policy'].replace("frame-ancestors 'none'", "frame-ancestors 'self'") };
    const none = (code) => (['E-FILE-MISSING', 'E-STORE-ENDED', 'E-STORE-BUSY'].includes(code) ? html('File not available', `<p>${FILE_AWAY[code]}</p>`, 409, inFrame)
      : html('Not found', '<p>This page or record does not exist, or it belongs to another company.</p>', 404, inFrame));
    if (!UUID_RE.test(file[1]) || !/^pf_[0-9a-f]{32}$/.test(file[2]) || !store) return none();
    const t = await call('document_open', { company_id: file[1], file_id: file[2] });
    if (['E-WEB-SESSION', 'E-BINDING-MISMATCH'].includes(t.code)) return signIn();
    if (!t.ok) return none(t.code);
    let f;
    try {
      f = await store.redeem(t.ticket);
    } catch (x) {
      return none(x?.code === 'E-STORE-ENDED' ? x.code : 'E-STORE-BUSY');
    }
    return f ? fileAnswer(f) : none('E-FILE-MISSING');
  }
  // Step 7 (R-250, F-494): the logo of the company, and the lines of a CSV file that were left, with their reasons
  const logo = path.match(/^\/app\/c\/([^/]+)\/logo$/);
  const left = path.match(/^\/app\/c\/([^/]+)\/records\/([^/]+)$/);
  if (request.method === 'GET' && (logo || left)) {
    const [, company_id, name] = logo ?? left;
    const id = name?.replace(/\.csv$/, '');
    if (!UUID_RE.test(company_id) || (left && !UUID_RE.test(id))) return show(path);
    const f = await tradeFile(url, company_id, id, call);
    return ['E-WEB-SESSION', 'E-BINDING-MISMATCH'].includes(f.code) ? signIn() : f.bytes ? fileAnswer(f) : show(path);
  }
  // Step 7 (R-255): the paper of a quote or an invoice as it is stored, in the frame beside its record
  const drawn = path.match(/^\/app\/c\/([^/]+)\/paper\/([^/]+)$/);
  if (request.method === 'GET' && drawn) {
    if (!UUID_RE.test(drawn[1]) || !UUID_RE.test(drawn[2])) return show(path);
    const f = await saleFile(url, drawn[1], drawn[2], call);
    return ['E-WEB-SESSION', 'E-BINDING-MISMATCH'].includes(f.code) ? signIn() : f.ok ? paperAnswer(f.html) : show(path);
  }
  // Step 6 (R-231): one part of everything a company has here. The download is one that this account began itself; the archive is made while it is read
  const taken = path.match(/^\/app\/c\/([^/]+)\/leave\/([^/]+)\/([0-9]{1,4})$/);
  if (request.method === 'GET' && taken) {
    const [, company_id, leave_id, part] = taken;
    if (!UUID_RE.test(company_id) || !UUID_RE.test(leave_id) || !store) return show(path);
    const l = await call('leave_get', { company_id });
    if (['E-WEB-SESSION', 'E-BINDING-MISMATCH'].includes(l.code)) return signIn();
    if (!l.ok || l.leave?.leave_id !== leave_id || !l.leave.parts.some((x) => x.part === Number(part))) return show(path);
    try {
      const f = await store.archive(company_id, leave_id, Number(part));
      return new Response(f.stream, { status: 200, headers: { 'content-type': 'application/zip', 'content-disposition': `attachment; filename="${f.name.replace(/[^\x20-\x7e]|["\\%;]/g, '_')}"; filename*=UTF-8''${encodeURIComponent(f.name).replace(/['()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)}`,
        'cache-control': 'private, no-store', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', 'cross-origin-resource-policy': 'same-origin' } });
    } catch (x) {
      return html('File not available', `<p>${FILE_AWAY[x?.code === 'E-STORE-ENDED' ? x.code : 'E-STORE-BUSY']}</p>`, 409);
    }
  }
  // Step 6 (OD-168): Google comes back with the permission of the account that the administrator chose for the storage of the platform
  if (request.method === 'GET' && path === '/app/drive/callback') {
    const again = driveReturn(url);
    if (again) return lead(again);
    const r = await driveFinish(url, cookieOf(request, LOGIN_COOKIE), { call, db, env, origin, fetchImpl, permit });
    if (r?.ok) store?.soon();
    cookies.push(clearLogin);
    const res = r ? await show('/app/admin', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }) : await show('/app/drive/callback');
    for (const x of cookies) res.headers.append('set-cookie', x);
    return res;
  }
  // Step 7 (OD-206): Microsoft comes back with the permission to read the owner's own Outlook mailbox
  if (request.method === 'GET' && path === '/app/outlook/callback') {
    const again = driveReturn(url);
    if (again) return lead(again);
    const r = await outlookFinish(url, cookieOf(request, LOGIN_COOKIE), { call, db, way: outlook });
    cookies.push(clearLogin);
    const res = r ? await show(`/app/c/${outlookCompany(url)}/settings`, { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }) : await show(path);
    for (const x of cookies) res.headers.append('set-cookie', x);
    return res;
  }
  // the page with the choices of this request that the browser keeps
  const withCookies = (r) => { for (const x of cookies) r.headers.append('set-cookie', x); return r; };
  if (request.method === 'GET') return withCookies(await show(path, {}, url));
  const session = token ? await db.webSessionGet(tokenSha) : { ok: false };
  if (!session.ok) return uploading(request) ? uploadStop('E-WEB-SESSION', lang) : html('Signed out', '<p>Sign in again.</p>', 403);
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
      return uploading(request) ? uploadStop('E-WEB-FORM', lang) : html('Refused', '<p>The form has expired. Reload the page.</p>', 403);
    }
    if (YEAR_NAME.test(String(form.get('page_year') ?? ''))) formYear = String(form.get('page_year'));
    form.delete('page_year');
    sent = form;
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
    const offered = path.match(/^\/app\/people\/([a-z]+)$/);
    if (offered) {  // step 6 (R-057): the answer to a company that is offered; the company is not one of this account yet
      const r = await offerPost(offered[1], form, { call });
      if (r) return show('/app/clients', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) });
    }
    const spent = path.match(/^\/app\/ai-use\/([a-z]+)$/);
    if (spent) {  // step 6 (R-217, R-218): the own key of an AI service; it is encrypted here at once and never shown again
      const r = await aiUsePost(spent[1], form, { call, sealKey: (key) => sealKey?.(session.user_id, key) ?? null });
      return r ? show('/app/ai-use', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }) : show(path);
    }
    if (path === '/app/drive/connect') {  // step 6: the administrator goes to the sign-in at Google with the account of the storage
      const r = await driveBegin(String(form.get('purpose') ?? ''), { call, db, env, origin });
      if (!r) return show(path);
      return r.url ? to(r.url, { 'set-cookie': `${LOGIN_COOKIE}=${r.browser}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600` }) : refused('/app/admin', 'TaxFinanceAI is being updated. Try again later.', 503);
    }
    const platform = path.match(/^\/app\/admin\/([a-z]+)$/);
    if (platform) {
      const r = await adminPost(platform[1], form, { call });
      return r ? show('/app/admin', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }) : show(path);
    }
    if (path === '/app/device/notify') {
      // the page's own script asks; the answer is read by it, not shown
      const r = await call('device_set', { endpoint: String(form.get('endpoint') ?? ''), on: String(form.get('on') ?? '') });
      return new Response(null, { status: r.ok ? 204 : 409, headers: { 'cache-control': 'no-store' } });
    }
    const cid = String(form.get('company_id') ?? '');
    if (!UUID_RE.test(cid)) return html('Refused', '<p>Malformed request.</p>', 400);
    const at = (view) => `/app/c/${cid}/${view}`;
    const land = (view, r) => show(at(view), { text: r.text, more: r.more, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409, why: r.why }) }, new URL(r.view, new URL(at(view), origin)));
    if (path === '/app/outlook/connect') {  // step 7: the owner goes to the sign-in at Microsoft with their own mailbox
      const r = await outlookBegin(cid, { call, db, way: outlook });
      if (!r) return show(path);
      return r.url ? to(r.url, { 'set-cookie': `${LOGIN_COOKIE}=${r.browser}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600` }) : refused(at('settings'), r.text);
    }
    if (path === '/app/outlook/disconnect') {
      const r = await outlookEnd({ call });
      return r ? show(at('settings'), { text: r.text }) : show(path);
    }
    // step 6 (R-212, R-222): the three steps of the box that takes files; the page's script reads the answer
    const up = path.match(/^\/app\/upload\/([a-z]+)$/);
    if (up && store) {
      const r = await uploadPost(up[1], form, cid, { call, store, origin, lang });
      if (r) return new Response(JSON.stringify(r), { status: 200, headers: { 'content-type': 'application/json', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
    }
    if (path === '/app/ask') {
      // OD-110: a question to the Home page, answered by fixed rules (ask.js); it is neither stored nor logged
      const key = String(form.get('ask') ?? '');
      const text = String(form.get('q') ?? '').trim().slice(0, 300);
      const known = CHIPS.some(([k]) => k === key) || (key === 'free' && text);
      return show('/app/', known ? { ask: { key, text } } : {}, new URL(`/app/?company=${cid}`, origin));
    }
    if (path === '/app/notices/set') {  // R-135: a letter of the CRA confirmed, corrected, settled or opened again; the Home page comes back
      const r = await noticePost(form, cid, { call });
      if (form.get('back') === 'cra') return land('cra', r);
      return show('/app/', { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(`/app/?company=${cid}`, origin));
    }
    // step 6: the forms of the new areas; each is one K3 tool of the web channel, which decides
    const person = path.match(/^\/app\/people\/([a-z]+)$/);
    if (person) {
      const r = await peoplePost(person[1], form, cid, { call });
      // whoever took their own access away, or gave the company to somebody, may not open it any more
      if (r) return r.ok && form.get('own') === '1' ? show('/app/clients', { text: r.text }) : land('people', r);
    }
    const talk = path.match(/^\/app\/messages\/([a-z]+)$/);
    if (talk) {
      const r = await messagePost(talk[1], form, cid, { call });
      if (r) return land('messages', r);
    }
    const made = path.match(/^\/app\/reports\/([a-z]+)$/);
    if (made) {
      const r = await reportPost(made[1], form, cid, { call }) ?? await reportsPost(made[1], form, cid, { call });
      if (r) return land('reports', r);
    }
    const paper = path.match(/^\/app\/documents\/([a-z]+)$/);
    if (paper) {
      const r = await documentPost(paper[1], form, cid, { call });
      if (r) return land('settings', r);
    }
    const away = path.match(/^\/app\/leave\/([a-z]+)$/);
    if (away) {
      const r = await leavePost(away[1], form, cid, { call });
      if (r?.left) {  // the access has ended; the session goes with it
        await db.webSessionClose(await sha256Hex(token));
        ctx = {};
        return html('Signed out', `<p>${r.text}</p><p>Your CPA sees that your access has ended. The records stay with the CPA for the time the law requires.</p>`, 200, { 'set-cookie': `${COOKIE}=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0` });
      }
      if (r) return land('leave', r);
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
    if (path === '/app/settings/fill') {  // R-051: the open form filled from the papers; nothing is stored
      const r = await fillPost(form, cid, { call });
      if (r) return show(at('settings'), { text: r.text, entry: r.entry, ...(r.ok ? {} : { kind: 'bad', status: 409 }) });
    }
    if (path === '/app/settings/number') {  // R-052: another number of an account from a day on
      return land('settings', await numberPost(form, cid, { call }));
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
      const page = ['processed', 'invoices', 'payroll'].find((k) => k === form.get('back')) ?? 'inbox';
      const r = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
      if (r.ok) wakeAfter('intake_request', r);
      return land(page, { view: backView(form, page), ok: r.ok, text: !r.ok ? `Not started: ${intakeRefusal(r)}.` : r.coalesced ? 'The Inbox is being processed already.' : 'The Inbox is being processed. The files appear here within a few minutes.' });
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
    // Owner order of 2026-12-25: the forms of the pages Inbox, Worklist, Ledger and comparison and Working papers, and the four checks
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
    const whole = path.match(/^\/app\/import\/([a-z]+)$/);
    if (whole) {
      const r = await importPost(whole[1], form, cid, { call });
      if (r) return land('import', r);
    }
    const lines = path.match(/^\/app\/lines\/([a-z]+)$/);
    if (lines) {
      const r = await linesPost(lines[1], form, cid, { call });
      if (r) return show(at('bookkeeping'), { text: r.text, more: r.more, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409, bad: r.bad, why: r.why }) }, new URL(`${at('bookkeeping')}${r.view}`, origin));
    }
    // next version, step 7 (R-268): a file of the bank that could not be taken over as it stands, and the answer of a person
    const bankFile = path.match(/^\/app\/bankfiles\/([a-z]+)$/);
    if (bankFile) {
      const r = await bankFilePost(bankFile[1], form, cid, { call });
      if (r) return show(at('bookkeeping'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(at('bookkeeping'), origin));
    }
    // … the year-end entries and what was confirmed and has no entry yet (R-266, R-275)
    const closing = path.match(/^\/app\/yearend\/([a-z]+)$/);
    if (closing) {
      const r = await yearEndPost(closing[1], form, cid, { call });
      if (r) return show(at('reconcile'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(`${at('reconcile')}${r.view}`, origin));
    }
    // … the change to own books in five steps (R-269)
    const over = path.match(/^\/app\/change\/([a-z]+)$/);
    if (over) {
      const r = await changePost(over[1], form, cid, { call });
      if (r) return show(at('change'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(`${at('change')}${r.view}`, origin));
    }
    // … the comments and the PDF of the internal reports (R-272), and the dividend plan with what was declared (R-273)
    const inside = path.match(/^\/app\/inside\/([a-z]+)$/);
    if (inside) {
      const r = await packPost(inside[1], form, cid, { call });
      if (r) return show(at('reports'), { text: r.text, more: r.more, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(`${at('reports')}${r.view}`, origin));
    }
    const dividend = path.match(/^\/app\/dividends\/([a-z]+)$/);
    if (dividend) {
      const r = await dividendPost(dividend[1], form, cid, { call });
      if (r) return show(at('dividends'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(`${at('dividends')}${r.view}`, origin));
    }
    if (path === '/app/papers/generate') return land('cpa', await papersPost(form, cid, { call }));
    if (path === '/app/papers/lock') return land('cpa', await lockPost(form, cid, { call }));
    // next version, step 4: the decision on one invoice; the page that follows shows the next one
    const seen = path.match(/^\/app\/review\/([a-z]+)$/);
    if (seen) {
      const r = await reviewPost(seen[1], form, cid, { call });
      if (r) return show(at('review'), { text: r.text, more: r.more, ...(r.ok ? {} : { kind: 'bad', status: 409, typed: r.typed, refusal: r.refusal }) }, new URL(r.view, origin));
    }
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
    // R-242: the choice between two readings of a document that differ
    if (path === '/app/extraction/choose') {
      const rec = String(form.get('record_id') ?? '');
      const here = UUID_RE.test(rec) ? at(`confirm/${rec}`) : at('confirm');
      const c = chooseInput(form);
      if (c.refused === 'PAGE') return show(here, { text: 'The choice was not recorded: enter the page on which you found the value.', kind: 'bad', status: 400, why: { field: c.field } });
      if (c.refused) return refused(here, c.refused === 'NONE' ? 'Choose the right reading of at least one value.' : unknown(c.refused), 400);
      const r = await call('reading_choose', { company_id: cid, ...c.input });
      if (!r.ok) return show(here, { text: `The choice was not recorded: ${reviewRefusal(r)}.`, kind: 'bad', status: 409, why: r.key ? { ...r, field: [...form.keys()].filter((k) => /^key_/.test(k) && form.get(k) === r.key).map((k) => k.replace('key_', 'seen_'))[0] } : r });
      return done(at(`confirm/${r.record_id}`), 'The choice is recorded. Both readings stay in the history.');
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
    // next version, step 7 (OD-202): the earlier invoices get their number and amount as file name
    if (path === '/app/processed/rename') {
      const r = await renamePost(form, cid, { call });
      return show(at('processed'), { text: r.text, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // next version, step 7: one form of the page Match invoices
    const press = path.match(/^\/app\/match\/([a-z]+)$/);
    if (press) {
      const r = await matchPost(press[1], form, cid, { call });
      if (r?.woke) wakeAfter(r.woke.tool, r.woke.r);
      if (r) return show(at('match'), { text: r.text, more: r.more, typed: r.typed, refusal: { left: r.left }, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // next version, step 7 (R-253 to R-257): the paper of what is typed in the form, which stores nothing, and the steps of a quote or an invoice
    if (path === '/app/sales/paper') {
      const r = await salePreview(form, cid, { call, lang });
      if (r) return paperAnswer(r.html, r.ok ? 200 : 409);
    }
    const sale = path.match(/^\/app\/sales\/([a-z]+)\/([a-z]+)$/);
    if (sale) {
      const r = await salePost(sale[1], sale[2], form, cid, { call });
      if (r) return show(at('sales'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // next version, step 7 (R-258 to R-261): a payment, a credit, a refund, a write-off. While a person types, the script asks for the same form with its figures (live)
    const settle = path.match(/^\/app\/payments\/([a-z]+)\/([a-z]+)$/);
    const paid = path.match(/^\/app\/paid\/([a-z]+)\/([a-z]+)$/);  // the same for what goes to a supplier (R-262)
    const booked = path.match(/^\/app\/bills\/([a-z]+)\/([a-z]+)$/);
    const typing = form.get('live') === '1';
    const alive = (r) => new Response(localize(withYear(r.html, formYear), lang), { status: r.ok ? 200 : 409, headers: HEADERS });
    const after = (r, page) => show(at(page), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    if (settle || paid) {
      const [, kind, action] = settle ?? paid;
      const side = settle ? 'INCOME' : 'EXPENSE';
      const live = action === 'check' && typing ? await settleLive(kind, form, cid, String(form.get('csrf')), { call, lang, side }) : null;
      if (live) return alive(live);
      const r = await settlePost(kind, action, form, cid, { call, side });
      if (r) return after(r, 'payments');
    }
    if (booked) {
      const live = booked[2] === 'check' && typing ? await billLive(booked[1], form, cid, String(form.get('csrf')), { call, lang }) : null;
      if (live) return alive(live);
      const r = await billPost(booked[1], booked[2], form, cid, { call });
      if (r) return after(r, 'bills');
    }
    const entered = path.match(/^\/app\/entries\/([a-z]+)\/([a-z]+)$/);
    if (entered) {
      const live = entered[2] === 'check' && typing ? await entryLive(entered[1], form, cid, String(form.get('csrf')), { call, lang }) : null;
      if (live) return alive(live);
      const r = await entryPost(entered[1], entered[2], form, cid, { call });
      if (r) return after(r, 'transactions');
    }
    const account = path.match(/^\/app\/accounts\/([a-z]+)$/);
    if (account) {
      const live = account[1] === 'check' && typing ? await accountsLive(form, cid, String(form.get('csrf')), { call, lang }) : null;
      if (live) return alive(live);
      const r = await accountsPost(account[1], form, cid, { call });
      if (r) return after(r, 'accounts');
    }
    // next version, step 7 (R-250, R-251): one form of the records of Sales and payments and of Purchases
    const record = path.match(/^\/app\/records\/([a-z]+)\/([a-z]+)$/);
    if (record) {
      const r = await tradePost(record[1], record[2], form, cid, { call });
      if (r) return show(at('records'), { text: r.text, typed: r.typed, ...(r.ok ? {} : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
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
    // next version, step 4: an own exchange rate; K3 decides which rate counts
    const rate = path.match(/^\/app\/rates\/([a-z]+)$/);
    if (rate) {
      const r = await ratesPost(rate[1], form, cid, { call });
      if (r) return show(at('rates'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }) }, new URL(r.view, origin));
    }
    // WP-15: one form of the Registers page; each is one K3 tool of the web channel, which decides
    const reg = path.match(/^\/app\/registers\/([a-z]+)$/);
    if (reg) {
      const r = await registerPost(reg[1], form, cid, { call });
      if (r) return show(at('registers'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409, typed: r.typed }) }, new URL(r.view, origin));
    }
    // WP-16: the forms of the CPA area; K3 decides
    const cpa = path.match(/^\/app\/cpa\/([a-z]+)$/);
    if (cpa) {
      const r = await cpaPost(cpa[1], form, cid, { call }) ?? await setPost(cpa[1], form, cid, { call }) ?? await yearPost(cpa[1], form, cid, { call });
      if (r) return show(at('cpa'), { text: r.text, ...(r.ok ? { next: cid } : { kind: 'bad', status: 409 }), typed: r.typed, refusal: r.refusal }, new URL(r.view, origin));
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
  return html('Not found', '', 404);
}
