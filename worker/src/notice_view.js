// The notices of the CRA on the Home page (TFAI-NVR-002: R-037, R-135): the letters that wait for a person, with what was read beside the
// original, and the confirmed notices by calendar year: last year's first, then this year's, the earlier ones by one press. K3 decides
// what is stored (cra_notice_set); the page never pays, files or answers a letter.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, words } from './look.js';
import { data, field, get, hidden, text } from './invoice_view.js';
import { openLink } from './files_view.js';

const KIND = { ASSESSMENT: 'Notice of assessment', REASSESSMENT: 'Notice of reassessment', STATEMENT_OF_ACCOUNT: 'Statement of account', REQUEST: 'Request for information', REMINDER: 'Reminder', COLLECTION: 'Collection letter', INSTALMENT: 'Instalment reminder', OTHER: 'Another letter' };
const TAX = { INCOME_TAX: 'Corporate income tax', GST_HST: 'GST/HST', PAYROLL: 'Payroll deductions', OTHER: 'Another account' };
const EFFECT = { DUE: 'The company owes this amount', REFUND: 'The company receives this amount', NONE: 'No amount' };
const READ = { letter_kind: 'kind of letter', tax_account: 'tax account', issue_date: 'date of the letter', effect: 'owed or received', amount: 'amount', due_date: 'due date', period_start: 'first day of the period', period_end: 'last day of the period', about: 'what it is about' };
const FIELD = { kind: 'kind of letter', tax_account: 'tax account', issued_on: 'date of the letter', effect: 'owed or received', amount: 'amount', due_on: 'due date', period_from: 'first day of the period', period_to: 'last day of the period', note: 'what it is about', reason: 'reason for the correction', done_on: 'day on which it was settled' };
const CODES = { 'E-INPUT': 'an entry is not right', 'E-INPUT-DATE': 'this day is not possible', 'E-INPUT-AMOUNT': 'enter an amount above zero, or leave it empty when the letter names none', 'E-INPUT-TEXT': 'write it in a few words', 'E-VER-STALE': 'it was changed meanwhile; look at it again',
  'E-NOT-FOUND': 'this letter is not there any more', 'E-CONFIRM-PERSON': 'only a person who may confirm can do this, on this page', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)' };
export const noticeLabels = () => [KIND, TAX, EFFECT, READ, FIELD, CODES].flatMap((x) => Object.values(x));
export const noticeKind = (n) => `<span>${e(KIND[n.kind] ?? words(n.kind))}</span>, <span>${e(TAX[n.tax_account] ?? words(n.tax_account))}</span>`;
export const noticeAmount = (n) => (n.amount ? `<span translate="no">${e(String(n.amount).replace(/\B(?=(\d{3})+(?!\d))(?<!\.\d*)/g, ','))}</span>` : '');
export const letterLink = (n) => openLink(n.copy_file_id, 'Open the letter') || data(n.name);

