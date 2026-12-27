// WP-11 (FU-60 to FU-63): the Calendar page of the web application. It shows calendar_list of one company: what is due, what the
// settings changed, the day, source and changes of each deadline, the payroll remittances, the reminders and the Todoist sync.
// K3 works out every day from the settings and the rules of the CRA; the page only forwards. Nothing is handed in from here.
import { escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, field, get, hidden, invoiceRefusal, minor, select, text } from './invoice_view.js';

const RULE = { 'T2-RETURN': 'T2 return', 'T2-BALANCE': 'Corporate tax balance', 'T2-INSTALMENT': 'Corporate tax instalment', 'GST-RETURN': 'GST/HST return and payment', 'GST-INSTALMENT': 'GST/HST instalment', T4: 'T4 slips and summary', T5: 'T5 slips and summary', 'SHAREHOLDER-LOAN': 'Repayment of a shareholder loan' };
const WHY = { NEW_COMPANY: 'No instalments in the first tax year of a new corporation', NONE_STATED: 'The settings say that no instalments are due', SHORT_YEAR: 'The tax year is shorter than one instalment period', NOT_REGISTERED: 'Not registered for GST/HST',
  BEFORE_REGISTRATION: 'Before the registration for GST/HST', NOT_ANNUAL: 'Instalments are for annual filers only', BELOW_LIMIT: 'The net tax of a year is below $3,000', NO_PAYROLL: 'No payroll account and no pay in the year', NO_DIVIDENDS: 'No dividends or interest paid',
  REPLACED: 'The settings give other periods now', LOAN_REPAID: 'The loan is repaid' };
const DONE_BY = { USER: 'marked by you', RECORD: 'by the recorded return', TODOIST: 'completed in Todoist' };
const MOVE = { NEW: 'New', CHANGE: 'Another day', REPLACED: 'Not needed any more', REOPEN: 'Open again', DONE: 'Done' };
const SETTING = { 'F-030': 'Canadian-controlled private corporation', 'F-031': 'Small business deduction claimed', 'F-033': 'Taxable income of the year before', 'F-034': 'Business limit of the year before', 'F-035': 'Corporate tax instalments', 'F-036': 'Registered for GST/HST',
  'F-038': 'GST/HST effective date', 'F-039': 'GST/HST reporting period', 'F-040': 'GST/HST instalments of an annual filer', 'F-041': 'Payroll account', 'F-043': 'Dividends or interest paid', 'F-050': 'Day of the year-end' };
const SYNC = { AUTH: 'Todoist refused the connection. The access token must be renewed.', NO_TOKEN: 'Todoist is not connected.', RATE_LIMIT: 'Too many requests. The next run goes on.', NETWORK: 'Todoist was not reached. The next run goes on.',
  UNKNOWN_OUTCOME: 'The result of a change is not known yet. The next run checks it.', REFUSED: 'Todoist refused a change.', BUSY: 'A sync is running already. Please try again in a few minutes.', OFF: 'No company has the Todoist sync turned on.', UNAVAILABLE: 'The sync is not available now. The deadlines are not affected.' };
const ODD = { DUPLICATE: 'A second task for the same deadline: it is not used', OTHER_COMPANY: 'A task of another company in the section of this one: it is not used' };
const CODES = { 'E-CALENDAR-STATE': 'this deadline is not in a state that allows it', 'E-SETTINGS-NOT-ACCEPTED': 'accept the settings of the company first', 'E-INPUT': 'this entry is not right', 'E-NOT-FOUND': 'this is not there' };
const FIELD = { day: 'day', deadline_id: 'deadline', remind_days: 'days before', settings: 'settings', reason: 'note' };
export function calendarRefusal(r) {
  const c = CODES[r?.code];
  return c ? `${c}${FIELD[r.field] ? `: ${FIELD[r.field]}` : ''}` : invoiceRefusal(r);
}
// every fixed text of the page, for the test of the Chinese page
export const calendarLabels = () => [RULE, WHY, DONE_BY, MOVE, SETTING, SYNC, ODD, CODES, FIELD].flatMap((x) => Object.values(x));

