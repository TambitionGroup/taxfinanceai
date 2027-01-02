// The page Match invoices (TFAI-DEC-NEXT-007, OD-200 to OD-206; R-281 to R-287): one press takes in the new invoices of the Inbox and
// finds the payment of each on the bank and card statements; one list shows what the program would record, and a second press of a person
// confirms the marked rows. A row with a question is never marked by the program. A purchase that stands on a statement without an
// invoice is recorded as such, and its invoice can be added later. K3 matches, checks, numbers and records; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, poll, when, words } from './look.js';
import { data, get, hidden, invoiceRefusal } from './invoice_view.js';
import { findingText } from './invoice_review_view.js';
import { filedHtml, filedYears, reasonAsk, reasonOf, reasonRefusal, refusedHtml } from './reason_view.js';
import { driveFile, waitingHtml } from './files_view.js';
import { OPEN as RUNS } from './inbox_view.js';
import { handover } from './home_view.js';
import { greyFields } from './role_view.js';
import { yearFields, yearOf } from './years.js';

const SIDES = { EXPENSE: 'Purchases', INCOME: 'Sales' };
const ONE = { EXPENSE: 'Purchase', INCOME: 'Sale' };
const GROUP = {
  MATCHED: ['Payment found', 'A line of a bank or card statement fits each of these invoices. The press accepts the invoice, gives it its number and confirms the line.'],
  OPEN: ['No payment found', 'No line of a statement fits. Each is recorded as not paid yet, unless you choose another payment.'],
  QUESTION: ['Question', 'Look at each of these before you mark it. The program marks none of them.'],
  LINE: ['On the statement, no invoice', 'These purchases are paid, and no invoice was found for them. Add the invoice, or mark the row to record the purchase without one. Without an invoice no GST/HST is claimed.'],
  READ: ['Waiting to be read', 'These files are not ready for the list yet.'],
};
const BOX = { MATCHED: 'pay', OPEN: 'open', QUESTION: 'ask', LINE: 'line' };
const STEP = { COPY: 'Waits in the Inbox', READ: 'Waits to be read', REVIEW: 'Waits for the review by the AI' };
const ASKS = { YEAR_LOCKED: 'The fiscal year of this invoice is closed', AMOUNT_ONLY: 'Only the amount fits this bank line', SEVERAL_LINES: 'Several bank lines have this amount', PAID_NO_LINE: 'Marked paid, but no bank or card line fits' };
const NEEDS = { account: 'Choose an account. The row stays unticked until then.', payment: 'Choose how this invoice was paid.', person: 'Choose the person who paid this invoice.' };
const BY = { AI: 'Proposed by the AI', PARTY: 'As last time for this name' };
const HOW = { TOGETHER: 'One bank line pays several of these invoices. Mark all of them or none.', PART: 'These lines pay a part of the invoice.' };
const PAY = { ONE: 'Paid by the bank line above', MANY: 'Paid by the bank lines above', OPEN: 'Not paid yet', CASH: 'Paid in cash' };
const CODES = {
  'E-PRESS-CHANGED': 'the row changed after the list was opened; look at it again', 'E-LINE-CHANGED': 'the bank line changed after the list was opened; look at it again', 'E-STATE-TRANSITION': 'it is confirmed already',
  'E-PRESS-LINE': 'choose the bank line that paid it, or another payment', 'E-PRESS-LINE-USED': 'the bank line belongs to another invoice', 'E-PRESS-AMOUNT': 'the bank line has another amount; write the reason',
  'E-PRESS-TOGETHER': 'one bank line pays several invoices; mark all of them or none', 'E-PRESS-ACCOUNT': 'choose an account', 'E-ACCOUNT-UNMAPPED': 'the books have no such account', 'E-PRESS-PERSON': 'choose the person who paid this invoice',
  'E-BILL-ASSET': 'it holds something that is used for years; open the invoice, accept it there and enter the first day of use', 'E-FIELDS': 'an entry for the books does not fit; open the invoice and correct it',
  'E-INPUT-REASON': 'write the reason in at least three letters', 'E-INVOICE-CHECK': 'a check does not pass; open the invoice and correct it', 'E-INVOICE-REASON': 'there is a question about it; write the reason why it is accepted as it is',
  'E-NUMBER-TAKEN': 'the number printed on it is given already; open the invoice and decide', 'E-VALUE-UNCONFIRMED': 'a value of it was rejected; open the invoice and correct it', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change', 'E-NOT-FOUND': 'it is no longer there',
  'E-CONFIRM-PERSON': 'only the owner or the CPA does this, on this page', 'E-REASON-MISSING': 'the return of this year is filed; choose the reason of the change', NOTHING: 'mark at least one row', PAYMENT: 'choose how this invoice was paid', PAPER: 'choose the invoice', LINES: 'choose the bank line',
};
// where a field is wrong, the sentence of the database says what; it stands here without its full stop
const fieldSays = (r) => (r?.code === 'E-FIELDS' && r.faults?.[0]?.says ? r.faults[0].says.replace(/\.$/, '') : null);
export const matchRefusal = (r) => fieldSays(r) ?? reasonRefusal(r) ?? CODES[r?.code] ?? invoiceRefusal(r);
export const matchLabels = () => [SIDES, ONE, STEP, ASKS, NEEDS, BY, HOW, PAY, CODES, ...Object.values(GROUP)].flatMap((x) => Object.values(x));

