// All transactions of a company that keeps its books here: the list with its filter, one transaction with its proofs and its history, and one change for many (TFAI-DEC-NEXT-007;
// R-263 to R-265; F-501 to F-507). The form stands in entry_form.js. The page never moves money. Every figure, rule, check and entry is the database's.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, original } from './invoice_view.js';
import { ENTRY_STEPS } from './role_view.js';
import { billSays, reasonText } from './bill_codes.js';
import { accountName, bookParts, formTools, kept, link, opened } from './trade_view.js';
import { OFFLINE, dateField, press } from './paper_view.js';
import { OWES, offerText, paysIt, settleLink, settleRefusal } from './settle_view.js';
import { billLink } from './bill_view.js';
import { BY, KINDS, NEW, PAGE, SOURCE, STEPS, accountField, askFor, booksHtml, editHtml, facts, formHtml, formLabels, formOf, idOf, kindOf, money, partyField, reasonField, step, valuesOf } from './entry_form.js';

const KIND = { INVOICE: 'Invoice', BILL: 'Bill', PAYMENT: 'Payment', CREDIT_NOTE: 'Credit note', REFUND: 'Refund', WRITE_OFF: 'Write-off', EXCHANGE: 'Exchange difference', CLARIFY: 'Bank line', PAYROLL: 'Payroll', COST: 'Cost', INCOME: 'Income', TRANSFER: 'Transfer', OPENING: 'Opening balances', JOURNAL: 'Journal' };
const PAPER = { THERE: 'Paper there', ADDED: 'Paper added', MISSING: 'Paper missing', NONE: 'No invoice', NOT_NEEDED: 'No paper needed' };
const STATE = { posted: 'With a purpose', clarify: 'To be clarified', void: 'Taken out', all: 'With those taken out' };
const TABS = [[{}, 'All', ''], [{ state: 'clarify' }, 'To be clarified', 'clarify'], [{ paper: 'missing' }, 'Paper missing', 'missing'], [{ state: 'void' }, 'Taken out', '']];
const DONE = { record: 'The transaction is recorded.', change: 'The change is saved.', void: 'It is taken out. It no longer counts.', prove: 'The bank statement now proves it.', transfer: 'Both bank lines are one transfer now.', double: 'The payment counts once now.', back: 'The step is undone.', owed: 'The bank line pays what was owed.' };
const LINE = { USED: 'this bank line belongs to another entry already', RECORDED: 'this amount is recorded already. Open it and take the bank line there, or mark that this is other money', FITS: 'the bank statement shows this amount already. Take its line, or mark that this is other money',
  SAME_ACCOUNT: 'both lines stand on the same account', AMOUNT: 'the two amounts are different', DAYS: 'the two days are too far apart', STATEMENT: 'the two statements do not overlap, so these are two payments' };
export const entryRefusal = (r) => (r?.code === 'E-SETTLE-LINE' ? LINE[r.reason] : null) ?? billSays(r) ?? settleRefusal(r);
const changed = (n) => (Number(n) === 1 ? 'One transaction is changed.' : `${n} transactions are changed.`);
const stayed = (n) => (Number(n) === 1 ? 'One was not changed; the reason stands beside it.' : `${n} were not changed; the reason stands beside each.`);
const NOTHING = { pick: 'mark at least one transaction', none: 'no account is proposed for the marked transactions', values: 'choose what is changed' };
const UNPROPOSED = 'no account is proposed for it';
export const entryLabels = () => [KIND, PAPER, STATE, DONE, LINE, NOTHING].flatMap((x) => Object.values(x)).concat(formLabels(), UNPROPOSED, TABS.map((x) => x[1]), changed(1), changed(3), stayed(1), stayed(3));
const some = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v));
const no4 = (n) => String(n).padStart(4, '0');

