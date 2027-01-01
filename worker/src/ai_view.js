// The AI that the platform calls itself (OD-171; R-053 to R-058, R-143 to R-148, R-217, R-218). The page AI use of one account: who pays, what is used this month, what waits, and
// a key of the person's own. And for the page Administration: the amounts for the accounts, the prices and the comparison with the bill.
// A key is encrypted in the server before the database gets it, and no page shows it again.
import { escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, field, get, hidden, text } from './invoice_view.js';

const CODES = {
  'E-AI-PRICE': 'this model has no price that is in force today. Enter its price first', 'E-AI-PRICE-USED': 'a price for this model and this day exists, or calls were made after this day. Enter a later first day', 'E-AI-ALLOWANCE': 'the amount of this month is used up',
  'E-AI-TOTAL': 'the total of the platform for this month is used up', 'E-AI-OFF': 'the AI is switched off', 'E-AI-ENDED': 'the run has ended', 'E-AI-TOOL': 'this step is not open to the AI', 'E-AI-NO-ANSWER': 'the AI service did not answer', 'E-AI-TIMEOUT': 'the AI service took too long',
  'E-AI-REFUSED': 'the AI service declined to read this document', 'E-AI-KEY': 'the AI service did not accept your key', 'E-AI-FORMAT': 'this is not a key of the AI service. It begins with sk-ant-', 'E-AI-AMOUNT': 'enter an amount in US dollars, for example 25 or 25.50',
  'E-STORE-KEY': 'the key for encrypting is not set in this installation', 'E-EDITION': 'this installation does not offer it', 'E-AUTH-ROLE': 'this account cannot do this', 'E-NOT-FOUND': 'this entry is not there any more', 'E-INPUT': 'an entry is not valid', 'E-INPUT-TEXT': 'an entry is missing or too long',
};
const STEP = { INBOX: 'Documents in the Inbox', STATEMENTS: 'Bank statements', INVOICES: 'Invoices', TIMESHEETS: 'Timesheets', LEDGER: 'Reports of the ledger', PAPERS: 'CPA papers', DIFFERENCES: 'Differences', PAPER_LIST: 'List of papers', PAPER_MAKE: 'Papers to prepare', REPORT_TEXT: 'Comments of the internal reports', MESSAGE: 'Questions of users' };
const DONE = { key: 'Your key is saved. It is encrypted and is never shown again.', amount: 'The monthly amount is saved.', end: 'Your key is removed.', ask: 'The administrator sees your request.',
  allowance: 'The monthly amount of the account is saved.', price: 'The price is saved.', bill: 'The amount of the bill is saved.', settle: 'The call is settled.' };
