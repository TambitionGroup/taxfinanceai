// Payments of customers, credits and refunds, invoices that are written off, the bank lines that wait for their invoice, and the statement of account
// (TFAI-DEC-NEXT-007; R-258 to R-261; F-496 to F-499). The page records what happened to money; it never moves any. Every figure, proposal, rule and check
// is the database's: the form asks for them again while a person types (settleLive) and never counts itself.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { SETTLE_STEPS } from './role_view.js';
import { accountName, formTools, kept, link, partsHtml } from './trade_view.js';
import { OFFLINE, dateField, mailHtml, noMail, pdfHtml, press, sumsHtml } from './paper_view.js';
import { chip } from './sale_view.js';

const KINDS = { payment: 'PAYMENT', credit: 'CREDIT_USE', refund: 'REFUND', writeoff: 'WRITE_OFF' };
const PAGE = Object.fromEntries(Object.entries(KINDS).map(([k, v]) => [v, k]));
const TITLE = 'Payments received';
const NEW = { payment: 'Record a payment', credit: 'Use the credit of a customer', refund: 'Record a refund', writeoff: 'Write off an invoice' };
const CHANGE = { payment: 'Change the payment', credit: 'Change the use of the credit', refund: 'Change the refund' };
const NAME = { PAYMENT: 'Payment received', CREDIT_USE: 'Credit used', REFUND: 'Refund', WRITE_OFF: 'Write-off' };
const SAYS = {
  payment: 'This records money that has arrived. It moves no money.', credit: 'What the customer has paid too much or in advance pays open invoices. No money moves.',
  refund: 'This records money that was paid back to a customer. It moves no money.', writeoff: 'The invoice will not be paid. What is still open is taken out of what customers owe and becomes a cost.',
};
const BUTTON = { payment: 'Record the payment', credit: 'Use the credit', refund: 'Record the refund', writeoff: 'Write off' };
const METHOD = { ETRANSFER: 'E-transfer', TRANSFER: 'Bank transfer', CHEQUE: 'Cheque', CASH: 'Cash', CARD: 'Card', OTHER: 'Other' };
const TABS = [['', 'All'], ['payment', 'Payments'], ['unproved', 'Not yet checked'], ['credit_use', 'Credit used'], ['refund', 'Refunds'], ['write_off', 'Written off'], ['void', 'Taken out']];
const MOVES = { INVOICE: 'Invoice', CREDIT_NOTE: 'Credit note', WRITTEN_OFF: 'Written off', BACK: 'Owed again after the write-off', RECEIVED: 'Payment received', REFUND: 'Refund' };
const AGES = { NOT_DUE: 'Not due yet', D30: '1 to 30 days late', D60: '31 to 60 days late', D90: '61 to 90 days late', OLDER: 'More than 90 days late' };
const QUESTIONS = {
  reported: 'Was the GST/HST of this invoice reported in a GST/HST return and remitted?', arms_length: 'Is the customer at arm\'s length, that is, not related to the company or its owners?',
  uncollectable: 'Is this a bad debt that is written off in the books because it cannot be collected?',
};
const DONE = {
  'payment.record': 'The payment is recorded.', 'credit.record': 'The credit is used.', 'refund.record': 'The refund is recorded.', 'writeoff.record': 'The invoice is written off.', change: 'The change is saved.', void: 'It is taken out. What it had settled is open again.',
  back: 'The bank line is free again. It stands under "To be clarified" until it is given to something else.', prove: 'The bank statement now proves it.', aside: 'The line stands under "To be clarified" in the books.', paper: 'The PDF is being made again.', statement: 'The PDF is being made.',
};
const LINE = {
  GONE: 'this bank line is no longer there, or it belongs to nothing here', USED: 'this bank line belongs to another payment already', OTHER_SIDE: 'the money of this bank line goes in the other direction', RECORDED: 'a payment of this amount is recorded already. Choose it below, or mark that this is another one',
  FITS: 'the bank statement shows this amount already. Use its line below, or mark that this is another one', OTHER_LINE: 'the account, the amount or the direction of the bank line is different',
};
const CODES = {
  'E-FIELDS': 'some fields need a correction; the reason stands beside each', 'E-STATE-TRANSITION': 'it was changed in the meantime. What you typed is kept; look at it and save again', 'E-NOT-FOUND': 'it is no longer there', 'E-AUTH-ROLE': 'only the owner or the CPA does this',
  'E-USER-ACTION-REQUIRED': 'a person does this in the web application', 'E-BOOK-SOURCE': 'the books of this company are not kept here', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change', 'E-INPUT': 'an entry is not right', 'E-INPUT-TEXT': 'the text is too long or holds a sign that cannot be printed',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  'E-SETTLE-PROVED': 'the bank statement proves it, so it cannot be taken out. It can be given to another invoice, or the bank line is set free first', 'E-LINE-UNCONFIRMED': 'the bank line is not confirmed yet',
};
const COUNTED = {
  'E-SETTLE-LINE': (r) => LINE[r.reason] ?? LINE.GONE, 'E-SETTLE-STATE': (r) => (r.state === 'VOID' ? 'it is taken out already' : 'a write-off is not changed. Take it out and record it again'), 'E-SETTLE-LATER': (r) => `invoice ${r.number} has a later write-off or payment that builds on this. Take that out first`,
  'E-SETTLE-FILED': (r) => `its GST/HST stands in the return that was filed up to ${r.day}`, 'E-SETTLE-CREDIT': (r) => `the credit of the customer is used already. On ${r.day} it would be ${r.left}`, 'E-SALE-CHANGED': (r) => `the open amount is now ${r.next}. Look at it and press again`,
};
export const settleRefusal = (r) => COUNTED[r?.code]?.(r) ?? CODES[r?.code] ?? unknown(String(r?.code ?? 'E-UNAVAILABLE'));
export const settleLabels = () => [NEW, CHANGE, NAME, SAYS, BUTTON, METHOD, MOVES, AGES, QUESTIONS, DONE, LINE, CODES].flatMap((x) => Object.values(x)).concat(TITLE, ANEW, TABS.map((x) => x[1]), ['E-SETTLE-STATE', 'E-SETTLE-LATER', 'E-SETTLE-FILED', 'E-SETTLE-CREDIT', 'E-SALE-CHANGED'].map((code) => settleRefusal({ code, number: '1001', day: '2026-05-01', left: 'CAD -35.00', next: 'CAD 35.00' })));
const noOf = (n) => String(n).padStart(4, '0');
const worth = (n) => Number(String(n ?? '0').replaceAll(',', ''));

