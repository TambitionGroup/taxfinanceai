// The page Clients (Owner order of 2026-12-25): one line for each company with its code, its name, the Gmail address of its
// client and the hours of use of this month. Owners and CPAs open it. A client signs in with that address, sees that one company
// and reaches no AI. At the monthly limit the client is refused until the limit is raised or the next month begins. The code is the
// short name in the settings of the company; it is entered here only before the company has settings. Whoever may open companies adds
// as many as they need (R-201); the person who holds a company changes its client. K3 decides.
import { UUID_RE, escapeHtml as e } from './util.js';
import { greyFields } from './role_view.js';
import { LANGS } from './lang.js';
import { icon, unknown, when, words } from './look.js';
import { data, field, get, hidden, option, select, text } from './invoice_view.js';

const CODES = {
  'E-CLIENT-CODE': 'the company code is a capital letter followed by 1 to 11 capital letters, digits or hyphens, for example F012', 'E-CLIENT-CODE-TAKEN': 'another company has this code', 'E-CLIENT-GMAIL': 'this is not a Google e-mail address',
  'E-CLIENT-GMAIL-OWNER': 'this is the address of the CPA; a client needs an address of their own', 'E-CLIENT-GMAIL-TAKEN': 'another company has this address; one address belongs to one company', 'E-CLIENT-HOURS': 'enter the hours per month, a whole number from 0 to 744',
  'E-CLIENT-ASK': 'enter the days between two requests, a whole number from 0 to 90',
  'E-CLIENT-CODE-SETTINGS': 'this company has settings; change its short name there',
  'E-INPUT-NAME': 'enter the legal name of the company', 'E-INPUT-MISSING': 'an entry is missing', 'E-AUTH-ROLE': 'only the CPA can do this', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  'E-COMPANY-NAME-RESERVED': 'this name is the name of a folder of the system; enter the full legal name of the company',
};
export const clientRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
const SHARE = { SHARED: 'Shared', ADDING: 'Being shared', REMOVING: 'Access being withdrawn', REMOVED: 'Not shared' };
const STATE = { ACTIVE: 'Active', DISABLED: 'Sign-in disabled', LINKED: 'Active, has signed in', NONE: 'No client account', FULL: 'Monthly limit reached' };
const HELD = { DISABLED: 'While the sign-in is disabled, no reports and no invoices from e-mails are placed in the Inbox that this client shares.',
  FORMER: 'No reports and no invoices from e-mails are placed in the Inbox of this client, because it lies in the Google Drive of a person who has no access any more. Enter the link of the Inbox of the present client on the page Inbox, also when the folder is the same.' };
const NO_OPEN = 'This account works in the companies it was added to and opens none of its own.';
const OTHERS = 'Only the person who holds this company changes its client.';
export const clientLabels = () => [CODES, SHARE, STATE, HELD, { NO_OPEN, OTHERS }].flatMap((x) => Object.values(x));
const stateOf = (c) => (!c.gmail ? 'NONE' : c.state === 'DISABLED' ? 'DISABLED' : c.limit !== null && c.limit !== undefined && Number(c.used) >= c.limit ? 'FULL' : c.linked ? 'LINKED' : 'ACTIVE');

const CODE = '[A-Za-z][A-Za-z0-9\\-]{1,11}';
const fields = (c = {}) => (c.code_set ? field('Company code', (id) => `<output id="${id}" translate="no">${e(c.code ?? '')}</output>`, 'The short name in the company settings')
  : field('Company code', (id) => `<input type="text" id="${id}" name="code" value="${e(c.code ?? '')}" maxlength="12" pattern="${CODE}" required autocomplete="off" autocapitalize="characters">`, 'The short name of the company, for example F012'))
  + field('Google e-mail address of the client', (id) => `<input type="email" id="${id}" name="gmail" value="${e(c.gmail ?? '')}" maxlength="254" autocomplete="off">`, 'One address for one company; empty: no client account', true)
  + field('Hours allowed per month', (id) => `<input type="text" id="${id}" name="month_limit" value="${e(c.limit ?? '')}" maxlength="3" pattern="[0-9]{1,3}" inputmode="numeric" autocomplete="off">`, 'From 0 to 744; 0: the user cannot come in. Needed as soon as there is an address', true)
  + field('Days between two requests for a missing paper', (id) => `<input type="text" id="${id}" name="ask_days" value="${e(c.ask_days ?? '')}" maxlength="2" pattern="[0-9]{1,2}" inputmode="numeric" autocomplete="off">`, 'From 0 to 90; 0: the client is not asked by itself. A statement that is missing, or a cost without its invoice, becomes a to-do of the client', true)
  + select('language', 'Language of the e-mails', Object.entries(LANGS).map(([k, [n]]) => option([k, n]).replace('<option', `<option translate="no"${k === (c.language ?? 'zh') ? ' selected' : ''}`)).join(''));