// ------------------------------------------------------------------------------------------------------ the address
const SHOWN = 50;  // rows of a list on one page; the database gives no more
const ISO = /^2[01][0-9]{2}-[01][0-9]-[0-3][0-9]$/;
const FILTER = ['account', 'kind', 'paper', 'party', 'tag', 'first', 'last', 'since'];
function queryOf(p) {
  const v = (k) => p.get(k) ?? '';
  const id = (k) => (UUID_RE.test(v(k)) ? v(k).toLowerCase() : '');
  const no = (k) => (/^[1-9][0-9]{0,14}$/.test(v(k)) ? v(k) : id(k));
  if (Object.hasOwn(NEW, v('new'))) return some({ fresh: v('new'), line: ['private', 'journal', 'asset'].includes(v('new')) ? '' : id('line') });
  if (id('line')) return { line: id('line') };  // the direction of the bank line says whether it is money in or money out
  if (no('copy')) return { copy: no('copy') };
  if (no('id') && v('edit') === '1') return { id: no('id'), edit: true };
  const word = (k) => v(k).trim().slice(0, 120);
  const one = (k, list) => (Object.hasOwn(list, v(k).toUpperCase()) ? v(k).toLowerCase() : '');
  const day = (k) => (ISO.test(v(k)) ? v(k) : '');
  return some({ id: no('id'), many: !no('id') && v('many') === '1', state: Object.hasOwn(STATE, v('state')) ? v('state') : '', kind: one('kind', KIND), paper: one('paper', PAPER), account: id('account'), party: word('party'), tag: word('tag'), first: day('first'), last: day('last'), since: day('since'), q: word('q'), from: /^[1-9][0-9]{0,6}$/.test(v('from')) ? Number(v('from')) : 0 });
}
export const entryQuery = (url) => queryOf(url.searchParams);
const address = (q) => { const p = new URLSearchParams(Object.entries({ new: q.fresh, line: q.line, copy: q.copy, id: q.id, edit: q.edit && '1', many: q.many && '1', state: q.state, ...Object.fromEntries(FILTER.map((k) => [k, q[k]])), q: q.q, from: q.from || '' }).filter(([, x]) => x)).toString(); return p ? `?${p}` : ''; };
export const entryLink = (base, q = {}) => `${base}/transactions${address(q)}`;
// what the page asks the database: the list and, beside it, one transaction or the choices of the form
export function entryReads(url) {
  const q = entryQuery(url);
  if (q.fresh || q.line || q.copy || q.edit) return [['record', 'entry_list', { view: 'FORM', ...(q.fresh ? { kind: kindOf(q.fresh) } : {}), ...(q.line ? { line: q.line } : {}), ...(q.copy ? { copy: q.copy } : {}), ...(q.edit ? { id: q.id } : {}) }]];
  const up = (k) => (q[k] ? { [k]: q[k].toUpperCase() } : {});
  const as = (k, name = k) => (q[k] ? { [name]: q[k] } : {});
  return [['entries', 'entry_list', { ...up('state'), ...up('kind'), ...up('paper'), ...as('account'), ...as('party'), ...as('tag'), ...as('first', 'from'), ...as('last', 'to'), ...as('since'), ...as('q'), ...as('from', 'offset') }, 'LIST'],
    ...(q.id ? [['record', 'entry_list', { view: 'RECORD', id: q.id }]] : []), ...(q.many ? [['choices', 'entry_list', { view: 'FORM', kind: 'OUT' }]] : [])];
}
export const entryTitle = (q) => (q.fresh || q.line || q.copy ? 'Enter a transaction' : q.edit ? 'Change the transaction' : 'Transactions');

// ------------------------------------------------------------------------------------------------------ the list
const chipsOf = (x) => [x.state === 'VOID' ? '<span class="state rejected">Taken out</span>' : '', x.state === 'CLARIFY' ? '<span class="state waiting">To be clarified</span>' : '', x.paper === 'MISSING' && x.state === 'POSTED' ? '<span class="state waiting">Paper missing</span>' : '', x.proposal ? '<span class="state">Proposal</span>' : ''].filter(Boolean).join(' ');
const heading = (x) => (x.party && !String(x.says ?? '').toLowerCase().includes(x.party.toLowerCase()) ? [x.party, x.says].filter(Boolean).join(' · ') : x.says ?? '');
// money in stands plain, money out with a minus; with the filter of an account its debit and credit
const sumOf = (x) => (x.debit ? x.debit : x.credit ? `-${x.credit}` : x.in ? x.in : x.out ? `-${x.out}` : x.amount ?? '');
const inside = (ctx, x) => `<b translate="no">${e(heading(x))}</b><span class="sum" translate="no">${e(sumOf(x))}${x.foreign ? ` <small>${e(money(x.currency, x.foreign))}</small>` : ''}</span><small class="what"><span class="no" translate="no">${e(x.number ?? x.no)}</span><span class="day">${e(x.day)}</span>`
  + `<span class="end" translate="no">${e((x.accounts ?? []).map((a) => accountName(a, ctx.lang)).join(', '))}</span></small><span class="how"><span>${KIND[x.kind] ?? ''}</span> ${chipsOf(x)}</span>`;