const table = (heads, rows) => `<table><tr>${heads.map((h) => (h.startsWith('#') ? `<th class="num">${e(h.slice(1))}</th>` : `<th>${e(h)}</th>`)).join('')}</tr>${rows.join('')}</table>`;
export const days = (n) => (n < 0 ? `<strong>${-n} days late</strong>` : n === 0 ? '<strong>today</strong>' : `<span>in ${n} days</span>`);
// the reasons this system writes have a Chinese text; what the user typed is data
const OWN = /^(Settings version [0-9]+[.:]|Rule |Marked as done by the user\.$|Opened again |Completed in Todoist\.$|The return is recorded as filed |The record of filing|Worked out )/;
const said = (t) => (OWN.test(t) ? `<span>${e(t)}</span>` : data(t));
const period = (d) => (d.rule === 'T4' || d.rule === 'T5' ? `calendar year ${d.to.slice(0, 4)}` : d.rule === 'GST-RETURN' ? `${d.from} to ${d.to}` : d.rule === 'GST-INSTALMENT' && d.state !== 'NOT_APPLICABLE' ? `quarter to ${d.to}` : d.rule === 'SHAREHOLDER-LOAN' ? `taken on ${d.from}` : `year to ${d.to}`);
export const deadlineName = (d) => (d.rule === 'REMITTANCE' ? `<span>Payroll remittance to the CRA</span>: <span>${e(d.from)} to ${e(d.to)}</span>` : name(d));
// R-133 (18.3): what an instalment comes to, and the reporting period it rests on; the amount of a payroll remittance
export const sumHtml = (d) => (d.amount === undefined ? '' : `, <strong>${minor(d.amount)}</strong>${d.paid > 0 ? ` <span>(${minor(d.paid)} paid)</span>` : ''}`);
export const basisHtml = (d) => (d.no_amount ? '<br><small><span>The records give no amount. It stands in the letter of the CRA.</span></small>' : d.basis_to
  ? `<br><small>${d.basis === 'DRAFT' ? `<span>A quarter of the net tax of the reporting period to ${e(d.basis_to)}, as worked out here. The return is not recorded as filed.</span>`
    : d.basis === 'ASSESSED' ? `<span>A quarter of the net tax of the reporting period to ${e(d.basis_to)}, as assessed by the CRA.</span>` : `<span>A quarter of the net tax of the reporting period to ${e(d.basis_to)}, as filed.</span>`}</small>` : '');
const name = (d) => `<span>${e(RULE[d.rule] ?? d.title)}</span>: <span>${e(period(d))}</span>`;

function nowHtml(ctx, st) {
  const open = st.deadlines.filter((d) => d.state === 'OPEN');
  const soon = open.filter((d) => d.days <= Math.max(30, ...st.settings.remind_days));
  const pay = (st.remittances ?? []).filter((r) => r.days <= 30);
  const list = [...soon.map((d) => `<li>${name(d)}${sumHtml(d)}, <span>due ${e(d.due)}</span>, ${days(d.days)}${basisHtml(d)}</li>`),
    ...pay.map((r) => `<li><span>Payroll remittance to the CRA</span>: ${minor(r.open)}, <span>due ${e(r.due)}</span>, ${days(r.days)}</li>`)];
  const pending = st.pending ?? [];
  return `<section class="panel"><h2>What to do now</h2>${list.length ? `<ul>${list.join('')}</ul>` : '<p>Nothing is due in the next 30 days.</p>'}`
    + ((st.gaps ?? []).length ? `<p>Some deadlines cannot be worked out: these settings are empty.</p><ul>${st.gaps.map((g) => `<li><span>${e(SETTING[g.field] ?? g.field)}</span>: <span>${e(RULE[g.rule] ?? g.rule)}</span></li>`).join('')}</ul><p><a href="/app/c/${ctx.id}/settings">Look at the settings</a></p>` : '')
    + (pending.length ? `<h3>What the settings and records change</h3>${table(['What', 'Deadline', 'Day until now', 'New day'], pending.map((p) => `<tr><td>${e(MOVE[p.move] ?? p.move)}</td><td>${name(p)}</td><td>${e(p.old_due ?? '')}</td><td>${e(p.new_due ?? '')}</td></tr>`))}` : '')
    + `<p>The calendar is worked out again each night. Returns and payments are always handed in by the company or the CPA.</p>${ctx.form('update', '', 'Update the calendar now', 'refresh', !pending.length)}</section>`;
}