// ------------------------------------------------------------------------------------------------------ the address
const KEY = /^(SRC|DOC|LINE):[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const TOKEN = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.[0-9]{1,9}\.[0-9]{1,9}$/;
const SHOWN = 50;  // rows of one group on one page; the database gives no more

// what the address says and the database is asked: the list, one group of it from a row on, the purchases without an invoice, or the choice for one row
export function matchQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const side = Object.hasOwn(SIDES, v('side')) ? { side: v('side') } : {};
  if (v('view') === 'none') return { view: 'NO_INVOICE' };
  if (v('view') === 'choose' && KEY.test(v('key')) && (v('key').startsWith('LINE:') || side.side)) return { view: 'CHOOSE', key: v('key'), ...side };
  return { ...side, ...(Object.hasOwn(GROUP, v('group')) ? { group: v('group'), ...(/^[1-9][0-9]{0,4}$/.test(v('from')) ? { offset: Number(v('from')) } : {}) } : {}) };
}
const address = (q = {}) => { const s = new URLSearchParams(Object.entries({ side: q.side, view: { NO_INVOICE: 'none', CHOOSE: 'choose' }[q.view], key: q.key, group: q.group, from: q.offset || '' }).filter(([, x]) => x)).toString(); return s ? `?${s}` : ''; };

// ------------------------------------------------------------------------------------------------------ parts of the page
// an amount as the database writes it, with its thousands apart
const amount = (v) => String(v ?? '').replace(/^(-?)([0-9]+)/, (_, sign, n) => sign + n.replace(/\B(?=([0-9]{3})+$)/g, ','));
const sum = (v, cur) => `${amount(v)}${cur && cur !== 'CAD' ? ` ${cur}` : ''}`;
const money = (v, cur) => `<span translate="no">${e(sum(v, cur))}</span>`;
const lineText = (l) => [l.date, l.text, sum(l.amount, l.currency)].join(' ');
// the words of a bank line lead to the line and its statement
const toLine = (ctx, id, says) => (id ? `<a href="${ctx.base}/bookkeeping?line=${e(id)}" translate="no">${e(says)}</a>` : data(says));
const lineHtml = (ctx, l) => `<li>${toLine(ctx, l.id, `${l.date} ${l.text ?? ''}`)} <b>${money(l.amount, l.currency)}</b>${l.account ? ` <small translate="no">${e(l.account)}</small>` : ''}${l.marked ? ' <span class="state">Recorded without an invoice</span>' : ''}</li>`;
const askText = (code) => ASKS[code] ?? findingText({ code });
const msg = (t) => `<span class="msg">${e(t)}</span>`;
const options = (list, chosen, first) => `${first ? `<option value="">${first}</option>` : ''}${list.map(([v, t, own]) => `<option value="${e(v)}"${own ? ' translate="no"' : ''}${v === chosen ? ' selected' : ''}>${e(t)}</option>`).join('')}`;
// href: an address that is escaped already, as ctx.at gives it
const link = (href, label, ic) => `<a class="button quiet" href="${href}">${icon(ic)}${label}</a>`;

// what one row of the last form said, as long as the row did not change since
function saidOf(ctx, key) {
  const left = ctx.left.get(key);
  const typed = ctx.typed?.has(`d_${key}`) && !/^E-(PRESS-CHANGED|LINE-CHANGED|PRESS-LINE-USED)$/.test(left?.code ?? '') ? ctx.typed : null;
  return { left, was: (k, v) => (typed?.has(`${k}_${key}`) ? get(typed, `${k}_${key}`) : v ?? ''), ticked: typed ? Object.values(BOX).some((n) => typed.getAll(n).includes(key)) : null };
}
const accountSelect = (ctx, side, key, chosen) => {
  const list = ctx.accounts[side] ?? [];
  return list.length ? `<select name="a_${e(key)}" aria-label="Account in the books">${options(list.map((a) => [a.account, [a.account, a.name].filter(Boolean).join(' '), true]), chosen, 'Choose an account')}</select>` : data(chosen);
};
const leftText = (x) => `<span>${e(matchRefusal(x))}${fieldSays(x) ? '.' : ''}</span>${x.paid !== undefined ? ` <small><span>Paid</span> ${money(x.paid, x.currency)}, <span>open</span> ${money(x.open, x.currency)}</small>` : ''}${x.number ? ` <strong translate="no">${e(x.number)}</strong>` : ''}`;