export const aiLabels = () => [CODES, STEP, DONE].flatMap((x) => Object.values(x));
export const aiRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
export const usd = (millionths) => `<span translate="no">US$ ${new Intl.NumberFormat('en-CA', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(millionths ?? 0) / 1e6)}</span>`;
const fromCents = (c) => usd(Number(c ?? 0) * 10000);
const plain = (c) => (Number(c ?? 0) / 100).toFixed(2).replace(/\.00$/, '');
// "25" or "25.50" -> 2500 or 2550; null: not an amount
export const centsOf = (v) => (/^\d{1,6}(\.\d{1,2})?$/.test(v) ? Math.round(Number(v) * 100) : null);
const amount = (name, label, value, hint = '') => text(name, label, { hint, max: 9, value, pattern: '[0-9]{1,6}(\\.[0-9]{1,2})?' });
const post = (csrf, action, body, label, ic, quiet = false) => `<form method="post" action="/app/ai-use/${action}">${hidden('csrf', csrf)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;

// r: ai_costs
export function aiUseHtml(r, csrf) {
  if (!r?.ok) return { status: r?.code === 'E-AUTH-ROLE' ? 403 : 409, body: `<p>${e(aiRefusal(r))}</p>` };
  const limit = r.source === 'KEY' ? r.key.month_cents : r.allowance_cents;
  const used = r.source === 'KEY' ? r.used_key : r.used;
  const part = limit > 0 ? Math.min(100, Math.floor(used / (limit * 100))) : 0;
  const full = !!r.source && limit > 0 && r.notices?.REACHED;
  const who = r.source === 'KEY' ? 'Your own key pays for the AI.' : r.source === 'PLATFORM' ? 'The platform pays for the AI, up to the amount the administrator allows you.'
    : r.key ? 'Your key is saved, but its monthly amount is 0, so the AI does not work.' : r.platform_on ? 'The administrator has not allowed you an amount yet, so the AI of the platform does not work for you.' : 'The AI of the platform is switched off.';
  const left = (r.left ?? []).map((x) => { const c = (r.companies ?? []).find((y) => y.company_id === x.company_id); return `<li><a href="/app/c/${e(x.company_id)}/tasks">${c ? data(c.name) : 'Company'}</a>: ${STEP[x.step] ?? data(x.step)} (${e(x.papers)})</li>`; }).join('');
  return { status: 200, body: `<section class="panel"><h2>This month</h2><p>${who}</p>${r.source ? `<dl><dt>Used</dt><dd>${usd(used)}</dd><dt>Monthly amount</dt><dd>${fromCents(limit)}</dd></dl><progress max="100" value="${part}" aria-label="Used">${part}%</progress>` : ''}`
    + (full ? `<p class="notice warn"><span>The amount is used up. The AI goes on by itself on</span> ${e(when(r.opens_again))}. <span>Documents that wait are read then, in the order in which they arrived. You can enter everything by hand meanwhile.</span></p>` : r.source && r.notices?.NEAR ? '<p class="notice warn">More than 80% of the monthly amount is used.</p>' : '')
    + (r.source === 'KEY' ? '' : r.notices?.ASKED ? `<p class="hint"><span>You asked for more on</span> ${e(when(r.notices.ASKED))}.</p>` : r.platform_on ? post(csrf, 'ask', '', 'Ask the administrator for more', 'send', true) : '')
    + `<p class="hint">Every page works without the AI. A month begins on its first day, 00:00 UTC. Only the calls that this program makes are counted.</p></section>`
    + `<section class="panel"><h2>Share of each company</h2>${(r.companies ?? []).length ? `<table class="wide"><tr><th>Company</th><th class="num">Calls</th><th class="num">Cost</th></tr>${r.companies.map((c) => `<tr><td>${data(c.name)}</td><td class="num">${e(c.calls)}</td><td class="num">${usd(c.used)}</td></tr>`).join('')}</table>` : '<p>The AI was not used this month.</p>'}</section>`
    + (left ? `<section class="panel"><h2>The AI could not finish these</h2><p>Please enter them by hand.</p><ul>${left}</ul></section>` : '')
    + `<section class="panel" id="key"><h2>Your own key</h2>${r.key ? `<p><span class="state accepted">Set</span> ${e(when(r.key.set_at))}</p>` : r.key_ended ? `<p class="notice bad"><span>The AI service did not accept your key any more:</span> ${e(when(r.key_ended))}. <span>Enter a new one.</span></p>` : '<p>With a key of your own you pay the AI service directly, and the amount of the platform is not touched.</p>'}`
    + `${post(csrf, 'key', `<div class="fields">${field('Key', (id) => `<input type="password" id="${id}" name="key" maxlength="300" autocomplete="off"${r.key ? '' : ' required'}>`, r.key ? 'Leave it empty to keep the present key' : 'It is encrypted and never shown again', !!r.key)}${amount('month_usd', 'At most per month (US$)', plain(r.key?.month_cents), 'The AI stops when this amount is reached')}</div>`, 'Save', 'save')}`
    + `${r.key ? post(csrf, 'end', '', 'Remove the key', 'no', true) : ''}</section>`
    + '<section class="panel"><h2>Your own AI assistant</h2><p>You can also connect your own AI assistant to this application. It works with your rights and stops for good as soon as you disconnect it. <a href="/app/status">Connection</a></p></section>' };
}

// deps: { call, sealKey(key) -> { sealed, key_mark } or null }
export async function aiUsePost(action, form, { call, sealKey }) {
  const no = (code) => ({ ok: false, text: `Not done: ${aiRefusal({ code })}.` });
  const done = (r, k) => (r.ok ? { ok: true, text: DONE[k] } : no(r.code));
  if (action === 'ask') return done(await call('ai_ask', {}), 'ask');
  if (action === 'end') return done(await call('ai_key_end', {}), 'end');
  if (action !== 'key') return null;
  const month_cents = centsOf(get(form, 'month_usd'));
  const key = get(form, 'key');
  if (month_cents === null) return no('E-AI-AMOUNT');
  if (!key) return done(await call('ai_key_set', { month_cents }), 'amount');
  if (!/^sk-ant-[A-Za-z0-9_-]{20,280}$/.test(key)) return no('E-AI-FORMAT');
  const s = await sealKey(key);
  return s ? done(await call('ai_key_set', { ...s, month_cents }), 'key') : no('E-STORE-KEY');
}

// ---------------------------------------------------------------- Administration
const adm = (csrf, action, body, label, ic) => `<form method="post" action="/app/admin/${action}">${hidden('csrf', csrf)}${body}<p><button>${icon(ic)}${label}</button></p></form>`;
// p: platform_settings
export function aiAdminHtml(p, csrf) {
  const a = p.ai ?? { accounts: {}, prices: [], months: [], unclear: [] };
  const own = (id) => a.accounts[id] ?? { allowance_cents: 0, used: 0, notices: {} };
  const list = p.accounts ?? [];
  const price = (k, label, hint) => text(k, label, { hint, max: 12, pattern: '[0-9]{1,5}(\\.[0-9]{1,6})?' });
  return `<dl><dt>Used this month by the platform</dt><dd>${usd(a.used)} / ${fromCents(p.settings.ai_month_cents)}</dd><dt>Model</dt><dd>${p.settings.ai_model ? data(p.settings.ai_model) : 'None'}</dd></dl>`
    + (list.length ? `<table class="wide"><tr><th>Account</th><th class="num">Used this month</th><th class="num">Monthly amount (US$)</th><th>State</th><th></th></tr>${list.map((x) => { const o = own(x.user_id); return `<tr><td>${data(x.name)}</td><td class="num">${usd(o.used)}</td><td class="num">${plain(o.allowance_cents)}</td>`
      + `<td>${o.own_key ? '<span class="state accepted">Own key</span>' : o.notices?.ASKED ? '<span class="state waiting">Asks for more</span>' : o.notices?.REACHED ? '<span class="state rejected">Used up</span>' : o.notices?.NEAR ? '<span class="state waiting">Over 80%</span>' : ''}</td>`
      + `<td class="acts"><form method="post" action="/app/admin/allowance" class="row">${hidden('csrf', csrf)}${hidden('user_id', x.user_id)}<input type="text" name="month_usd" value="${plain(o.allowance_cents)}" maxlength="9" pattern="[0-9]{1,6}(\\.[0-9]{1,2})?" inputmode="decimal" required aria-label="Monthly amount (US$)" autocomplete="off"><button class="quiet">${icon('save')}Save</button></form></td></tr>`; }).join('')}</table>` : '')
    + (a.unclear.length ? `<h3>Calls without a clear answer</h3><p class="hint">They count with the highest possible cost until you enter what the bill says.</p><table class="wide"><tr><th>Time</th><th>Account</th><th class="num">Counted</th><th></th></tr>${a.unclear.map((u) => `<tr><td>${e(when(u.at))}</td><td>${data(u.account)}</td><td class="num">${usd(u.reserved)}</td>`
      + `<td class="acts"><form method="post" action="/app/admin/settle" class="row">${hidden('csrf', csrf)}${hidden('call_id', u.call_id)}<input type="text" name="usd" maxlength="12" pattern="[0-9]{1,5}(\\.[0-9]{1,6})?" inputmode="decimal" required aria-label="Cost on the bill (US$)" autocomplete="off"><button class="quiet">${icon('save')}Save</button></form></td></tr>`).join('')}</table>` : '')
    + `<details class="card"><summary>Prices of the models</summary>${a.prices.length ? `<table class="wide"><tr><th>Model</th><th>From</th><th class="num">Input</th><th class="num">Output</th><th class="num">Read from the cache</th><th class="num">Written to the cache</th><th>Source</th></tr>${a.prices.map((q) => `<tr><td>${data(q.model)}</td><td>${e(q.first_day)}</td>${['input_usd', 'output_usd', 'cache_read_usd', 'cache_write_usd'].map((k) => `<td class="num">${e(q[k])}</td>`).join('')}<td>${data(q.source)}</td></tr>`).join('')}</table>` : '<p>No price is entered. A model without a price is never called.</p>'}`
    + adm(csrf, 'price', `<div class="fields">${text('model', 'Model', { max: 80, hint: 'The name in the price list of the AI service' })}${field('In force from', (id) => `<input type="date" id="${id}" name="first_day" required>`)}${price('input_usd', 'Input (US$ per million)')}${price('output_usd', 'Output (US$ per million)')}${price('cache_read_usd', 'Read from the cache (US$ per million)')}${price('cache_write_usd', 'Written to the cache (US$ per million)')}${text('source', 'Source', { max: 300, hint: 'The address of the price list and the day you read it' })}</div>`, 'Save the price', 'save') + '</details>'
    + `<details class="card"><summary>Comparison with the bill</summary>${a.months.length ? `<table class="wide"><tr><th>Month</th><th class="num">Calls</th><th class="num">Counted here</th><th class="num">Bill</th><th class="num">Difference</th></tr>${a.months.map((m) => `<tr><td>${e(m.month)}</td><td class="num">${e(m.calls)}</td><td class="num">${usd(m.used)}</td><td class="num">${m.bill_cents === null || m.bill_cents === undefined ? '' : fromCents(m.bill_cents)}</td><td class="num">${m.bill_cents === null || m.bill_cents === undefined ? '' : usd(m.bill_cents * 10000 - m.used)}</td></tr>`).join('')}</table>` : ''}`
    + adm(csrf, 'bill', `<div class="fields">${text('month', 'Month', { max: 7, pattern: '20[0-9]{2}-(0[1-9]|1[0-2])', hint: 'A month that is over, for example 2027-01' })}${amount('bill_usd', 'Amount of the bill (US$)', '')}</div>`, 'Save', 'save') + '</details>';
}
const id = (f, k) => (/^\d{1,18}$/.test(get(f, k)) ? Number(get(f, k)) : null);
export const AI_ADMIN = {
  allowance: (f) => ['ai_allowance_set', { user_id: id(f, 'user_id'), month_cents: centsOf(get(f, 'month_usd')) }],
  price: (f) => ['ai_price_set', Object.fromEntries(['model', 'first_day', 'input_usd', 'output_usd', 'cache_read_usd', 'cache_write_usd', 'source'].map((k) => [k, get(f, k)]))],
  bill: (f) => ['ai_bill_set', { month: get(f, 'month'), cents: centsOf(get(f, 'bill_usd')) }],
  settle: (f) => ['ai_call_settle', { call_id: id(f, 'call_id'), usd: get(f, 'usd') }],
};
export const AI_ADMIN_DONE = Object.fromEntries(Object.keys(AI_ADMIN).map((k) => [k, DONE[k]]));
