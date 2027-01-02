// The year-end entries on the page Reconcile (TFAI-DEC-NEXT-007; R-266, R-275; F-507): what one press would book with the way each amount was worked out, what is missing before it can be
// booked, the press itself and the step that takes the set out again; and the press for what was confirmed or approved and has no entry yet. Every figure is the database's (book_check).
import { escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { greyFields, YEAR_END_STEPS } from './role_view.js';
import { accountName, formTools, kept } from './trade_view.js';
import { OFFLINE } from './paper_view.js';
import { entryLink } from './entry_view.js';
import { facts, reasonField } from './entry_form.js';
import { settleRefusal } from './settle_view.js';
import { yearOf } from './years.js';

const WHAT = { PREPAID: 'Prepaid cost', ACCRUED_COST: 'Cost not billed yet', DEFERRED_INCOME: 'Income received in advance', ACCRUED_INCOME: 'Income not invoiced yet', BANK: 'Account in a foreign currency', RECEIVABLE: 'Open invoices in a foreign currency', PAYABLE: 'Open bills in a foreign currency' };
const STATE = { NEW: ['Not booked yet', ''], SAME: ['In the books', ' accepted'], CHANGED: ['Changed since it was booked', ' waiting'], GONE: ['No longer needed', ' waiting'] };
const BACK = { BOOKED: 'Taken back on the first day of the next year', NEW: 'Is taken back on the first day of the next year', WAITS: 'Is taken back as soon as the next year is kept here' };
const STOP = { ACCOUNT: 'The account of this amount is not in the books:', RATE: 'There is no exchange rate for this day:', FETCHING: 'The exchange rate of this day is being fetched:', OPENING: 'The books do not know what this account held at the beginning in Canadian dollars:' };
const DONE = { book: 'The year-end entries are booked.', undo: 'The year-end entries are taken out of the books.', same: 'Nothing was changed.', none: 'Nothing could be booked. Look at the accounts below; the reason stands there.' };
const CODES = { RUNNING: 'the fiscal year is not over yet', STOPS: 'the points that are named come first', 'E-VALUE-CHANGED': 'the amounts changed in the meantime. Look at them and press again', 'E-OUTPUT-YEAR': 'the settings have no such fiscal year' };
const booked = (n) => (Number(n) === 1 ? 'One entry was booked.' : `${Number(n)} entries were booked.`);
export const yearEndLabels = () => [WHAT, BACK, STOP, DONE, CODES].flatMap((o) => Object.values(o)).concat(Object.values(STATE).map(([t]) => t), booked(1), booked(3));
export const yearEndRefusal = (r) => (r?.code === 'E-YEAR-END' ? CODES[r.reason] : CODES[r?.code]) ?? settleRefusal(r);

const chip = ([says, cls]) => `<span class="state${cls}">${says}</span>`;
const cad = (n) => `<span translate="no">${minor(n, 'CAD')}</span>`;
function basisHtml(x) {
  const b = x.basis;
  if (!b) return '';
  if (b.item_id) return `${cad(b.amount_minor)}<br><small><span>${e(b.from)} to ${e(b.to)}</span></small><br><small><span>Up to the year-end:</span> ${cad(b.used_minor)}</small>`;
  const n = (v) => (x.what === 'PAYABLE' ? -Number(v) : Number(v));
  return `<span translate="no">${e(b.currency)} ${minor(n(b.foreign_minor), b.currency)}${b.rate ? ` × ${e(b.rate)}` : ''}</span>${b.rate_date ? ` <small>${e(b.rate_date)}</small>` : ''}<br><small><span>In the books:</span> ${cad(n(b.book_minor))}</small><br><small><span>Value at the year-end:</span> ${cad(n(b.value_minor))}</small>`;
}
function rowsHtml(ctx, rows) {
  const side = (x, k) => (x.lines ?? []).filter((l) => l[k] !== undefined).map((l) => `<span translate="no">${e(accountName(l.account, ctx.lang))}</span>`).join('<br>');
  const entry = (no, label) => (no ? `<a href="${e(entryLink(ctx.base, { id: String(no) }))}"><span>${label}</span></a>` : '');
  const back = (b) => (b ? `<br><small><span>${BACK[b.state] ?? ''}</span>${b.entry_no ? ` ${entry(b.entry_no, 'Transaction')}` : ''}</small>` : '');
  return `<table class="wide"><tr><th>What for</th><th>How it was worked out</th><th>Debit</th><th>Credit</th><th class="num">Amount</th><th>State</th></tr>${rows.map((x) => `<tr><td>${WHAT[x.what] ? `<span>${WHAT[x.what]}</span><br>` : ''}${data(x.label ?? '')}</td><td>${basisHtml(x)}</td><td>${side(x, 'debit_minor')}</td><td>${side(x, 'credit_minor')}</td><td class="num">${cad(x.amount_minor)}</td><td>${chip(STATE[x.state] ?? ['', ''])} ${entry(x.entry_no, 'Transaction')}${back(x.back)}</td></tr>`).join('')}</table>`;
}
function stopHtml(ctx, s) {
  const [says, of, href, label] = s.code === 'ACCOUNT' ? [STOP.ACCOUNT, [s.party, s.account], `${ctx.base}/registers?item=${e(s.item_id)}#form`, 'Change the entry of the register'] : s.code === 'RATE' ? [s.state === 'FETCHING' ? STOP.FETCHING : STOP.RATE, [s.currency, s.day], `${ctx.base}/rates`, 'Exchange rates'] : [STOP.OPENING, [s.name], e(entryLink(ctx.base, { fresh: 'journal' })), 'Enter it as a journal entry'];
  return `<li><span>${says}</span> ${data(of.filter(Boolean).join(' · '))} <a href="${href}">${label}</a></li>`;
}
const head = (ctx, y) => `${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${hidden('fiscal_year', y.fiscal_year)}${hidden('period_end', y.to)}`;
const form = (ctx, y, step, body, more = '') => { const html = `<form method="post" action="/app/yearend/${step}"${more}>${head(ctx, y)}${body}</form>`; return ctx.may ? html : greyFields(html); };

// what was confirmed or approved and has no entry yet: it is booked in one press; what stays has its reason beside its account
export function restHtml(ctx, y, rest) {
  const [lines, runs] = [Number(rest?.lines ?? 0), Number(rest?.pay_runs ?? 0)];
  if (!lines && !runs) return '';
  const says = [lines ? (lines === 1 ? 'One confirmed bank line is not in the books yet.' : `${lines} confirmed bank lines are not in the books yet.`) : '', runs ? (runs === 1 ? 'One approved pay run is not in the books yet.' : `${runs} approved pay runs are not in the books yet.`) : ''].filter(Boolean);
  return `<section class="notice warn same" id="rest"><p>${says.map((x) => `<span>${x}</span>`).join(' ')}</p>${y.stage === 'CLOSED' ? '' : form(ctx, y, 'rest', `<button>${icon('yes')}Book now</button>`)}</section>`;
}
// s: year_end of book_check; ctx: { base, cid, csrf, lang, may, typed }
export function yearEndHtml(ctx, y, s) {
  if (!s) return '';
  const part = (body) => `<section class="part" id="year-end"><h2>Year-end entries</h2>${body}</section>`;
  const lead = '<p>One press books prepaid costs and other amounts that belong to more than one year, and values what is held or open in a foreign currency at the rate of the last day. Depreciation and income tax come from the entries of the CPA.</p>';
  if (s.state === 'RUNNING') return part(`${lead}<p class="notice"><span>The fiscal year runs until ${e(s.until)}. The entries can be booked from the day after.</span></p>`);
  const [rows, stops, carried] = [s.rows ?? [], s.stops ?? [], s.carried ?? []];
  const open = rows.filter((x) => x.state !== 'SAME');
  const there = rows.some((x) => x.entry_no);
  const shown = rows.length ? rowsHtml(ctx, rows) : '';
  const by = s.at ? facts([['Last booked on', e(when(s.at))], ['By', s.by ? data(s.by) : '']]) : '';
  if (s.state === 'CLOSED') return part(`<p>This fiscal year is closed. Its year-end entries stay as they are.</p>${shown || '<p>It has no year-end entry.</p>'}${by}`);
  const mine = ctx.typed?.form;
  const t = formTools(mine === 'book' ? ctx.typed : null, {}, 'book-');
  const why = open.length && (['REVIEWED', 'FILED'].includes(y.stage) || t.fault.has('reason')) ? `<p>${y.stage === 'FILED' ? 'The return of this year is filed. Enter the reason for the change.' : 'This year is marked as reviewed. Enter the reason for the change; the review is done again afterwards.'}</p><div class="fields">${reasonField(t, t.was('reason'))}</div>` : '';
  const go = open.length || stops.length ? form(ctx, y, 'book', `${OFFLINE}${hidden('seen', s.sha)}${why}<div class="row"><button${stops.length ? ' disabled' : ''}>${icon('yes')}Book the year-end entries</button></div>`, ' data-form novalidate') : '';
  const u = formTools(mine === 'undo' ? ctx.typed : null, {}, 'undo-');
  const undo = there ? `<details class="part"${mine === 'undo' ? ' open' : ''}><summary>Take the year-end entries out</summary><p>The whole set leaves the books, also what was taken back on the first day of the next year. It can be booked again.</p>${form(ctx, y, 'undo', `${OFFLINE}<div class="fields">${reasonField(u, u.was('reason'))}</div><div class="row"><button class="quiet">${icon('reset')}Take them out</button></div>`, ' data-form novalidate')}</details>` : '';
  const before = carried.length ? `<details class="part"><summary>${carried.length === 1 ? 'One amount that began before the books were kept here' : `${carried.length} amounts that began before the books were kept here`}</summary><p>The year-end entries leave them out. Check that the opening balances hold them; if not, enter them as a journal entry.</p><table><tr><th>What for</th><th>Time</th><th class="num">Amount</th></tr>${carried.map((x) => `<tr><td><span>${WHAT[x.type] ?? ''}</span><br>${data(x.party ?? '')}</td><td><span>${e(x.from)} to ${e(x.to)}</span></td><td class="num">${cad(x.amount_minor)}</td></tr>`).join('')}</table></details>` : '';
  const says = stops.length ? `<div class="notice warn"><p>This is missing before the entries can be booked:</p><ul>${stops.map((x) => stopHtml(ctx, x)).join('')}</ul></div>` : !rows.length ? '<p class="notice ok">Nothing has to be booked at the end of this year.</p>'
    : !open.length ? '<p class="notice ok">The year-end entries are in the books.</p>' : there ? '<p class="notice warn">Something changed since the entries were booked. Book them again; the new set replaces the old one.</p>' : '';
  return part(`${lead}${says}${shown}${by}${go}${before}${undo}${go || undo ? '<script type="module" src="/app/assets/form.js"></script>' : ''}`);
}

// deps.call: one tool of K3. The answer names what is shown on the page that follows
export async function yearEndPost(step, f, cid, { call }) {
  if (!YEAR_END_STEPS.includes(step)) return null;
  const reason = get(f, 'reason');
  const r = await call('book_entries_do', { company_id: cid, action: { book: 'YEAR_END', undo: 'UNDO', rest: 'REST' }[step], ...yearOf(f), ...(step === 'book' ? { seen: get(f, 'seen') } : {}), ...(reason ? { reason } : {}) });
  const view = step === 'rest' ? '' : '#year-end';
  if (!r.ok) return { ok: false, view, text: `Nothing was done: ${yearEndRefusal(r)}.`, typed: { form: step, values: kept(f), faults: r.faults ?? [] } };
  if (step === 'rest') return r.outcome === 'BOOKED' ? { ok: true, view, text: booked(r.count) } : { ok: false, view, text: DONE.none };
  return { ok: true, view, text: r.outcome === 'UNCHANGED' ? DONE.same : DONE[step] };
}