// the ways an invoice can have been paid; a bill that is accepted already only waits for its bank line
function payChoices(ctx, r) {
  const list = [];
  if (r.lines?.length) list.push(['BANK', r.lines.length === 1 ? PAY.ONE : PAY.MANY]);
  for (const c of r.candidates ?? []) list.push([`LINE:${c.token}`, `Bank line ${lineText(c)}`]);
  list.push(['OPEN', PAY.OPEN], ['CASH', PAY.CASH]);
  if (r.side === 'EXPENSE' && !String(r.total).startsWith('-')) for (const p of ctx.persons) list.push([`PERSON:${p.key}`, `Paid by ${p.name}`]);
  return list;
}

function rowHtml(ctx, r) {
  const { left, was, ticked } = saidOf(ctx, r.key);
  const line = r.group === 'LINE';
  const asks = r.asks ?? [];
  const shut = asks.includes('YEAR_LOCKED') && !r.booked;
  const keep = { record_id: r.record_id, lines: (r.lines ?? []).map((l) => l.token), seen: asks, with: r.with ?? [], account: r.account, booked: r.booked, name: r.party ?? r.name };
  const choose = `${ctx.at({ side: line ? '' : r.side, view: 'CHOOSE', key: r.key })}`;
  const paper = line ? `${toLine(ctx, r.lines?.[0]?.id, r.party ?? '')}<br><small translate="no">${e(r.lines?.[0]?.account ?? '')}</small>`
    : `${r.source_id && !ctx.client ? `<a href="${ctx.base}/review?id=${e(r.source_id)}" translate="no"><strong>${e(r.party ?? r.name)}</strong></a>` : `<strong translate="no">${e(r.party ?? r.name)}</strong>`}${ctx.q.side ? '' : ` <span class="state">${ONE[r.side]}</span>`}`
      + `<br><small translate="no">${e([r.given, r.number].filter(Boolean).join(' '))}</small> <small>${driveFile(r.copy_file_id, r.name)}</small>${r.booked ? '<br><small>Accepted earlier; the payment is new</small>' : ''}`;
  const chosen = was('p', r.payment === 'PERSON' ? (r.person ? `PERSON:${r.person}` : '') : r.payment);
  const pay = line || r.booked ? '' : `<select name="p_${e(r.key)}" aria-label="Payment">${options(payChoices(ctx, r), chosen, chosen && r.payment && !r.needs?.includes('person') ? '' : 'Choose the payment')}</select>`;
  const why = r.group === 'QUESTION' || /^E-(PRESS-AMOUNT|INVOICE-REASON|INPUT-REASON)$/.test(left?.code ?? '');
  const note = line || why || was('n') ? `<input type="text" name="n_${e(r.key)}" aria-label="${line ? 'Note' : 'Reason'}" placeholder="${line ? 'Note' : 'Reason, where a question needs one'}" maxlength="400" autocomplete="off" value="${e(was('n'))}">` : '';
  const says = [...asks.map((c) => `<li><span class="msg">${e(askText(c))}</span></li>`), ...(r.needs ?? []).filter((n) => !(n === 'account' ? was('a') : was('p'))).map((n) => `<li><span class="msg">${NEEDS[n]}</span></li>`), ...(HOW[r.how] ? [`<li>${HOW[r.how]}${r.with?.length ? ` ${r.with.map((k) => data(ctx.names.get(k) ?? '')).join(', ')}` : ''}</li>`] : [])].join('');
  return `<tr${left ? ' class="bad"' : ''}><td><input type="checkbox" name="${BOX[r.group]}" value="${e(r.key)}" aria-label="Mark this row"${(ticked ?? r.tick === true) && !shut ? ' checked' : ''}${shut ? ' disabled' : ''}>${hidden(`d_${r.key}`, JSON.stringify(keep))}</td><td>${paper}</td><td>${e(r.issue ?? '')}</td>`
    + `<td class="num"><strong>${money(r.total, r.currency)}</strong>${r.tax ? `<br><small><span>GST/HST</span> ${money(r.tax)}</small>` : ''}${r.paid ? `<br><small><span>Paid in part</span> ${money(r.paid)}</small>` : ''}</td>`
    + `<td class="acts">${left ? `<p class="msg">${leftText(left)}</p>` : ''}${!line && r.lines?.length ? `<ul class="findings">${r.lines.map((l) => lineHtml(ctx, l)).join('')}</ul>` : ''}${says ? `<ul class="findings">${says}</ul>` : ''}${pay}${note}<a href="${choose}">${line ? 'Add the invoice' : r.lines?.length || r.candidates?.length ? 'Choose another bank line' : 'Choose a bank line'}</a></td>`
    + `<td class="acts">${r.booked ? data(r.account ?? '') : `${accountSelect(ctx, r.side, r.key, was('a', r.account))}${BY[r.account_by] && was('a', r.account) === r.account ? `<br><small>${BY[r.account_by]}</small>` : ''}`}</td></tr>`;
}

