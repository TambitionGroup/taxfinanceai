// The review of the invoices (TFAI-NVR-002, OD-160; R-076 to R-081, R-160, R-171, R-172): the original on the left, what was read on
// the right, one invoice after the other in the order of their dates. The AI looked at each one first; a person accepts, corrects or
// rejects it, one press for one invoice. Those without any question also stand in one list, where a person takes away what they want to see
// first and accepts the rest with one press (Owner, 2026-12-28). K3 runs the checks, decides and gives the number; the page shows and
// forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { PROBLEM, SIDE, data, field, get, hidden, invoiceRefusal, minor, select, text } from './invoice_view.js';
import { KIND_TEXT } from './inbox_view.js';
import { CAR, HOME } from './costs_view.js';
import { REASONS, reasonOf, reasonSelect } from './reason_view.js';
import { driveLink } from './review_view.js';
import { rateText } from './rates_view.js';
import { yearFields } from './years.js';
import { CATEGORY } from './bill_view.js';

export const REVIEW_STATE = { WAITING: 'Waits for your review', ACCEPTED: 'Accepted', REJECTED: 'Rejected, does not count', REPLACE: 'Correction requested', NOT_INVOICE: 'Not an invoice' };
export const REVIEW_CLASS = { WAITING: 'waiting', ACCEPTED: 'accepted', REJECTED: 'rejected', REPLACE: 'rejected', NOT_INVOICE: 'rejected' };
// an acceptance that was given before the review of the invoices was introduced: where it came from
export const CARRIED = { MARK: 'Accepted before the review was introduced', INBOX: 'Accepted in the Inbox before the review was introduced', YEAR: 'Accepted with the closing of the fiscal year, before the review was introduced' };
const AI = { OK: 'In order', QUESTION: 'Question', NOT_INVOICE: 'Not an invoice', REJECT: 'Reject' };
const FINDING = { NO_YEAR: 'No fiscal year of the company holds its date', WRONG_YEAR: 'It lies in the folder of another fiscal year', INCOMPLETE: 'A value is missing or not right', OTHER_READING: 'This file was read more than once; compare the values with the original, only this reading will count', NO_AI_REVIEW: 'The AI has not reviewed it', AI_REJECTED: 'The AI would not accept it',
  COST_ENTERED: 'It was entered as a cost that no person has reviewed', COST_DIFFERS: 'It was entered as a cost with another amount, another part of the company or two payers', COST_AS_INCOME: 'It was entered as a cost and would now count as income' };
// what else can keep an invoice out of a list: the word of the AI, and an earlier decision
const ASKED = { AI_NOT_INVOICE: 'The AI says it is not an invoice', AI_REJECT: 'The AI would not accept it', AI_QUESTION: 'The AI has a question about it', PRIVATE_COST: 'The AI takes it for a private cost', DECIDED_BEFORE: 'It was decided before' };
const FIELD = { party: 'Supplier or customer', document_number: 'Number', issue_date: 'Date', due_date: 'Due date', currency: 'Currency', subtotal: 'Amount before tax', tax_amount: 'GST/HST', other_tax_amount: 'Other tax', tip_amount: 'Tip', total: 'Total',
  supplier_gst_hst_number: 'GST/HST number of the supplier', buyer: 'Made out to', description: 'Description', account: 'Account', side: 'Kind', cost: 'Whose cost', result: 'Result' };
const COST = { COMPANY: 'A cost of the company', PERSONAL: 'A private cost', MIXED: 'Partly a cost of the company' };
const OTHER = { ...Object.fromEntries(['BANKING', 'INVESTMENT', 'LEDGER_REPORT', 'TIMESHEET_PAYROLL', 'CORPORATION', 'CRA_REPORT', 'TAX_SLIP'].map((k) => [k, KIND_TEXT[k]])), OTHER: 'Another document' };
// the field that a check speaks about
const AT = { BAD_ARITHMETIC: 'total', WRONG_RATE: 'tax_amount', NO_TAX_STATEMENT: 'tax_amount', NO_TAX_CHARGED: 'tax_amount', TAX_NOT_REGISTERED: 'tax_amount', NO_SUPPLIER_NUMBER: 'supplier_gst_hst_number', SUPPLIER_NOT_REGISTERED: 'supplier_gst_hst_number',
  CHECK_REGISTRY: 'supplier_gst_hst_number', WRONG_OWN_NUMBER: 'supplier_gst_hst_number', NO_OWN_NUMBER: 'supplier_gst_hst_number', OTHER_BUYER: 'buyer', NO_BUYER: 'buyer', NO_YEAR: 'issue_date', WRONG_YEAR: 'issue_date', RATE_MISSING: 'currency', RATE_FETCHING: 'currency',
  WRONG_FOLDER: 'side', SMALL_DIFFERENCE: 'total', COST_AS_INCOME: 'side', DUPLICATE: 'document_number', NO_DESCRIPTION: 'description', NO_TERMS: 'due_date', ASSET_OR_EXPENSE: 'account' };
