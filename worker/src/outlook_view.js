// Step 7 (OD-206; R-287): the owner connects their own Outlook mailbox on the page of the settings and disconnects it there. Only the owner of the
// installation gets the card (K3: tfai_mailbox_may); a CPA, a client and an added user see nothing of it. The sign-in runs at Microsoft; the permission
// that comes back can only read, is encrypted in the server (outlook.js) and never comes to a page. Nothing here reads a message.
import { UUID_RE, escapeHtml as e, randomToken, sha256Hex } from './util.js';
import { icon, unknown, when } from './look.js';
import { hidden } from './invoice_view.js';
import { MS_LOGIN } from './outlook.js';

// a browser holds the address that follows a form against form-action as well: only this page may lead to the sign-in at Microsoft
export const outlookCsp = (csp) => csp.replace("form-action 'self'", `form-action 'self' ${MS_LOGIN}`);
const DAY = 864e5;
const NOTICE_DAYS = 30;

// why the mailbox was not read; also on the page Inbox
export const OUTLOOK_FAULT = {
  'E-MAIL-LABEL': 'This folder does not exist in the mailbox yet. Create it in Outlook and move the invoices of this company into it.',
  'E-MAIL-SIGNIN': 'Microsoft asks for a new sign-in. The owner connects Outlook again in the settings.',
  'E-MAIL-KEY': 'The key for encrypting on the server was changed. The owner connects Outlook again in the settings.',
  'E-MAIL-SECRET': 'The registration at Microsoft is no longer valid. A new secret has to be entered on the server.',
  'E-MAIL-WIDE': 'The registration at Microsoft now holds a permission to change or send mail. This program only reads, so it does not use it. Remove that permission, or use a registration of its own.',
  'E-MAIL-ACCESS': 'Microsoft refused the access to this mailbox. The owner connects Outlook again in the settings.',
  'E-MAIL-BUSY': 'Microsoft does not answer at present. The mailbox is read again with the next look.',
  'E-MAIL-FOLDER': 'The invoices could not be saved: the account of the CPA cannot add files to the Inbox folder. Give it the right to edit.',
  'E-MAIL-BOX': 'The mailbox could not be read. The automation agent tries again each time the Inbox is read.',
};
const ENDED = { 'E-MAIL-DISCONNECTED': 'The connection was ended on this page.', 'E-MAIL-SIGNIN': 'Microsoft asks for a new sign-in.', 'E-MAIL-KEY': 'The key for encrypting on the server was changed.', 'E-MAIL-REPLACED': 'Another mailbox was connected.' };
const REFUSED = {
  'E-MAIL-DENIED': 'Microsoft did not confirm the permission. Connect Outlook again', 'E-MAIL-SCOPE': 'the permission to read mail was not given. Connect Outlook again and accept it',
  'E-MAIL-WIDE': 'the registration at Microsoft holds a permission to change or send mail, and this program only reads. Remove that permission, or use a registration of its own',
  'E-MAIL-SETUP': 'the registration at Microsoft is not entered on the server yet', 'E-MAIL-SECRET': 'the secret of the registration at Microsoft is wrong or has expired. Enter a new one on the server',
  'E-MAIL-BUSY': 'Microsoft does not answer at present. Please try again in a few minutes', 'E-CONNECT-STALE': 'the request is unknown, expired or from another browser. Start again', 'E-UNAVAILABLE': 'the system is being updated. Please try again later',
};
const CONNECTED = 'Outlook is connected. The folder of each company is read with the next look at the Inbox.';
const DISCONNECTED = 'Outlook is disconnected, and the permission is erased here. What was saved before stays.';
export const outlookLabels = () => [OUTLOOK_FAULT, ENDED, REFUSED].flatMap((x) => Object.values(x)).concat(CONNECTED, DISCONNECTED);
const no = (code) => ({ ok: false, text: `Not connected: ${REFUSED[code] ?? unknown(code)}.` });

// The secret of the registration has a last day (24 months at most): said thirty days before
function endsHtml(ends, today) {
  if (!ends) return '';
  const left = Math.round((Date.parse(ends) - Date.parse(today)) / DAY);
  if (left < 0) return `<p class="notice bad"><span>The secret of the registration at Microsoft expired on ${e(ends)}.</span> <span>Create a new secret at Microsoft and enter it on the server.</span></p>`;
  return left <= NOTICE_DAYS ? `<p class="notice warn"><span>The secret of the registration at Microsoft expires on ${e(ends)}.</span> <span>Create a new secret at Microsoft and enter it on the server before that day.</span></p>` : '';
}