const rowOf = (ctx, x) => `<li><a href="${e(ctx.at({ ...ctx.q, id: x.no }))}"${ctx.q.id === String(x.no) || ctx.openNo === x.no ? ' aria-current="true"' : ''}>${inside(ctx, x)}</a></li>`;
// a line with its box, for one change of many; what the program proposes for it goes with it
function markRow(ctx, x) {
  const p = x.proposal;
  const rate = /^[1-9]/.test(p?.tax ?? '') || (x.in && p?.tax === '0') ? p.tax : '';  // an amount of tax that differs is entered on the page of the transaction
  const mark = x.pick ? `<input type="checkbox" name="pick" value="${e(x.pick)}" aria-label="Mark this transaction"${ctx.picked.has(x.pick) ? ' checked' : ''}>${p ? hidden(`p.${x.pick}`, [p.account, rate, p.party_id ?? ''].join('|')) : ''}` : '<input type="checkbox" disabled aria-label="This transaction is changed on its own page">';
  const says = p ? `<p class="hint"><span>${BY[p.by] ?? ''}</span> <span translate="no">${e([accountName({ name: p.name, names: p.names }, ctx.lang), Number(rate) ? `${rate} %` : '', p.party ?? ''].filter(Boolean).join(' · '))}</span></p>` : '';
  const left = ctx.left?.get(x.pick);
  return `<li>${mark}<div><a href="${e(ctx.at({ id: x.no }))}">${inside(ctx, x)}</a>${says}${left ? `<p class="msg">${e(left)}</p>` : ''}</div></li>`;
}
const pagesOf = (ctx, r) => {
  const total = Number(r.count);
  const from = ctx.q.from ?? 0;
  return total > SHOWN || from ? `<p class="row"><span>${from + 1} to ${from + r.rows.length} of ${total}</span>${from ? link(ctx.at({ ...ctx.q, id: '', from: Math.max(from - SHOWN, 0) }), 'Rows before', 'back') : ''}${from + r.rows.length < total ? link(ctx.at({ ...ctx.q, id: '', from: from + SHOWN }), 'Next rows', 'link') : ''}</p>` : '';
};
const active = (q) => FILTER.some((k) => q[k]) || ['posted', 'all'].includes(q.state);
function filterHtml(ctx, r) {
  const { q } = ctx;
  const t = formTools(null, { ...q, first: q.first ?? '', last: q.last ?? '' }, 'f-');
  const list = (o) => Object.entries(o).map(([v, s]) => [v.toLowerCase(), s]);
  const accounts = `<select id="t-f-account" name="account"><option value="">All accounts</option>${(r.accounts ?? []).map((a) => `<option value="${e(a.id)}" translate="no"${a.id === q.account ? ' selected' : ''}>${e(accountName(a, ctx.lang))}</option>`).join('')}</select>`;
  const tag = (r.tags ?? []).length ? t.choose('tag', 'Tag', [['', 'All tags'], ...r.tags.map((x) => [x, x, true])]) : '';
  return `<form method="get" action="${ctx.base}/transactions" role="search" class="filter-of" id="filter">${q.many ? hidden('many', '1') : ''}<div class="look-for"><input type="search" name="q" aria-label="Search this list" placeholder="Words, name, number, amount" maxlength="120" value="${e(q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></div>`
    + `<details class="part"${active(q) ? ' open' : ''}><summary>Filter</summary><div class="fields">${t.wrap('account', 'Account', accounts)}${t.choose('kind', 'Kind', [['', 'All kinds'], ...list(KIND)])}${t.choose('state', 'State', [['', 'All that count'], ...Object.entries(STATE)])}${t.choose('paper', 'Invoice or receipt', [['', 'With and without paper'], ...list(PAPER)])}`
    + `${t.line('party', 'Customer, supplier or person', 120)}${tag}${dateField(t, 'first', 'From day')}${dateField(t, 'last', 'To day')}${dateField(t, 'since', 'Changed since')}</div><div class="row"><button class="quiet">${icon('yes')}Show</button>${active(q) || q.q ? link(ctx.at({ many: q.many }), 'Take the filter away', 'no') : ''}</div></details></form>`;
}
function headOf(ctx, r) {
  const { q } = ctx;
  const n = { clarify: Number(r.clarify ?? 0), missing: Number(r.missing ?? 0) };
  const free = r.may && r.own_books;
  const step_ = `<div class="row">${free ? link(ctx.at({ fresh: 'out' }), 'Enter a transaction', 'edit', false) : `<button disabled>${icon('edit')}Enter a transaction</button>`}${q.many ? link(ctx.at({ ...q, many: false }), 'Back to the list', 'back') : free && Number(r.count) ? link(ctx.at({ ...q, id: '', many: true }), 'Change many at once', 'confirm') : ''}</div>`;
  const on = (x) => (x.state ?? '') === (q.state ?? '') && (x.paper ?? '') === (q.paper ?? '');
  const tabs = TABS.filter(([x, , k]) => !k || n[k] || on(x)).map(([x, label, k]) => `<a href="${e(ctx.at({ ...x, many: q.many }))}"${on(x) ? ' aria-current="true"' : ''}>${label}${k ? ` <small>${n[k]}</small>` : ''}</a>`).join('');
  const s = r.sums ?? {};
  const sums = Number(r.count) && !q.id ? `<dl class="tally money">${(r.account ? [['Debit', s.debit], ['Credit', s.credit]] : [['Money in', s.in], ['Money out', s.out]]).map(([k, y]) => `<dt>${k}</dt><dd translate="no"><b>${e(y ?? '0.00')}</b> CAD</dd>`).join('')}</dl>` : '';
  return `${step_}${r.own_books ? '' : booksHtml(ctx)}${Number(r.all) ? filterHtml(ctx, r) + sums + `<p class="parts small">${tabs}</p>` : ''}`;
}
const noneOf = (ctx, r) => (ctx.q.q || active(ctx.q) || ctx.q.state || ctx.q.paper ? '<p>Nothing in this list fits your choice.</p>' : Number(r.all) ? '<p>Nothing is in this state.</p>' : '<p class="lead">Here stand all transactions: from invoices, bills and bank lines, and those that a person enters. Import a bank statement, or enter the first one.</p>');
const HEADS = ['Number', 'What', 'Day', 'Account', 'State', 'Amount, CAD'];
function listHtml(ctx, r) {
  return `<section class="list" id="list">${headOf(ctx, r)}${r.rows.length ? `<div class="papers${ctx.q.id ? '' : ' wide'}"><p class="heads" aria-hidden="true">${HEADS.map((h) => `<span>${h}</span>`).join('')}</p><ul class="records">${r.rows.map((x) => rowOf(ctx, x)).join('')}</ul></div>` : noneOf(ctx, r)}${pagesOf(ctx, r)}</section>`;
}
// one change for the marked ones: what stays empty stays as it is
function manyHtml(ctx, r, c) {
  const t = formTools(ctx.typed?.form === 'many' ? ctx.typed : null, {}, 'm-');
  const shut = r.may && r.own_books ? '' : ' disabled';
  const more = `<option value="PROPOSED"${t.was('account') === 'PROPOSED' ? ' selected' : ''}>As proposed, line by line</option>`;
  const tax = c.gst?.registered ? t.choose('tax', 'GST/HST', [['', 'It stays as it is'], ['NONE', 'No GST/HST'], ['5', '5 % in the amount'], ['13', '13 % in the amount'], ['14', '14 % in the amount'], ['15', '15 % in the amount']]) : '';
  const fields = `${accountField(ctx, t, 'account', 'Purpose', c.choices?.accounts ?? [], 'It stays as it is', { more })}${tax}${partyField(t, 'Supplier or customer', c.choices?.parties ?? [], `<option value="NONE"${t.was('party') === 'NONE' ? ' selected' : ''}>Nobody</option>`, { first: 'It stays as it is' })}${t.line('tag', 'Tag', 60, { list: 'tags' })}`;
  const tags = `<datalist id="tags">${(r.tags ?? []).map((x) => `<option value="${e(x)}">`).join('')}</datalist>`;
  const all = r.rows.some((x) => x.pick) ? '<label class="tick"><input type="checkbox" data-marks="pick"><span>All of this page</span></label>' : '';
  return `<section class="list" id="list">${headOf(ctx, r)}${r.rows.length ? formOf(ctx, 'many', 'change', `${hidden('at', address(ctx.q))}<div class="settle" id="many"><div class="write">${OFFLINE}${all}<ul class="records marks">${r.rows.map((x) => markRow(ctx, x)).join('')}</ul></div><aside class="beside"><section class="panel"><h3>Change the marked ones</h3><div class="fields">${fields}${reasonField(t, t.was('reason'))}</div>${tags}</section></aside></div><div class="save"><button${shut}>${icon('save')}Change the marked ones</button></div>`, ' data-form novalidate') : noneOf(ctx, r)}${pagesOf(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ one transaction
const bankText = (x) => [x.day, x.account, `${x.incoming === false ? '-' : ''}${money(x.currency ?? '', x.amount ?? '')}`.trim(), x.says].filter(Boolean).join(' · ');
const statementLink = (ctx, x) => (x.statement_id ? `<a href="${ctx.base}/bookkeeping?statement=${e(x.statement_id)}&amp;line=${e(x.line)}">Open the statement</a>` : '');
// a small step of its own. Where the year was reviewed, the refusal asks for the reason; then its field stands here
function stepHtml(ctx, kind, action, fields, label, ic, may, text = '') {
  const mine = ctx.typed?.form === action && ctx.typed.key === fields.map(([, v]) => v).join('|') ? ctx.typed : null;
  const t = formTools(mine, {}, `${action}-`);
  const why = mine?.faults?.some((x) => x.field === 'reason') ? `<div class="fields">${reasonField(t, t.was('reason'))}</div>` : '';
  return `<div class="row">${formOf(ctx, kind, action, `${fields.map(([k, v]) => hidden(k, v)).join('')}${hidden('here', ctx.openNo)}${why}${press(label, ic, may ? '' : ' disabled')}`, why ? ' data-form novalidate' : '')}${text}</div>`;
}
function actHtml(ctx, may, action, title, says, ic, fields, kind) {
  const mine = ctx.typed?.form === action ? ctx.typed : null;
  const t = formTools(mine, {}, `${action}-`);
  return `<details class="part"${mine ? ' open' : ''}><summary><h3>${title}</h3></summary><p>${says}</p>${formOf(ctx, kind, action, `${OFFLINE}${fields.map(([k, v]) => hidden(k, v)).join('')}<div class="fields">${reasonField(t, t.was('reason'))}</div><div class="row">${press(title, ic, may ? '' : ' disabled')}</div>`, ' data-form novalidate')}</details>`;
}
// a bank line that waits for its purpose: what the program proposes, the invoice that it pays, the other half of a transfer, or the same payment read twice
function waitHtml(ctx, r, x) {
  const line = x.line;
  const incoming = x.proofs?.[0]?.incoming ?? false;
  const p = x.proposal;
  const go = (q, label, ic, quiet = true) => (r.may ? link(ctx.at(q), label, ic, quiet) : `<button class="quiet" disabled>${icon(ic)}${label}</button>`);
  const proposal = p ? `<p><span>${BY[p.by] ?? ''}</span> <b translate="no">${e([accountName(p.account, ctx.lang), Number(p.tax) ? `${p.tax} %` : '', p.party ?? ''].filter(Boolean).join(' · '))}</b></p>` : '';
  const offers = (x.offers ?? []).map((o) => {
    const side = (paysIt(o) || o.kind === 'PAYMENT') === incoming ? 'INCOME' : 'EXPENSE';
    const text = `<span>${offerText(o, incoming)}</span>`;
    if (paysIt(o)) return `<div class="row">${r.may ? link(settleLink(ctx.base, { side, fresh: 'payment', line, invoice: o.id }), incoming ? 'It pays this invoice' : 'It pays this bill', 'yes') : ''}${text}</div>`;
    if (o.kind === 'TRANSFER') return stepHtml(ctx, 'line', 'transfer', [['line', line], ['other', o.id]], 'It is one transfer', 'yes', r.may, text);
    if (Object.hasOwn(OWES, o.kind)) return stepHtml(ctx, 'line', 'owed', [['line', line], ['owed', o.code]], 'It is this one', 'yes', r.may, text);
    if (o.kind === 'BOOKING') return stepHtml(ctx, 'line', 'prove', [['id', o.id], ['line', line]], 'It is this one', 'yes', r.may, text);
    return `<div class="row">${link(settleLink(ctx.base, { side, id: o.id }), 'Open it', 'link')}${text}</div>`;
  }).join('');
  const seen = new Set((x.offers ?? []).filter((o) => o.kind === 'TRANSFER').map((o) => o.id));
  const near = (what) => (x.near ?? []).filter((n) => n.what === what && !seen.has(n.line));
  const says = (n) => `<span translate="no">${e(bankText(n))}</span>`;
  const half = near('HALF').map((n) => stepHtml(ctx, 'line', 'transfer', [['line', line], ['other', n.line]], 'It is one transfer', 'link', r.may, says(n))).join('');
  const twice = near('DOUBLE').map((n) => stepHtml(ctx, 'line', 'double', [['line', n.line], ['other', line]], 'It is the same payment', 'copy', r.may, says(n))).join('');
  return `<section class="notice same" id="waits"><h3>What was it for?</h3>${proposal}<div class="row">${go({ fresh: incoming ? 'in' : 'out', line }, incoming ? 'Say what it came for' : 'Say what it was for', 'edit', false)}${go({ fresh: 'move', line }, NEW.move, 'link')}</div>${offers ? `<h4>It fits</h4>${offers}` : ''}`
    + `${half ? `<h4>The other half of a transfer</h4><p class="hint">Money that went from one account of the company to another stands on two statements. Both lines become one transaction.</p>${half}` : ''}${twice ? `<h4>The same payment on two statements</h4><p class="hint">Two statements that overlap can show one payment twice. Then it counts once.</p>${twice}` : ''}</section>`;
}
const SALE = { INVOICE: 'invoices', CREDIT_NOTE: 'invoices' };
// an entry that an act of a person wrote: the page of the act
const ACT = { PAYROLL: (key) => [`payroll/${key}`, 'Open the pay run'], GST: () => ['gst', 'Open the GST/HST page'], YEAR_END: (key, ctx) => { const y = ctx.years.find((x) => x.end === key.slice(0, 10)); return [`reconcile${y ? `?year=${encodeURIComponent(y.name)}` : ''}#year-end`, 'Open the year-end entries']; }, CPA: () => ['cpa#entries', 'Open the entries of the CPA'], OPENING: () => ['change', 'Open the change to own books'],
  DIVIDEND: (key) => [`dividends?id=${key}`, 'Open the dividend plan'] };
