// Step 6 (OD-168, OD-169; R-215, R-217, R-221, R-222): the page Administration of the platform. Only the administrator gets it; for everybody
// else its address answers "Not found". It shows accounts, limits, the state of the platform's storage and the authorizations that a CPA
// gave, and no figure of a company of somebody else. The Google account of the storage is connected here; its permission is encrypted in the
// server and never comes to a page.
import { escapeHtml as e, randomToken, sha256Hex } from './util.js';
import { icon, notice, unknown, when } from './look.js';
import { data, field, get, hidden, option, select, text } from './invoice_view.js';
import { AI_ADMIN, AI_ADMIN_DONE, aiAdminHtml, aiRefusal, centsOf } from './ai_view.js';
import { driveClient, driveConsent, driveGrant } from './drive.js';
import { GOOGLE_AUTH } from './google.js';

// a browser holds the address that follows a form against form-action as well: only this page may lead to the sign-in at Google
export const ADMIN_CSP = `default-src 'self'; frame-ancestors 'none'; form-action 'self' ${new URL(GOOGLE_AUTH).origin}; base-uri 'none'`;
const PURPOSES = ['FILES', 'BACKUP'];
const CODES = {
  'E-STORE-DENIED': 'Google did not confirm the permission. Please connect the account again', 'E-STORE-SCOPE': 'the permission for the files of this program was not given. Connect the account again and leave the box ticked',
  'E-STORE-SAME-ACCOUNT': 'the copies need a Google account of their own, not the one that holds the files', 'E-STORE-KEY': 'the key for encrypting is not set in this installation',
  'E-STORE-PERMISSION': 'the permission was withdrawn or has expired', 'E-STORE-DISCONNECTED': 'the connection was ended on this page', 'E-STORE-REPLACED': 'another account was connected',
  'E-STORE-BUSY': 'Google does not answer at present. Please try again in a few minutes', 'E-STORE-DRIVE': 'Google Drive did not accept the request. Please try again in a few minutes', 'E-STORE-REFUSED': 'Google Drive refused the request',
  'E-CLIENT-GMAIL': 'this is not a Google e-mail address', 'E-PERSON-GMAIL-TAKEN': 'this address is in use already',
  'E-INPUT': 'an entry is not valid', 'E-INPUT-NUMBER': 'enter a whole number', 'E-INPUT-TEXT': 'enter at least three characters',
  'E-INPUT-MISSING': 'an entry is missing', 'E-INPUT-NOCHANGE': 'this is the state already', 'E-NOT-FOUND': 'this account does not exist', 'E-TERMS-MISSING': 'enter the terms first; without them nobody can register', 'E-AI-PRICE': 'enter the price of this model first',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-CONNECT-STALE': 'the request is unknown, expired or from another browser. Start again',
};
export const adminRefusal = (r) => CODES[r?.code] ?? (/^E-AI-/.test(r?.code ?? '') ? aiRefusal(r) : unknown(r?.code));
const DRIVE = { FILES: ['Storage of the files', 'All files of the companies on the platform lie in this account. The program sees only what it stored there itself.'],
  BACKUP: ['Encrypted copies', 'Every night a copy of each file goes into this account. It must be another account than the one above.'] };
const WAY = { DIRECT: 'Straight from the browser to the storage', SERVER: 'Through the server, which keeps nothing' };
const DONE = { ...AI_ADMIN_DONE, settings: 'The settings of the platform are saved.', opening: 'The setting of the registration is saved.', ai: 'The setting of the platform\'s AI is saved.', terms: 'The new version of the terms is in force. It applies to everybody who registers from now on.', limit: 'The storage limit is saved.', admit: 'The CPA is admitted and can sign in with this address.', leave: 'The admission is ended. The companies and their records stay.',
  suspend: 'The account is suspended. It can still read and export.', reopen: 'The account works again.', disconnect: 'The connection is ended. Uploading and opening of files stop until an account is connected.', connected: 'The Google account is connected.' };
export const adminLabels = () => [CODES, WAY, DONE].flatMap((x) => Object.values(x)).concat(Object.values(DRIVE).flat());