const more = (d) => `<p><span>${e(d.note)}</span>${d.received_by ? ` <span>That day is a weekend day or a holiday: the CRA takes it as on time on ${e(d.received_by)}.</span>` : ''}</p>`
  + ((d.changes ?? []).length > 1 ? `<ul>${d.changes.map((c) => `<li><span>${e(when(c.at))}</span>: ${c.old_due !== c.new_due && c.old_due && c.new_due ? `<span>${e(c.old_due)} becomes ${e(c.new_due)}</span>. ` : ''}${said(c.reason)}</li>`).join('')}</ul>` : '');

function openHtml(ctx, st) {
  const open = st.deadlines.filter((d) => d.state === 'OPEN');
  return `<h2 id="open">Deadlines</h2>${open.length ? open.map((d) => `<section class="card" id="d${e(d.id)}"><h3>${name(d)}</h3><p><span class="state waiting">Not done</span> <strong>${e(d.due)}</strong>, ${days(d.days)}${sumHtml(d)}${d.received_by ? `, <span>on time until ${e(d.received_by)}</span>` : ''}${basisHtml(d)}</p>`
    + `<details><summary>Why this day, and what changed</summary>${more(d)}<p><a href="${e(st.rules.find((r) => r.rule === d.rule)?.source)}" rel="noreferrer">Page of the CRA</a></p></details>`
    + `<details><summary>Mark as done</summary>${ctx.form('mark', `${hidden('deadline_id', d.id)}${hidden('done', 'true')}<div class="fields">${field('Day', (id) => `<input type="date" id="${id}" name="day" value="${e(st.today)}" max="${e(st.today)}" required>`)}${text('reason', 'Note', { optional: true, max: 300 })}</div>`, 'Mark as done', 'yes', true)}</details></section>`).join('')
    : `<p>${st.settings_version ? 'No deadline is stored yet. Update the calendar.' : 'The deadlines come from the settings. Accept them first.'}</p>`}`;
}

// what was typed with the last mark; the reasons of the system itself are under the details
const note = (d) => { const c = (d.changes ?? []).at(-1); return c && !OWN.test(c.reason) ? data(c.reason) : ''; };

function restHtml(ctx, st) {
  const done = st.deadlines.filter((d) => d.state === 'DONE').reverse();
  const none = st.deadlines.filter((d) => d.state === 'NOT_APPLICABLE').reverse();
  return (done.length ? `<h2 id="done">Done</h2>${table(['Deadline', 'Due', 'Done on', 'Note', ''], done.map((d) => `<tr><td>${name(d)}</td><td>${e(d.due)}</td><td><span class="state accepted">Done</span> <span>${e(d.done_on)}</span>, <span>${e(DONE_BY[d.done_by])}</span></td><td>${note(d)}</td><td>${d.done_by === 'RECORD' ? '' : `<details><summary>Mark as not done</summary>${ctx.form('mark', `${hidden('deadline_id', d.id)}${hidden('done', 'false')}${text('reason', 'Note', { optional: true, max: 300 })}`, 'Mark as not done', 'back', true)}</details>`}</td></tr>`))}` : '')
    + (none.length ? `<h2 id="none">Does not apply</h2><details><summary>Show ${none.length}</summary>${table(['Deadline', 'Why'], none.map((d) => `<tr><td>${name(d)}</td><td>${e(WHY[d.why] ?? d.why)}</td></tr>`))}</details>` : '')
    + ((st.remittances ?? []).length ? `<h2 id="remittances">Payroll remittances</h2>${table(['Pay of', 'Due', '#Open'], st.remittances.map((r) => `<tr><td>${e(r.from)} to ${e(r.to)}</td><td>${e(r.due)}</td><td class="num">${minor(r.open)}</td></tr>`))}<p><a href="/app/c/${ctx.id}/payroll">Record a remittance on the page Payroll</a></p>` : '');
}