const CODES = { 'E-INVOICE-CHECK': 'a check does not pass; correct the marked fields', 'E-INVOICE-REASON': 'write the reason why it is accepted as it is', 'E-REASON-MISSING': 'choose the reason of the change', 'E-NUMBER-TAKEN': 'the number printed on it belongs to the series and is given already; decide whether it gets the next number',
  'E-SERIES-USED': 'numbers with this beginning were given already, so it stays', 'E-SERIES-SAME': 'the two beginnings must differ, also when capital and small letters are not told apart', 'E-CONFIRM-PERSON': 'only the owner or the CPA decides on an invoice, in the web application',
  'E-VALUE-UNCONFIRMED': 'a value was rejected on the page Confirmation; enter the right one', 'E-CURRENCY': 'this currency is not known', 'E-INPUT-DATE': 'this day is not right', 'E-INPUT-AMOUNT': 'this amount is not right', 'E-FIELD-RULE': 'this entry has not the right form', 'E-NOT-FOUND': 'this invoice was read again or is no longer there' };
// why an invoice of the list was left as it was
const LEFT = { 'E-BILL-ASSET': 'it holds something that is used for years; open it and enter the first day of use', 'E-STATE-TRANSITION': 'it is decided already', 'E-INVOICE-REASON': 'there is a question about it now; open it and decide', 'E-NOT-FOUND': 'it changed since you opened the list; open it and decide', 'E-YEAR-LOCKED': 'its fiscal year is closed' };
const OTHERS = 'there is another question about it; open it and decide';
export const reviewLabels = () => [REVIEW_STATE, CARRIED, AI, FINDING, ASKED, FIELD, COST, OTHER, CODES, LEFT, [OTHERS]].flatMap((x) => Object.values(x));
const lineLabel = (key) => { const m = key.match(/^line\.(\d+)\.(amount|description)$/); return m ? (m[2] === 'amount' ? `Amount of line ${Number(m[1])}` : `Description of line ${Number(m[1])}`) : null; };
const labelOf = (key) => FIELD[key === 'supplier' || key === 'customer' ? 'party' : key] ?? lineLabel(key) ?? words(key);

export function decideRefusal(r) {
  const said = CODES[r?.code];
  return said ? `${said}${r.field && FIELD[r.field] ? `: ${FIELD[r.field]}` : ''}` : invoiceRefusal(r);
}