// what the entry comes from: its own page is the place to change it
function ownerLink(ctx, x) {
  const o = x.owner;
  if (!o || o.what === 'BOOKING') return '';
  if (o.what === 'ACT') return Object.hasOwn(ACT, o.kind) ? (([at, label]) => link(`${ctx.base}/${at}`, label, 'link', false))(ACT[o.kind](encodeURIComponent(o.number), ctx)) : '';
  const [href, label] = o.what === 'BILL' ? [billLink(ctx.base, { side: o.side, id: o.id }), o.side === 'INCOME' ? 'Open the invoice' : 'Open the bill'] : o.what === 'SALE' ? [`${ctx.base}/sales?kind=${SALE[o.kind] ?? 'invoices'}&id=${o.id}`, o.kind === 'CREDIT_NOTE' ? 'Open the credit note' : 'Open the invoice'] : [settleLink(ctx.base, { side: o.side, id: o.id }), 'Open the payment'];
  return link(href, label, 'link', false);
}
const linesTable = (ctx, lines) => `<table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${lines.map((l) => `<tr><td><span translate="no">${e(accountName({ name: l.account, names: l.names }, ctx.lang))}</span>${l.party || l.tag || l.foreign ? `<br><small translate="no">${e([l.party, l.tag, l.foreign ? `${money(l.currency, l.foreign)} × ${l.rate}` : ''].filter(Boolean).join(' · '))}</small>` : ''}${l.foreign && SOURCE[l.source] ? ` <small>${SOURCE[l.source]}</small>` : ''}</td><td class="num" translate="no">${e(l.debit ?? '')}</td><td class="num" translate="no">${e(l.credit ?? '')}</td></tr>`).join('')}</table>`;
function shownHtml(ctx, r) {
  const x = r.record;
  const b = x.booking;
  const live = x.state !== 'VOID';
  const mine = b && b.state === 'POSTED';
  const kind = b ? PAGE[b.kind] : '';
  const name = (a) => (a ? data(accountName(a, ctx.lang)) : '');
  const files = [...(b?.files ?? []), ...(x.paper_source ? [x.paper_source] : [])];
  const papers = files.map((f) => [original(r.originals, f.source_id) || (f.name ? data(f.name) : ''), f.name && original(r.originals, f.source_id) ? `<small translate="no">${e(f.name)}</small>` : ''].filter(Boolean).join(' ')).filter(Boolean);
  const rows = facts([['Day', e(x.day)], ['What it is', x.says ? data(x.says) : ''], ['Customer, supplier or person', x.party ? data(x.party) : ''], ['Who paid', b?.person ? (b.person === 'The owner' ? 'The owner' : data(b.person)) : ''], [b?.kind === 'MOVE' ? 'From account' : 'Account', name(b?.account)], ['To account', name(b?.to)],
    ['Amount', b?.amount ? data(money(b.currency, b.amount)) : data(`CAD ${x.total ?? ''}`)], ['Amount that arrived', b?.to_amount && b.to_currency !== b.currency ? data(money(b.to_currency, b.to_amount)) : ''], ['Value in CAD', b?.cad ? data(`${b.cad}${b.rate ? ` (${b.rate})` : ''}`) : ''], ['GST/HST to claim or owed', b?.hst ? data(`CAD ${b.hst}`) : ''], ['GST/HST in the cost', b?.cost_hst ? data(money(b.currency, b.cost_hst)) : ''],
    ['Invoice or receipt', live && x.paper && x.paper !== 'NOT_NEEDED' ? `<span>${PAPER[x.paper] ?? ''}</span>` : ''], ['Files', papers.length ? papers.join('<br>') : ''], ['Note', b?.note ? data(b.note) : '']], 'facts-of');
  const parts = b?.parts?.length ? `<section class="part"><h3>${b.kind === 'IN' ? 'What it came for' : 'What it was for'}</h3><table class="bill-lines"><tr><th>Account</th><th>What it is</th><th class="num">GST/HST</th><th class="num">In the books, CAD</th></tr>${b.parts.map((p) => `<tr><td>${name({ name: p.account_name, names: p.account_names })}</td><td>${[p.note ? data(p.note) : '', p.tag ? data(p.tag) : '', p.from ? `<span>${e(p.from)} to ${e(p.to)}</span>` : ''].filter(Boolean).join(' · ')}</td><td class="num" translate="no">${e(p.hst ?? '')}</td><td class="num" translate="no">${e(p.net ?? '')}</td></tr>`).join('')}</table></section>` : '';
  const items = (x.items ?? []).map((i) => `<li><a href="${ctx.base}/registers">${data(i.name ?? '')}</a> ${i.kind === 'ASSET' ? `<span>Register of assets</span>${i.class ? ` <span>Class ${e(i.class)}</span>` : ''} <span>In use from ${e(i.in_service ?? '')}</span>` : `<span>Spread over months</span> <span>${e(i.from ?? '')} to ${e(i.to ?? '')}</span>`}</li>`).join('');
  const proofs = (x.proofs ?? []).map((p) => `<li><span translate="no">${e(bankText(p))}</span> ${[statementLink(ctx, p), original(r.originals, p.source_id)].filter(Boolean).join(' ')}</li>`).join('');
  const doubles = (x.doubles ?? []).map((p) => `<li><span translate="no">${e(bankText(p))}</span> ${statementLink(ctx, p)}${p.again ? stepHtml(ctx, 'line', 'back', [['line', p.line]], 'Undo', 'reset', r.may) : ''}</li>`).join('');
  const bank = proofs || doubles ? `<section class="part" id="proofs"><h3>On the bank statement</h3>${proofs ? `<ul class="plain">${proofs}</ul>` : ''}${doubles ? `<p>The same payment, shown a second time:</p><ul class="plain">${doubles}</ul>` : ''}</section>` : '';
  const fits = mine && x.fits?.length ? `<section class="notice same" id="fits"><p>A bank line fits this transaction. Is it the same money?</p>${x.fits.map((f) => stepHtml(ctx, kind, 'prove', [['id', b.id], ['line', f.line]], 'It is this one', 'yes', r.may, `<span translate="no">${e([f.day, f.account, f.amount, f.says].filter(Boolean).join(' · '))}</span>`)).join('')}</section>` : '';
  const waits = live && x.line && !x.marked ? waitHtml(ctx, r, x) : live && x.marked ? `<section class="notice" id="waits"><p>This bank line has no invoice; it stands on the account that was chosen for it.</p><div class="row">${r.may ? link(ctx.at({ line: x.line }), 'Say more about it', 'edit') : `<button class="quiet" disabled>${icon('edit')}Say more about it</button>`}</div></section>` : '';
  const free = r.may && !x.closed;
  const button = (q, label, ic) => (free ? link(ctx.at(q), label, ic) : `<button class="quiet" disabled>${icon(ic)}${label}</button>`);
  // R-274: the program booked a purchase or a sale of securities from its bank line; the average cost and the gain are the database's
  const trade = live && x.trade ? `<section class="part" id="trade"><h3>${x.trade.action === 'BUY' ? 'Purchase of securities' : 'Sale of securities'}</h3><p>${data(x.trade.security)} <span>${e(x.trade.units)} units</span></p><p>The program books it from the confirmed line of the investment account. The cost of a sale is the average cost on its day. Correct the line of the statement to change it.</p><p class="row"><a href="${ctx.base}/reconcile#securities">Securities</a> <a href="${ctx.base}/registers#investment">Register of investments</a></p></section>` : '';
  const buttons = [ownerLink(ctx, x), mine ? button({ id: String(x.no), edit: true }, 'Change', 'edit') : '', b ? (r.may ? link(ctx.at({ copy: String(x.no) }), 'Copy', 'copy') : `<button class="quiet" disabled>${icon('copy')}Copy</button>`) : ''].filter(Boolean).join('');
  const acts = !mine ? '' : b.proved ? actHtml(ctx, free, 'back', b.origin === 'BANK' ? 'Take the purpose back' : 'Part it from the bank line', b.origin === 'BANK' ? 'The bank line waits for its purpose again. The history keeps this step.' : 'The transaction stays and waits for its proof again; the bank line waits for its purpose.', 'reset', [['id', b.id], ['version_no', b.version_no]], kind) : actHtml(ctx, free, 'void', 'Take out', 'It no longer counts. The history keeps it.', 'no', [['id', b.id], ['version_no', b.version_no]], kind);
  const links = (x.links ?? []).map((l) => `<li><a href="${e(ctx.at({ id: String(l.no) }))}"><b><span>${KIND[l.kind] ?? ''}</span> <span translate="no">${e(l.says ?? '')}</span></b><span class="sum" translate="no">CAD ${e(l.amount)}</span><small><span>${e(l.day)}</span></small></a></li>`).join('');
  const log = (x.history ?? []).map((y, i, all) => `<li><b>${y.state === 'VOID' ? 'Taken out' : i === all.length - 1 ? 'Booked' : 'Changed'}</b> <small>${e(when(y.at))} ${y.origin === 'PROGRAM' ? '<span>The program</span>' : data(y.by ?? '')}</small> <span translate="no">${e([y.day, y.says, `CAD ${y.total}`].filter(Boolean).join(' · '))}</span>${y.reason ? ` ${reasonText(y.reason)}` : ''}</li>`).join('');
  return `<section class="record" id="record"><p class="back">${link(ctx.at({ ...ctx.q, id: '' }), 'Back to the list', 'back')}</p><h2><span>${x.kind === 'CLARIFY' ? 'Bank line' : KIND[x.kind] ?? ''}</span> <span translate="no">${e(b?.number ?? no4(x.no))}</span> ${chipsOf(x)}</h2>${x.closed ? '<p class="notice">The fiscal year is closed. The transaction can be read, not changed.</p>' : ''}${waits}${fits}${rows}${buttons ? `<div class="row acts">${buttons}</div>` : ''}${parts}${trade}${items ? `<ul class="plain">${items}</ul>` : ''}${bank}`
    + `${links ? `<section class="related"><h3>Belongs to</h3><ul class="records">${links}</ul></section>` : ''}${acts}<details class="part"${b ? '' : ' open'}><summary>Entry in the books <span translate="no">${e(x.no)}</span></summary>${linesTable(ctx, x.lines ?? [])}</details><details class="part"><summary>What happened</summary><ul class="log">${log}</ul></details></section>`;
}