function remindHtml(ctx, st) {
  const y = st.sync ?? {};
  const on = st.settings.todoist;
  const state = y.running ? 'A sync is running.' : y.state === 'SYNC_FAILED' ? SYNC[y.reason] ?? SYNC.UNAVAILABLE : y.ok_at ? `Last complete sync ${when(y.ok_at)}.` : 'Not synced yet.';
  return `<h2 id="reminders">Reminders and Todoist</h2>${ctx.form('set', `<div class="fields">${text('remind_days', 'Days before a deadline', { value: st.settings.remind_days.join(', '), max: 40, hint: 'Up to six numbers from 0 to 120, for example 30, 7, 1. The reminders are in the activity log' })}`
      + `${select('todoist', 'Todoist tasks', `<option value="false"${on ? '' : ' selected'}>Off</option><option value="true"${on ? ' selected' : ''}>On</option>`, 'One task for each deadline of this company')}</div>`, 'Save', 'save')}`
    + (on ? `<p><span>${e(state)}</span></p>${(st.odd_tasks ?? []).length ? `<ul>${st.odd_tasks.map((o) => `<li><span>${e(ODD[o.kind])}</span>: ${data(o.key)}</li>`).join('')}</ul><p>Nothing in Todoist is taken away. Remove these tasks there yourself.</p>` : ''}${ctx.form('sync', '', 'Sync now', 'refresh', true)}` : '');
}

const rulesHtml = (st) => `<h2 id="rules">Rules of the CRA</h2><details><summary>Where the days come from</summary>${table(['Rule', 'Version', 'Read on', 'Page'], st.rules.map((r) => `<tr><td>${e(RULE[r.rule] ?? r.title)}</td><td>${e(r.version)}</td><td>${e(r.read_on)}</td><td><a href="${e(r.source)}" rel="noreferrer">Page of the CRA</a></td></tr>`))}</details>`;

export function calendarHtml(st, csrf, cid) {
  if (!st.ok) return { status: 409, body: `<p>${e(calendarRefusal(st))}</p>` };
  const ctx = { id: e(cid), form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/calendar/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  return { status: 200, body: [nowHtml, openHtml, restHtml, remindHtml].map((f) => f(ctx, st)).join('') + rulesHtml(st) };
}

// ------------------------------------------------------------------------------------------------------ actions
const updated = (r) => (r.new + r.changed + r.done ? `The calendar is up to date. New: ${r.new}. Changed: ${r.changed}. Done: ${r.done}.` : 'The calendar is up to date. Nothing changed.');
const ACTIONS = {
  update: () => ({ tool: 'calendar_update', input: {}, say: updated }),
  mark: (f) => {
    const done = get(f, 'done') === 'true';
    return { tool: 'calendar_mark', input: { deadline_id: Number(get(f, 'deadline_id')), done, ...(done ? { day: get(f, 'day') } : {}), ...(get(f, 'reason') ? { reason: get(f, 'reason') } : {}) }, say: () => (done ? 'The deadline is marked as done.' : 'The deadline is marked as not done.') };
  },
  set: (f) => ({ tool: 'calendar_set', input: { remind_days: get(f, 'remind_days').split(/[\s,;]+/).filter(Boolean).map((x) => (/^[0-9]{1,3}$/.test(x) ? Number(x) : x)), todoist: get(f, 'todoist') === 'true' }, say: () => 'The settings of the calendar are saved.' }),
  sync: () => ({ tool: 'calendar_update', input: {}, say: updated }),
};

// One form of the page. deps: { call(tool, input), sync() } -> { text, ok }. A sync starts after K3 took the user's own update.
export async function calendarPost(action, form, cid, { call, sync }) {
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  const r = await call(a.tool, { company_id: cid, ...a.input });
  if (!r.ok) return { ok: false, text: `Not done: ${calendarRefusal(r)}.` };
  if (action !== 'sync') return { ok: true, text: a.say(r) };
  const s = await sync();
  if (s.end === 'OK') return { ok: true, text: 'Todoist and the calendar agree.' };
  return { ok: false, text: s.busy ? SYNC.BUSY : s.end === 'OFF' ? SYNC.OFF : SYNC[s.reason] ?? SYNC.UNAVAILABLE };
}