function groupHtml(ctx, g) {
  if (!g.count) return '';
  const [title, says] = GROUP[g.code];
  const from = ctx.q.group ? ctx.q.offset ?? 0 : 0;
  const go = (offset, label, ic) => link(ctx.at({ side: ctx.q.side, group: g.code, offset }), label, ic);
  const pages = g.more || from ? `<p class="row"><span>Rows ${from + 1} to ${from + g.rows.length} of ${e(g.count)}</span>${from ? go(Math.max(from - SHOWN, 0), 'Rows before', 'back') : ''}${g.more ? go(from + SHOWN, 'Next rows', 'link') : ''}</p>` : '';
  const head = `<section id="group-${g.code.toLowerCase()}"><h2>${title} <small>${e(g.count)}</small></h2><p>${says}</p>`;
  if (g.code === 'READ') {
    const ai = g.rows.some((r) => r.state !== 'COPY');
    return `${head}<table class="wide"><tr><th>File</th><th>State</th></tr>${g.rows.map((r) => `<tr><td>${driveFile(r.copy_file_id, r.name)}${ctx.q.side ? '' : ` <span class="state">${ONE[r.side]}</span>`}</td><td><span class="state waiting">${STEP[r.state] ?? e(words(r.state))}</span></td></tr>`).join('')}</table>${pages}`
      + `${ctx.client ? '' : `${ai && !ctx.store ? `<p>Your AI assistant reads and reviews them:</p>${handover(`Read the invoices of ${ctx.company} for the fiscal year ${ctx.year} in TaxFinanceAI and then review each one that is read.`)}` : ''}<p class="row">${link(`${ctx.base}/inbox`, 'Open the Inbox page', 'inbox')}</p>`}</section>`;
  }
  const same = g.code === 'QUESTION' && !ctx.client ? `<p>${link(`${ctx.base}/review?filter=finding`, 'Answer the same question for several invoices', 'yes')}</p>` : '';
  const all = g.code === 'QUESTION' ? '' : `<p><label><input type="checkbox" data-marks="${BOX[g.code]}"${g.rows.every((r) => r.tick) ? ' checked' : ''}> All rows of this group</label></p>`;
  return `${head}${same}${all}<table class="match"><tr><th>Mark</th><th>${g.code === 'LINE' ? 'Purchase' : 'Invoice'}</th><th>Date</th><th class="num">Amount</th><th>Payment</th><th>Account in the books</th></tr>${g.rows.map((r) => rowHtml(ctx, r)).join('')}</table>${pages}</section>`;
}

const formOf = (ctx, action, body, q = ctx.q) => `<form method="post" action="/app/match/${action}">${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${yearFields(ctx.y)}${Object.entries({ side: q.side, group: q.group, offset: q.offset }).filter(([, v]) => v).map(([k, v]) => hidden(`q_${k}`, v)).join('')}${body}</form>`;
const pressForm = (ctx) => formOf(ctx, 'start', `${ctx.filed ? reasonAsk() : ''}<button>${icon('play')}Match invoices</button>`);

// the panel on the pages Purchases and Sales and payments: the button and the way to the list
export function matchPanel(csrf, cid, side, y, years) {
  const ctx = { csrf, cid, y, q: { side }, filed: filedYears(years).has(Number(y?.year)) };
  return `<section class="panel" id="match"><h2>Match invoices</h2><p>One press takes in the new invoices of the Inbox and finds the payment of each on the bank and card statements. Nothing counts before you confirm the list.</p><div class="row">${pressForm(ctx)}${link(`/app/c/${e(cid)}/match${e(address({ side }))}`, 'Open the list', 'worklist')}</div></section>`;
}