// got: the answers of entryReads; typed: { form, values, faults, key } of a small form, { form: 'many', values, left } of a change for many, or { answer, keep, more, items, pressed } of the form
export function entryHtml({ entries, record, choices }, csrf, cid, q, { lang = 'en', typed = null, years = [] } = {}) {
  const base = `/app/c/${e(cid)}`;
  const shown = typed?.answer ?? record;
  const ctx = { csrf, cid, q, lang, typed, base, years: years ?? [], keep: typed?.keep ?? null, more: typed?.more, items: typed?.items, pressed: typed?.pressed, asset: typed?.keep ? !!typed.keep.asset : q.fresh === 'asset', kind: PAGE[shown?.kind] ?? 'out', at: (x) => entryLink(base, x),
    openNo: record?.record?.no, picked: new Set(typed?.values?.pick ?? []), left: typed?.left };
  const parts = bookParts(cid, 'entries');
  const scripts = '<script type="module" src="/app/assets/form.js"></script>';
  const no = (x) => ({ status: 409, body: `${parts}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(entryRefusal(x))}.</span></p><p class="row">${link(ctx.at({}), 'Back to the list', 'back')}</p>` });
  if (q.fresh || q.line || q.copy || q.edit) return shown?.ok ? { status: 200, body: `${parts}${editHtml(ctx, shown)}${scripts}` } : no(shown);
  if (!entries?.ok) return no(entries);
  if (q.many) return choices?.ok ? { status: 200, body: `${parts}${manyHtml(ctx, entries, choices)}${scripts}` } : no(choices);
  if (q.id && !record?.ok) return no(record);
  return { status: 200, body: `${parts}${record ? `<div class="split">${listHtml(ctx, entries)}${shownHtml(ctx, record)}</div>${scripts}` : listHtml(ctx, entries)}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const steps = (kind) => (Object.hasOwn(ENTRY_STEPS, kind) ? ENTRY_STEPS[kind] : []);

// The answer to what is typed: the same form with its figures and what is wrong. Nothing is stored
export async function entryLive(kind, form, cid, csrf, { call, lang = 'en' }) {
  if (!steps(kind).includes('check')) return null;
  const typed = step(kind, form, opened(form));
  const r = await call('entry_list', { company_id: cid, ...askFor(kind, form, typed) });
  if (!r.ok) return { ok: false, html: '' };  // the form stays as it is; the press gives the reason
  const base = `/app/c/${e(cid)}`;
  return { ok: true, html: formHtml({ csrf, cid, q: {}, lang, base, keep: typed, asset: !!typed.asset, kind, at: (x) => entryLink(base, x) }, r, { live: true }) };
}

// what the database says about a field stands as its own sentence, without the full stop
const why = (x) => (x.code === 'E-FIELDS' ? String((x.detail?.faults ?? x.faults)?.[0]?.says ?? '').replace(/\.$/, '') : '') || entryRefusal({ code: x.code, ...x.detail });
// One change for the marked ones. The purpose that is proposed for a line is taken only where the person says so
async function manyPost(form, act) {
  const q = queryOf(new URLSearchParams(get(form, 'at')));
  const view = address({ ...q, many: true });
  const typed = { form: 'many', values: kept(form) };
  const no = (text) => ({ ok: false, text: `Nothing was changed: ${text}.`, view, typed });
  const picks = [...new Set(form.getAll('pick').map(String))].filter((x) => /^(ID|LINE):/.test(x) && UUID_RE.test(x.replace(/^[A-Z]+:/, ''))).slice(0, 200);
  if (!picks.length) return no(NOTHING.pick);
  const by = get(form, 'account') === 'PROPOSED';
  const same = (k, none = 'NONE') => { const v = get(form, k); return !v ? {} : { [k]: v === none ? null : v }; };
  const values = { ...(by ? {} : same('account')), ...same('tax'), ...same('party'), ...same('tag') };
  const bare = [];
  const rows = picks.flatMap((x) => {
    const [what, id] = x.split(':');
    const [account, tax, party] = by ? get(form, `p.${x}`).split('|') : [];
    if (by && !account) { bare.push(x); return []; }
    return [{ [what === 'LINE' ? 'line' : 'id']: id, ...(by ? some({ account, tax: 'tax' in values ? '' : tax, party: 'party' in values ? '' : party }) : {}) }];
  });
  if (!rows.length) return no(NOTHING.none);
  if (!by && !Object.keys(values).length) return no(NOTHING.values);
  const r = await act({ action: 'MANY', rows, values, reason: get(form, 'reason') });
  if (!r.ok) return { ...no(why(r)), typed: { ...typed, faults: r.faults ?? [] } };
  const left = new Map([...bare.map((x) => [x, UNPROPOSED]), ...(r.left ?? []).map((x) => [x.line ? `LINE:${x.line}` : `ID:${x.id}`, why(x)])].map(([k, v]) => [k, `Not changed: ${v}.`]));
  const done = Number(r.done ?? 0);
  const text = [done ? changed(done) : 'Nothing was changed.', left.size ? stayed(left.size) : ''].filter(Boolean).join(' ');
  return { ok: !left.size, text, view, typed: left.size ? { form: 'many', values: { ...typed.values, pick: [...left.keys()] }, left } : null };
}
// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function entryPost(kind, action, form, cid, { call }) {
  if (!steps(kind).includes(action)) return null;
  const act = (p) => call('entry_do', { company_id: cid, ...p });
  if (kind === 'many') return manyPost(form, act);
  const id = idOf(form, 'id');
  const line = idOf(form, 'line') || idOf(form, 'bank');
  const version = /^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {};
  const reason = get(form, 'reason') ? { reason: get(form, 'reason') } : {};
  if (['record', 'check', 'change'].includes(action)) {
    const typed = action === 'check' ? step(kind, form, opened(form)) : kept(form);
    const bank = typed.bank?.[0] ?? '';
    const again = address(id ? { id, edit: true } : { fresh: get(form, 'asset') ? 'asset' : kind, line: bank });
    const read = () => call('entry_list', { company_id: cid, ...askFor(kind, form, typed) });
    if (action === 'check') {
      const answer = await read();
      if (!answer.ok) return { ok: false, text: `Nothing was done: ${entryRefusal(answer)}.`, view: address(id ? { id } : {}) };
      const more = STEPS.some((k) => get(form, k));
      const bad = !more && answer.faults?.length;
      return { ok: !bad, text: more ? '' : bad ? 'Some fields need a correction; the reason stands beside each.' : 'The figures are counted anew. Nothing is saved yet.', view: again, typed: { answer, keep: typed, pressed: !more } };
    }
    const values = valuesOf(kind, typed);
    const r = await act(action === 'change' ? { action: 'CHANGE', id, ...version, values, ...reason } : { action: 'RECORD', kind: KINDS[kind], ...(idOf(form, 'new_id') ? { new_id: idOf(form, 'new_id') } : {}), ...(bank ? { line: bank } : {}), values, ...reason, ...(get(form, 'separate') === 'YES' ? { separate: 'YES' } : {}) });
    if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' ? (action === 'change' ? 'Nothing was changed.' : 'This was done already.') : DONE[action], view: address({ id: String(r.record.no) }) };
    const text = `Nothing was saved: ${entryRefusal(r)}.`;
    if (r.code === 'E-NOT-FOUND') return { ok: false, text, view: address({}) };
    const answer = await read();
    if (!answer.ok) return { ok: false, text, view: address(id ? { id } : {}) };
    return { ok: false, text, view: again, typed: { answer, keep: opened(form, r), more: (r.faults ?? []).filter((x) => x.field === 'reason'), items: r.reason === 'RECORDED' ? r.items : null, pressed: true } };
  }
  // the small steps: a proof, a transfer of two lines, a payment that stands twice, taking out and taking back
  const other = idOf(form, 'other');
  const r = await act({ action: action.toUpperCase(), ...(id ? { id } : {}), ...(['prove', 'transfer', 'double', 'back', 'owed'].includes(action) && line ? { line } : {}), ...(action === 'owed' && /^[WRGD][0-9]{1,9}$/.test(get(form, 'owed')) ? { owed: get(form, 'owed') } : {}), ...(other ? { other } : {}), ...(['void', 'back'].includes(action) ? version : {}), ...reason });
  const here = /^[1-9][0-9]{0,14}$/.test(get(form, 'here')) ? get(form, 'here') : idOf(form, 'here') || id;  // the page on which the button stands
  if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing was changed.' : DONE[action], view: address(r.record ? { id: String(r.record.no) } : action === 'back' && here ? { id: here } : { state: 'clarify' }) };
  const key = [...form.entries()].filter(([k]) => ['id', 'line', 'other', 'owed'].includes(k)).map(([, v]) => v).join('|');
  return { ok: false, text: `Nothing was done: ${entryRefusal(r)}.`, view: r.code === 'E-NOT-FOUND' || !here ? address({}) : address({ id: here }), typed: { form: action, values: kept(form), faults: r.faults ?? [], key } };
}