const MB = 1048576;
const mb = (bytes) => new Intl.NumberFormat('en-CA', { maximumFractionDigits: 1 }).format(Number(bytes ?? 0) / MB);
const form = (csrf, action, body, label, ic, quiet = false) => `<form method="post" action="${action}">${hidden('csrf', csrf)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
const number = (name, label, value, hint, max = 7) => text(name, label, { hint, max, value: String(value ?? ''), pattern: '[0-9]+' });

function drivesHtml(p, csrf) {
  return PURPOSES.map((k) => {
    const d = (p.drives ?? []).find((x) => x.purpose === k);
    const on = d && !d.ended_at;
    const state = on ? `<span class="state accepted">Connected</span> <span>since ${e(when(d.connected_at))}</span>`
      : d ? `<span class="state rejected">Not connected</span> <span>since ${e(when(d.ended_at))}</span>: <span>${CODES[d.code] ?? unknown(d.code)}</span>` : '<span class="state">Not connected yet</span>';
    return `<section class="card"><h3>${DRIVE[k][0]}</h3><p>${state}</p><p class="hint">${DRIVE[k][1]}</p>`
      + form(csrf, '/app/drive/connect', hidden('purpose', k), on ? 'Connect another account' : 'Connect a Google account', 'link', on)
      + (on ? form(csrf, '/app/admin/disconnect', hidden('purpose', k), 'End the connection', 'no', true) : '') + '</section>';
  }).join('');
}

function filesHtml(f = {}) {
  return `<dl><dt>Files stored</dt><dd>${e(f.count ?? 0)} <span>(${mb(f.bytes)} MB)</span></dd><dt>Copied and up to date</dt><dd>${e(f.copied ?? 0)}</dd><dt>Last copy</dt><dd>${f.last_copy ? e(when(f.last_copy)) : 'None yet'}</dd>`
    + `<dt>Originals not available</dt><dd>${f.missing ? `<strong class="rose">${e(f.missing)}</strong>` : '0'}</dd>`
    + `${f.unchecked ? `<dt>Still to be looked at after a restore</dt><dd><strong>${e(f.unchecked)}</strong></dd>` : ''}</dl>`;
}

function settingsHtml(s, csrf) {
  return form(csrf, '/app/admin/settings', `<div class="fields">${number('storage_mb', 'Storage for one account (MB)', s.storage_mb, 'Holds for every account without a limit of its own')}`
    + `${select('upload_way', 'Way of an upload', Object.entries(WAY).map(([v, t]) => option([v, t]).replace('<option', `<option${v === s.upload_way ? ' selected' : ''}`)).join(''), 'The second way is for a browser that cannot send to the storage')}</div>`, 'Save', 'save');
}

const yesNo = (name, label, on, yes, no, hint) => select(name, label, [['false', no], ['true', yes]].map(([v, t]) => option([v, t]).replace('<option', `<option${String(!!on) === v ? ' selected' : ''}`)).join(''), hint);
// Registration without a CPA (OD-170): off until the administrator opens it; without terms it cannot be opened
function openingHtml(p, csrf) {
  const s = p.settings;
  const g = p.registration ?? {};
  return `<p>${s.self_registration ? '<span class="state accepted">Open</span>' : '<span class="state">Closed</span>'} <span>${s.self_registration ? 'Anybody with a Google account can create an account of their own.' : 'An unknown Google account sees a page that says so, and nothing about it is stored.'}</span></p>`
    + form(csrf, '/app/admin/opening', `<div class="fields">${yesNo('self_registration', 'Registration without a CPA', s.self_registration, 'Open', 'Closed')}${number('registrations_per_day', 'Registrations per day, at most', s.registrations_per_day, 'A protection against misuse', 4)}</div>`, 'Save', 'save')
    + `<p><span>Registered today:</span> ${e(g.today ?? 0)}</p>`
    + ((p.self ?? []).length ? `<table class="wide"><tr><th>Google e-mail address</th><th>Registered</th></tr>${p.self.map((x) => `<tr><td>${data(x.gmail)}</td><td>${e(when(x.registered_at))}</td></tr>`).join('')}</table>` : '')
    + `<details class="card" id="terms"${g.terms_version ? '' : ' open'}><summary>Terms and privacy</summary><p>${g.terms_version ? `<span>Version</span> ${e(g.terms_version)} · ${e(when(g.terms_at))} · <a href="/app/terms">Show the terms</a>` : 'No terms are published.'}</p>`
    + form(csrf, '/app/admin/terms', field('New version', (id) => `<textarea id="${id}" name="body" rows="14" minlength="200" maxlength="60000" required></textarea>`, 'Plain text. An empty line begins a paragraph, and a line that begins with # is a heading. Earlier versions are kept'), 'Publish this version', 'yes') + '</details>';
}
// The AI that the platform pays for (OD-172): off, and every account at 0, until the administrator changes it
const aiSettingsHtml = (s, csrf) => form(csrf, '/app/admin/ai', `<div class="fields">${yesNo('platform_ai', 'AI of the platform', s.platform_ai, 'On', 'Off', 'Off: no document is read at the cost of the platform')}${text('month_usd', 'Amount of all accounts together per month (US$)', { max: 9, value: ((s.ai_month_cents ?? 0) / 100).toFixed(2), pattern: '[0-9]{1,6}(\\.[0-9]{1,2})?' })}`
  + `${text('ai_model', 'Model', { max: 80, optional: true, value: s.ai_model ?? '', hint: 'As it stands in the list of prices below' })}</div>`, 'Save', 'save');
// the CPAs that users asked for and who are not here yet: one press admits them
const wantedHtml = (list, csrf) => (list.length ? `<section class="panel" id="wanted"><h3>CPAs that users asked for</h3><table class="wide"><tr><th>Name</th><th>Google e-mail address</th><th>Asked</th><th></th></tr>${list.map((w) => `<tr><td>${data(w.name)}</td><td>${data(w.gmail)}</td><td>${e(when(w.asked_at))}</td><td class="acts"><form method="post" action="/app/admin/admit" class="row">${hidden('csrf', csrf)}${hidden('gmail', w.gmail)}${hidden('name', w.name)}<button class="quiet">${icon('yes')}Admit</button></form></td></tr>`).join('')}</table></section>` : '');
// only how many records a company has, never one of them (R-221)
const recordsHtml = (list) => (list.length ? `<table class="wide"><tr><th>Company</th><th>Account</th><th class="num">Records</th></tr>${list.map((c) => `<tr><td>${data(c.code ?? '')}</td><td>${data(c.account ?? '')}</td><td class="num">${e(c.records)}</td></tr>`).join('')}</table>` : '<p>No company yet.</p>');

function accountsHtml(list, csrf) {
  if (!list.length) return '<p>No account holds a company on the platform yet.</p>';
  return `<table class="wide"><tr><th>Name</th><th class="num">Companies</th><th class="num">Used (MB)</th><th class="num">Limit (MB)</th><th></th></tr>${list.map((a) => `<tr><td>${data(a.name)}${a.suspended ? ' <span class="state rejected">Suspended</span>' : ''}</td><td class="num">${e(a.companies)}</td><td class="num">${mb(a.used_bytes)}</td>`
    + `<td class="num">${e(a.limit_mb)}${a.own_limit ? '' : ' <small>general limit</small>'}</td><td class="acts"><form method="post" action="/app/admin/limit" class="row">${hidden('csrf', csrf)}${hidden('user_id', a.user_id)}`
    + `<input type="text" name="storage_mb" value="${e(a.limit_mb)}" maxlength="7" pattern="[0-9]+" inputmode="numeric" required aria-label="Limit (MB)" autocomplete="off"><button class="quiet">${icon('save')}Save</button></form></td></tr>`).join('')}</table>`;
}

function cpasHtml(list, csrf) {
  const state = (c) => (c.suspended ? '<span class="state rejected">Suspended</span>' : c.admitted ? '<span class="state accepted">Admitted</span>' : '<span class="state">Works only in companies of others</span>');
  const reason = text('reason', 'Reason', { max: 400, hint: 'It stands in the log' });
  return `${list.length ? `<table class="wide"><tr><th>Name</th><th>Google e-mail address</th><th>State</th><th class="num">Companies held</th><th class="num">Added to</th><th>Signed in</th></tr>${list.map((c) => `<tr><td>${data(c.name)}</td><td>${data(c.gmail)}</td><td>${state(c)}</td><td class="num">${e(c.companies_held)}</td><td class="num">${e(c.companies_added_to)}</td><td>${c.signed_in ? 'Yes' : 'Not yet'}</td></tr>`).join('')}</table>` : '<p>No CPA yet.</p>'}`
    + `<details class="card" id="admit"${list.length ? '' : ' open'}><summary>Admit a CPA</summary><p class="hint">The CPA signs in with this Google account, opens companies and adds their users alone. No e-mail is sent.</p>`
    + form(csrf, '/app/admin/admit', `<div class="fields">${text('name', 'Name', { max: 120 })}${text('gmail', 'Google e-mail address', { max: 254 }).replace('type="text"', 'type="email"')}${text('allowance_usd', 'AI allowance per month (US$)', { max: 9, value: '0', pattern: '[0-9]{1,6}(\\.[0-9]{1,2})?', hint: '0 means none. You can change it at any time' })}</div>`, 'Admit', 'yes') + '</details>'
    + list.map((c) => `<details class="card"><summary>${data(c.name)}</summary>${form(csrf, c.suspended ? '/app/admin/reopen' : '/app/admin/suspend', `${hidden('user_id', c.user_id)}${reason}`, c.suspended ? 'Let the account work again' : 'Suspend the account', c.suspended ? 'yes' : 'no', true)}`
      + (c.admitted ? form(csrf, '/app/admin/leave', hidden('gmail', c.gmail), 'End the admission', 'no', true) + '<p class="hint">The CPA opens no further company. The present companies stay as they are.</p>' : form(csrf, '/app/admin/admit', `${hidden('gmail', c.gmail)}${hidden('name', c.name)}`, 'Admit', 'yes', true)) + '</details>').join('');
}

function accessHtml(list) {
  if (!list.length) return '<p>No company of a CPA is open to you at present. A CPA gives the authorization on the page People of the company.</p>';
  return `<table class="wide"><tr><th>Company</th><th>Read-only until</th><th>Given by</th><th>Reason</th></tr>${list.map((a) => `<tr><td><a href="/app/?company=${e(a.company_id)}" translate="no">${e(a.legal_name)}</a></td><td>${e(when(a.ends_at))}</td><td>${data(a.given_by)}</td><td>${data(a.reason)}</td></tr>`).join('')}</table>`;
}

// r: the answers of platform_settings, cpa_list and platform_access_list
export function adminHtml({ platform: p, cpas, access, aiReady }, csrf) {
  return { status: 200, headers: { 'content-security-policy': ADMIN_CSP }, body: `<h2>Storage</h2><div class="cards">${drivesHtml(p, csrf)}</div>${filesHtml(p.files)}${settingsHtml(p.settings, csrf)}`
    + `<h2>CPAs</h2>${wantedHtml(p.wanted ?? [], csrf)}${cpasHtml(cpas?.cpas ?? [], csrf)}<h2>Accounts and their storage</h2>${accountsHtml(p.accounts ?? [], csrf)}`
    + `<h2>AI</h2>${aiReady ? '' : notice('The key of the platform at the AI service is not set up on the server. Until then only accounts with a key of their own are served.', 'warn')}${aiSettingsHtml(p.settings, csrf)}${aiAdminHtml(p, csrf)}<h2>Registration</h2>${openingHtml(p, csrf)}<h2>Records per company</h2>${recordsHtml(p.companies ?? [])}`
    + `<h2>Companies open to you</h2><p class="hint">With the authorization of the CPA you can read such a company until the time shown, and change nothing. Each page you open is listed for the CPA.</p>${accessHtml(access?.open ?? [])}` };
}

const whole = (f, k) => (/^\d{1,9}$/.test(get(f, k)) ? Number(get(f, k)) : null);
const ACTIONS = {
  settings: (f) => ['platform_settings_set', { storage_mb: whole(f, 'storage_mb'), upload_way: get(f, 'upload_way') }],
  opening: (f) => ['platform_settings_set', { self_registration: get(f, 'self_registration') === 'true', registrations_per_day: whole(f, 'registrations_per_day') }],
  ai: (f) => ['platform_settings_set', { platform_ai: get(f, 'platform_ai') === 'true', ai_month_cents: centsOf(get(f, 'month_usd')), ...(get(f, 'ai_model') ? { ai_model: get(f, 'ai_model') } : {}) }],
  terms: (f) => ['terms_set', { body: get(f, 'body') }],
  ...AI_ADMIN,
  limit: (f) => ['account_limit_set', { user_id: whole(f, 'user_id'), storage_mb: whole(f, 'storage_mb') }],
  admit: (f) => ['cpa_admit', { gmail: get(f, 'gmail'), name: get(f, 'name') }],
  leave: (f) => ['cpa_admit', { gmail: get(f, 'gmail'), active: false }],
  suspend: (f) => ['account_suspend', { user_id: whole(f, 'user_id'), suspended: true, reason: get(f, 'reason') }],
  reopen: (f) => ['account_suspend', { user_id: whole(f, 'user_id'), suspended: false, reason: get(f, 'reason') }],
  disconnect: (f) => ['platform_drive_end', { purpose: get(f, 'purpose') }],
};
// deps: { call(tool, input) } -> { ok, text }; null: no such step, or not the administrator
export async function adminPost(action, f, { call }) {
  if (!Object.hasOwn(ACTIONS, action)) return null;
  const [tool, input] = ACTIONS[action](f);
  if (Object.values(input).includes(null)) return { ok: false, text: `Not done: ${CODES['E-INPUT-NUMBER']}.` };
  const cents = action === 'admit' && f.has('allowance_usd') ? centsOf(get(f, 'allowance_usd')) : undefined;  // the form of a new CPA asks for the amount (20.1)
  if (cents === null) return { ok: false, text: `Not done: ${aiRefusal({ code: 'E-AI-AMOUNT' })}.` };
  const r = await call(tool, input);
  const a = r.ok && cents !== undefined ? await call('ai_allowance_set', { user_id: r.cpa.user_id, month_cents: cents }) : r;
  if (r.ok) return a.ok ? { ok: true, text: DONE[action] } : { ok: false, text: 'The CPA is admitted, but the AI allowance was not saved. Enter it in the table of the accounts.' };
  return ['E-ADMIN-ONLY', 'E-EDITION'].includes(r.code) || (r.code === 'E-NOT-FOUND' && !(await call('platform_settings', {})).ok) ? null : { ok: false, text: `Not done: ${adminRefusal(r)}.` };
}

// The Google account of the storage. The state names the purpose, and its hash is what the database keeps, so the purpose cannot be changed on the way
const STATE = { FILES: 'drive-files-', BACKUP: 'drive-copies-' };
export async function driveBegin(purpose, { call, db, env, origin }) {
  if (!PURPOSES.includes(purpose) || !(await call('platform_settings', {})).ok) return null;
  const state = STATE[purpose] + randomToken(32);
  const browser = randomToken(32);
  const g = await driveConsent(env, origin, state);
  const r = await db.webLoginBegin(await sha256Hex(state), await sha256Hex(browser), g.nonce, g.verifier);
  return r.ok ? { url: g.url, browser } : { code: 'E-UNAVAILABLE' };
}
// The way back. Google starts this navigation, so the session cookie (SameSite=Strict) is not with it: a page of this site opens the same address again
export const driveReturn = (url) => (url.searchParams.get('go') === '1' ? null : `${url.pathname}?${new URLSearchParams([...url.searchParams, ['go', '1']])}`);
export async function driveFinish(url, browser, { call, db, env, origin, fetchImpl, permit }) {
  const no = (code) => ({ ok: false, text: `Not connected: ${adminRefusal({ code })}.` });
  const state = url.searchParams.get('state') ?? '';
  const purpose = PURPOSES.find((k) => state.startsWith(STATE[k]));
  if (!(await call('platform_settings', {})).ok) return null;
  const l = purpose ? await db.webLoginTake(await sha256Hex(state), await sha256Hex(browser)) : { ok: false };
  if (!l.ok) return no('E-CONNECT-STALE');
  const g = await driveGrant(env, origin, url.searchParams.get('code'), l, fetchImpl);
  if (g.error) return no(g.error);
  try {
    const kept = await permit?.(purpose, g.account, g.refresh);
    if (!kept) return no('E-STORE-KEY');
    const root_id = await driveClient({ token: async () => g.access, fetchImpl }).root(purpose);
    const r = await call('platform_drive_set', { purpose, sealed: kept.sealed, key_mark: kept.key_mark, account: g.account, root_id });
    return r.ok ? { ok: true, text: DONE.connected } : no(r.code);
  } catch (x) {
    return no(x?.code ?? 'E-STORE-BUSY');
  }
}