const sumsHtml = (list) => (list ?? []).map((s) => money(s.total, s.currency)).join(', ');
function listHtml(ctx, r) {
  const { q } = ctx;
  const n = r.counts;
  const groups = r.groups ?? [];
  const pills = [['', 'Both'], ...Object.entries(SIDES)].map(([k, t]) => `<a class="button${k === (q.side ?? '') ? '' : ' quiet'}" href="${ctx.at({ side: k })}"${k === (q.side ?? '') ? ' aria-current="true"' : ''}>${t}</a>`).join('');
  const tally = [['files', 'Invoices'], ['payment', 'Payment found'], ['open', 'No payment found'], ['question', 'Question'], ['read', 'Waiting to be read'], ['booked', 'Accepted earlier, payment found'], ['lines', 'On the statement, no invoice']].filter(([k]) => k !== 'lines' || q.side !== 'INCOME')
    .map(([k, t]) => `<div><dt>${t}</dt><dd><b>${e(n[k] ?? 0)}</b></dd></div>`).join('');
  const top = `<p class="row" role="group" aria-label="Kind">${pills}</p><section class="panel" id="press"><h2>What was found</h2><dl class="tally">${tally}</dl>${r.books === 'WAVE' ? '<p>The books of this year are kept in another program. This press books nothing there; an invoice that its report does not hold is added to the list of entries to make there.</p>' : ''}`
    + `${ctx.running ? '<p class="notice">The Inbox is being read. This page opens again when it is done.</p>' : ''}<div class="row">${r.locked ? '' : pressForm(ctx)}${link(ctx.at(q), 'Refresh', 'refresh')}${n.lines || r.no_invoice?.count ? link(ctx.at({ view: 'NO_INVOICE' }), 'Purchases without an invoice', 'purchases') : ''}</div>`
    + `${r.no_invoice?.count ? `<p><span>Recorded without an invoice</span>: <b>${e(r.no_invoice.count)}</b>, ${sumsHtml(r.no_invoice.sums)}</p>` : ''}${ctx.running ? poll(`${ctx.base}/match${address(q)}`) : ''}</section>`;
  if (r.held) return `${top}<p class="notice">Your CPA confirms the invoices of this year. You see them as soon as the CPA releases the year.</p>`;
  const shut = r.locked ? '<p class="notice warn">The fiscal year is closed and takes no change.</p>' : '';
  const marked = groups.filter((g) => g.code !== 'READ' && g.count);
  const list = marked.map((g) => groupHtml(ctx, g)).join('');
  const form = marked.length ? formOf(ctx, 'confirm', `${list}<div class="save"><button>${icon('yes')}Confirm the marked rows</button></div>`) : `<p>${n.read ? 'The list shows an invoice as soon as it is read and reviewed.' : 'No new invoice of this fiscal year waits.'}</p>`;
  return `${top}${shut}${q.group ? `<p class="row">${link(ctx.at({ side: q.side }), 'Show all groups', 'back')}</p>` : ''}${r.locked || !r.can_confirm ? greyFields(form) : form}${groups.filter((g) => g.code === 'READ').map((g) => groupHtml(ctx, g)).join('')}`;
}

// the purchases that are recorded without an invoice: the list for the CPA, and the way to add a paper that came later
function noneHtml(ctx, r) {
  const back = `<p class="row">${link(ctx.at(), 'Back to the list', 'back')}</p>`;
  if (r.held) return `${back}<p class="notice">Your CPA confirms the invoices of this year. You see them as soon as the CPA releases the year.</p>`;
  const free = !r.locked && r.can_confirm;
  const acts = (x) => {
    const html = `<a href="${ctx.at({ view: 'CHOOSE', key: x.key })}">Add the invoice</a>${`<details><summary>Take the mark back</summary>${formOf(ctx, 'undo', `${hidden('key', x.key)}<input type="text" name="reason" aria-label="Reason" placeholder="Reason" maxlength="400" autocomplete="off" required><button class="quiet">${icon('no')}Take the mark back</button>`)}</details>`}`;
    return free ? html : greyFields(html);
  };
  const rows = r.rows.map((x) => `<tr><td>${e(x.date)}</td><td>${toLine(ctx, String(x.key).split(':')[1], x.text)}<br><small translate="no">${e(x.bank_account)}</small></td><td class="num">${money(x.amount, x.currency)}</td><td>${data(x.account ?? '')}</td><td>${data(x.note ?? '')}</td><td>${data(x.marked_by ?? '')}<br><small>${e(when(x.marked_at))}</small></td><td class="acts">${acts(x)}</td></tr>`).join('');
  return `${back}<h2>Purchases without an invoice</h2><p>The bank or card statement is the evidence of these purchases. No GST/HST is claimed for them. When the invoice arrives, add it here: the purchase then counts by its invoice.</p>`
    + (rows ? `<table><tr><th>Date</th><th>Purchase</th><th class="num">Amount</th><th>Account in the books</th><th>Note</th><th>Recorded by</th><th></th></tr>${rows}${(r.no_invoice?.sums ?? []).map((s) => `<tr class="total"><td></td><td>Total</td><td class="num">${money(s.total, s.currency)}</td><td></td><td></td><td></td><td></td></tr>`).join('')}</table>` : '<p>No purchase of this fiscal year is recorded without an invoice.</p>');
}

