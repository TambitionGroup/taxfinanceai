// The page People of one company (OD-170; R-013, R-053 to R-058, R-148, R-168, R-185): who has access and since when, a person is added on
// one screen, an access is ended, the company is handed over by two people, the platform gets a permission to read for a limited time,
// and the user of a CPA asks for another CPA. No invitation is mailed: the page shows what the new person has to do. K3 decides.
import { UUID_RE, escapeHtml as e } from './util.js';
import { LANGS } from './lang.js';
import { icon, unknown, when, words } from './look.js';
import { data, field, get, hidden, option, select, text } from './invoice_view.js';

const CODES = {
  'E-PERSON-ROLE': 'this address belongs to the user of a CPA and cannot be a CPA here', 'E-PERSON-SUSPENDED': 'this account is suspended', 'E-PERSON-PRESENT': 'this person has access already', 'E-PERSON-GMAIL-TAKEN': 'this address is in use already',
  'E-CLIENT-GMAIL': 'this is not a Google e-mail address', 'E-CLIENT-GMAIL-OWNER': 'this is the address of a CPA; the user needs an address of their own', 'E-CLIENT-GMAIL-TAKEN': 'another company has this address; one address belongs to one company',
  'E-CLIENT-HOURS': 'enter the hours allowed per month, from 0 to 744; 0 means none', 'E-NOT-FOUND': 'this entry is not there any more', 'E-HOLDER-LEAVE': 'the person who holds the company cannot leave it; hand it over first',
  'E-HOLDER-PERSON': 'this person cannot take the company over', 'E-HOLDER-OFFER-OPEN': 'an offer is open already; end it first', 'E-HOLDER-OFFER-CLOSED': 'this offer is closed already', 'E-HOLDER-ASKED': 'only the person who asked can end this request',
  'E-ACCESS-OPEN': 'a permission is open already; end it first', 'E-COMPANY-KIND': 'this company does not allow it', 'E-EDITION': 'this installation does not offer it', 'E-AUTH-ROLE': 'only the person who holds the company can do this',
  'E-INPUT': 'an entry is not valid', 'E-INPUT-TEXT': 'an entry is missing or too long', 'E-INPUT-MISSING': 'an entry is missing', 'E-INPUT-NOCHANGE': 'this is the state already', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company',
};
const ROLE = { OWNER: 'Owner', CPA: 'CPA', CLIENT: 'User' };
const HOURS = { 1: '1 hour', 24: '1 day', 168: '7 days' };
const DONE = { add: 'The CPA is added. They sign in with this Google account.', user: 'The user is added. They sign in with this Google account.', end: 'The access is ended. All records stay.', offer: 'The company is offered. It changes hands when the other person accepts.',
  accept: 'You hold the company now.', withdraw: 'The offer is ended.', allow: 'The administrator of the platform can read this company until the time shown.', close: 'The permission is ended.', mark: 'The mark is saved.',
  change: 'The request is saved. The company changes hands when the new CPA accepts.', stay: 'The request is ended. Your CPA stays the same.' };
// The page a permitted reading showed, from what it asked the database (page_reads.js); the first that fits names it
const PAGE = { proposal_list: 'Home', invoice_press: 'Match invoices', catalog_list: 'Customers, suppliers and products', settle_list: 'Payments received', sale_list: 'Quotes and invoices', workpaper_list: 'CPA area', area_banking: 'Banking', cra_notice_list: 'CRA', log_list: 'Status', settings_get: 'Settings', processed_list: 'Processed', ledger_papers: 'Ledger and comparison', payroll_status: 'Payroll',
  cost_list: 'Office and vehicle', invoice_list: 'Invoices', year_import_list: 'Import the year', line_confirm_list: 'Bookkeeping', invoice_documents: 'Invoices', gst_list: 'GST/HST', calendar_list: 'Calendar', register_list: 'Registers', message_list: 'Messages',
  person_list: 'People', book_report: 'Company reports', internal_report: 'Company reports', dividend_get: 'Dividends', output_list: 'Company reports', workpaper_get: 'CPA area', figure_trace: 'Origin of a figure', fx_rate_list: 'Exchange rates', task_list: 'AI tasks', inbox_list: 'Inbox', area_files: 'Tax slips received', worklist: 'Confirmation' };