// what the address says: the invoice in hand, the one before it and the filter, with the question whose invoices are listed
const FINDING_RE = /^[A-Z][A-Z_]{1,39}$/;
export function reviewQuery(url) {
  const id = (k) => { const v = url.searchParams.get(k) ?? ''; return UUID_RE.test(v) ? { [k === 'id' ? 'source_id' : k]: v } : {}; };
  return { view: 'REVIEW', ...id('id'), ...id('after'), ...({ question: { filter: 'QUESTION' }, clear: { filter: 'CLEAR' }, finding: { filter: 'FINDING', ...(FINDING_RE.test(url.searchParams.get('code') ?? '') ? { finding: url.searchParams.get('code') } : {}) } }[url.searchParams.get('filter')] ?? {}) };
}
const address = (q) => { const s = Object.entries(q).filter(([, v]) => v).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&'); return s ? `?${s}` : ''; };

const ORDER = ['document_number', 'issue_date', 'due_date', 'currency', 'subtotal', 'tax_amount', 'other_tax_amount', 'tip_amount', 'total', 'supplier_gst_hst_number', 'buyer', 'description'];
const AMOUNT = /^(subtotal|tax_amount|other_tax_amount|tip_amount|total|line\.\d+\.amount)$/;
const LINE = /^line\.\d{1,4}\.(amount|description)$/;
const pattern = (k) => (AMOUNT.test(k) ? '-?[0-9]{1,12}([.][0-9]{1,4})?' : /_date$/.test(k) ? '[0-9]{4}-[0-9]{2}-[0-9]{2}' : k === 'currency' ? '[A-Za-z]{3}' : k === 'supplier_gst_hst_number' ? '[0-9]{9}RT[0-9]{4}' : '');
const HINT = (k) => (/_date$/.test(k) ? 'Year, month and day, for example 2026-03-01' : k === 'supplier_gst_hst_number' ? 'Nine digits, RT and four digits' : '');

export const findingText = (f) => ASKED[f.code] ?? FINDING[f.code] ?? PROBLEM[f.code] ?? words(f.code);
// what the checks and the AI say about the fields of one invoice: by field, and what belongs to none
function remarks(d, refusal, cid) {
  const by = new Map();
  const add = (k, html) => by.set(k, [...(by.get(k) ?? []), html]);
  // what only the press can know comes with its refusal
  const pressed = (refusal?.items ?? []).filter((x) => x?.code in FINDING && !(d.findings ?? []).some((f) => f.code === x.code)).map((x) => ({ ...x, weight: 'REASON' }));
  for (const f of [...(d.findings ?? []), ...pressed].filter((x) => !x.accepted && x.code !== 'NO_AI_REVIEW' && x.code !== 'AI_REJECTED')) {
    const detail = f.code === 'INCOMPLETE' ? (f.field ? `: <span>${e(labelOf(f.field))}</span>` : '') : f.detail ? `: ${data(f.detail)}` : '';
    const twin = f.twin ? `: <a href="${e(`/app/c/${cid}/review?id=${f.twin.source_id}`)}">${data([f.twin.party, f.twin.number, f.twin.issue, f.twin.total, f.twin.currency].filter(Boolean).join(' '))}</a>` : '';
    const key = f.code === 'INCOMPLETE' && f.field ? (f.field === 'supplier' || f.field === 'customer' ? 'party' : f.field) : AT[f.code] ?? '';
    add(key, `<span class="msg${f.weight === 'NOTE' ? ' note' : ''}"><span>${e(findingText(f))}</span>${f.twin ? twin : detail}</span>`);
  }
  if (d.difference) add('total', `<span class="msg"><span>Total by the parts</span>: ${[d.difference.total !== undefined ? `<span>difference</span> ${data(d.difference.total)}` : '', d.difference.lines !== undefined ? `<span>difference of the lines</span> ${data(d.difference.lines)}` : ''].filter(Boolean).join(', ')}</span>`);
  const ai = (d.reviews ?? []).find((w) => w.actor === 'AI' && w.current);
  for (const p of ai?.points ?? []) add(p.field === 'supplier' || p.field === 'customer' ? 'party' : FIELD[p.field] || LINE.test(p.field) ? p.field : '', `<span class="msg"><strong>AI</strong>: ${data(p.reason)}</span>`);
  if (ai?.private_cost && keeps(d)) add('cost', '<span class="msg note"><strong>AI</strong>: <span>It may be a private cost.</span> <span>The part of the company was reviewed with the cost and stays, unless you choose otherwise.</span></span>');
  return { by, ai };
}

// a person reviewed the cost that was entered with this document and gave the company a part of it: the mark "private" of the AI does not choose against that
const keeps = (d) => d.entered_cost?.state === 'ACCEPTED' && Number(d.entered_cost.share) > 0;

// the same document entered before as a cost of the home or the vehicle: what the invoice takes over
function enteredHtml(d) {
  const c = d.entered_cost;
  if (!c || d.state === 'ACCEPTED') return '';
  const one = (i) => `<li><span>${e(HOME[i.use] ?? CAR[i.use] ?? words(i.use))}</span>: ${data(i.party)}, <span translate="no">${minor(i.total)} CAD</span>, <span>part of the company</span> <span translate="no">${e(i.share)} %</span>, <span>paid by</span> ${i.paid_by ? data(i.paid_by) : `<span>${i.payer === 'OWNER' ? 'the owner' : 'the company'}</span>`}</li>`;
  return `<div class="notice${c.state === 'ACCEPTED' ? '' : ' warn'}"><p><span>This document was entered as a cost.</span> <span>${c.state === 'ACCEPTED' ? 'With your acceptance the invoice takes over its kind, the part of the company and who paid.' : 'No person has reviewed this cost, so the invoice takes nothing over from it.'}</span></p><ul>${(c.items ?? []).map(one).join('')}</ul></div>`;
}

function historyHtml(d) {
  const show = (k, v) => (k === 'result' ? `<span>${e(REVIEW_STATE[v] ?? words(v))}</span>` : k === 'cost' ? `<span>${e(COST[v] ?? v)}</span>` : k === 'side' ? `<span>${e(SIDE[v] ?? v)}</span>` : data(v || '-'));
  const row = (w) => `<tr><td>${e(when(w.at))}</td><td>${w.actor === 'AI' ? 'AI' : data(w.by ?? '')}</td><td><span>${e(w.actor === 'AI' ? AI[w.result] : REVIEW_STATE[w.result])}</span>${w.number ? `<br>${data(w.number)}` : ''}</td>`
    + `<td>${Object.entries(w.change ?? {}).map(([k, x]) => `<span>${e(labelOf(k))}</span>: ${show(k, x.old)} → ${show(k, x.new)}`).join('<br>')}</td><td>${w.reason ? (REASONS[w.reason] ? `<span>${e(REASONS[w.reason])}</span>` : data(w.reason)) : ''}${(w.points ?? []).map((p) => `<span>${e(labelOf(p.field))}</span>: ${data(p.reason)}`).join('<br>')}</td></tr>`;
  const numbers = (d.numbers ?? []).map((n) => `<li>${data(n.number)} <span>${n.state === 'VOID' ? 'Void' : 'Given'}</span>${n.printed ? ` <span>(printed on it)</span>` : ''}${n.reason ? `: ${data(n.reason)}` : ''}</li>`).join('');
  return `<details${d.changed ? ' open' : ''}><summary>All reviews of this invoice</summary>${(d.reviews ?? []).length ? `<table><tr><th>When</th><th>Who</th><th>Result</th><th>Change</th><th>Reason</th></tr>${d.reviews.map(row).join('')}</table>` : '<p>None yet.</p>'}${numbers ? `<ul>${numbers}</ul>` : ''}</details>`;
}

// d: the invoice in hand; ctx: { csrf, cid, q, y, accounts }; typed: what the last form held, after a refusal; r: that refusal
function invoiceHtml(d, ctx, typed, refusal) {
  const { by, ai } = remarks(d, refusal, ctx.cid);
  const head = `${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${hidden('source_id', d.source_id)}${ctx.q.filter ? hidden('filter', 'question') : ''}${yearFields(ctx.y)}`;
  const v = { ...d.values };
  v.party = v[d.side === 'INCOME' ? 'customer' : 'supplier'] ?? v.supplier ?? v.customer;
  v.currency = { value: d.currency };
  const last = (d.reviews ?? []).find((w) => w.actor === 'PERSON');
  const value = (k) => typed?.get(`v_${k}`) ?? v[k]?.value ?? '';
  const mark = (k, html) => { const m = by.get(k) ?? []; const serious = m.some((x) => !x.includes('class="msg note"')); return m.length ? html.replace('<div class="field">', `<div class="field${serious ? ' bad' : ''}">`).replace(/<\/div>$/, `${m.join('')}</div>`) : html; };
  const box = (k) => mark(k, text(`v_${k}`, labelOf(k), { value: value(k), max: 200, pattern: pattern(k), hint: [HINT(k), v[k]?.page ? `Page ${v[k].page}` : ''].filter(Boolean).join('. '), optional: !['document_number', 'issue_date', 'currency', 'total'].includes(k) }));
  const lines = Object.keys(v).filter((k) => LINE.test(k)).sort((a, b) => a.split('.')[1] - b.split('.')[1] || (a < b ? 1 : -1));
  const accounts = ctx.accounts ?? [];
  const account = typed?.get('account') ?? last?.account ?? ai?.account ?? '';
  const cost = typed?.get('cost') || (ai?.private_cost && !last && !keeps(d) && d.cost !== 'MIXED' ? 'PERSONAL' : d.cost || 'COMPANY');
  const side = typed?.get('side') ?? d.side;
  const choose = (k, map, chosen) => Object.entries(map).map(([id, t]) => `<option value="${e(id)}"${id === chosen ? ' selected' : ''}>${e(t)}</option>`).join('');
  const more = [mark('side', select('side', FIELD.side, choose('side', SIDE, side))),
    accounts.length ? mark('account', select('account', FIELD.account, `<option value="">Not chosen</option>${accounts.map((a) => `<option translate="no" value="${e(a.account)}"${a.account === account ? ' selected' : ''}>${e(`${a.account} ${a.name}`)}</option>`).join('')}`, '', true)) : '',
    d.side === 'EXPENSE' ? (cost === 'MIXED' ? `<div class="field"><span>${FIELD.cost}</span><span class="fixed">${COST.MIXED}</span></div>` : mark('cost', select('cost', FIELD.cost, choose('cost', { COMPANY: COST.COMPANY, PERSONAL: COST.PERSONAL }, cost), 'A private cost does not count as a cost of the company'))) : ''].join('');
  // R-266: an account of things that are used for years asks for what the register of assets needs. The invoice and the register get their entries in the same step
  const thing = refusal?.code === 'E-BILL-ASSET' ? refusal.lines?.[0] ?? {} : null;
  const was = (k, first = '') => String(typed?.get(`asset_${k}`) ?? first);
  const asset = thing || typed?.has('asset_in_service') ? `<section class="question" id="asset"><h3>This is used for years</h3><p>It goes into the register of assets with its class and its first day of use. The CPA counts the depreciation from there.</p><div class="fields">${text('asset_in_service', 'First day of use', { value: was('in_service'), max: 10, pattern: '[0-9]{4}-[0-9]{2}-[0-9]{2}', hint: HINT('x_date') })}`
    + `${thing?.needs_class === false ? '' : text('asset_class', 'Class for the tax (CCA)', { value: was('class') || (thing?.class ?? ''), max: 6, pattern: '[0-9]{1,2}([.][0-9])?', hint: 'For example 50 for computers, 8 for furniture, 10 for vehicles' })}${select('asset_category', 'Kind', choose('category', CATEGORY, was('category') || (thing?.category ?? 'OTHER')))}${text('asset_name', 'Name in the register', { value: was('name'), max: 120, optional: true, hint: 'If left empty, the name of the supplier' })}</div></section>` : '';
  const decided = d.state !== 'WAITING';
  const ask = decided || !ai || ['REJECT', 'NOT_INVOICE'].includes(ai.result) || (d.findings ?? []).some((f) => !f.accepted && f.weight === 'REASON') || ['E-INVOICE-REASON', 'E-REASON-MISSING'].includes(refusal?.code);
  const first = [...by.keys()].find((k) => ORDER.includes(k)) ?? 'total';
  const general = (by.get('') ?? []).join('<br>');
  const given = (d.numbers ?? []).find((n) => n.state === 'GIVEN')?.number;
  const said = ai ? `<span>AI</span>: <strong>${e(AI[ai.result])}</strong>${ai.document_kind ? ` (<span>${e(OTHER[ai.document_kind] ?? words(ai.document_kind))}</span>)` : ''}` : `<strong>${FINDING.NO_AI_REVIEW}</strong>`;
  const accept = `<form method="post" action="/app/review/decide" class="decide" id="invoice">${head}${hidden('mark', 'ACCEPTED')}<div class="fields">${mark('party', text('v_party', FIELD.party, { value: value('party'), max: 200 }))}${ORDER.map(box).join('')}${more}</div>`
    + `${lines.length ? `<details${lines.some((k) => by.has(k)) || d.difference?.lines !== undefined ? ' open' : ''}><summary>Lines</summary><div class="fields">${lines.map(box).join('')}</div></details>` : ''}`
    + `${d.currency !== 'CAD' ? `<p><span>Exchange rate</span>: ${rateText(d.rate)} <a href="/app/c/${e(ctx.cid)}/rates">Exchange rates</a></p>` : ''}`
    + `${ask ? `<div class="fields">${field('Reason', (id) => `<input type="text" id="${id}" name="reason" maxlength="400" value="${e(typed?.get('reason') ?? '')}">`, decided ? 'Why the decision changes' : 'Why it is accepted although something was noticed', decided)}${decided ? `<div class="field"><span>${reasonSelect(typed?.get('reason_code') ?? '')}</span></div>` : ''}</div>` : ''}`
    + `${asset}${refusal?.code === 'E-NUMBER-TAKEN' ? `<p><label><input type="checkbox" name="next_number" value="yes">Give it the next number of the series</label></p>` : ''}`
    + `<div class="row"><button data-key="a">${icon('yes')}${decided ? 'Accept with this change' : 'Accept'}<kbd>A</kbd></button><label class="button quiet" data-key="c" for="correct">${icon('edit')}Correct<kbd>C</kbd></label><label class="button quiet" data-key="r" for="why">${icon('no')}Reject<kbd>R</kbd></label></div></form>`;
  const reject = `<form method="post" action="/app/review/decide" class="decide">${head}<div class="field"><label for="why">Reason for a rejection or a request</label><input type="text" id="why" name="note" maxlength="400" required></div><div class="row"><button name="mark" value="REJECTED" class="quiet">${icon('no')}Reject it</button><button name="mark" value="REPLACE" class="quiet">${icon('edit')}Request a corrected invoice</button></div></form>`
    + `<details${ai?.result === 'NOT_INVOICE' && !decided ? ' open' : ''}><summary>It is not an invoice</summary><form method="post" action="/app/review/decide" class="decide">${head}${hidden('mark', 'NOT_INVOICE')}<div class="fields">${select('document_kind', 'What it is', Object.entries(OTHER).map(([k, t]) => `<option value="${k}"${k === ai?.document_kind ? ' selected' : ''}>${e(t)}</option>`).join(''))}`
    + `${text('note', 'Reason', { optional: !decided, max: 400 })}</div><div class="row"><button class="quiet">${icon('file')}Move it to this kind</button></div></form></details>`;
  const preview = driveLink(d.copy_file_id, 'preview');
  const original = preview ? `<iframe src="${e(preview)}" title="The original" width="640" height="820" sandbox="allow-scripts allow-same-origin allow-popups" referrerpolicy="no-referrer"></iframe><p><a href="${e(driveLink(d.copy_file_id))}" rel="noopener noreferrer" target="_blank">Open the original in Google Drive</a></p>` : '<p>The original cannot be shown.</p>';
  // the control Correct leads to the first field that needs a look
  const body = accept.replace(new RegExp(`for="(i\\d+)"([^]*?)id="\\1" name="v_${first}"`), 'for="correct"$2id="correct" name="v_' + first + '"');
  return `<div class="review"><div class="document">${original}</div><div><p><span class="state ${REVIEW_CLASS[d.state]}">${REVIEW_STATE[d.state] ?? e(words(d.state))}</span> ${given ? `<strong translate="no">${e(given)}</strong> ` : ''}${said}</p><p>${data(d.name ?? '')}</p>`
    + `${d.changed ? `<p class="notice warn"><span>Another person changed your decision</span>: ${data(d.changed.by ?? '')}, ${e(when(d.changed.at))}</p>` : ''}${CARRIED[d.carried?.from] ? `<p><span>${CARRIED[d.carried.from]}</span>: ${data(d.carried.by ?? '')}, ${e(when(d.carried.at))}</p>` : ''}${d.note && decided ? `<p>${data(d.note)}</p>` : ''}${general ? `<p>${general}</p>` : ''}${enteredHtml(d)}`
    + `${d.locked ? '<p class="notice warn">The fiscal year is closed and takes no change.</p>' : `${body}${reject}`}${historyHtml(d)}</div></div>`;
}

// the list of the invoices without any question: every box is ticked, a person takes away what they want to look at first
function clearHtml(r, csrf, cid, y) {
  const list = r.clear ?? [];
  if (!list.length) return '<p>No invoice without a question waits.</p>';
  const name = new Map((r.accounts ?? []).map((a) => [a.account, a.name]));
  const row = (x) => `<tr><td><input type="checkbox" name="invoice" value="${e(x.source_id)}:${e(x.record_id)}" checked aria-label="Choose this invoice"></td><td>${e(x.issue ?? '')}</td><td><a href="${e(`/app/c/${cid}/review?id=${x.source_id}`)}">${data(x.party || '-')}</a><br><small>${SIDE[x.side]}</small></td><td translate="no">${e(x.number ?? '')}</td>`
    + `<td class="num"><span translate="no">${e(x.total ?? '')} ${e(x.currency ?? '')}</span></td><td>${x.account ? data([x.account, name.get(x.account)].filter(Boolean).join(' ')) : '-'}</td><td>${driveLink(x.copy_file_id) ? `<a href="${e(driveLink(x.copy_file_id))}" rel="noopener noreferrer" target="_blank">Open the original</a>` : ''}</td></tr>`;
  return `<section class="panel" id="clear"><h2>Invoices without a question</h2><p>The AI had no question about these invoices and no check has anything to say. Take the mark away from each one that you want to look at first. Every accepted invoice counts and gets its number.</p>`
    + `<form method="post" action="/app/review/list">${hidden('csrf', csrf)}${hidden('company_id', cid)}${yearFields(y)}<p><label><input type="checkbox" checked data-marks="invoice"> All invoices of this list</label></p>`
    + `<table class="wide"><tr><th>Choose</th><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>Account</th><th>Original</th></tr>${list.map(row).join('')}</table>`
    + `${r.clear_more ? '<p>More of them follow after these.</p>' : ''}<p><button>${icon('yes')}Accept the marked invoices</button></p></form></section>`;
}

// the invoices that wait, by question: the same question about many of them is answered once, with one reason. An invoice with another question besides is not ticked
function findingHtml(r, csrf, cid, y, note = {}) {
  const groups = r.groups ?? [];
  if (!groups.length) return '<p>No invoice with a question waits.</p>';
  const name = new Map((r.accounts ?? []).map((a) => [a.account, a.name]));
  const pills = groups.map((g) => `<a class="pill" href="${e(`/app/c/${cid}/review?filter=finding&code=${g.code}`)}"${g.code === r.finding ? ' aria-current="true"' : ''}><span>${e(findingText(g))}</span> <span translate="no">${e(g.count)}</span></a>`).join('');
  const typed = note.typed;
  const ticked = r.accept && r.finding !== 'DUPLICATE';  // of two copies a person chooses which one counts
  const picked = typed ? new Set(typed.getAll('invoice').map(String)) : null;
  const row = (x) => {
    const key = `${x.source_id}:${x.record_id}`;
    const also = (x.others ?? []).map((c) => `<br><small class="msg"><span>Another question</span>: <span>${e(findingText({ code: c }))}</span></small>`).join('');
    const said = (x.said ?? []).map((w) => `<br><small>AI: ${data(w.reason)}</small>`).join('');
    return `<tr><td><input type="checkbox" name="invoice" value="${e(key)}"${(picked ? picked.has(key) : ticked && x.fits) ? ' checked' : ''} aria-label="Choose this invoice"></td><td>${e(x.issue ?? '')}</td><td><a href="${e(`/app/c/${cid}/review?id=${x.source_id}`)}">${data(x.party || '-')}</a><br><small>${SIDE[x.side]}</small>${said}${also}</td><td translate="no">${e(x.number ?? '')}</td>`
      + `<td class="num"><span translate="no">${e(x.total ?? '')} ${e(x.currency ?? '')}</span></td><td>${x.account ? data([x.account, name.get(x.account)].filter(Boolean).join(' ')) : '-'}</td><td>${driveLink(x.copy_file_id) ? `<a href="${e(driveLink(x.copy_file_id))}" rel="noopener noreferrer" target="_blank">Open the original</a>` : ''}</td></tr>`;
  };
  const chosen = typed?.get('document_kind');
  return `<p class="row" role="group" aria-label="Questions">${pills}</p><section class="panel" id="finding"><h2>${e(findingText({ code: r.finding }))}</h2><p>${r.accept ? 'One reason answers this question for every marked invoice. An invoice with another question besides stays until you decide on it by itself.' : 'These invoices cannot be accepted together. Open one to correct it, or reject the marked ones with one reason.'}</p>`
    + `<form method="post" action="/app/review/list">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('filter', 'finding')}${hidden('finding', r.finding)}${yearFields(y)}<p><label><input type="checkbox" data-marks="invoice"> All invoices of this list</label></p>`
    + `<table class="wide"><tr><th>Choose</th><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>Account</th><th>Original</th></tr>${(r.list ?? []).map(row).join('')}</table>${r.more ? '<p>More of them follow after these.</p>' : ''}`
    + `<div class="fields">${text('reason', 'Reason', { value: String(typed?.get('reason') ?? ''), max: 400, hint: 'It is written into the history of every marked invoice', optional: !r.reason })}${select('document_kind', 'What it is', Object.entries(OTHER).map(([k, t]) => `<option value="${k}"${k === chosen ? ' selected' : ''}>${e(t)}</option>`).join(''), 'Only for files that are not invoices')}</div>`
    + `<div class="row">${r.accept ? `<button name="mark" value="ACCEPTED">${icon('yes')}Accept the marked invoices</button>` : ''}<button name="mark" value="REJECTED" class="quiet">${icon('no')}Reject the marked invoices</button><button name="mark" value="NOT_INVOICE" class="quiet">${icon('file')}Move them to this kind</button></div></form></section>`;
}

// st: invoice_documents with view REVIEW; note: { typed, refusal } of the form before, after a refusal
export function reviewHtml(st, csrf, cid, q, y, note = {}) {
  if (!st?.ok || !st.review) return { status: 409, body: `<p>${e(decideRefusal(st))}</p>` };
  const r = st.review;
  const id = e(cid);
  const clear = q.filter === 'CLEAR';
  const finding = q.filter === 'FINDING';
  const at = (x) => e(`/app/c/${cid}/review${address({ filter: q.filter ? 'question' : '', ...x })}`);
  const waits = r.rows.filter((x) => x.state === 'WAITING');
  const asks = waits.filter((x) => x.question);
  const d = r.invoice;
  const top = `<p><span>${waits.length} of ${r.rows.length} invoices wait for your review.</span> <span>${asks.length} with a question.</span> <a href="/app/c/${id}/invoices">Invoices</a></p>`
    + `<p class="row" role="group" aria-label="Filter"><a class="pill" href="${e(`/app/c/${cid}/review`)}"${q.filter ? '' : ' aria-current="true"'}>All</a><a class="pill" href="${e(`/app/c/${cid}/review?filter=question`)}"${q.filter && !clear && !finding ? ' aria-current="true"' : ''}>With a question</a><a class="pill" href="${e(`/app/c/${cid}/review?filter=finding`)}"${finding ? ' aria-current="true"' : ''}>By question</a><a class="pill" href="${e(`/app/c/${cid}/review?filter=clear`)}"${clear ? ' aria-current="true"' : ''}>Without a question</a></p>`;
  if (finding) return { status: 200, body: `${top}${findingHtml(r, csrf, cid, y, note)}` };
  if (clear) return { status: 200, body: `${top}${clearHtml(r, csrf, cid, y)}` };
  const hand = d ? invoiceHtml(d, { csrf, cid, q, y, accounts: r.accounts }, note.typed, note.refusal) : `<p>${waits.length ? 'No invoice with a question waits.' : r.rows.length ? 'Every invoice of this fiscal year is reviewed.' : 'No invoice.'}</p>`;
  const rows = (q.filter ? r.rows.filter((x) => x.question && x.state === 'WAITING') : r.rows).slice(0, 500).map((x) => `<tr${x.source_id === d?.source_id ? ' aria-current="true"' : ''}><td>${e(x.issue ?? '')}</td><td><a href="${at({ id: x.source_id })}">${data(x.party || '-')}</a><br><small>${SIDE[x.side]}</small></td><td translate="no">${e(x.number ?? '')}</td><td class="num"><span translate="no">${e(x.total ?? '')} ${e(x.currency ?? '')}</span></td>`
    + `<td>${x.ai ? AI[x.ai] : '<span>Not reviewed yet</span>'}</td><td><span class="state ${REVIEW_CLASS[x.state] ?? ''}">${REVIEW_STATE[x.state] ?? e(words(x.state))}</span>${x.given ? `<br>${data(x.given)}` : ''}</td></tr>`).join('');
  const s = r.series ?? {};
  const beginning = (name, side, label) => (s[side]?.used ? `<div class="field"><span>${label}</span><span class="fixed" translate="no">${e(s[side].prefix)}</span><span class="hint">Numbers with this beginning were given, so it stays.</span></div>` : text(name, label, { value: s[side]?.prefix ?? '', max: 10, pattern: '[A-Za-z][A-Za-z0-9]{0,9}' }));
  const series = `<details id="series"><summary>Beginnings of the invoice numbers</summary><p>Every accepted invoice gets the next number of its series. A number is given once and never again.</p><form method="post" action="/app/review/series">${hidden('csrf', csrf)}${hidden('company_id', cid)}<div class="fields">${beginning('expense', 'EXPENSE', 'Invoices from suppliers')}${beginning('income', 'INCOME', 'Invoices to customers')}</div>`
    + `${s.EXPENSE?.used && s.INCOME?.used ? '' : `<p><button class="quiet">${icon('save')}Save</button></p>`}</form></details>`;
  const voids = (r.void ?? []).length ? `<details><summary>Void numbers</summary><ul>${r.void.map((n) => `<li>${data(n.number)}: ${data(n.reason ?? '')}</li>`).join('')}</ul></details>` : '';
  const kinds = (r.other_kinds ?? []).length ? `<details><summary>Files that are not invoices</summary><p>They wait to be read as what they are.</p><ul>${r.other_kinds.map((x) => `<li><a href="${at({ id: x.source_id })}">${data(x.name ?? '')}</a>: <span>${e(OTHER[x.document_kind] ?? words(x.document_kind))}</span></li>`).join('')}</ul></details>` : '';
  return { status: 200, body: `${top}${hand}${rows ? `<h2 id="list">Invoices of the fiscal year</h2><table class="wide"><tr><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>AI</th><th>State</th></tr>${rows}</table>` : ''}${series}${voids}${kinds}` };
}

// deps: { call(tool, input) } -> { view, text, ok, typed, refusal }
export async function reviewPost(action, f, cid, { call }) {
  const filter = get(f, 'filter') === 'question' ? 'question' : '';
  if (action === 'series') {
    const r = await call('invoice_series_set', { company_id: cid, ...(f.has('expense') ? { expense: get(f, 'expense') } : {}), ...(f.has('income') ? { income: get(f, 'income') } : {}) });
    return r.ok ? { view: '#series', ok: true, text: 'The beginnings of the invoice numbers are saved.' } : { view: '#series', ok: false, text: `Not done: ${decideRefusal(r)}.` };
  }
  if (action === 'list') {  // the marked ones of a list: those without a question, or those with the same question
    const finding = get(f, 'filter') === 'finding' && FINDING_RE.test(get(f, 'finding')) ? get(f, 'finding') : '';
    const kind = finding && ['REJECTED', 'NOT_INVOICE'].includes(get(f, 'mark')) ? get(f, 'mark') : 'ACCEPTED';
    const view = finding ? `?filter=finding&code=${finding}` : '?filter=clear';
    const again = finding ? { typed: f } : {};
    const invoices = [...new Set(f.getAll('invoice').map(String))].map((x) => x.split(':')).filter((x) => x.length === 2 && x.every((id) => UUID_RE.test(id))).slice(0, 50).map(([source, record]) => ({ source_id: source, record_id: record }));
    if (!invoices.length) return { view, ok: false, text: 'Mark at least one invoice.', ...again };
    const reason = finding ? get(f, 'reason') : '';
    const r = await call('invoice_mark', { company_id: cid, mark: kind, invoices, ...(finding && kind === 'ACCEPTED' ? { finding } : {}), ...(reason ? { reason } : {}), ...(kind === 'NOT_INVOICE' ? { document_kind: get(f, 'document_kind') } : {}) });
    if (!r.ok) return { view, ok: false, text: `Not done: ${decideRefusal(r)}.`, ...again };
    const left = r.left ?? [];
    const why = (x) => { const list = (x.findings ?? []).map((c) => `<span>${e(findingText({ code: c }))}</span>`).join(', '); return `<span>${e(list && finding ? OTHERS : LEFT[x.code] ?? decideRefusal(x))}</span>${list ? ` (${list})` : ''}`; };
    const n = r.decided ?? r.accepted;
    const said = kind === 'REJECTED' ? (n === 1 ? '1 invoice is rejected. The client has a to-do with your reason.' : `${n} invoices are rejected. The client has a to-do with your reason for each one.`)
      : kind === 'NOT_INVOICE' ? (n === 1 ? '1 file is no longer an invoice. It waits to be read as what it is.' : `${n} files are no longer invoices. They wait to be read as what they are.`)
        : n === 1 ? '1 invoice is accepted.' : `${n} invoices are accepted.`;
    return { view, ok: n > 0, text: said,
      more: left.length ? `<div class="notice warn"><p>These invoices were left as they are:</p><ul>${left.map((x) => `<li><a href="${e(`/app/c/${cid}/review?id=${x.source_id}`)}">${data(x.name ?? '-')}</a>: ${why(x)}</li>`).join('')}</ul></div>` : '' };
  }
  if (action !== 'decide') return null;
  const id = get(f, 'source_id');
  const mark = get(f, 'mark');
  const stay = address({ filter, id: UUID_RE.test(id) ? id : '' });
  let input = { source_id: id, mark, ...reasonOf(f) };
  if (mark === 'ACCEPTED') {
    const values = Object.fromEntries([...f].filter(([k]) => /^v_[a-z0-9_.]{1,60}$/.test(k)).map(([k, x]) => [k.slice(2), k === 'v_currency' ? String(x).trim().toUpperCase() : String(x).trim()]));
    const side = get(f, 'side');
    input = { ...input, values, ...(side ? { side } : {}), ...(get(f, 'account') ? { account: get(f, 'account') } : {}), ...(side === 'EXPENSE' && get(f, 'cost') ? { cost: get(f, 'cost') } : {}),
      ...(get(f, 'reason') ? { reason: get(f, 'reason') } : {}), ...(get(f, 'next_number') === 'yes' ? { next_number: true } : {}),
      ...(f.has('asset_in_service') ? { asset: Object.fromEntries(['in_service', 'class', 'category', 'name'].map((k) => [k, get(f, `asset_${k}`)]).filter(([, x]) => x)) } : {}) };
  } else {
    input = { ...input, ...(get(f, 'note') ? { note: get(f, 'note') } : {}), ...(mark === 'NOT_INVOICE' ? { document_kind: get(f, 'document_kind') } : {}) };
  }
  const r = UUID_RE.test(id) ? await call('invoice_mark', { company_id: cid, ...input }) : { ok: false, code: 'E-NOT-FOUND' };
  if (!r.ok) return { view: stay, ok: false, text: `Not done: ${decideRefusal(r)}.`, refusal: r, ...(mark === 'ACCEPTED' ? { typed: f } : {}) };
  const said = mark === 'ACCEPTED' ? (r.number ? `Accepted. Number: ${r.number}.` : 'The invoice is accepted.') : { REJECTED: 'The invoice is rejected. The client has a to-do with your note.', REPLACE: 'The correction is requested. The client has a to-do with your note.', NOT_INVOICE: 'The file is no longer an invoice. It waits to be read as what it is.' }[mark] ?? 'Saved.';
  return { view: address({ filter, after: id }), ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing changed.' : said };
}