// the choice for one row: the paper of a bank line, or the bank lines of an invoice
function chooseHtml(ctx, r) {
  const back = `<p class="row">${link(ctx.at(), 'Back to the list', 'back')}</p>`;
  if (r.held) return `${back}<p class="notice">Your CPA confirms the invoices of this year. You see them as soon as the CPA releases the year.</p>`;
  const was = (k, v = '') => (ctx.typed?.has(k) ? get(ctx.typed, k) : v);
  const accounts = (chosen) => (r.accounts?.length ? `<div class="field"><label for="acc">Account in the books</label><select id="acc" name="account">${options(r.accounts.map((a) => [a.account, [a.account, a.name].filter(Boolean).join(' '), true]), was('account', chosen), 'Choose an account')}</select></div>` : hidden('account', chosen ?? ''));
  const fields = (chosen) => `<div class="fields">${chosen === null ? '' : accounts(chosen)}<div class="field"><label for="why">Reason</label><input type="text" id="why" name="reason" maxlength="400" autocomplete="off" value="${e(was('reason'))}"><span class="hint">Needed when the amounts differ or a question is open</span></div></div>`;
  const press = (label) => `<div class="save"><button>${icon('yes')}${label}</button></div>`;
  let body;
  if (r.line) {
    const row = (x) => {
      const keep = JSON.stringify({ key: x.key, record_id: x.record_id, seen: x.asks ?? [], account: x.account });
      return `<tr><td><input type="radio" name="paper" value="${e(keep)}" aria-label="Choose this invoice"${was('paper') === keep ? ' checked' : ''}></td><td><strong translate="no">${e(x.party ?? x.name ?? '')}</strong><br><small translate="no">${e([x.given, x.number].filter(Boolean).join(' '))}</small> <small>${driveFile(x.copy_file_id, x.name)}</small></td><td>${e(x.issue ?? '')}</td><td class="num">${money(x.total, x.currency)}</td>`
        + `<td>${data(x.account ?? '')}${(x.asks ?? []).filter((c) => !['AMOUNT_ONLY', 'SEVERAL_LINES', 'PAID_NO_LINE'].includes(c)).map((c) => `<br>${msg(askText(c))}`).join('')}</td></tr>`;
    };
    body = `<h2>Add the invoice</h2><p>Choose the invoice of this purchase. The nearest amount stands first.</p><ul>${lineHtml(ctx, r.line)}</ul>`
      + (r.rows.length ? formOf(ctx, 'join', `${hidden('key', r.key)}${hidden('token', r.line.token)}<table class="wide"><tr><th>Choose</th><th>Invoice</th><th>Date</th><th class="num">Amount</th><th>Account in the books</th></tr>${r.rows.map(row).join('')}</table>${fields('')}${press('Add this invoice')}`) : '<p>No invoice that fits is here.</p>')
      + `<p><span>The invoice is not in the list? Put it into the Inbox and press Match invoices again.</span></p><p class="row">${link(`${ctx.base}/inbox`, 'Open the Inbox page', 'inbox')}</p>`;
  } else {
    const d = r.row;
    const mine = new Set(ctx.typed ? ctx.typed.getAll('line').map(String) : (d.lines ?? []).map((l) => l.token));
    const row = (l) => `<tr><td><input type="checkbox" name="line" value="${e(l.token)}" aria-label="Choose this bank line"${mine.has(l.token) ? ' checked' : ''}></td><td>${e(l.date)}</td><td>${toLine(ctx, l.id, l.text ?? '')}</td><td class="num">${money(l.amount, l.currency)}</td><td>${data(l.account ?? '')}</td></tr>`;
    body = `<h2>Choose the bank line</h2><p><strong translate="no">${e(d.party ?? d.name ?? '')}</strong> <span translate="no">${e([d.number, d.issue].filter(Boolean).join(' '))}</span> <b>${money(d.total, d.currency)}</b> ${driveFile(d.copy_file_id, d.name)}</p>${(d.asks ?? []).filter((c) => !ASKS[c]).map((c) => `<p>${msg(askText(c))}</p>`).join('')}<p>Mark the line that paid this invoice, or several lines. The nearest amount stands first.</p>`
      + (r.rows.length ? formOf(ctx, 'join', `${hidden('key', r.key)}${hidden('side', r.side)}${hidden('row', JSON.stringify({ record_id: d.record_id, seen: d.asks ?? [], account: d.account }))}<table class="wide"><tr><th>Choose</th><th>Date</th><th>Text</th><th class="num">Amount</th><th>Bank or card</th></tr>${r.rows.map(row).join('')}</table>${fields(d.booked || String(r.key).startsWith('DOC:') ? null : d.account ?? '')}${press('Confirm this payment')}`)
        : '<p>No bank line that fits is here. Import the statement first.</p>');
  }
  return `${back}${r.locked ? '<p class="notice warn">The fiscal year is closed and takes no change.</p>' : ''}${r.locked || !r.can_confirm ? greyFields(body) : body}`;
}

// r: invoice_press; q: matchQuery. deps: the year of the switch, the reader, what the last form held (typed) and what K3 left of it (left)
export function matchHtml(r, csrf, cid, q, { y, years = [], client = false, store = false, company = '', intake, typed = null, left = [] } = {}) {
  if (!r?.ok) return { status: 409, body: `<p>${e(matchRefusal(r))}</p>` };
  const base = `/app/c/${e(cid)}`;
  const ctx = { csrf, cid, q, y, client, store, company, year: y?.year ?? r.fiscal_year, base, at: (x) => `${base}/match${e(address(x))}`, filed: filedYears(years).has(Number(y?.year)), typed, left: new Map((left ?? []).map((x) => [x.key, x])),
    accounts: r.accounts ?? {}, persons: r.persons ?? [], names: new Map((r.groups ?? []).flatMap((g) => g.rows).map((x) => [x.key, x.number ?? x.party ?? x.name ?? ''])), running: !!intake?.request && RUNS.has(intake.request.state) };
  return { status: 200, body: r.view === 'NO_INVOICE' ? noneHtml(ctx, r) : r.view === 'CHOOSE' ? chooseHtml(ctx, r) : listHtml(ctx, r) };
}