const OTHER = 'Decisions, or a single document';
export const pageOf = (tools) => PAGE[Object.keys(PAGE).find((k) => tools.includes(k))] ?? OTHER;
export const peopleLabels = () => [CODES, ROLE, HOURS, DONE, PAGE, { OTHER }].flatMap((x) => Object.values(x));
export const peopleRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
const mail = (name, label, hint, value = '') => text(name, label, { max: 254, hint, value }).replace('type="text"', 'type="email"');
const post = (csrf, cid, action, body, label, ic, quiet = false) => `<form method="post" action="/app/people/${action}">${hidden('csrf', csrf)}${cid ? hidden('company_id', cid) : ''}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
export const hoursField = (value = '') => field('Hours allowed per month', (id) => `<input type="text" id="${id}" name="month_limit" value="${e(value)}" maxlength="3" pattern="[0-9]{1,3}" inputmode="numeric" required autocomplete="off">`, 'From 0 to 744, counted in quarter hours; 0 means none');

function listHtml(r, ctx) {
  const may = (p) => !p.until && !p.holder && (r.you_hold || p.you) && p.role !== 'CLIENT';
  return `<section class="panel"><h2>Who has access</h2><table class="wide"><tr><th>Name</th><th>Kind of access</th><th>Google e-mail address</th><th>Since</th><th>State</th><th></th></tr>${r.people.map((p) => `<tr><td>${data(p.name)}${p.you ? ' <small>you</small>' : ''}</td>`
    + `<td>${ROLE[p.role] ?? words(p.role)}${p.holder ? ' <span class="state accepted">Holds the company</span>' : ''}</td><td>${data(p.gmail ?? '')}</td><td>${e(when(p.since))}${p.added_by ? `<br><small><span>added by</span> ${data(p.added_by)}</small>` : ''}</td>`
    + `<td>${p.until ? `<span class="state">Ended</span> ${e(when(p.until))}${p.ended_by ? `<br><small><span>by</span> ${data(p.ended_by)}</small>` : ''}` : '<span class="state accepted">Active</span>'}</td>`
    + `<td class="acts">${may(p) ? post(ctx.csrf, ctx.cid, 'end', hidden('member_id', p.member_id) + (p.you ? hidden('own', '1') : ''), p.you ? 'Leave this company' : 'End the access', 'no', true) : ''}</td></tr>`).join('')}</table>`
    + `<p class="hint">An ended access stays in this list. No record is deleted with it.</p>`
    + (r.holders.length > 1 ? `<details><summary>Who held the company</summary><ul>${r.holders.map((h) => `<li>${data(h.name)}: ${e(when(h.since))} – ${h.until ? e(when(h.until)) : '<span>today</span>'}</li>`).join('')}</ul></details>` : '') + '</section>';
}

function addHtml(r, ctx) {
  if (!r.you_hold) return '';
  const what = '<p class="hint">No e-mail is sent. Tell the person the address of this website; they sign in with this Google account.</p>';
  if (r.kind === 'OWN') {
    return `<section class="panel" id="add"><h2>Add a CPA</h2><p>The CPA works in this company with you. You stay the holder, and you can end the access at any time.</p>${post(ctx.csrf, ctx.cid, 'add', `<div class="fields">${text('name', 'Name', { max: 120 })}${mail('gmail', 'Google e-mail address')}</div>`, 'Add', 'yes')}${what}</section>`;
  }
  if (r.people.some((p) => p.role === 'CLIENT' && !p.until)) return '<section class="panel"><h2>User of this company</h2><p>The address, the hours per month and the language of the user are changed on the page <a href="/app/clients">Companies and clients</a>.</p></section>';
  return `<section class="panel" id="add"><h2>Add the user of this company</h2><p>The user uploads documents, answers questions and downloads what you release. The CPA workbench stays readable but closed.</p>${post(ctx.csrf, ctx.cid, 'user', `<div class="fields">${mail('gmail', 'Google e-mail address', 'One address for one company')}${hoursField()}`
    + `${select('language', 'Language of the user', Object.entries(LANGS).map(([k, [n]]) => option([k, n]).replace('<option', `<option translate="no"${k === 'zh' ? ' selected' : ''}`)).join(''))}</div>`, 'Add', 'yes')}${what}</section>`;
}

function handOverHtml(r, offers, ctx) {
  const o = (offers?.offers ?? []).find((x) => x.company_id === ctx.cid);
  if (!r.you_hold) return '';
  if (o?.asked) return `<section class="panel" id="hand-over"><h2>Handing over</h2><p><span>The user of this company asked for another CPA:</span> ${data(o.to)} · ${e(when(o.offered_at))}. <span>It changes hands when they accept. Download what you still need before that.</span></p></section>`;
  if (o) return `<section class="panel" id="hand-over"><h2>Handing over</h2><p><span>The company is offered to</span> ${data(o.to)} <span>since</span> ${e(when(o.offered_at))}. <span>It changes hands when they accept.</span></p>${post(ctx.csrf, ctx.cid, 'withdraw', hidden('offer_id', o.offer_id), 'End the offer', 'no', true)}</section>`;
  return `<details class="panel" id="hand-over"><summary>Hand the company over to somebody else</summary><p>The other person sees only the name and the fiscal years until they accept. After that they hold the company, and your right to change and delete ends.</p>${post(ctx.csrf, ctx.cid, 'offer', `<div class="fields">${mail('gmail', 'Google e-mail address of the new holder', 'The person must have an account here already')}</div>`, 'Offer the company', 'send', true)}</details>`;
}

function platformHtml(r, access, ctx) {
  if (r.kind !== 'CPA' || !r.you_hold || !ctx.platform) return '';
  const given = (access?.given ?? []).filter((a) => a.company_id === ctx.cid);
  const open = given.find((a) => a.open);
  const seen = (a) => (a.views.length ? `<ul>${a.views.map((w) => `<li>${e(when(w.at))} · ${data(w.by)} · <span>${pageOf(w.what)}</span></li>`).join('')}</ul>` : '<p>Nothing was opened.</p>');
  return `<section class="panel" id="platform"><h2>Permission for the platform to read</h2><p>The administrator of the platform cannot open this company. If you need help, you can let them read it for a limited time. They change nothing, and every page they open is listed here.</p>`
    + (open ? `<p class="notice warn"><span>Open for reading until</span> ${e(when(open.ends_at))}. <span>Reason:</span> ${data(open.reason)}</p>${post(ctx.csrf, ctx.cid, 'close', hidden('access_id', open.access_id), 'End the permission now', 'no')}`
      : post(ctx.csrf, ctx.cid, 'allow', `<div class="fields">${select('hours', 'How long', Object.entries(HOURS).map(([v, t]) => option([v, t]).replace('<option', `<option${v === '24' ? ' selected' : ''}`)).join(''))}${text('reason', 'Reason', { max: 400, hint: 'It stands in the log' })}</div>`, 'Give the permission', 'yes', true))
    + given.map((a) => `<details${a.open ? ' open' : ''}><summary>${e(when(a.given_at))} – ${e(when(a.ended_at ?? a.ends_at))}</summary><p>${data(a.reason)}</p>${seen(a)}</details>`).join('') + '</section>';
}

const markHtml = (r, ctx) => (ctx.admin && r.kind === 'OWN' && r.you_hold ? `<details class="panel"><summary>Mark for development</summary><p>A marked company holds invented data only and shows this on every page. You alone see this entry.</p>${post(ctx.csrf, ctx.cid, 'mark', hidden('marked', ctx.marked ? 'false' : 'true'), ctx.marked ? 'Take the mark off' : 'Set the mark', 'save', true)}</details>` : '');

// The user of a CPA: who the CPA is, and how to change to another one
function changeHtml(r, ctx) {
  if (!r?.ok) return `<p>${e(peopleRefusal(r))}</p>`;
  const asked = r.offer ? `<p class="notice warn"><span>Asked:</span> ${data(r.offer.name)} · ${e(when(r.offer.asked_at))}. <span>The company changes hands when this CPA accepts.</span></p>`
    : r.wanted ? `<p class="notice warn"><span>Asked:</span> ${data(r.wanted.name)}${r.wanted.gmail ? ` (${data(r.wanted.gmail)})` : ''} · ${e(when(r.wanted.asked_at))}. <span>This CPA does not work on the platform yet. The administrator decides whether to admit them; until then nothing changes.</span></p>` : '';
  const may = r.may && !(r.offer && !r.offer.asked);
  return `<section class="panel"><h2>Your CPA</h2><p><strong>${data(r.cpa ?? '')}</strong></p>${(r.former ?? []).length ? `<p class="hint"><span>Earlier:</span> ${r.former.map((f) => `${data(f.name)} (<span>until</span> ${e(when(f.until))})`).join(', ')}</p>` : ''}${asked}`
    + (!may ? '' : r.offer || r.wanted ? post(ctx.csrf, ctx.cid, 'stay', '', 'End the request', 'no', true)
      : `<details id="change"><summary>Change to another CPA</summary><p>Your present CPA is told and cannot prevent it. When the new CPA accepts, the present one loses the access at once. Everything stored here stays here. What the present CPA downloaded earlier stays with them; TaxFinanceAI cannot call it back.</p>${post(ctx.csrf, ctx.cid, 'change', `<div class="fields">${text('name', 'Name of the new CPA', { max: 120 })}${mail('gmail', 'Google e-mail address of the new CPA')}</div>`, 'Ask this CPA', 'send')}</details>`)
    + `</section><section class="panel"><h2>Leaving</h2><p>You can take along every document and record of your company, and then end your access.</p><p><a class="button quiet" href="/app/c/${e(ctx.cid)}/leave">Download everything or leave</a></p></section>`;
}

// r: { people, offers, access } for owner and CPA, { change } for the user of a CPA; ctx: { csrf, cid, client, admin, marked, platform, store }
export function peopleHtml(r, ctx) {
  if (ctx.client) return { status: 200, body: changeHtml(r.change, ctx) };
  const p = r.people;
  if (!p?.ok) return { status: 409, body: `<p>${e(peopleRefusal(p))}</p>` };
  return { status: 200, body: `${listHtml(p, ctx)}${addHtml(p, ctx)}${platformHtml(p, r.access, ctx)}${handOverHtml(p, r.offers, ctx)}${markHtml(p, ctx)}`
    + (ctx.store && p.you_hold ? `<p class="hint"><a href="/app/c/${e(ctx.cid)}/leave">Download everything of this company</a></p>` : '') };
}

// The offers that wait for this account, on the page Companies: the person does not have access to the company yet
export function offersHtml(r, csrf) {
  const list = (r?.offers ?? []).filter((o) => o.to_you);
  return list.map((o) => `<section class="panel" id="offers"><h2>A company is offered to you</h2><p><strong translate="no">${e(o.legal_name)}</strong> · <span>offered by</span> ${data(o.from)} · ${e(when(o.offered_at))}</p>${(o.years ?? []).length ? `<p><span>Fiscal years:</span> ${data(o.years.join(', '))}</p>` : ''}`
    + `${(o.away ?? []).length ? `<div class="notice warn"><p>The original of these files is not available at present. Their records and figures are complete, and they come over like this:</p><ul>${o.away.map((x) => `<li>${data(x)}</li>`).join('')}</ul></div>` : ''}`
    + `<p class="hint">When you accept, you hold the company: you decide who has access, and only you can delete it.</p><div class="row">${post(csrf, '', 'accept', hidden('offer_id', o.offer_id), 'Accept', 'yes')}${post(csrf, '', 'decline', hidden('offer_id', o.offer_id), 'Decline', 'no', true)}</div></section>`).join('');
}

const uuid = (f, k) => (UUID_RE.test(get(f, k)) ? get(f, k) : null);
const count = (f, k) => (/^\d{1,9}$/.test(get(f, k)) ? Number(get(f, k)) : null);
const ACTIONS = {
  add: (f) => ['cpa_add', { name: get(f, 'name'), gmail: get(f, 'gmail') }],
  user: (f) => ['client_set', { gmail: get(f, 'gmail'), month_limit: get(f, 'month_limit'), language: get(f, 'language') }],
  end: (f) => ['person_end', { member_id: count(f, 'member_id') }],
  offer: (f) => ['holder_offer', { gmail: get(f, 'gmail') }],
  withdraw: (f) => ['holder_offer_end', { offer_id: uuid(f, 'offer_id') }],
  allow: (f) => ['platform_access_set', { hours: count(f, 'hours'), reason: get(f, 'reason') }],
  close: (f) => ['platform_access_end', { access_id: uuid(f, 'access_id') }],
  mark: (f) => ['company_mark_set', { marked: get(f, 'marked') === 'true' }],
  change: (f) => ['cpa_change', { gmail: get(f, 'gmail'), name: get(f, 'name') }],
  stay: () => ['cpa_change_end', {}],
};
const run = async (call, tool, input, action) => {
  if (Object.values(input).includes(null) || (['cpa_add', 'cpa_change'].includes(tool) && !input.name)) return { ok: false, text: `Not done: ${CODES['E-INPUT-MISSING']}.` };
  if (tool === 'client_set' && !input.gmail) return { ok: false, text: `Not done: ${CODES['E-CLIENT-GMAIL']}.` };
  const r = await call(tool, input);
  return r.ok ? { ok: true, text: DONE[action] } : { ok: false, text: `Not done: ${peopleRefusal(r)}.` };
};
export async function peoplePost(action, form, cid, { call }) {
  if (!Object.hasOwn(ACTIONS, action)) return null;
  const [tool, input] = ACTIONS[action](form);
  return run(call, tool, tool === 'holder_offer_end' ? input : { company_id: cid, ...input }, action);
}
// an offered company is not one of the companies of this account yet, so its answer needs no company
export async function offerPost(action, form, { call }) {
  if (!['accept', 'decline'].includes(action)) return null;
  return action === 'accept' ? run(call, 'holder_accept', { offer_id: uuid(form, 'offer_id') }, 'accept') : run(call, 'holder_offer_end', { offer_id: uuid(form, 'offer_id') }, 'withdraw');
}