// m: mail_connection_get; way: { ready, ends } of the server
export function outlookCard(m, way, { csrf, cid, today = new Date().toISOString().slice(0, 10) }) {
  if (!m?.ok || m.state === 'NO') return '';
  const on = m.state === 'CONNECTED';
  const form = (action, label, ic, quiet, off = false) => `<form method="post" action="/app/outlook/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}<button${quiet ? ' class="quiet"' : ''}${off ? ' disabled' : ''}>${icon(ic)}${label}</button></form>`;
  const state = on ? `<span class="state accepted">Connected</span> <span>since ${e(when(m.connected_at))}</span>` : m.state === 'ENDED' ? `<span class="state rejected">Not connected</span> <span>since ${e(when(m.ended_at))}</span>. <span>${ENDED[m.code] ?? ''}</span>` : '<span class="state">Not connected yet</span>';
  return `<section class="panel" id="outlook"><h2>Invoices from Outlook</h2><p>${state}</p>${on || way?.ready ? endsHtml(way?.ends, today) : ''}`
    + `${on ? `<dl class="tally"><dt>Mailbox</dt><dd translate="no">${e(m.account ?? '')}</dd><dt>Permission renewed</dt><dd>${e(when(m.used_at))}</dd>${way?.ends ? `<dt>Secret valid until</dt><dd>${e(way.ends)}</dd>` : ''}</dl>` : ''}`
    + '<p>The invoices of a company lie in a mail folder of its own. The server reads only these folders. It cannot send, move, change or delete a message.</p>'
    + `${(m.companies ?? []).length ? `<table class="wide"><tr><th>Company</th><th>Folder in Outlook</th><th>Last read</th><th class="num">E-mails saved</th></tr>${m.companies.map((c) => `<tr><td translate="no">${e(c.legal_name)}</td><td translate="no">${e(c.folder)}</td><td>${c.looked_at ? e(when(c.looked_at)) : 'Not read yet'}${c.code ? `<br><small>${OUTLOOK_FAULT[c.code] ?? OUTLOOK_FAULT['E-MAIL-BOX']}</small>` : ''}</td><td class="num">${e(c.saved ?? 0)}</td></tr>`).join('')}</table>`
      : '<p>No own company takes invoices from e-mail yet.</p>'}`
    + `<div class="row">${form('connect', on ? 'Connect another mailbox' : 'Connect Outlook', 'link', on, !way?.ready)}${on ? form('disconnect', 'Disconnect', 'no', true) : ''}</div>`
    + `${way?.ready ? '' : '<p class="hint">The registration at Microsoft is not entered on the server yet. After that Outlook can be connected here.</p>'}</section>`;
}
// what stands on the page Inbox of one company, beside the mailbox of Gmail; the address of the mailbox is not named there
export function outlookPanel(m) {
  const o = m?.outlook;
  return o?.folder ? `<h3 translate="no">Outlook</h3><dl class="tally"><dt>Folder in Outlook</dt><dd translate="no">${e(o.folder)}</dd><dt>Connection</dt><dd>${o.connected ? 'Connected' : 'Not connected'}</dd><dt>Last read</dt><dd>${o.looked_at ? e(when(o.looked_at)) : 'Not read yet'}</dd><dt>E-mails saved</dt><dd>${e(o.saved ?? 0)}</dd></dl>`
    + `${o.code ? `<p${o.code === 'E-MAIL-LABEL' ? '' : ' class="notice warn"'}>${OUTLOOK_FAULT[o.code] ?? OUTLOOK_FAULT['E-MAIL-BOX']}</p>` : ''}` : '';
}

// To the sign-in at Microsoft and back. The state names the company whose settings the page goes back to; the database keeps only its hash
const STATE = /^outlook-([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})-[A-Za-z0-9_-]{43}$/;
const allowed = async (call) => { const m = await call('mail_connection_get', {}); return m.ok && m.state !== 'NO'; };
export async function outlookBegin(cid, { call, db, way }) {
  if (!UUID_RE.test(cid) || !(await allowed(call))) return null;
  if (!way?.ready) return no('E-MAIL-SETUP');
  const state = `outlook-${cid.toLowerCase()}-${randomToken(32)}`;
  const browser = randomToken(32);
  const g = await way.consent(state);
  const r = await db.webLoginBegin(await sha256Hex(state), await sha256Hex(browser), g.nonce, g.verifier);
  return r.ok ? { url: g.url, browser } : no('E-UNAVAILABLE');
}
export const outlookCompany = (url) => STATE.exec(url.searchParams.get('state') ?? '')?.[1] ?? null;
export async function outlookFinish(url, browser, { call, db, way }) {
  if (!outlookCompany(url) || !(await allowed(call))) return null;
  const l = await db.webLoginTake(await sha256Hex(url.searchParams.get('state')), await sha256Hex(browser));
  if (!l.ok) return no('E-CONNECT-STALE');
  const g = await way.grant(url.searchParams.get('code'), l);
  if (g.error) return no(g.error);
  const r = await call('mail_connection_set', g);
  return r.ok ? { ok: true, text: CONNECTED } : no(r.code);
}
export async function outlookEnd({ call }) {
  const r = await call('mail_connection_end', {});
  return r.ok ? { ok: true, text: DISCONNECTED } : null;
}