// ------------------------------------------------------------------------------------------------------ actions
const parsed = (v) => { try { const x = JSON.parse(v); return x && typeof x === 'object' && !Array.isArray(x) ? x : null; } catch { return null; } };
const texts = (v) => (Array.isArray(v) ? v.filter((x) => typeof x === 'string') : []);
// one marked row as K3 takes it, or nothing when the form does not hold it
function rowOf(form, key) {
  const d = parsed(get(form, `d_${key}`));
  if (!KEY.test(key) || !d) return null;
  const [pay, note, account] = [get(form, `p_${key}`), get(form, `n_${key}`), get(form, `a_${key}`) || (form.has(`a_${key}`) ? '' : d.account ?? '')];
  const lines = texts(d.lines).filter((t) => TOKEN.test(t));
  const row = { key, ...(account ? { account } : {}) };
  if (key.startsWith('LINE:')) return { row: { ...row, lines, ...(note ? { note } : {}) }, with: [] };
  const how = d.booked ? { payment: 'BANK', lines } : pay.startsWith('LINE:') ? { payment: 'BANK', lines: [pay.slice(5)].filter((t) => TOKEN.test(t)) } : pay.startsWith('PERSON:') ? { payment: 'PERSON', person: pay.slice(7) } : pay === 'BANK' ? { payment: 'BANK', lines } : { payment: pay };
  if (!['BANK', 'OPEN', 'CASH', 'PERSON'].includes(how.payment)) return { left: { key, name: String(d.name ?? ''), code: 'PAYMENT' } };
  return { row: { ...row, ...(d.record_id ? { record_id: d.record_id } : {}), ...how, seen: texts(d.seen), ...(note ? { reason: note } : {}) }, with: texts(d.with) };
}
// the marked rows in calls of at most 50; what one bank line pays goes in one call
function callsOf(rows) {
  const by = new Map(rows.map((x) => [x.row.key, x]));
  const calls = [];
  for (const x of rows) {
    if (!by.has(x.row.key)) continue;
    const unit = [x, ...x.with.map((k) => by.get(k)).filter(Boolean)];
    for (const u of unit) by.delete(u.row.key);
    const last = calls.at(-1);
    if (last && last.length + unit.length <= SHOWN) last.push(...unit.map((u) => u.row));
    else calls.push(unit.map((u) => u.row));
  }
  return calls;
}
const count = (n, one, many) => (Number(n) === 1 ? one : many);
// what a press did: the numbers it gave with the names of the files, what was left and why, and the entries for the other program
function doneHtml(cid, done) {
  const c = done.counts;
  const parts = [[c.invoices, '1 invoice accepted', `${c.invoices} invoices accepted`], [c.lines, '1 bank line confirmed', `${c.lines} bank lines confirmed`], [c.payments, '1 payment of an accepted invoice confirmed', `${c.payments} payments of accepted invoices confirmed`], [c.no_invoice, '1 purchase recorded without an invoice', `${c.no_invoice} purchases recorded without an invoice`]]
    .filter(([n]) => n).map(([n, one, many]) => `<li>${count(n, one, many)}</li>`).join('');
  const numbers = done.numbers.length ? `<details${done.numbers.length <= 12 ? ' open' : ''}><summary>Numbers and file names</summary><ul>${done.numbers.map((x) => `<li translate="no"><strong>${e(x.number)}</strong> ${e(x.name ?? '')}</li>`).join('')}</ul></details>` : '';
  const left = (list) => `<ul>${list.map((x) => `<li>${data(x.name ?? '')}: ${leftText(x)}</li>`).join('')}</ul>`;
  const entries = done.entries ? `<p>${count(done.entries, '1 entry was added to the list of entries to make in the other program.', `${done.entries} entries were added to the list of entries to make in the other program.`)} <a href="/app/c/${e(cid)}/ledger">Go to the ledger page</a></p>` : '';
  return `${parts || numbers || entries ? `<section class="panel" id="done"><h2>Confirmed</h2>${parts ? `<ul>${parts}</ul>` : ''}${numbers}${entries}</section>` : ''}${done.left.length ? `<div class="notice warn"><p>These rows were left as they are:</p>${left(done.left)}</div>` : ''}${done.entries_left.length ? `<div class="notice warn"><p>No entry could be prepared for these invoices. Prepare it on the page of the invoices:</p>${left(done.entries_left)}</div>` : ''}${filedHtml(done.filed, cid)}`;
}
async function confirmAll(calls, form, cid, call) {
  const done = { confirmed: 0, counts: {}, numbers: [], left: [], entries: 0, entries_left: [], filed: [], refused: null };
  for (const rows of calls) {
    const r = await call('invoice_press_confirm', { company_id: cid, ...yearOf(form), rows });
    if (!r.ok) { done.refused = r; break; }
    done.confirmed += Number(r.confirmed ?? 0);
    for (const [k, n] of Object.entries(r.counts ?? {})) done.counts[k] = (done.counts[k] ?? 0) + Number(n);
    done.numbers.push(...(r.numbers ?? []));
    done.left.push(...(r.left ?? []));
    done.entries += Number(r.entries ?? 0);
    done.entries_left.push(...(r.entries_left ?? []));
    done.filed = [...done.filed.filter((x) => !(r.filed ?? []).some((z) => z.year_name === x.year_name)), ...(r.filed ?? [])];
  }
  return done;
}