// ------------------------------------------------------------------------------------------------------ the address
const SHOWN = 50;  // rows of a list on one page; the database gives no more
const DAY = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/;
export function settleQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const id = (k) => (UUID_RE.test(v(k)) ? { [k]: v(k).toLowerCase() } : {});
  const from = /^[1-9][0-9]{0,5}$/.test(v('from')) ? Number(v('from')) : 0;
  const near = { ...id('customer'), ...id('invoice'), ...id('note'), ...id('line') };
  if (Object.hasOwn(KINDS, v('new'))) return { fresh: v('new'), ...near };
  if (v('statement') === '1' && near.customer) return { statement: true, customer: near.customer, as: v('as') === 'period' ? 'period' : 'open', ...(/^[A-Z]{3}$/.test(v('currency')) ? { currency: v('currency') } : {}), ...(v('first') ? { first: v('first').slice(0, 10) } : {}), ...(v('last') ? { last: v('last').slice(0, 10) } : {}) };
  const words_ = { ...(v('q').trim() ? { q: v('q').trim().slice(0, 120) } : {}), ...(from ? { from } : {}) };
  if (v('show') === 'lines') return { lines: true, ...words_ };
  return { ...id('id'), ...(UUID_RE.test(v('id')) && v('edit') === '1' ? { edit: true } : {}), ...(near.customer ? { customer: near.customer } : {}), ...(TABS.some(([k]) => k && k === v('state')) ? { state: v('state') } : {}), ...words_ };
}
const address = (q) => { const p = new URLSearchParams(Object.entries({ new: q.fresh, id: q.id, edit: q.edit && '1', show: q.lines && 'lines', statement: q.statement && '1', customer: q.customer, invoice: q.invoice, note: q.note, line: q.line, as: q.as, currency: q.currency, first: q.first, last: q.last, state: q.state, q: q.q, from: q.from || '' }).filter(([, x]) => x)).toString(); return p ? `?${p}` : ''; };
export const settleLink = (base, q) => `${base}/payments${address(q)}`;
const statementOf = (q) => ({ customer: q.customer, view: q.as === 'period' ? 'PERIOD' : 'OPEN', ...(q.currency ? { currency: q.currency } : {}), ...(q.as === 'period' && q.first ? { from: q.first } : {}), ...(q.as === 'period' && q.last ? { to: q.last } : {}) });
// what the page asks the database: a form alone, the statement alone, the waiting bank lines, or the list and beside it the open payment
export function settleReads(url) {
  const q = settleQuery(url);
  if (q.fresh) return [['record', 'settle_list', { view: 'FORM', kind: KINDS[q.fresh], ...(q.customer ? { customer: q.customer } : {}), ...(q.invoice ? { invoice: q.invoice } : {}), ...(q.note ? { credit_note: q.note } : {}), ...(q.line ? { line: q.line } : {}) }]];
  if (q.statement) return [['statement', 'customer_statement', statementOf(q)]];
  if (q.lines) return [['settle', 'settle_list', { view: 'LINES', ...(q.q ? { q: q.q } : {}), ...(q.from ? { offset: q.from } : {}) }]];
  if (q.edit) return [['record', 'settle_list', { view: 'FORM', id: q.id }]];
  return [['settle', 'settle_list', { ...(q.state ? { state: q.state.toUpperCase() } : {}), ...(q.customer ? { customer: q.customer } : {}), ...(q.q ? { q: q.q } : {}), ...(q.from ? { offset: q.from } : {}) }], ...(q.id ? [['record', 'settle_list', { id: q.id }]] : [])];
}
export const settleTitle = (q) => (q.statement ? 'Statement of account' : q.lines ? 'Bank lines that wait' : q.fresh ? NEW[q.fresh] : TITLE);