const choose = (name, label, map, v, optional = false) => field(label, (id) => `<select id="${id}" name="${name}"${optional ? '' : ' required'}><option value="">Choose</option>${Object.entries(map).map(([k, t]) => `<option value="${k}"${k === v ? ' selected' : ''}>${e(t)}</option>`).join('')}</select>`);
const day = (name, label, v, optional = false, hint = '') => field(label, (id) => `<input type="date" id="${id}" name="${name}" value="${e(v ?? '')}"${optional ? '' : ' required'}>`, hint, optional);
const form = (ctx, n, act, body, label, ic, quiet = false) => `<form method="post" action="/app/notices/set">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${ctx.back ? hidden('back', ctx.back) : ''}${hidden('source_id', n.source_id)}${hidden('action', act)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
const fields = (v, correct) => `<div class="fields">${choose('kind', 'Kind of letter', KIND, v.kind)}${choose('tax_account', 'Tax account', TAX, v.tax_account)}${day('issued_on', 'Date of the letter', v.issued_on)}`
  + `${choose('effect', 'Owed or received', EFFECT, v.effect)}${text('amount', 'Amount', { max: 16, optional: true, value: v.amount ?? '', pattern: '[0-9]{1,12}([.][0-9]{1,2})?', hint: 'In Canadian dollars, for example 1250.00' })}${day('due_on', 'Due date', v.due_on, true)}`
  + `${day('period_from', 'First day of the period', v.period_from, true)}${day('period_to', 'Last day of the period', v.period_to, true)}${text('note', 'What it is about', { optional: true, value: v.note ?? '' })}${correct ? text('reason', 'Reason for the correction') : ''}</div>`;

function letterHtml(ctx, l) {
  const r = l.reading;
  const failed = (l.failed ?? []).map((k) => READ[k]).filter(Boolean);
  return `<section class="card"><h3>${data(l.name)}</h3><p><span>Received ${e(l.received ?? '')}</span>. ${letterLink(l)}</p>`
    + (r ? '<p>This is what was read. Compare it with the letter, correct it if needed and confirm it.</p>' : '<p>This letter is not read yet. Your AI assistant reads it, or you enter it here yourself.</p>')
    + (failed.length ? `<p class="rose">Not used, because a check failed: ${failed.map((x) => `<span>${e(x)}</span>`).join(', ')}.</p>` : '')
    + `${form(ctx, l, 'SET', `${hidden('version_no', '0')}${fields(r ?? {}, false)}`, 'Confirm this notice', 'yes')}</section>`;
}

function yearHtml(ctx, y) {
  const row = (n) => `<tr><td>${e(n.issued_on)}</td><td>${noticeKind(n)}${n.note ? `<br><small>${data(n.note)}</small>` : ''}</td><td class="num">${noticeAmount(n)}${n.effect === 'NONE' ? '' : `<br><small>${e(EFFECT[n.effect])}</small>`}</td><td>${e(n.due_on ?? '')}</td><td>${letterLink(n)}</td>`
    + `<td>${n.done_on ? `<span>Settled on ${e(n.done_on)}</span>` : ''}${ctx.client ? '' : `${n.done_on ? form(ctx, n, 'OPEN', '', 'Not settled', 'back', true) : form(ctx, n, 'DONE', '', 'Settled', 'yes', true)}<details><summary>Correct it</summary>${form(ctx, n, 'SET', `${hidden('version_no', n.version_no)}${fields(n, true)}`, 'Save the correction', 'save')}</details>`}</td></tr>`;
  return `<table class="wide"><tr><th>Date</th><th>Kind</th><th class="num">Amount</th><th>Due date</th><th>Letter</th><th></th></tr>${y.notices.map(row).join('')}</table>`;
}

// The block of the Home page and of the page CRA (back: the page its forms return to); nothing while the company has neither a letter nor a notice
export function noticesHtml(st, csrf, cid, client = false, back = '') {
  if (!st?.ok || !(st.letters?.length || st.years?.length)) return '';
  const ctx = { csrf, cid, client, back };
  const present = Number(String(st.today).slice(0, 4));
  const letters = client ? [] : st.letters.map((l) => letterHtml(ctx, l));  // a client sees what was confirmed
  const of = (y) => st.years.find((x) => x.year === y);
  const near = [present - 1, present].filter(of).map((y) => `<h3>${y}</h3>${yearHtml(ctx, of(y))}`).join('');
  const far = st.years.filter((y) => y.year < present - 1);
  return `<section class="panel" id="notices"><h2>Notices of the CRA</h2>`
    + (letters.length ? `<p>${letters.length === 1 ? '1 letter waits' : `${letters.length} letters wait`} for your confirmation.</p>${letters.slice(0, 2).join('')}${letters.length > 2 ? `<details><summary>The other letters (${letters.length - 2})</summary>${letters.slice(2).join('')}</details>` : ''}` : '')
    + (near || (far.length ? '<p>No notice is dated in the last year or in this one.</p>' : ''))
    + (far.length ? `<details><summary>Earlier years (${far.reduce((n, y) => n + y.notices.length, 0)})</summary>${far.map((y) => `<h3>${e(y.year)}</h3>${yearHtml(ctx, y)}`).join('')}</details>` : '') + '</section>';
}

// what has to be done because of a notice, for the list of the Home page: the amount, the day and the letter itself
export const dueHtml = (list, days) => `<ul class="gone">${list.slice(0, 8).map((n) => `<li>${noticeKind(n)}${n.amount ? `: ${noticeAmount(n)}` : ''}${n.due_on ? `, <span>due ${e(n.due_on)}</span>, ${days(n.days)}` : ''}. ${letterLink(n)}</li>`).join('')}</ul>`;

export async function noticePost(f, cid, { call }) {
  const act = ['DONE', 'OPEN'].includes(get(f, 'action')) ? get(f, 'action') : 'SET';
  if (!UUID_RE.test(get(f, 'source_id'))) return { ok: false, text: `Not done: ${CODES['E-NOT-FOUND']}.` };
  const keys = act === 'SET' ? Object.keys(FIELD).filter((k) => k !== 'done_on') : [];
  const r = await call('cra_notice_set', { company_id: cid, source_id: get(f, 'source_id'), action: act, ...(act === 'SET' ? { version_no: Number(get(f, 'version_no')) } : {}), ...Object.fromEntries(keys.map((k) => [k, get(f, k)]).filter(([, v]) => v)) });
  if (!r.ok) return { ok: false, text: `Not done: ${CODES[r.code] ?? unknown(String(r.code ?? 'E-UNAVAILABLE'))}${FIELD[r.field] ? `: ${FIELD[r.field]}` : ''}.` };
  return { ok: true, text: act === 'DONE' ? 'The notice is marked as settled.' : act === 'OPEN' ? 'The notice is open again.' : 'The notice is confirmed. It stands under the year of its date.' };
}