// One form of the page. deps: { call(tool, input) } -> { view, ok, text, more, typed, left, woke }
export async function matchPost(action, form, cid, { call }) {
  if (!UUID_RE.test(cid)) return null;
  const side = Object.hasOwn(SIDES, get(form, 'q_side')) ? { side: get(form, 'q_side') } : {};
  const view = address({ ...side, ...(Object.hasOwn(GROUP, get(form, 'q_group')) ? { group: get(form, 'q_group'), offset: /^[1-9][0-9]{0,4}$/.test(get(form, 'q_offset')) ? get(form, 'q_offset') : '' } : {}) });
  const no = (r, at = view, more = '') => ({ view: at, ok: false, text: `Not done: ${matchRefusal(r)}.`, more: `${more}${refusedHtml(r, cid)}`, typed: form, left: [] });
  if (action === 'start') {
    const r = await call('invoice_collect', { company_id: cid, ...yearOf(form), ...reasonOf(form) });
    if (!r.ok) return no(r, address(side));
    const taken = r.accepted ? `<p>${count(r.accepted, '1 new invoice is taken in.', `${e(r.accepted)} new invoices are taken in.`)}</p>` : '';
    return { view: address(side), ok: true, text: r.requested ? 'The Inbox is being read. New invoices join the list as soon as they are read.' : r.accepted ? 'The new invoices join the list as soon as they are read.' : 'The list is up to date.', more: taken + waitingHtml(r.waiting) + filedHtml(r.filed), woke: { tool: 'invoice_collect', r } };
  }
  if (action === 'confirm') {
    const keys = [...new Set(Object.values(BOX).flatMap((n) => form.getAll(n).map(String)))];
    const rows = keys.map((k) => rowOf(form, k)).filter(Boolean);
    if (!rows.length) return no({ code: 'NOTHING' });
    const done = await confirmAll(callsOf(rows.filter((x) => x.row)), form, cid, call);
    done.left.unshift(...rows.filter((x) => x.left).map((x) => x.left));
    const more = done.confirmed || done.left.length ? doneHtml(cid, done) : '';
    if (done.refused) return { ...no(done.refused, view, more), left: done.left };
    return { view, ok: done.confirmed > 0, text: !done.confirmed ? 'No row was confirmed.' : count(done.confirmed, '1 row is confirmed.', `${done.confirmed} rows are confirmed.`), more, typed: form, left: done.left };
  }
  if (action === 'join' || action === 'undo') {
    const key = get(form, 'key');
    if (!KEY.test(key)) return no({ code: 'E-INPUT' });
    const back = address(action === 'undo' ? { view: 'NO_INVOICE' } : { view: 'CHOOSE', key, side: Object.hasOwn(SIDES, get(form, 'side')) ? get(form, 'side') : '' });
    const [account, reason] = [get(form, 'account'), get(form, 'reason')];
    let row;
    if (action === 'undo') row = { key, undo: true, reason };
    else if (key.startsWith('LINE:')) {
      const p = parsed(get(form, 'paper'));
      if (!p || !KEY.test(p.key ?? '')) return no({ code: 'PAPER' }, back);
      row = { key: p.key, ...(p.record_id ? { record_id: p.record_id } : {}), payment: 'BANK', lines: [get(form, 'token')].filter((t) => TOKEN.test(t)), ...(account || p.account ? { account: account || p.account } : {}), ...(reason ? { reason } : {}), seen: texts(p.seen) };
    } else {
      const d = parsed(get(form, 'row')) ?? {};
      const lines = form.getAll('line').map(String).filter((t) => TOKEN.test(t));
      if (!lines.length) return no({ code: 'LINES' }, back);
      row = { key, ...(d.record_id ? { record_id: d.record_id } : {}), payment: 'BANK', lines, ...(account || d.account ? { account: account || d.account } : {}), ...(reason ? { reason } : {}), seen: texts(d.seen) };
    }
    const done = await confirmAll([[row]], form, cid, call);
    if (done.refused) return no(done.refused, back);
    if (!done.confirmed) return { ...no(done.left[0] ?? { code: 'E-INPUT' }, back), more: doneHtml(cid, { ...done, left: done.left[0]?.paid !== undefined ? done.left : [] }) };
    return { view: action === 'undo' ? back : address(side), ok: true, text: action === 'undo' ? 'The mark is taken back. The purchase stands in the list again.' : 'The invoice and its payment are confirmed.', more: action === 'undo' ? filedHtml(done.filed, cid) : doneHtml(cid, done) };
  }
  return null;
}