// ------------------------------------------------------------------------------------------------------ the form
const formOf = (ctx, kind, action, body, more = '') => `<form method="post" action="/app/payments/${kind}/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
const money = (cur, v) => `${cur} ${v}`;
const facts = (rows, cls = '') => `<dl${cls ? ` class="${cls}"` : ''}>${rows.filter(([, v]) => v).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('')}</dl>`;
const sharesText = (rows) => rows.map((x) => `${x.invoice}=${x.amount}`).join(' ');
const tick = (name, on, label) => `<label class="tick"><input type="checkbox" name="${name}" value="YES"${on ? ' checked' : ''}><span>${label}</span></label>`;
const faultText = (t, name) => (t.fault.has(name) ? `<p class="msg" id="m-${name}">${e(t.fault.get(name))}</p>` : '');

// the bank line that becomes this payment, or that proves it already: its day, account and amount are not typed
function proofHtml(ctx, r) {
  const l = r.line;
  if (l) return `<section class="part"><h3>Bank line</h3>${facts([['Day', e(l.day)], ['Account', data(l.account)], ['Amount', data(money(l.currency, l.amount))], ['Text of the bank', data(l.says)]])}${hidden('line', l.id)}</section>`;
  const x = r.record;
  return `<section class="part"><h3>Proved by the bank</h3><p class="hint">Day, account and amount are those of the bank statement. They stay as they are.</p>${facts([['Day', e(x.day)], ['Account', data(x.account)], ['Amount', data(money(x.currency, x.amount))], ['Text of the bank', data(x.line?.says ?? '')]])}</section>`;
}
function moneyFields(ctx, t, r) {
  const into = ctx.kind === 'payment';
  const accounts = r.choices.accounts.map((a) => [a.id, `${accountName(a, ctx.lang)}${a.currency === 'CAD' ? '' : ` (${a.currency})`}`, true]);
  return dateField(t, 'day', into ? 'Day of the payment' : 'Day of the refund', { check: 'NEED:day' }) + t.line('amount', 'Amount', 24, { check: 'AMOUNT:above', mode: 'decimal' }) + t.choose('account', into ? 'Account that received the money' : 'Account that the money left', [['', 'Choose a bank, card or cash account'], ...accounts], { check: 'NEED:account' });
}
const methodField = (t) => t.choose('method', 'Payment method', [['', 'Not stated'], ...Object.entries(METHOD)]);
function customerField(ctx, t, r) {
  const list = r.choices.customers;
  return t.wrap('customer', 'Customer', `<select ${t.attrs('customer', { check: 'NEED:customer' })}><option value="">Choose a customer</option>${list.map((c) => `<option value="${e(c.id)}" translate="no"${c.id === t.was('customer') ? ' selected' : ''}>${e(c.name)}</option>`).join('')}</select>`, { wide: true });
}
// the open invoices of the customer with the part that each one gets; the oldest one is proposed first
function sharesHtml(ctx, t, r) {
  if (!t.was('customer')) return '';
  const list = r.invoices;
  const head = ctx.kind === 'credit' ? 'Invoices that the credit pays' : 'Invoices that it pays';
  if (!list.length) return `<section class="part" id="shares"><h3>${head}</h3><p>${ctx.kind === 'credit' ? 'This customer has no open invoice.' : 'This customer has no open invoice. The money stays as credit and is offered with the next invoice.'}</p></section>`;
  const row = (i) => {
    const name = `share.${i.id}`;
    const bad = t.fault.has(name);
    return `<li class="share${bad ? ' bad' : ''}"><label for="t-${name}"><b translate="no">${e(i.number)}</b>${i.back ? ' <span class="state">Written off</span>' : ''}<small><span class="nowrap">${e(i.date)}</span>${i.due ? ` <span>Due ${e(i.due)}</span>` : ''}</small></label><span class="open"><small>Open amount</small> <span translate="no">${e(money(i.currency, i.left))}</span></span>`
      + `<input type="text" id="t-${name}" name="${name}" data-check="AMOUNT" inputmode="decimal" maxlength="24" autocomplete="off" placeholder="0.00" value="${e(i.share ?? '')}"${bad ? ` aria-invalid="true" aria-describedby="m-${name}"` : ''}>${bad ? `<span class="msg" id="m-${name}">${e(t.fault.get(name))}</span>` : ''}</li>`;
  };
  const which = r.ask === 'WHICH' ? '<p class="notice warn">Several open invoices have this amount. Choose which one is paid.</p>' : '';
  return `<section class="part" id="shares"><h3>${head}</h3>${which}<ul class="shares">${list.map(row).join('')}</ul>${faultText(t, 'shares')}${ctx.kind === 'payment' ? tick('deposit', t.was('deposit') === 'YES', 'Paid in advance: it belongs to no invoice yet and stays as credit of the customer') : ''}</section>`;
}
function differenceHtml(t, r) {
  if (r.ask !== 'DIFFERENCE' || !r.figures?.over) return '';
  const pick = (v, label, says) => `<label class="tick"><input type="radio" name="difference" value="${v}"${t.was('difference') === v ? ' checked' : ''}><span>${label}</span></label><p class="hint">${says}</p>`;
  return `<fieldset class="part question" id="difference"><legend><h3>What is the difference?</h3></legend><p><span>Not covered by the payment:</span> <b translate="no">${e(money(r.figures.currency, r.figures.over))}</b></p>${faultText(t, 'difference')}`
    + `${pick('FEE', 'The bank kept it as a fee', 'The invoices are paid in full and the fee is a cost.')}${pick('OPEN', 'It is not paid yet', 'The last invoice of the list stays open for this amount.')}</fieldset>`;
}
// the same money may stand here already: recorded by hand before its bank line came, or as a bank line that waits
function sameHtml(ctx, t, r) {
  const other = (label) => tick('separate', ctx.keep.separate?.[0] === 'YES', label);
  if (r.offers?.length) return `<div class="notice warn same" id="settle-same"><p>This amount is recorded already and waits for its proof by the bank. Is it the same money?</p>${r.offers.map((o) => `<p class="row"><button class="quiet" name="prove" value="${e(o.id)}" formaction="/app/payments/${ctx.kind}/prove" formnovalidate>${icon('yes')}This is it</button><span translate="no">${e(noOf(o.no))} · ${e(o.day)} · ${e(o.customer ?? '')}</span></p>`).join('')}${other('No, this is other money')}</div>`;
  if (r.fits?.length && !r.id) return `<div class="notice warn same" id="settle-same"><p>The bank statement shows this amount already. Take the bank line, then the payment is proved at once.</p>${r.fits.map((l) => `<p class="row">${link(ctx.at({ fresh: ctx.kind, line: l.line, ...(ctx.keep.first?.[0] ? { invoice: ctx.keep.first[0] } : {}) }), 'Take this bank line', 'yes')}<span translate="no">${e(l.day)} · ${e(l.amount)} · ${e(l.says ?? '')}</span></p>`).join('')}${other('No, this is other money')}</div>`;
  return '';
}
function refundFields(ctx, t, r) {
  const list = r.credits ?? [];
  const f = r.figures ?? {};
  const cur = f.credit_currency ?? t.was('currency');
  const choice = list.length > 1 ? t.choose('currency', 'Credit that is paid back', list.map((c) => [c.currency, money(c.currency, c.amount), true])) : hidden('currency', t.was('currency'));
  const credit = r.ask === 'CREDIT' || (t.was('credit') && f.currency !== cur) ? t.line('credit', `Part of the credit in ${e(cur)}`, 24, { check: 'AMOUNT:above', mode: 'decimal' }) : '';
  const note = t.was('credit_note');
  return `${choice}${credit}${note ? `${hidden('credit_note', note)}${f.credit_note ? `<div class="field"><b>Credit note</b><span class="fixed">${data(f.credit_note)}</span></div>` : ''}` : ''}`;
}
function writeoffHtml(ctx, t, r) {
  const f = r.figures ?? {};
  const ask = f.possible ? `<fieldset class="part question" id="questions"><legend><h3>GST/HST of this invoice</h3></legend><p><span>GST/HST that the company can get back:</span> <b translate="no">CAD ${e(f.possible)}</b></p><p>It gets it back when all three answers are Yes. Otherwise the whole amount is a cost.</p>${faultText(t, 'reported')}${Object.entries(QUESTIONS).map(([k, says]) => `<div class="ask-one" role="group" aria-labelledby="q-${k}"><p id="q-${k}">${e(says)}</p>`
    + `${[['YES', 'Yes'], ['NO', 'No']].map(([v, label]) => `<label class="tick"><input type="radio" name="${k}" value="${v}"${t.was(k) === v ? ' checked' : ''}><span>${label}</span></label>`).join('')}</div>`).join('')}</fieldset>`
    : f.gst_method && f.gst_method !== 'REGULAR' ? '<p class="notice">The company uses the Quick Method. The GST/HST of a bad debt is not taken back under it, so the whole amount is a cost.</p>' : '';
  return `<section class="part"><div class="fields">${dateField(t, 'day', 'Day of the write-off', { check: 'NEED:day' })}${t.line('why', 'Why it will not be paid', 400, { check: 'NEED:why', wide: true })}</div></section>${ask}`;
}
function figureRows(ctx, r) {
  const f = r.figures ?? {};
  const cad = f.cad ? [['Value in CAD', f.cad, 'soft'], ...(f.rate ? [['Rate', f.rate, 'soft']] : [])] : [];
  const back = f.hst && ctx.kind !== 'writeoff' ? [['GST/HST owed again', `CAD ${f.hst}`], ['Counts on', f.hst_day, 'soft']] : [];
  const row = (label, v, cur = f.currency) => (v ? [[label, money(cur, v)]] : []);
  return (ctx.kind === 'writeoff' ? [...row('Written off', f.amount), ...cad, ...row('Cost', f.cost, 'CAD'), ...(f.hst ? [['GST/HST taken back', `CAD ${f.hst}`], ['Counts on', f.hst_day, 'soft']] : [])]
    : ctx.kind === 'credit' ? [...row('Credit of the customer', f.free), ...(f.amount && worth(f.amount) ? row('Used now', f.amount) : [])]
      : ctx.kind === 'refund' ? [...row('Credit of the customer', f.free, f.credit_currency), ...row('Paid back', f.amount), ...(f.credit && f.credit_currency !== f.currency ? row('Lowers the credit by', f.credit, f.credit_currency) : []), ...cad, ...row('Exchange difference', f.exchange, 'CAD')]
        : [...row('Amount received', f.amount), ...row('Bank fee', f.fee), ...row('Stays as credit of the customer', f.rest), ...cad, ...row('Exchange difference', f.exchange, 'CAD'), ...back]).map((x) => [x[0], x[1], x[2] ?? '']);
}
// what a proposal was made for: when one of them is another now, the proposal is made anew before anything is saved
const basisOf = (was) => ['customer', 'amount', 'account'].map((k) => was(k)).join(' ');
// While a person has not pressed yet, only what was filled in is found wrong; an empty field is asked for at the press
const soft = (r) => (r.faults ?? []).filter((x) => /^(share|difference$|credit_note$|invoice$)/.test(x.field) || (x.field !== 'reported' && (r.values?.[x.field] ?? '') !== ''));

// The whole form, also as the answer to what is typed in it: the script of the page puts the new one over the old one. A part that comes and goes has an id, so that
// the parts around it are known again and the field in which the person is stays the same
function formHtml(ctx, r, { live = false } = {}) {
  const all = ctx.typed?.pressed && !live;
  const t = formTools({ faults: all ? r.faults ?? [] : soft(r) }, r.values ?? {});
  const proved = !!r.line || r.proved;
  const edit = r.id ? hidden('id', r.id) + hidden('version_no', r.version_no) : hidden('new_id', ctx.keep.new_id?.[0] || crypto.randomUUID());
  const proposed = r.proposed ? hidden('basis', basisOf(t.was)) + hidden('proposed', sharesText(r.invoices.filter((i) => i.share).map((i) => ({ invoice: i.id, amount: i.share })))) : '';
  const f = r.figures ?? {};
  // whose invoices and credit stand here: when another customer is chosen, they are asked for anew
  const whose = ctx.kind === 'writeoff' ? '' : `${hidden('was_customer', t.was('customer'))}${(r.invoices ?? []).some((i) => i.id === ctx.keep.first?.[0]) ? hidden('first', ctx.keep.first[0]) : ''}`;
  const base = ctx.kind === 'writeoff'
    ? `<section class="part"><h3>Invoice</h3>${hidden('invoice', r.values?.invoice ?? '')}${facts([['Number', f.number ? data(f.number) : ''], ['Open amount', f.amount ? data(money(f.currency, f.amount)) : '']])}${faultText(t, 'invoice')}</section>${hidden('seen', f.amount ? money(f.currency, f.amount) : '')}${writeoffHtml(ctx, t, r)}`
    : `${proved ? proofHtml(ctx, r) : ''}<section class="part" id="settle-entry"><div class="fields">${customerField(ctx, t, r)}${proved ? '' : ctx.kind === 'credit' ? dateField(t, 'day', 'Day', { check: 'NEED:day' }) : moneyFields(ctx, t, r)}`
      + `${ctx.kind === 'credit' ? '' : methodField(t)}${ctx.kind === 'refund' ? refundFields(ctx, t, r) : ''}${ctx.kind === 'credit' && (r.credits ?? []).length > 1 ? t.choose('currency', 'Credit in', r.credits.map((c) => [c.currency, money(c.currency, c.amount), true])) : ctx.kind === 'credit' ? hidden('currency', t.was('currency')) : ''}`
      + `${t.line('note', 'Note', 400, { wide: true, hint: 'For your own records. It stands on no paper.' })}</div>${faultText(t, 'credit_note')}</section>${sameHtml(ctx, t, r)}${ctx.kind === 'refund' ? '' : sharesHtml(ctx, t, r)}${differenceHtml(t, r)}`;
  const none = ctx.kind !== 'payment' && ctx.kind !== 'writeoff' && t.was('customer') && !(r.credits ?? []).length && !r.id ? '<p class="notice" id="settle-none">This customer has no credit.</p>' : '';
  const reason = r.id ? `<section class="part"><h3>Why it is changed</h3><div class="fields">${t.wrap('reason', 'Reason', `<input type="text" ${t.attrs('reason', { check: 'NEED:why' })} maxlength="400" autocomplete="off" value="${e(ctx.keep.reason?.[0] ?? '')}">`, { wide: true })}</div></section>` : '';
  const rows = figureRows(ctx, r);
  const shut = r.own_books ? '' : ' disabled';
  const back = r.id ? ctx.at({ id: r.id }) : f.invoice ? `${ctx.base}/sales?kind=invoices&id=${f.invoice}` : ctx.q.line ? ctx.at({ lines: true }) : ctx.at({});
  return formOf(ctx, ctx.kind, r.id ? 'change' : 'record', `<button class="vh" tabindex="-1" aria-hidden="true"${shut}>Save</button>${edit}${whose}${proposed}`
    + `<div class="settle" id="settle"><div class="write" id="settle-write">${OFFLINE}${none}${base}${reason}</div><aside class="beside"><section class="panel"><h3>What is recorded</h3>${rows.length ? `<dl class="sums">${sumsHtml(rows)}</dl>` : '<p class="hint">The figures stand here as soon as customer and amount are there.</p>'}<p class="hint">${SAYS[ctx.kind]}</p></section></aside></div>`
    + `<div class="save"><button${shut}>${icon('save')}${r.id ? 'Save the change' : BUTTON[ctx.kind]}</button><button class="quiet" data-count formaction="/app/payments/${ctx.kind}/check" formnovalidate>${icon('refresh')}Count anew</button>${link(back, 'Close', 'no')}</div>`,
  ` data-form data-settle autocomplete="off" novalidate`);
}
const booksHtml = (ctx) => `<p class="notice"><span>The books of this company are kept in another program. Payments are recorded there.</span> <a href="${ctx.base}/invoices?side=INCOME">Invoices from files</a></p>`;
function editHtml(ctx, r) {
  const title = r.id ? `${CHANGE[ctx.kind]} <span translate="no">${e(noOf(r.record.no))}</span>` : NEW[ctx.kind];
  // a write-off begins at its invoice
  const which = ctx.kind === 'writeoff' && !r.values?.invoice ? `<p class="lead">Open the invoice that will not be paid and press "Write off" there.</p><p class="row">${link(`${ctx.base}/sales?kind=invoices&state=overdue`, 'Overdue invoices', 'link')}</p>` : '';
  return `<section class="record"><h2>${title}</h2>${r.own_books ? '' : booksHtml(ctx)}${which || formHtml(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ the list
function chipOf(x) {
  const [t, c] = x.state === 'VOID' ? ['Taken out', 'rejected'] : x.kind === 'CREDIT_USE' ? ['Credit used', ''] : x.kind === 'WRITE_OFF' ? ['Written off', ''] : x.proved ? ['Checked', 'accepted'] : ['Not yet checked', 'waiting'];
  return `<span class="state${c ? ` ${c}` : ''}">${t}</span>`;
}
const paysFor = (x) => (x.kind === 'WRITE_OFF' ? data(x.number ?? '') : x.shares?.length ? data(x.shares.map((s) => s.number).join(', ')) : x.credit_note ? data(x.credit_note) : x.kind === 'PAYMENT' ? '<span>Paid in advance</span>' : '');
const rowOf = (ctx, x) => `<li><a href="${e(ctx.at({ ...ctx.q, edit: false, id: x.id }))}"${ctx.q.id === x.id ? ' aria-current="true"' : ''}><b translate="no">${e(x.customer ?? '')}</b><span class="sum" translate="no">${x.kind === 'REFUND' ? '-' : ''}${e(money(x.currency, x.amount))}</span>`
  + `<small class="what"><span class="no"><span>${NAME[x.kind]}</span> <span translate="no">${e(noOf(x.no))}</span></span><span class="day">${e(x.day)}</span><span class="end">${paysFor(x)}</span></small><span class="how">${chipOf(x)}</span></a></li>`;
const pagesOf = (ctx, r) => {
  const total = Number(r.count);
  const from = ctx.q.from ?? 0;
  return total > SHOWN || from ? `<p class="row"><span>${from + 1} to ${from + r.rows.length} of ${total}</span>${from ? link(ctx.at({ ...ctx.q, from: Math.max(from - SHOWN, 0) }), 'Rows before', 'back') : ''}${from + r.rows.length < total ? link(ctx.at({ ...ctx.q, from: from + SHOWN }), 'Next rows', 'link') : ''}</p>` : '';
};
const searchOf = (ctx, keep, place) => `<form method="get" action="${ctx.base}/payments" role="search" class="look-for">${keep}<input type="search" name="q" aria-label="Search this list" placeholder="${place}" maxlength="120" value="${e(ctx.q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></form>`;
function listHtml(ctx, r) {
  const { q } = ctx;
  const s = r.sums;
  const wait = Number(s?.lines ?? 0);
  const many = (k) => Number(r.states?.[k.toUpperCase()] ?? 0);
  const tabs = TABS.filter(([k]) => !k || many(k) || q.state === k).map(([k, t]) => `<a href="${e(ctx.at({ state: k, customer: q.customer }))}"${(q.state ?? '') === k ? ' aria-current="true"' : ''}>${t}${k ? ` <small>${many(k)}</small>` : ''}</a>`).join('');
  const sums = s && Number(r.all) && !q.id && !q.customer ? `<dl class="tally money">${[['Received in 30 days', s.received], ['Credit of customers', s.credit]].map(([k, y]) => `<dt>${k}</dt><dd translate="no"><b>${e(y)}</b> CAD</dd>`).join('')}</dl>` : '';
  const lines = wait ? `<p class="notice"><span>${wait === 1 ? 'One confirmed bank line has no invoice yet.' : `${wait} confirmed bank lines have no invoice yet.`}</span> <a href="${e(ctx.at({ lines: true }))}">Look at them</a></p>` : '';
  const only = r.customer ? `<p class="notice"><span>Shown for one customer:</span> ${data(r.customer.name)} <a href="${e(ctx.at({}))}">Show all customers</a></p>` : '';
  const none = q.q ? '<p>Nothing in this list fits your words.</p>' : q.state || q.customer ? '<p>Nothing is in this state.</p>' : '<p class="lead">No payment is recorded yet. When a customer pays, record it here or give the line of the bank statement to its invoice.</p>';
  const head = ['Number', 'Customer', 'Day', 'Pays', 'State', 'Amount'];
  return `<section class="list" id="list"><div class="row">${link(ctx.at({ fresh: 'payment', customer: q.customer }), NEW.payment, 'edit', false)}</div>${r.own_books ? '' : booksHtml(ctx)}${lines}${sums}${only}${Number(r.all) > 7 || q.q ? searchOf(ctx, `${q.state ? hidden('state', q.state) : ''}${q.customer ? hidden('customer', q.customer) : ''}`, 'Customer, invoice, amount') : ''}${Number(r.all) ? `<p class="parts small">${tabs}</p>` : ''}`
    + `${r.rows.length ? `<div class="papers${q.id ? '' : ' wide'}"><p class="heads" aria-hidden="true">${head.map((h) => `<span>${h}</span>`).join('')}</p><ul class="records">${r.rows.map((x) => rowOf(ctx, x)).join('')}</ul></div>` : none}${pagesOf(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ the bank lines that wait
export const offerText = (o) => (o.kind === 'INVOICE' ? `<span>Invoice</span> <span translate="no">${e(o.number ?? '')}</span>` : `<span>${NAME[o.kind]}</span> <span translate="no">${e(noOf(o.no))}</span>`) + (o.customer ? ` <span translate="no">${e(o.customer)}</span>` : '');
function lineHtml(ctx, l) {
  const kind = l.incoming ? 'payment' : 'refund';
  const step = (o) => (o.kind === 'INVOICE' ? link(ctx.at({ fresh: 'payment', line: l.id, invoice: o.id }), 'It pays this invoice', 'yes') : formOf(ctx, PAGE[o.kind], 'prove', `${hidden('id', o.id)}${hidden('line', l.id)}${press('It is this one', 'yes')}`));
  const offers = l.offer ? [l.offer] : l.several ?? [];
  return `<li class="wait-line"><div class="line-top"><b translate="no">${e(l.says)}</b><span class="sum" translate="no">${l.incoming ? '' : '-'}${e(money(l.currency, l.amount))}</span></div><p class="hint"><span>${e(l.day)}</span> <span translate="no">${e(l.account)}</span></p>`
    + `${offers.length ? `${l.several ? '<p>Several fit. Choose the right one.</p>' : ''}${offers.map((o) => `<div class="row">${step(o)}<span>${offerText(o)}</span></div>`).join('')}` : ''}`
    + `<div class="row">${link(ctx.at({ fresh: kind, line: l.id }), l.incoming ? 'Payment of a customer' : 'Refund to a customer', 'link')}${l.booked ? '<span class="hint">It stands under "To be clarified" in the books.</span>' : formOf(ctx, 'line', 'aside', `${hidden('line', l.id)}${press('Something else', 'no')}`)}</div></li>`;
}
function linesHtml(ctx, r) {
  return `<section class="list" id="list"><p class="back">${link(ctx.at({}), 'Back to the list', 'back')}</p><h2>Bank lines that wait</h2><p>These lines are confirmed and belong to nothing yet. Say what each one is; a line that has nothing to do with a customer is put aside.</p>`
    + `${Number(r.all) > 7 || ctx.q.q ? searchOf(ctx, hidden('show', 'lines'), 'Text, account, amount') : ''}${r.rows.length ? `<ul class="wait-lines">${r.rows.map((l) => lineHtml(ctx, l)).join('')}</ul>` : ctx.q.q ? '<p>Nothing in this list fits your words.</p>' : '<p class="lead">No bank line waits.</p>'}${pagesOf(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ one payment
// a small form of its own: what was typed in it comes back after a refusal
function actHtml(ctx, r, action, title, says, label, ic) {
  const mine = ctx.typed?.form === action ? ctx.typed : null;
  const t = formTools(mine, {}, `${action}-`);
  return `<details class="part"${mine ? ' open' : ''}><summary><h3>${title}</h3></summary><p>${says}</p>${formOf(ctx, PAGE[r.record.kind], action, `${OFFLINE}${hidden('id', r.record.id)}${hidden('version_no', r.record.version_no)}<div class="fields">${t.line('reason', 'Reason', 400, { check: 'NEED:why', wide: true })}</div><div class="row">${press(label, ic)}</div>`, ' data-form novalidate')}</details>`;
}
const invoiceLink = (ctx, id, number) => (id ? `<a href="${e(`${ctx.base}/sales?kind=invoices&id=${id}`)}" translate="no">${e(number)}</a>` : data(number ?? ''));
function shownHtml(ctx, r) {
  const x = r.record;
  const kind = PAGE[x.kind];
  const posted = x.state === 'POSTED';
  const shares = (x.shares ?? []).map((s) => `<li>${invoiceLink(ctx, s.invoice, s.number)} <span translate="no">${e(money(x.share_currency ?? x.currency, s.amount))}</span>${s.back ? ' <span class="state">Paid after the write-off</span>' : ''}</li>`).join('');
  const rows = facts([['Customer', x.customer ? `<a href="${e(`${ctx.base}/records?kind=customers&id=${x.customer_id}`)}" translate="no">${e(x.customer)}</a>` : ''], ['Day', e(x.day)], ['Amount', data(money(x.currency, x.amount))], ['Value in CAD', x.cad ? data(`${x.cad}${x.rate ? ` (${x.rate})` : ''}`) : ''], ['Account', x.account ? data(x.account) : ''],
    ['Payment method', x.method ? METHOD[x.method] ?? e(words(x.method)) : ''], ['Invoice', x.kind === 'WRITE_OFF' ? invoiceLink(ctx, x.invoice, x.number) : ''], ['Credit note', x.credit_note ? data(x.credit_note) : ''], ['Pays', shares ? `<ul class="plain">${shares}</ul>` : x.kind === 'PAYMENT' ? 'Paid in advance' : ''],
    ['Bank fee', x.fee ? data(money(x.currency, x.fee)) : ''], ['Stays as credit', x.rest ? data(money(x.currency, x.rest)) : ''], ['Credit paid back', x.credit && x.credit_currency !== x.currency ? data(money(x.credit_currency, x.credit)) : ''], ['Exchange difference', x.exchange ? data(`CAD ${x.exchange}`) : ''],
    ['Cost', x.kind === 'WRITE_OFF' && x.cost ? data(`CAD ${x.cost}`) : ''], [x.kind === 'WRITE_OFF' ? 'GST/HST taken back' : 'GST/HST owed again', x.hst ? data(`CAD ${x.hst}`) : ''], ['Counts on', x.hst ? e(x.hst_day ?? '') : ''], ['Reason', x.why ? data(x.why) : ''], ['Note', x.note ? data(x.note) : ''],
    ['Bank line', x.line ? data(`${x.line.day} · ${x.line.says ?? ''}`) : ''], ['Entry in the books', x.entry_no ? data(x.entry_no) : '']], 'facts-of');
  const pdf = x.kind === 'PAYMENT' && posted ? pdfHtml(r, ctx.at({ id: x.id }), { again: formOf(ctx, kind, 'paper', `${hidden('id', x.id)}${press('Make the PDF again', 'refresh')}`), none: formOf(ctx, kind, 'paper', `${hidden('id', x.id)}${press('Make the receipt', 'file')}`), follow: 'The receipt follows as soon as this is settled. The payment is recorded and stays.', wait: 'The receipt is being made. The payment is recorded and stays.' }) : '';
  const fits = posted && r.fits?.length ? `<section class="notice same"><p>The bank statement shows this amount. Is it the same money?</p>${r.fits.map((l) => `<div class="row">${formOf(ctx, kind, 'prove', `${hidden('id', x.id)}${hidden('line', l.line)}${press('It is this one', 'yes')}`)}<span translate="no">${e(l.day)} · ${e(l.amount)} · ${e(l.says ?? '')}</span></div>`).join('')}</section>` : '';
  const buttons = !posted ? '' : x.kind === 'WRITE_OFF' ? link(ctx.at({ fresh: 'payment', invoice: x.invoice }), 'Paid after all', 'yes') : link(ctx.at({ id: x.id, edit: true }), x.proved && x.kind === 'PAYMENT' ? 'Give it to another invoice' : 'Change', 'edit');
  const acts = !posted ? '' : (x.proved ? actHtml(ctx, r, 'back', 'Set the bank line free', 'The payment is taken out, and its bank line stands under "To be clarified" until it is given to something else.', 'Set the bank line free', 'reset')
    : actHtml(ctx, r, 'void', 'Take out', 'It no longer counts, and what it had settled is open again. The history keeps it.', 'Take out', 'no'));
  const mail = r.mail ? mailHtml(r.mail, 'receipt-mail', 'Write the mail with the receipt') : posted && x.kind === 'PAYMENT' && !r.may && shares ? noMail : '';
  const log = (r.history ?? []).map((y, i, all) => `<li><b>${y.state === 'VOID' ? 'Taken out' : i === all.length - 1 ? 'Recorded' : 'Changed'}</b> <small>${e(when(y.at))} ${data(y.by ?? '')}</small> <span translate="no">${e([y.day, money(y.currency, y.amount), ...(y.shares ?? []).map((s) => `${s.number}: ${s.amount}`)].join(' · '))}</span>${y.reason ? ` ${data(y.reason)}` : ''}</li>`).join('');
  return `<section class="record" id="record"><p class="back">${link(ctx.at({ ...ctx.q, id: '' }), 'Back to the list', 'back')}</p><h2><span>${NAME[x.kind]}</span> <span translate="no">${e(noOf(x.no))}</span> ${chipOf(x)}</h2>${pdf}${rows}${fits}<div class="row acts">${buttons}</div>${mail}${acts}<details class="part"><summary>What happened</summary><ul class="log">${log}</ul></details></section>`;
}

// ------------------------------------------------------------------------------------------------------ the statement of account
function statementHtml(ctx, r) {
  const { q } = ctx;
  const period = r.view === 'PERIOD';
  const faults = ctx.fault?.faults ?? [];
  const t = formTools({ faults }, { first: q.first ?? r.from ?? '', last: q.last ?? r.to ?? '', currency: r.currency, as: q.as });
  const form = `<form method="get" action="${ctx.base}/payments" class="fields statement-of">${hidden('statement', '1')}${hidden('customer', q.customer)}${t.choose('as', 'Kind of statement', [['open', 'Open invoices'], ['period', 'All movements of a period']])}`
    + `${period ? `${dateField(t, 'first', 'First day')}${dateField(t, 'last', 'Last day')}` : ''}${(r.currencies ?? []).length > 1 ? t.choose('currency', 'Currency', r.currencies.map((c) => [c, c, true])) : ''}<div class="field"><button class="quiet">${icon('refresh')}Show</button></div></form>`;
  const num = (v) => `<td class="num" translate="no">${e(v ?? '')}</td>`;
  const table = period
    ? `<table><tr><th>Date</th><th>What</th><th class="num">Amount</th><th class="num">Balance</th></tr><tr><td>${e(r.from)}</td><td>Balance before</td><td></td>${num(r.opening)}</tr>${r.rows.map((x) => `<tr><td>${e(x.day)}</td><td><span>${MOVES[x.kind] ?? e(words(x.kind))}</span> <span translate="no">${e(x.number ?? '')}</span></td>${num(x.amount)}${num(x.balance)}</tr>`).join('')}<tr class="total"><td>${e(r.to)}</td><td>Balance</td><td></td>${num(r.closing)}</tr></table>`
    : r.rows.length ? `<table><tr><th>Invoice</th><th>Date</th><th>Due date</th><th class="num">Total</th><th class="num">Open amount</th></tr>${r.rows.map((x) => `<tr><td>${invoiceLink(ctx, x.id, x.number)}</td><td>${e(x.date)}</td><td>${e(x.due ?? '')}${x.late ? ` <span class="state rejected">${Number(x.late) === 1 ? '1 day late' : `${Number(x.late)} days late`}</span>` : ''}</td>${num(x.total)}${num(x.open)}</tr>`).join('')}</table>` : '<p class="lead">No invoice is open.</p>';
  const sums = period ? '' : `<dl class="sums statement-sums">${sumsHtml([...(r.ages ?? []).map((a) => [AGES[a.key] ?? words(a.key), a.value, '']), ...(r.credit ? [['Credit of the customer', `-${r.credit}`, '']] : []), ['Balance', money(r.currency, r.closing), 'total']])}</dl>`;
  const again = formOf(ctx, 'statement', 'paper', `${Object.entries({ customer: q.customer, view: r.view, currency: r.currency, from: period ? r.from : '', to: period ? r.to : '' }).filter(([, v]) => v).map(([k, v]) => hidden(k, v)).join('')}${press('Make the PDF', 'file')}`);
  const pdf = r.own_books ? pdfHtml(r, ctx.at(q), { again, none: again, follow: 'The PDF follows as soon as this is settled.', wait: 'The PDF is being made.' }) : '';
  return `<section class="record" id="record"><p class="back">${link(`${ctx.base}/records?kind=customers&id=${r.customer.id}`, 'Back to the customer', 'back')}</p><h2><span>Statement of account</span> <span translate="no">${e(r.customer.name)}</span></h2>${form}${pdf}${table}${sums}${r.mail ? mailHtml(r.mail, 'statement-mail', 'Write the mail with the statement') : r.may ? '' : noMail}</section>`;
}

// ------------------------------------------------------------------------------------------------------ on other pages
// what was paid, credited or written off of an invoice, or paid back of a credit note, with the next steps
export function settledHtml(ctx, r) {
  const x = r.record;
  const s = r.settle;
  if (!s || x.kind === 'PLAN' || x.kind === 'QUOTE' || !r.own_books) return '';
  const at = (q) => settleLink(ctx.base, q);
  const open = worth(x.open) > 0;
  const off = x.state === 'WRITTEN_OFF';
  const list = s.rows.length ? `<ul class="records">${s.rows.map((p) => `<li><a href="${e(at({ id: p.id }))}"><b><span>${NAME[p.kind]}</span> <span translate="no">${e(noOf(p.no))}</span></b><span class="sum" translate="no">${e(money(s.currency, p.share ?? p.credit ?? p.amount))}</span><small><span>${e(p.day)}</span> ${chipOf(p)}</small></a></li>`).join('')}</ul>` : '';
  const credit = s.credit ? `<p class="notice"><span>Credit of this customer:</span> <b translate="no">${e(money(s.currency, s.credit))}</b> ${open ? `<a href="${e(at({ fresh: 'credit', invoice: x.id }))}">Use it for this invoice</a>` : x.kind === 'CREDIT_NOTE' ? `<a href="${e(at({ fresh: 'credit', customer: x.customer_id }))}">Use it for open invoices</a>` : ''}</p>` : '';
  const go = (q, label, ic, may = true) => (may ? link(at(q), label, ic) : `<button class="quiet" disabled>${icon(ic)}${label}</button>`);
  const buttons = x.kind === 'CREDIT_NOTE' ? (s.credit ? go({ fresh: 'refund', note: x.id }, 'Record a refund', 'edit', r.may) : '') : off ? go({ fresh: 'payment', invoice: x.id }, 'Paid after all', 'yes') : open ? go({ fresh: 'payment', invoice: x.id }, 'Record a payment', 'yes') + go({ fresh: 'writeoff', invoice: x.id }, 'Write off', 'no', r.may) : '';
  return list || credit || buttons ? `<section class="related" id="payments"><h3>${x.kind === 'CREDIT_NOTE' ? 'Refunds' : 'Payments'}</h3>${list}${credit}${buttons ? `<div class="row">${buttons}</div>` : ''}</section>` : '';
}
// the account of a customer on the page of the customer: what is open, what was paid, the credit, the papers and the payments
export function accountHtml(r, cid) {
  if (!r?.ok || !r.customer) return '';
  const base = `/app/c/${e(cid)}`;
  const ctx = { base, q: {}, at: (q) => settleLink(base, q) };
  const who = r.customer.id;
  const many = r.sums.length > 1;
  const sums = r.sums.map((s) => `${many ? `<h4 translate="no">${e(s.currency)}</h4>` : ''}<dl class="tally money">${[['Open', s.open], ['Overdue', s.overdue], ['Paid in 12 months', s.paid], ['Credit left', s.credit]].map(([k, v]) => `<dt>${k}</dt><dd translate="no"><b>${e(v ?? '0.00')}</b> ${e(s.currency)}</dd>`).join('')}</dl>`).join('');
  const papers = r.papers.length ? `<h4>Quotes and invoices</h4><ul class="records">${r.papers.map((x) => `<li><a href="${e(`${base}/sales?kind=${{ QUOTE: 'quotes', PLAN: 'plans' }[x.kind] ?? 'invoices'}&id=${x.id}`)}"><b><span>${{ QUOTE: 'Quote', CREDIT_NOTE: 'Credit note', PLAN: 'Recurring invoice' }[x.kind] ?? 'Invoice'}</span> <span translate="no">${e(x.number ?? '')}</span></b><span class="sum" translate="no">${e(money(x.currency, x.total))}</span><small><span>${e(x.date ?? '')}</span> ${chip(x)}</small></a></li>`).join('')}</ul>${Number(r.papers_all) > r.papers.length ? `<p class="row"><a href="${base}/sales?q=${encodeURIComponent(r.customer.name)}">All of them</a></p>` : ''}` : '';
  const rows = r.rows.length ? `<h4>Payments</h4><ul class="records">${r.rows.map((x) => rowOf(ctx, x)).join('')}</ul>${Number(r.rows_all) > r.rows.length ? `<p class="row"><a href="${e(ctx.at({ customer: who }))}">All of them</a></p>` : ''}` : '';
  const acts = `${r.own_books ? link(ctx.at({ fresh: 'payment', customer: who }), NEW.payment, 'edit') : ''}${r.own_books && r.sums.some((s) => worth(s.credit) > 0) ? link(ctx.at({ fresh: 'credit', customer: who }), 'Use the credit', 'yes') + (r.may ? link(ctx.at({ fresh: 'refund', customer: who }), NEW.refund, 'edit') : '') : ''}${r.papers.length || r.rows.length ? link(ctx.at({ statement: true, customer: who, as: 'open' }), 'Statement of account', 'file') : ''}`;
  return `<section class="related" id="account"><h3>Account of the customer</h3>${sums}${acts ? `<div class="row">${acts}</div>` : ''}${papers || rows ? `<details class="part"><summary>Papers and payments</summary>${papers}${rows}</details>` : ''}</section>`;
}

// got: the answers of settleReads; typed: { form, values } of a small form, or { answer, keep, pressed } of the form of a payment
export function settleHtml({ settle, record, statement }, csrf, cid, q, { lang = 'en', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const shown = typed?.answer ?? record;
  const keep = typed?.keep ?? (q.invoice ? { first: [q.invoice] } : {});
  const ctx = { csrf, cid, q, lang, typed, base, keep, kind: q.fresh ?? PAGE[shown?.kind] ?? 'payment', at: (x) => settleLink(base, x) };
  const parts = partsHtml(cid, 'INCOME', 'payments');
  const scripts = '<script type="module" src="/app/assets/form.js"></script><script type="module" src="/app/assets/home.js"></script>';
  const no = (x, back = ctx.at({}), label = 'Back to the list') => ({ status: 409, body: `${parts}<p class="notice warn">${e(settleRefusal(x))}</p><p class="row">${link(back, label, 'back')}</p>` });
  if (q.fresh || q.edit) return shown?.ok ? { status: 200, body: `${parts}${editHtml(ctx, shown)}${scripts}` } : no(shown, q.line ? ctx.at({ lines: true }) : ctx.at({}));
  if (q.statement) {
    if (statement?.ok) return { status: 200, body: `${parts}${statementHtml(ctx, statement)}${scripts}` };
    const bad = (statement?.faults ?? []).map((x) => ({ field: { from: 'first', to: 'last' }[x.field] ?? x.field, says: x.says }));
    if (!bad.length) return no(statement, `${base}/records?kind=customers`);
    const t = formTools({ faults: bad }, { first: q.first ?? '', last: q.last ?? '' });
    return { status: 409, body: `${parts}<section class="record"><h2>Statement of account</h2><form method="get" action="${base}/payments" class="fields statement-of">${hidden('statement', '1')}${hidden('customer', q.customer)}${hidden('as', q.as)}${q.currency ? hidden('currency', q.currency) : ''}${dateField(t, 'first', 'First day')}${dateField(t, 'last', 'Last day')}<div class="field"><button class="quiet">${icon('refresh')}Show</button></div></form></section>` };
  }
  if (!settle?.ok) return no(settle);
  if (q.lines) return { status: 200, body: `${parts}${linesHtml(ctx, settle)}` };
  if (q.id && !record?.ok) return no(record);
  return { status: 200, body: `${parts}${record ? `<div class="split">${listHtml(ctx, settle)}${shownHtml(ctx, record)}</div>${scripts}` : listHtml(ctx, settle)}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const ANEW = 'Nothing was saved yet: the invoices were filled in anew. Look at them and press again.';
const FIELDS = {
  payment: ['customer', 'day', 'account', 'amount', 'method', 'note', 'difference', 'deposit'], credit: ['customer', 'day', 'currency', 'note'],
  refund: ['customer', 'credit_note', 'day', 'account', 'amount', 'method', 'currency', 'credit', 'note'], writeoff: ['invoice', 'day', 'reported', 'arms_length', 'uncollectable', 'why'],
};
const UNSET = new Set(['difference', 'deposit', 'reported', 'arms_length', 'uncollectable']);
const OF_CUSTOMER = new Set(['currency', 'credit', 'credit_note', 'difference', 'deposit']);
const sharesOf = (form) => [...form].filter(([k, v]) => k.startsWith('share.') && UUID_RE.test(k.slice(6)) && String(v).trim()).slice(0, 1000).map(([k, v]) => ({ invoice: k.slice(6), amount: String(v).trim() }));
const moved = (form) => form.has('was_customer') && get(form, 'customer') !== get(form, 'was_customer');
const untouched = (form) => form.has('proposed') && get(form, 'proposed') === sharesText(sharesOf(form));
// the invoices in the form do not stand for its customer, amount or account any more, and nobody has looked at the new ones
const outdated = (form) => moved(form) || (untouched(form) && form.has('amount') && get(form, 'basis') !== basisOf((k) => get(form, k)));
// What stands in the form. An empty field goes as null, so that a stored value is cleared; a tick or a choice that is not set stands in no form at all.
// count: the shares stand as the database proposed them, so it proposes them anew; the same for everything that belonged to another customer
function valuesOf(kind, form, count = false) {
  const other = count && moved(form);
  const v = Object.fromEntries(FIELDS[kind].filter((k) => (form.has(k) || UNSET.has(k)) && !(other && OF_CUSTOMER.has(k))).map((k) => [k, get(form, k) || null]));
  if (kind !== 'payment' && kind !== 'credit') return v;
  const shares = sharesOf(form);
  return count && (other || untouched(form)) ? v : { ...v, shares };
}
const idOf = (form, k) => (UUID_RE.test(get(form, k)) ? get(form, k).toLowerCase() : '');
const askFor = (kind, form, values) => {
  const line = idOf(form, 'line');
  const customer = idOf(form, 'customer');
  const first = moved(form) ? '' : idOf(form, 'first');
  return { view: 'FORM', ...(idOf(form, 'id') ? { id: idOf(form, 'id') } : { kind: KINDS[kind], ...(line ? { line } : {}), ...(customer ? { customer } : {}), ...(first ? { invoice: first } : {}) }), values };
};

// The answer to what is typed: the same form with its figures, its proposal and what is wrong. Nothing is stored
export async function settleLive(kind, form, cid, csrf, { call, lang = 'en' }) {
  if (!Object.hasOwn(KINDS, kind)) return null;
  const r = await call('settle_list', { company_id: cid, ...askFor(kind, form, valuesOf(kind, form, true)) });
  if (!r.ok) return { ok: false, html: '' };  // the form stays as it is; the press gives the reason
  const base = `/app/c/${e(cid)}`;
  return { ok: true, html: formHtml({ csrf, cid, q: { line: idOf(form, 'line') }, lang, base, keep: kept(form), kind, at: (x) => settleLink(base, x) }, r, { live: true }) };
}

// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function settlePost(kind, action, form, cid, { call }) {
  if (!Object.hasOwn(SETTLE_STEPS, kind) || !SETTLE_STEPS[kind].includes(action)) return null;
  const id = idOf(form, 'prove') || idOf(form, 'id');
  const line = idOf(form, 'line');
  const act = (p) => call('settle_do', { company_id: cid, ...p });
  const version = /^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {};
  if (kind === 'statement') {
    const q = { statement: true, customer: idOf(form, 'customer'), as: get(form, 'view') === 'PERIOD' ? 'period' : 'open', currency: get(form, 'currency'), first: get(form, 'from'), last: get(form, 'to') };
    const r = await act({ action: 'STATEMENT', ...statementOf(q) });
    return { ok: r.ok, text: r.ok ? DONE.statement : `Nothing was done: ${settleRefusal(r)}.`, view: address(q) };
  }
  if (kind === 'line') {
    const r = await act({ action: 'ASIDE', line });
    return { ok: r.ok, text: r.ok ? DONE.aside : `Nothing was done: ${settleRefusal(r)}.`, view: address({ lines: true }) };
  }
  const own = action === 'change' || (action === 'check' && idOf(form, 'id'));
  const again = own ? address({ id: idOf(form, 'id'), edit: true }) : address({ fresh: kind, line, ...(kind === 'writeoff' ? { invoice: idOf(form, 'invoice') } : {}) });
  if (action === 'check' || (['record', 'change'].includes(action) && outdated(form))) {
    const answer = await call('settle_list', { company_id: cid, ...askFor(kind, form, valuesOf(kind, form, true)) });
    if (!answer.ok) return { ok: false, text: `Nothing was done: ${settleRefusal(answer)}.`, view: address({}) };
    if (action !== 'check') return { ok: false, text: ANEW, view: again, typed: { answer, keep: kept(form) } };
    return { ok: !answer.faults?.length, text: answer.faults?.length ? 'Some fields need a correction; the reason stands beside each.' : 'The figures are counted anew. Nothing is saved yet.', view: again, typed: { answer, keep: kept(form), pressed: true } };
  }
  if (action === 'record' || action === 'change') {
    const values = valuesOf(kind, form);
    const r = await act(action === 'change' ? { action: 'CHANGE', id, ...version, values, reason: get(form, 'reason') }
      : { action: 'RECORD', kind: KINDS[kind], ...(idOf(form, 'new_id') ? { new_id: idOf(form, 'new_id') } : {}), ...(line ? { line } : {}), ...(get(form, 'separate') === 'YES' ? { separate: 'YES' } : {}), ...(kind === 'writeoff' ? { seen: get(form, 'seen') } : {}), values });
    if (r.ok) {
      const twice = r.outcome === 'UNCHANGED';
      return { ok: true, text: action === 'change' ? (twice ? 'Nothing was changed.' : DONE.change) : twice ? (r.by ? `This was done already, by ${r.by} at ${when(r.at)}.` : `This was done already at ${when(r.at)}.`) : DONE[`${kind}.record`], view: address({ id: r.record.id }) };
    }
    const text = `Nothing was saved: ${settleRefusal(r)}.`;
    if (r.code === 'E-NOT-FOUND' && own) return { ok: false, text, view: address({}) };
    const now = await call('settle_list', { company_id: cid, ...askFor(kind, form, values) });
    if (!now.ok) return { ok: false, text, view: address({}) };
    const answer = { ...now, faults: [...(now.faults ?? []), ...(r.faults ?? []).filter((x) => x.field === 'reason')] };
    const fixed = r.code === 'E-FIELDS' && !answer.faults.length;  // the database fills the empty shares: the person looks at them first
    return { ok: false, text: fixed ? ANEW : text, view: again, typed: { answer, keep: kept(form), pressed: true } };
  }
  const reason = ['void', 'back'].includes(action) ? { reason: get(form, 'reason') } : {};
  const r = await act({ action: action.toUpperCase(), id, ...(action === 'prove' ? { line } : {}), ...version, ...reason });
  if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' && action !== 'paper' ? 'Nothing was changed.' : DONE[action], view: address({ id: r.record?.id ?? id }) };
  return { ok: false, text: `Nothing was done: ${settleRefusal(r)}.`, view: r.code === 'E-NOT-FOUND' ? address({}) : address({ id }), typed: { form: action, values: kept(form), faults: r.faults ?? [] } };
}