// mayOpen: this account may open companies; companies: the user's companies with who holds them (company_list)
export function clientsHtml(r, csrf, { mayOpen = true, companies = [] } = {}) {
  if (!r.ok) return { status: r.code === 'E-AUTH-ROLE' ? 403 : 409, body: `<p>${e(clientRefusal(r))}</p>` };
  const form = (action, cid, body, label, ic, quiet = false) => `<form method="post" action="/app/clients/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
  const list = r.clients.filter((c) => !c.archived);
  const use = (c) => (c.gmail ? `${e(c.used)} / ${c.limit === null || c.limit === undefined ? '<span>no limit</span>' : e(c.limit)}` : '');
  const row = (c) => `<tr><td translate="no">${e(c.code ?? '')}</td><td><a href="/app/?company=${e(c.company_id)}" translate="no">${e(c.legal_name)}</a></td><td translate="no">${e(c.gmail ?? '')}</td><td class="num">${use(c)}</td><td><span class="state ${{ FULL: 'rejected', DISABLED: 'rejected', LINKED: 'accepted' }[stateOf(c)] ?? ''}">${STATE[stateOf(c)]}</span></td></tr>`;
  const foreign = new Set(companies.filter((x) => x.holder === false).map((x) => x.company_id));
  const card = (c) => (foreign.has(c.company_id) ? greyFields : (x) => x)(`<details class="card client"${c.code ? '' : ' open'}><summary><b translate="no">${e(c.code ?? '')} ${e(c.legal_name)}</b></summary>${form('save', c.company_id, `<div class="fields">${fields(c)}</div>`, 'Save', 'save')}${c.code_set ? `<p class="hint"><a href="/app/c/${e(c.company_id)}/settings">Open the settings of this company</a></p>` : ''}`
    + `${c.gmail ? `<dl><dt>Last use</dt><dd>${c.last_at ? e(when(c.last_at)) : 'Never'}</dd><dt>Use this month</dt><dd><span>${e(c.used)} hours of use, ${e(c.signins)} sign-ins, ${e(c.calls)} queries</span>${c.refused ? `, <span>${e(c.refused)} sign-ins refused at the limit</span>` : ''}</dd>`
      + `<dt>Folder Processed</dt><dd>${SHARE[c.share?.state] ?? 'Not shared'}</dd></dl>${c.state === 'DISABLED' ? form('enable', c.company_id, '', 'Enable the sign-in again', 'yes', true) : `${form('disable', c.company_id, '', 'Disable the sign-in', 'no', true)}<p class="hint">Ends every open session and stops sharing the folder Processed. All records stay.</p>`}` : ''}${c.inbox_held ? `<p class="notice warn">${c.state === 'DISABLED' ? HELD.DISABLED : HELD.FORMER}</p>` : ''}${foreign.has(c.company_id) ? `<p class="hint grey">${OTHERS}</p>` : ''}</details>`);
  return { status: 200, body: `<p class="lead">Each client signs in with one Google address and sees one company. A client has no access to the AI assistants.</p>`
    + `${list.length ? `<table class="wide"><tr><th>Code</th><th>Company</th><th>Google e-mail address</th><th class="num">Hours used this month / limit</th><th>State</th></tr>${list.map(row).join('')}</table><p class="hint">Used: the hours in which the client worked here this calendar month, counted in quarter hours. At the limit the client cannot come in until you raise it or the next month begins.</p>` : '<p>No company yet.</p>'}`
    + `<details id="add" open><summary>Add a company</summary>${mayOpen ? '' : `<p class="hint">${NO_OPEN}</p>`}${(mayOpen ? (x) => x : greyFields)(`<form method="post" action="/app/clients/create">${hidden('csrf', csrf)}<div class="fields">${text('legal_name', 'Legal name of the company', { max: 200 })}${fields()}</div><p><button>${icon('company')}Add the company</button></p></form>`)}</details>`
    + `<h2>Change a client</h2>${list.map(card).join('')}` };
}

// deps: { call(tool, input) } -> { text, ok }
export async function clientsPost(action, form, { call }) {
  const cid = get(form, 'company_id');
  const no = (r) => ({ ok: false, text: `Not done: ${clientRefusal(r)}.` });
  const entry = () => ({ ...(get(form, 'code') ? { code: get(form, 'code').toUpperCase() } : {}), gmail: get(form, 'gmail'), ...(get(form, 'month_limit') || get(form, 'gmail') ? { month_limit: get(form, 'month_limit') } : {}), ...(get(form, 'ask_days') ? { ask_days: get(form, 'ask_days') } : {}), language: get(form, 'language') });
  if (action === 'create') {
    const name = get(form, 'legal_name');
    if (!name) return no({ code: 'E-INPUT-NAME' });
    if (!new RegExp(`^${CODE}$`).test(get(form, 'code'))) return no({ code: 'E-CLIENT-CODE' });  // before anything is made
    const c = await call('company_create', { legal_name: name, code: get(form, 'code').toUpperCase() });  // the company with its code, or nothing
    if (!c.ok) return no(c);
    const { code, ...client } = entry();
    const r = client.gmail || client.month_limit ? await call('client_set', { company_id: c.company_id, ...client }) : { ok: true };  // a company needs no client
    return r.ok ? { ok: true, text: `The company is added. Complete its settings next.` } : { ok: false, text: `The company is added, but its client was not saved: ${clientRefusal(r)}.` };
  }
  if (!UUID_RE.test(cid)) return null;
  const input = { save: entry, enable: () => ({ active: 'true' }), disable: () => ({ active: 'false' }) }[action];
  if (!input) return null;
  const r = await call('client_set', { company_id: cid, ...input() });
  return r.ok ? { ok: true, text: { save: 'The client is saved.', enable: 'The client can sign in again.', disable: 'The sign-in is disabled. All records stay.' }[action] } : no(r);
}
