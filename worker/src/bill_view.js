// Bills of suppliers, and the invoices of customers that came as a file, in the company's own books: the list, what is to be paid, the papers that wait, one bill and its form
// (TFAI-DEC-NEXT-007; R-262, R-266; F-500, F-507, F-519, F-520). The page never moves money. Every figure, rule, check and entry is the database's: the form asks for them again
// while a person types (billLive) and never counts itself.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, get, hidden, original } from './invoice_view.js';
import { BILL_STEPS } from './role_view.js';
import { OUT, billSays, billSaysLabels, reasonText } from './bill_codes.js';
import { accountName, formTools, kept, link, names, opened, partsHtml } from './trade_view.js';
import { OFFLINE, dateField, press, sumsHtml } from './paper_view.js';
import { chip } from './sale_view.js';
import { paidName, settleLink } from './settle_view.js';

// what the page says of the bill of a supplier, and what it says of the invoice of a customer
const WORDS = {
  EXPENSE: {
    title: 'Bills', who: 'Supplier', one: 'Bill', day: 'Day of the bill', account: 'Cost or asset account', clarify: 'To be clarified', first: 'No bill is booked yet. An invoice of a supplier is booked when it is accepted. A bill whose paper follows later is entered here.',
    find: 'Supplier, number, amount', only: 'Shown for one supplier:', all: 'Show all suppliers', wait: 'One accepted invoice of a supplier waits and is not booked yet.', waits: (n) => `${n} accepted invoices of suppliers wait and are not booked yet.`,
    by: 'Paid by', open: 'Open until the company pays it', spread: 'For a cost of several months, for example an insurance for a year. The part of the time after the year-end is moved to the next year with the year-end entries.', book: 'Book the bill', rest: 'It stays as credit at the supplier',
  },
  INCOME: {
    title: 'Invoices from files in the books', who: 'Customer', one: 'Invoice', day: 'Invoice date', account: 'Income account', clarify: 'Sales and services', first: 'No invoice from a file is booked yet. An invoice that was made in another program is booked when it is accepted.',
    find: 'Customer, number, amount', only: 'Shown for one customer:', all: 'Show all customers', wait: 'One accepted invoice to a customer waits and is not booked yet.', waits: (n) => `${n} accepted invoices to customers wait and are not booked yet.`,
    by: 'Received by', open: 'Open until the customer pays it', spread: 'For income of several months, for example a service for a year. The part of the time after the year-end is moved to the next year with the year-end entries.', book: 'Book the invoice', rest: 'It stays as credit of the customer',
  },
};
const wordsOf = (side) => WORDS[side === 'INCOME' ? 'INCOME' : 'EXPENSE'];
const TITLE = { pay: 'To pay', waits: 'Invoices that wait', fresh: 'Enter a bill', change: 'Change the bill', wait: 'Book the bill' };
const TABS = [['', 'All'], ['open', 'Open'], ['overdue', 'Overdue'], ['paid', 'Paid'], ['credit', 'Credit notes'], ['missing', 'Paper missing'], ['void', 'Taken out']];
// why an accepted invoice is not booked yet, and why it does not belong in the books at all
const WHY = {
  RATE: 'There is no exchange rate for its day yet.', YEAR: 'Its fiscal year is closed. It is booked when the year is open again.', ASSET: 'It holds something that is used for years. Say when it was first used.',
  JOIN: 'A bill that was entered by hand looks like this one. Say whether it is the same purchase.', FIELDS: 'Something is still needed or needs a correction.', READY: 'Nothing is missing. It is booked with the next daily run, or now.',
};
export const CATEGORY = { COMPUTER: 'Computer', EQUIPMENT: 'Equipment', FURNITURE: 'Furniture', VEHICLE: 'Motor vehicle', SOFTWARE: 'Software', LEASEHOLD: 'Improvement of a rented place', OTHER: 'Other' };
const DONE = {
  record: 'The bill is recorded. Its paper is on the list of missing papers.', change: 'The change is saved.', void: 'The bill is taken out. It no longer counts.', join: 'The bill and its paper are joined.', apart: 'The paper has a bill of its own now, and the bill that was entered by hand waits for its paper again.',
  book: 'It is booked.', none: 'None of them can be booked yet. The reason stands beside each.', one: 'One invoice is booked.',
};
const CODES = {
  'E-FIELDS': 'some fields need a correction; the reason stands beside each', 'E-STATE-TRANSITION': 'it was changed in the meantime. What you typed is kept; look at it and save again', 'E-NOT-FOUND': 'it is no longer there', 'E-AUTH-ROLE': 'only the owner or the CPA does this',
  'E-USER-ACTION-REQUIRED': 'a person does this in the web application', 'E-BOOK-SOURCE': 'the books of this company are not kept here', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change', 'E-INPUT': 'an entry is not right', 'E-INPUT-TEXT': 'the text is too long or holds a sign that cannot be printed',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)', 'E-INVOICE-RATE': 'there is no exchange rate for its day yet',
  'E-PRESS-CHANGED': 'it was changed in the meantime. Look at it and press again',
};
export const billRefusal = (r) => billSays(r) ?? CODES[r?.code] ?? unknown(String(r?.code ?? 'E-UNAVAILABLE'));
const JOINED = 'It was joined with the bill that was entered by hand.';
export const billLabels = () => [TITLE, WHY, CATEGORY, DONE, CODES, ...Object.values(WORDS)].flatMap((x) => Object.values(x)).filter((x) => typeof x === 'string')
  .concat(JOINED, TABS.map((x) => x[1]), Object.values(WORDS).map((w) => w.waits(3)), booked(3), billSaysLabels());
const booked = (n) => (Number(n) === 1 ? DONE.one : `${n} invoices are booked.`);
const no4 = (n) => String(n).padStart(4, '0');
const money = (cur, v) => `${cur} ${v}`;
const worth = (n) => Number(String(n ?? '0').replaceAll(',', ''));

// ------------------------------------------------------------------------------------------------------ the address
const SHOWN = 50;  // rows of a list on one page; the database gives no more
export function billQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const id = (k) => (UUID_RE.test(v(k)) ? { [k]: v(k).toLowerCase() } : {});
  const from = /^[1-9][0-9]{0,5}$/.test(v('from')) ? { from: Number(v('from')) } : {};
  const side = v('side') === 'INCOME' ? { side: 'INCOME' } : {};
  if (v('new') === '1') return { fresh: true, ...id('supplier') };
  if (UUID_RE.test(v('source'))) return { ...side, ...id('source') };
  if (v('view') === 'pay' && !side.side) return { view: 'pay', ...from };
  if (v('view') === 'waits') return { ...side, view: 'waits', ...from };
  return { ...side, ...id('id'), ...(UUID_RE.test(v('id')) && v('edit') === '1' ? { edit: true } : {}), ...id('customer'), ...(TABS.some(([k]) => k && k === v('state')) ? { state: v('state') } : {}), ...(v('q').trim() ? { q: v('q').trim().slice(0, 120) } : {}), ...from };
}
const address = (q) => { const p = new URLSearchParams(Object.entries({ side: q.side === 'INCOME' && 'INCOME', view: q.view, new: q.fresh && '1', supplier: q.supplier, source: q.source, id: q.id, edit: q.edit && '1', customer: q.customer, state: q.state, q: q.q, from: q.from || '' }).filter(([, x]) => x)).toString(); return p ? `?${p}` : ''; };
export const billLink = (base, q = {}) => `${base}/bills${address(q)}`;
// what the page asks the database: a form alone, the bills to pay, the invoices that wait, or the list and beside it the open bill
export function billReads(url) {
  const q = billQuery(url);
  const side = q.side ? { side: q.side } : {};
  const from = q.from ? { offset: q.from } : {};
  if (q.fresh) return [['record', 'bill_list', { view: 'FORM', ...(q.supplier ? { values: { supplier: q.supplier } } : {}) }]];
  if (q.source) return [['record', 'bill_list', { view: 'FORM', source: q.source }]];
  if (q.edit) return [['record', 'bill_list', { view: 'FORM', id: q.id }]];
  if (q.view) return [['bills', 'bill_list', { ...side, view: q.view === 'pay' ? 'TOPAY' : 'WAITS', ...from }]];
  return [['bills', 'bill_list', { ...side, ...(q.state ? { state: q.state.toUpperCase() } : {}), ...(q.customer ? { customer: q.customer } : {}), ...(q.q ? { q: q.q } : {}), ...from }], ...(q.id ? [['record', 'bill_list', { id: q.id }]] : [])];
}
export const billTitle = (q) => (q.fresh ? TITLE.fresh : q.source ? TITLE.wait : q.edit ? TITLE.change : q.view ? TITLE[q.view] : wordsOf(q.side).title);

// ------------------------------------------------------------------------------------------------------ the form
const formOf = (ctx, kind, action, body, more = '') => `<form method="post" action="/app/bills/${kind}/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
const facts = (rows, cls = '') => `<dl${cls ? ` class="${cls}"` : ''}>${rows.filter(([, v]) => v).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('')}</dl>`;
const tick = (name, on, label) => `<label class="tick"><input type="checkbox" name="${name}" value="YES"${on ? ' checked' : ''}><span>${label}</span></label>`;
const HEAD = ['supplier', 'number', 'day', 'due', 'amount', 'currency', 'tax', 'note'];
const PAPER = ['payer', 'from', 'note'];
const LINE = ['account', 'amount', 'hst', 'tag', 'note', 'from', 'to', 'class', 'in_service', 'category', 'name'];
const ONE = new Set(['account', 'class', 'in_service', 'category', 'name', 'tag', 'hst']);  // a fault of the only line of a bill by hand comes without its number
const own = (v) => (v && UUID_RE.test(v) ? v : '');  // CLARIFY and SALES are no accounts that a person chooses

// The content of the form under its names. What was typed stands as it was typed; what the database adds is the account of the supplier. The amount of a line stays empty while
// the line takes the rest: then it follows the total
function flat(ctx, r) {
  const typed = ctx.keep.line ? ctx.keep : null;
  const lines = r.lines ?? [];
  const out = { ...(r.values ?? {}) };
  if (typed) for (const k of [...HEAD, ...PAPER]) if (typed[k]) out[k] = typed[k][0] || (k === 'currency' ? out[k] : '');
  const keys = typed ? typed.line : lines.map((_, i) => `k${i + 1}`);
  out.line = keys.length ? keys : ['k1'];
  out.line.forEach((k, i) => {
    const l = lines[i] ?? {};
    for (const f of LINE) out[`${k}.${f}`] = typed ? typed[`${k}.${f}`]?.[0] ?? '' : f === 'account' ? own(l.account) : f === 'amount' && keys.length < 2 ? '' : l[f] ?? '';
    if (!out[`${k}.account`] && !r.paper) out[`${k}.account`] = own(l.account);
  });
  return out;
}
const faultsOf = (r, keys, extra = []) => [...(r.faults ?? []), ...extra].map((f) => {
  const m = String(f.field).match(/^lines_([0-9]+)_([a-z_]+)$/);
  return m && keys[m[1] - 1] ? { ...f, field: `${keys[m[1] - 1]}.${m[2]}` } : ONE.has(f.field) && keys.length === 1 ? { ...f, field: `${keys[0]}.${f.field}` } : f;
});

// one line: what it is for and its amount; an account of things that are used for years asks for the class and the first day of use
function lineHtml(ctx, t, r, k, i, many) {
  const l = r.lines?.[i] ?? {};
  const f = (x) => `${k}.${x}`;
  const out = ctx.side === 'EXPENSE';
  const cur = r.figures?.currency ?? '';
  const chosen = r.choices.accounts.find((a) => a.id === t.was(f('account')));
  const asks = out && r.kind === 'BILL' ? chosen?.asset : null;
  // the class that belongs to the account stands there until a person writes another one
  const follow = (x, now) => { const v = t.was(f(x)); return !v || v === (ctx.keep[f(`${x}_was`)]?.[0] ?? '') ? now ?? '' : v; };
  const cls = asks ? follow('class', asks.class) : '';
  const cat = asks ? follow('category', asks.category) : '';
  const asset = !asks ? '' : `<div class="wide question asset" id="asset-${k}"><b>This is used for years</b><p class="hint">It goes into the register of assets with its class and its first day of use. The CPA counts the depreciation from there.</p><div class="fields">${dateField(t, f('in_service'), 'First day of use', { check: 'NEED:use' })}`
    + `${asks.needs_class ? t.wrap(f('class'), 'Class for the tax (CCA)', `<input type="text" ${t.attrs(f('class'), { check: 'NEED:cca CLASS', mode: 'decimal' })} maxlength="6" autocomplete="off" value="${e(cls)}">${hidden(f('class_was'), asks.class ?? '')}`, { hint: 'For example 50 for computers, 8 for furniture, 10 for vehicles' }) : ''}`
    + `${t.wrap(f('category'), 'Kind', `<select ${t.attrs(f('category'))}>${Object.entries(CATEGORY).map(([v, s]) => `<option value="${v}"${v === cat ? ' selected' : ''}>${s}</option>`).join('')}</select>${hidden(f('category_was'), asks.category)}`)}${t.line(f('name'), 'Name in the register', 120, { hint: 'If left empty, the name of the supplier' })}</div></div>`;
  const spread = r.kind === 'BILL' && (!chosen || ['EXPENSE', 'INCOME'].includes(chosen.group)) ? `<details class="wide" id="spread-${k}"${['from', 'to'].some((x) => t.was(f(x)) || t.fault.has(f(x))) ? ' open' : ''}><summary>Spread over months</summary><p class="hint">${ctx.w.spread}</p><div class="fields">${dateField(t, f('from'), 'First day')}${dateField(t, f('to'), 'Last day')}</div></details>` : '';
  const first = r.paper && !many && !own(l.account) ? ctx.w.clarify : 'Choose an account';
  const amount = many ? t.line(f('amount'), 'Amount without GST/HST', 24, { check: 'PART', mode: 'decimal', place: t.was(f('amount')) ? '' : l.amount ?? '', hint: 'One line may stay empty; it takes the rest' }) : '';
  const hst = many && r.figures?.gst ? t.choose(f('hst'), 'GST/HST on this line', [['YES', 'Yes'], ['NO', 'No']], { first: 'YES' }) : '';
  const shown = l.amount ? money(cur, l.amount) : '';
  return `<fieldset class="line" id="line-${k}"${ctx.keep.fresh_line?.[0] === k ? ' data-fresh' : ''}><legend class="vh">Line</legend>${hidden('line', k)}${many ? `<div class="line-top"><b translate="no">${e(shown)}</b><span class="tools"><button class="quiet tool" name="drop" value="${k}" formaction="/app/bills/${ctx.kind}/check" formnovalidate data-live aria-label="Take the line away" title="Take the line away">${icon('no')}</button></span></div>` : ''}`
    + `<div class="fields" id="fields-${k}">${t.choose(f('account'), ctx.w.account, [['', first], ...r.choices.accounts.map((a) => [a.id, accountName(a, ctx.lang), true])], r.paper ? {} : { check: 'NEED:cost' })}${amount}${hst}${t.line(f('note'), 'What it is', 300)}${t.line(f('tag'), 'Tag', 60, { hint: 'For the company only, for example a project' })}${asset}${spread}</div></fieldset>`;
}
function linesHtml(ctx, t, r) {
  const keys = t.all('line');
  const many = keys.length > 1;
  const wrong = t.fault.get('lines');
  const left = many && r.left && worth(r.left) ? `<p class="hint" id="lines-left"><span>Not in the lines yet:</span> <b translate="no">${e(money(r.figures?.currency ?? '', r.left))}</b></p>` : '';
  const go = (name, label, ic) => `<button class="quiet" name="${name}" value="1" formaction="/app/bills/${ctx.kind}/check" formnovalidate data-live>${icon(ic)}${label}</button>`;
  return `<section class="part" id="lines"><h3>What it is for</h3>${keys.map((k, i) => lineHtml(ctx, t, r, k, i, many)).join('')}${wrong ? `<p class="msg" id="m-lines">${e(wrong)}</p>` : left}<div class="row" id="lines-more">${keys.length < 200 ? go('add', many ? 'Add a line' : 'Divide it into lines', 'edit') : ''}${!many && r.paper_lines?.length ? go('read', 'Take the lines of the paper', 'file') : ''}</div></section>`;
}
// the head of a bill whose paper follows: everything that the paper will say later
function handHtml(ctx, t, r) {
  const name = names('currency', ctx.lang);
  const list = r.choices.suppliers ?? [];
  const party = `<select ${t.attrs('supplier', { check: 'NEED:supplier' })}><option value="">Choose a supplier</option>${list.map((c) => `<option value="${e(c.id)}" translate="no"${c.id === t.was('supplier') ? ' selected' : ''}>${e(c.name)}</option>`).join('')}</select>`;
  const due = r.end && !t.was('due') ? `<span>Counted from the days to pay of the supplier</span>: <span translate="no">${e(r.end)}</span>` : '';
  const usual = list.find((c) => c.id === t.was('supplier'))?.account ?? '';
  return `<section class="part"><div class="fields">${t.wrap('supplier', 'Supplier', party, { wide: true, hint: `<a href="${ctx.base}/records?kind=suppliers&amp;new=1" target="_blank" rel="noopener">Add a supplier</a>` })}${dateField(t, 'day', ctx.w.day, { check: 'NEED:billday' })}${dateField(t, 'due', 'Due date', { hint: due })}`
    + `${t.line('amount', 'Amount with GST/HST', 24, { check: 'AMOUNT:bill', mode: 'decimal' })}${t.line('tax', 'GST/HST in it', 24, { check: 'AMOUNT', mode: 'decimal', hint: 'Leave it empty when there is none' })}${t.choose('currency', 'Currency', r.choices.currencies.map((c) => [c, `${c} ${name(c)}`, true]), { first: 'CAD' })}${t.line('number', 'Number of the bill', 120, { hint: 'If it is known already' })}${t.line('note', 'Note', 400, { wide: true })}</div>${hidden('was_supplier', t.was('supplier'))}${hidden('usual', usual)}</section>`;
}
// what the paper does not say: who paid it, and which bill a credit note lowers
function paperHtml(ctx, t, r) {
  const persons = (r.choices.persons ?? []).map((p) => [p.key, p.name, p.key !== 'OWNER']);
  const bills = r.kind === 'CREDIT' ? t.choose('from', 'It lowers', [['', ctx.w.rest], ...(r.choices.bills ?? []).map((b) => [b.id, `${b.number} · ${b.day} · ${money(b.currency, b.open)}`, true])], { wide: true }) : '';
  return `<section class="part"><div class="fields">${t.choose('payer', ctx.w.by, [['OPEN', ctx.w.open], ['CASH', 'The company, in cash'], ...persons], { first: 'OPEN', wide: true })}${bills}${t.line('note', 'Note', 400, { wide: true })}</div></section>`;
}
// the figures of the database: the paper, and what stands in the books afterwards
function besideHtml(ctx, r) {
  const f = r.figures ?? {};
  const cur = f.currency ?? '';
  const row = (label, v, cls = '', c = cur) => (v ? [[label, money(c, v), cls]] : []);
  const head = f.total ? [...(f.gst ? row('Before GST/HST', f.net) : []), ...row('GST/HST', f.gst), ...row('Total', f.total, 'total'), ...row('Value in CAD', f.cad, 'soft', 'CAD'), ...(f.rate ? [['Rate', `${f.rate} (${f.rate_date ?? ''})`, 'soft']] : [])] : [];
  const names_ = (l) => (l.account_name ? [accountName({ name: l.account_name, names: l.account_names }, ctx.lang), true] : [ctx.w.clarify, false]);
  const lines = (r.lines ?? []).filter((l) => l.money).map((l) => { const [label, data_] = names_(l); return [label, money('CAD', l.money), '', data_]; });
  const in_ = lines.length ? [...lines, ...(f.hst ? [['GST/HST to claim or owed', money('CAD', f.hst), '']] : []), ...(f.other ? [['Other tax on sales', money('CAD', f.other), '']] : []), ...(f.owner ? [['Part that is not a cost of the company', money('CAD', f.owner), '']] : [])] : [];
  const more = f.hst_waits ? '<p class="hint">The GST/HST counts in the return when the paper of the bill is there.</p>' : '';
  return `<aside class="beside"><section class="panel"><h3>What is booked</h3>${head.length ? `<dl class="sums">${sumsHtml(head)}</dl>` : '<p class="hint">The figures stand here as soon as supplier, day and amount are there.</p>'}${in_.length ? `<h4>In the books</h4><dl class="sums">${sumsHtml(in_)}</dl>` : ''}${more}</section></aside>`;
}
// a bill by hand that looks like this paper: the same purchase, or another one
function joinHtml(ctx, r) {
  if (r.why !== 'JOIN' || !r.candidates?.length) return '';
  const one = (c) => `<div class="row">${c.booking ? `<span class="state">Transaction</span>` : ''}${formOf(ctx, 'paper', 'join', `${hidden('id', c.id)}${hidden('source', r.source_id)}${press('It is this one', 'yes')}`)}<span translate="no">${e([c.ref, c.number, c.day, money(c.currency, c.total)].filter(Boolean).join(' · '))}</span></div>`;
  return `<section class="notice warn same" id="bill-join"><p>${r.candidates.some((c) => c.booking) ? 'A transaction that was entered by hand looks like this paper. Is it the same purchase? Then both become one.' : 'A bill that was entered by hand looks like this paper. Is it the same purchase? Then both become one bill.'}</p>${r.candidates.map(one).join('')}<p class="hint">If it is another purchase, mark that below and book the paper as a bill of its own.</p></section>`;
}

// While a person has not pressed yet, only what was filled in is found wrong; an empty field is asked for at the press
const softly = (list, t) => list.filter((f) => f.field === 'lines' || String(t[f.field] ?? '') !== '');

// The whole form, also as the answer to what is typed in it: the script of the page puts the new one over the old one. A part that comes and goes has an id, so that
// the parts around it are known again and the field in which the person is stays the same
function formHtml(ctx, r, { live = false } = {}) {
  const values = flat(ctx, r);
  const all = ctx.typed?.pressed && !live;
  const list = faultsOf(r, values.line, ctx.more ?? []);
  const t = formTools({ faults: all ? list : softly(list, values) }, values);
  const change = !!r.booked;
  const key = change ? hidden('id', r.id) + hidden('version_no', ctx.keep.version_no?.[0] || r.version_no) : r.paper ? '' : hidden('new_id', ctx.keep.new_id?.[0] || crypto.randomUUID());
  const shown = r.paper ? hidden('auto_line', values['k1.account'] && r.values?.auto !== 'YES' ? 'NO' : ctx.keep.auto_line?.[0] ?? (r.values?.auto === 'YES' ? `YES:${own(r.lines?.[0]?.account)}` : 'NO')) : '';
  const shut = r.may && r.own_books ? '' : ' disabled';
  // a new bill asks for a reason only when its year was reviewed or its return filed
  const reason = change || t.fault.has('reason') || ctx.keep.reason ? `<section class="part" id="why"><h3>${change ? 'Why it is changed' : 'Why it is entered now'}</h3><div class="fields">${t.wrap('reason', 'Reason', `<input type="text" ${t.attrs('reason', { check: 'NEED:why' })} maxlength="400" autocomplete="off" value="${e(ctx.keep.reason?.[0] ?? '')}">`, { wide: true })}</div></section>` : '';
  const apart = r.why === 'JOIN' || ctx.keep.apart?.[0] === 'YES' ? tick('apart', ctx.keep.apart?.[0] === 'YES', 'It is another purchase: book it as a bill of its own') : '';
  const back = r.id && change ? ctx.at({ id: r.id }) : r.paper ? ctx.at({ view: 'waits' }) : ctx.at({});
  const press_ = change ? 'Save the change' : r.paper ? ctx.w.book : 'Record the bill';
  return formOf(ctx, ctx.kind, change ? 'change' : r.paper ? 'book' : 'record', `<button class="vh" tabindex="-1" aria-hidden="true"${shut}>Save</button>${key}${r.paper ? hidden('source', r.source_id) : ''}${hidden('side', ctx.side)}${shown}`
    + `<div class="settle" id="settle"><div class="write" id="settle-write">${OFFLINE}${r.paper ? paperHtml(ctx, t, r) : handHtml(ctx, t, r)}${linesHtml(ctx, t, r)}${apart}${reason}</div>${besideHtml(ctx, r)}</div>`
    + `<div class="save"><button${shut}>${icon('save')}${press_}</button><button class="quiet" data-count formaction="/app/bills/${ctx.kind}/check" formnovalidate>${icon('refresh')}Count anew</button>${link(back, 'Close', 'no')}</div>`,
  ' data-form data-settle autocomplete="off" novalidate');
}
const booksHtml = (ctx) => `<p class="notice"><span>The books of this company are kept in another program. Bills are booked there.</span> <a href="${ctx.base}/invoices?side=${ctx.side}">Invoices from files</a></p>`;
const paperLinks = (ctx, r) => [original(r.originals, r.source_id), r.doc?.record_id ?? r.record?.record_id ? `<a href="${ctx.base}/confirm/${e(r.doc?.record_id ?? r.record.record_id)}">Look at the invoice</a>` : ''].filter(Boolean).join(' ');
function editHtml(ctx, r) {
  const what = r.kind === 'CREDIT' ? 'Credit note' : ctx.w.one;
  const title = r.booked ? `<span>${TITLE.change}</span> <span translate="no">${e(r.number ?? r.ref ?? '')}</span>` : r.paper ? `<span>${what}</span> <span translate="no">${e(r.number ?? '')}</span>` : TITLE.fresh;
  const head = r.paper ? facts([[ctx.w.who, r.customer_id ? partyLink(ctx, r) : data(r.customer ?? '')], [ctx.w.day, e(r.date ?? '')], ['Due date', e(r.end ?? '')], ['Invoice or receipt', paperLinks(ctx, r)]], 'facts-of') : r.booked ? '' : '<p class="lead">For a purchase whose paper follows later. It is owed from its day on and stands in the list of missing papers. When the paper arrives, both become one bill.</p>';
  if (r.state === 'OUT') return `<section class="record"><h2>${title}</h2>${head}<p class="notice warn">${OUT[r.why] ?? OUT.NOTHING}</p><p class="row">${link(ctx.at({}), 'Back to the list', 'back')}</p></section>`;
  const why = r.paper && !r.booked && ['RATE', 'YEAR', 'ASSET'].includes(r.why) ? `<p class="notice warn"><span>${WHY[r.why]}</span>${r.why === 'RATE' ? ` <a href="${ctx.base}/rates">Open the exchange rates</a>` : ''}</p>` : '';
  // the purchase stands under Transactions already: the paper takes it over, so that it counts once
  const takes = r.takes ? `<p class="notice" id="bill-takes"><span>This purchase was entered by hand. With the paper it becomes one bill:</span> <a href="${ctx.base}/transactions?id=${e(r.takes.id)}" translate="no">${e([r.takes.ref, r.takes.number, r.takes.day, money(r.takes.currency, r.takes.total)].filter(Boolean).join(' · '))}</a></p>` : '';
  const none = !r.paper && !r.choices.suppliers?.length ? `<p class="notice"><span>The first step is a supplier.</span> ${link(`${ctx.base}/records?kind=suppliers&new=1`, 'Add a supplier', 'edit')}</p>` : '';
  return `<section class="record"><h2>${title}</h2>${r.own_books ? '' : booksHtml(ctx)}${head}${why}${none}${takes}${joinHtml(ctx, r)}${formHtml(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ the lists
const partyLink = (ctx, x) => `<a href="${e(`${ctx.base}/records?kind=${ctx.side === 'EXPENSE' ? 'suppliers' : 'customers'}&id=${x.customer_id}`)}" translate="no">${e(x.customer ?? '')}</a>`;
export const billChip = (x) => (x.state === 'VOID' ? '<span class="state rejected">Taken out</span>' : chip({ ...x, kind: x.kind === 'CREDIT' ? 'CREDIT_NOTE' : 'INVOICE' })) + (x.missing ? ' <span class="state waiting">Paper missing</span>' : '');
const rowOf = (ctx, x) => `<li><a href="${e(ctx.at({ ...ctx.q, edit: false, id: x.id }))}"${ctx.q.id === x.id ? ' aria-current="true"' : ''}><b translate="no">${e(x.customer ?? '')}</b><span class="sum" translate="no">${x.kind === 'CREDIT' ? '-' : ''}${e(money(x.currency, x.total))}</span>`
  + `<small class="what"><span class="no" translate="no">${e(x.number ?? x.ref)}</span><span class="day">${e(x.date)}</span><span class="end">${x.end ? `<span class="lab">Due</span> ${e(x.end)}` : ''}</span></small><span class="how">${billChip(x)}</span></a></li>`;
const pagesOf = (ctx, r) => {
  const total = Number(r.count);
  const from = ctx.q.from ?? 0;
  return total > SHOWN || from ? `<p class="row"><span>${from + 1} to ${from + r.rows.length} of ${total}</span>${from ? link(ctx.at({ ...ctx.q, id: '', from: Math.max(from - SHOWN, 0) }), 'Rows before', 'back') : ''}${from + r.rows.length < total ? link(ctx.at({ ...ctx.q, id: '', from: from + SHOWN }), 'Next rows', 'link') : ''}</p>` : '';
};
const tally = (rows) => `<dl class="tally money">${rows.map(([k, y, own_]) => `<dt${own_ ? ' translate="no"' : ''}>${e(k)}</dt><dd translate="no"><b>${e(y)}</b> CAD</dd>`).join('')}</dl>`;
const enter = (ctx, r) => (ctx.side === 'INCOME' ? '' : r.may && r.own_books ? link(ctx.at({ fresh: true, supplier: r.customer?.id }), TITLE.fresh, 'edit', false) : `<button disabled>${icon('edit')}${TITLE.fresh}</button>`);
function listHtml(ctx, r) {
  const { q } = ctx;
  const s = r.sums ?? {};
  const wait = Number(s.waits ?? 0);
  const many = (k) => Number(r.states?.[k.toUpperCase()] ?? 0);
  const tabs = TABS.filter(([k]) => !k || many(k) || q.state === k).map(([k, t]) => `<a href="${e(ctx.at({ state: k, customer: q.customer }))}"${(q.state ?? '') === k ? ' aria-current="true"' : ''}>${t}${k ? ` <small>${many(k)}</small>` : ''}</a>`).join('');
  const sums = Number(r.all) && !q.id ? tally([['Overdue', s.overdue], ['Due within 7 days', s.soon], ['Open', s.open]]) : '';
  const waits = wait ? `<p class="notice"><span>${wait === 1 ? ctx.w.wait : ctx.w.waits(wait)}</span> <a href="${e(ctx.at({ view: 'waits' }))}">Look at them</a></p>` : '';
  const only = r.customer ? `<p class="notice"><span>${ctx.w.only}</span> ${data(r.customer.name)} <a href="${e(ctx.at({}))}">${ctx.w.all}</a></p>` : '';
  const search = Number(r.all) > 7 || q.q ? `<form method="get" action="${ctx.base}/bills" role="search" class="look-for">${ctx.side === 'INCOME' ? hidden('side', 'INCOME') : ''}${q.state ? hidden('state', q.state) : ''}${q.customer ? hidden('customer', q.customer) : ''}<input type="search" name="q" aria-label="Search this list" placeholder="${ctx.w.find}" maxlength="120" value="${e(q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></form>` : '';
  const none = q.q ? '<p>Nothing in this list fits your words.</p>' : q.state || q.customer ? '<p>Nothing is in this state.</p>' : `<p class="lead">${ctx.w.first}</p>`;
  const head = ['Number', ctx.w.who, 'Date', 'Due date', 'State', 'Total'];
  const step = enter(ctx, r);
  return `<section class="list" id="list">${step ? `<div class="row">${step}</div>` : ''}${r.own_books ? '' : booksHtml(ctx)}${waits}${sums}${only}${search}${Number(r.all) ? `<p class="parts small">${tabs}</p>` : ''}`
    + `${r.rows.length ? `<div class="papers${q.id ? '' : ' wide'}"><p class="heads" aria-hidden="true">${head.map((h) => `<span>${h}</span>`).join('')}</p><ul class="records">${r.rows.map((x) => rowOf(ctx, x)).join('')}</ul></div>` : none}${pagesOf(ctx, r)}</section>`;
}
const weekOf = (w) => (w.late ? '<span>Overdue</span>' : `<span>Week from ${e(w.from)} to ${e(w.to)}</span>`);
const daysIn = (w) => `<span>${w.late ? 'Overdue' : `${e(w.from)} to ${e(w.to)}`}</span>`;  // below a heading that says by week
// what is due next: every open bill by its due day, week by week, and beside it what the company has. It shows; it pays nothing
function payHtml(ctx, r) {
  const at = (x) => (r.weeks ?? []).find((w) => (w.late ? !x.week : w.from === x.week)) ?? {};
  const groups = Map.groupBy(r.rows, (x) => x.week ?? '');
  const row = (x) => `<li class="wait-line"><div class="line-top"><b translate="no">${e(x.customer ?? '')}</b><span class="sum" translate="no">${e(money(x.currency, x.open))}</span></div><p class="hint"><a href="${e(ctx.at({ id: x.id }))}" translate="no">${e(x.number ?? x.ref)}</a> <span>Due ${e(x.by_day)}</span> ${billChip(x)}</p>`
    + `<div class="row">${r.may ? link(settleLink(ctx.base, { side: 'EXPENSE', fresh: 'payment', invoice: x.id }), 'It is paid', 'yes') : `<button class="quiet" disabled>${icon('yes')}It is paid</button>`}</div></li>`;
  const list = [...groups.values()].map((rows) => { const w = at(rows[0]); return `<section class="week"><h3>${weekOf(w)} <small translate="no">CAD ${e(w.sum ?? '')}</small></h3><ul class="wait-lines">${rows.map(row).join('')}</ul></section>`; }).join('');
  const weeks = (r.weeks ?? []).length ? `<section class="panel"><h3>By week</h3><dl class="sums">${r.weeks.map((w) => `<dt>${daysIn(w)}</dt><dd translate="no">${e(w.sum)}</dd>`).join('')}<dt class="total">Total</dt><dd class="total" translate="no">CAD ${e(r.sum)}</dd></dl></section>` : '';
  const has = (r.balances ?? []).length ? `<section class="panel"><h3>What the company has today</h3><dl class="sums">${sumsHtml(r.balances.map((b) => [accountName(b, ctx.lang), money('CAD', b.balance), '', true]))}</dl><p class="hint">These are the balances in the books. A card shows what is owed on it with a minus sign.</p>${Number(r.recorded?.count) ? `<p class="hint"><span>Payments that no bank statement has shown yet:</span> <b translate="no">CAD ${e(r.recorded.sum)}</b></p>` : ''}</section>` : '';
  return `<section class="list" id="list">${r.own_books ? '' : booksHtml(ctx)}<p>This page shows what is due. The company pays in its own bank; then press "It is paid" to record the payment.</p>${r.rows.length ? `<div class="settle"><div>${list}${pagesOf(ctx, r)}</div><aside class="beside">${weeks}${has}</aside></div>` : `<p class="lead">No bill is open.</p>${has ? `<div class="settle"><div></div><aside class="beside">${has}</aside></div>` : ''}`}</section>`;
}
function waitsHtml(ctx, r) {
  const ready = Number(r.ready ?? 0);
  const row = (x) => `<li class="wait-line"><div class="line-top"><b translate="no">${e(x.customer ?? '')}</b><span class="sum" translate="no">${x.kind === 'CREDIT' ? '-' : ''}${e(money(x.currency, x.total ?? ''))}</span></div><p class="hint">${x.kind === 'CREDIT' ? '<span>Credit note</span> ' : ''}<span translate="no">${e(x.number ?? '')}</span> <span>${e(x.date ?? '')}</span> ${original(r.originals, x.source_id)}</p>`
    + `<p>${x.state === 'READY' ? WHY.READY : WHY[x.why] ?? WHY.FIELDS}</p><div class="row">${link(ctx.at({ source: x.source_id }), 'Open it', 'link')}${x.why === 'RATE' ? link(`${ctx.base}/rates`, 'Exchange rates', 'link') : ''}</div></li>`;
  const all = ready ? formOf(ctx, 'all', 'book', `${hidden('side', ctx.side)}<button${r.may && r.own_books ? '' : ' disabled'}>${icon('yes')}Book what is ready</button>`) : '';
  return `<section class="list" id="list"><p class="back">${link(ctx.at({}), 'Back to the list', 'back')}</p><h2>${TITLE.waits}</h2><p>These invoices are accepted. Each one is booked as soon as what is missing is there.</p>${all}${r.rows.length ? `<ul class="wait-lines">${r.rows.map(row).join('')}</ul>` : '<p class="lead">No invoice waits.</p>'}${pagesOf(ctx, r)}</section>`;
}

// ------------------------------------------------------------------------------------------------------ one bill
// a small form of its own: what was typed in it comes back after a refusal
function actHtml(ctx, r, action, title, says, ic) {
  const mine = ctx.typed?.form === action ? ctx.typed : null;
  const t = formTools(mine, {}, `${action}-`);
  return `<details class="part"${mine ? ' open' : ''}><summary><h3>${title}</h3></summary><p>${says}</p>${formOf(ctx, action === 'void' ? 'hand' : 'paper', action, `${OFFLINE}${hidden('id', r.record.id)}${hidden('version_no', r.record.version_no)}${hidden('side', ctx.side)}<div class="fields">${t.line('reason', 'Reason', 400, { check: 'NEED:why', wide: true })}</div><div class="row">${press(title, ic, r.may ? '' : ' disabled')}</div>`, ' data-form novalidate')}</details>`;
}
// what was paid or credited of it, with the next steps
function paidHtml(ctx, r) {
  const x = r.record;
  if (x.state === 'VOID' || x.payer) return '';
  const s = r.settled ?? {};
  const at = (q) => settleLink(ctx.base, { side: ctx.side, ...q });
  const cur = s.currency ?? x.currency;
  const open = worth(x.open) > 0;
  const off = x.state === 'WRITTEN_OFF';
  const out = ctx.side === 'EXPENSE';
  const rows = (s.rows ?? []).map((p) => `<li><a href="${e(at({ id: p.id }))}"><b><span>${paidName(p.kind, p.side)}</span> <span translate="no">${e(no4(p.no))}</span></b><span class="sum" translate="no">${e(money(cur, p.share ?? p.credit ?? p.amount))}</span><small><span>${e(p.day)}</span></small></a></li>`)
    .concat((r.credits ?? []).map((c) => `<li><a href="${e(ctx.at({ id: c.id }))}"><b><span>Credit note</span> <span translate="no">${e(c.number ?? c.ref)}</span></b><span class="sum" translate="no">${e(money(c.currency, c.used))}</span><small><span>${e(c.date)}</span></small></a></li>`));
  const go = (q, label, ic, may = r.may) => (may ? link(at(q), label, ic) : `<button class="quiet" disabled>${icon(ic)}${label}</button>`);
  const credit = s.credit ? `<p class="notice"><span>${out ? 'Credit at this supplier:' : 'Credit of this customer:'}</span> <b translate="no">${e(money(cur, s.credit))}</b></p>` : '';
  const steps = x.kind === 'CREDIT' ? (s.credit ? go({ fresh: 'credit', customer: x.customer_id }, 'Use the credit', 'yes', r.may || !out) + go({ fresh: 'refund', note: x.id }, 'Record a refund', 'edit') : '')
    : off ? go({ fresh: 'payment', invoice: x.id }, 'Paid after all', 'yes', true)
      : open ? go({ fresh: 'payment', invoice: x.id }, out ? 'It is paid' : 'Record a payment', 'yes', r.may || !out) + (s.credit ? go({ fresh: 'credit', invoice: x.id }, 'Use the credit', 'yes', r.may || !out) : '') + (out ? '' : go({ fresh: 'writeoff', invoice: x.id }, 'Write off', 'no')) : '';
  return rows.length || credit || steps ? `<section class="related" id="payments"><h3>${x.kind === 'CREDIT' ? 'Refunds' : 'Payments'}</h3>${rows.length ? `<ul class="records">${rows.join('')}</ul>` : ''}${credit}${steps ? `<div class="row">${steps}</div>` : ''}</section>` : '';
}
const payerText = (p) => (p.what === 'CASH' ? 'The company, in cash' : p.person === 'OWNER' ? 'The owner' : data(p.name ?? ''));
function shownHtml(ctx, r) {
  const x = r.record;
  const live = x.state !== 'VOID';
  const cad = x.cad ? data(`${x.cad}${x.rate ? ` (${x.rate}, ${x.rate_date ?? ''})` : ''}`) : '';
  const rows = facts([[ctx.w.who, partyLink(ctx, x)], ['Number', x.number ? data(x.number) : ''], [ctx.w.day, e(x.date)], ['Due date', e(x.end ?? '')], ['Total', data(money(x.currency, x.total))], ['GST/HST', x.gst ? data(money(x.currency, x.gst)) : ''], ['Value in CAD', cad], ['GST/HST to claim or owed', x.hst && !x.hst_waits ? data(`CAD ${x.hst}`) : ''],
    ['Part that is not a cost of the company', x.owner ? data(`CAD ${x.owner}`) : ''], [x.kind === 'BILL' ? 'Open amount' : '', x.open ? data(money(x.currency, x.open)) : ''], ['Lowers', r.of ? `<a href="${e(ctx.at({ id: r.of.id }))}" translate="no">${e(r.of.number)}</a>` : ''], [ctx.w.by, x.payer ? payerText(x.payer) : ''], ['Invoice or receipt', x.source_id ? paperLinks(ctx, { ...r, source_id: x.source_id }) : ''], ['Note', x.note ? data(x.note) : '']], 'facts-of');
  const missing = x.missing ? `<div class="notice warn" id="missing"><p>The paper of this bill is missing. Put it into the Inbox when it is there; then both become one bill.${x.hst_waits ? ' Its GST/HST counts from then on.' : ''}</p>${(r.candidates ?? []).length ? `<p>Is one of these its paper?</p>${r.candidates.map((c) => `<div class="row">${formOf(ctx, 'hand', 'join', `${hidden('id', x.id)}${hidden('version_no', x.version_no)}${hidden('source', c.source_id)}${press('It is this one', 'yes', r.may ? '' : ' disabled')}`)}<span translate="no">${e([c.customer, c.number, c.date, money(c.currency, c.total)].filter(Boolean).join(' · '))}</span> ${original(r.originals, c.source_id)}</div>`).join('')}` : ''}</div>` : '';
  // a paper that was open on the first day of the own books: nothing of it is changed here, it is only paid
  const opening = x.opening ? `<p class="notice"><span>It comes from the opening balances of ${e(x.opening)}, with the amount that was open then.</span> <a href="${ctx.base}/change">Change to own books</a></p>` : '';
  const both = (x.lines ?? []).some((l) => x.currency !== 'CAD' || l.money !== l.amount);  // the same figure stands once
  const table = `<table class="bill-lines"><tr><th>${ctx.w.account}</th><th>What it is</th><th class="num">Without GST/HST</th>${both ? '<th class="num">In the books, CAD</th>' : ''}</tr>${(x.lines ?? []).map((l) => `<tr><td>${l.account_name ? data(accountName({ name: l.account_name, names: l.account_names }, ctx.lang)) : ctx.w.clarify}</td><td>${[l.note ? data(l.note) : '', l.tag ? data(l.tag) : '', l.from ? `<span>${e(l.from)} to ${e(l.to)}</span>` : ''].filter(Boolean).join(' · ')}</td><td class="num" translate="no">${e(money(x.currency, l.amount ?? ''))}</td>${both ? `<td class="num" translate="no">${e(l.money ?? '')}</td>` : ''}</tr>`).join('')}</table>`;
  const items = (r.items ?? []).map((i) => `<li><a href="${ctx.base}/registers">${data(i.name ?? '')}</a> ${i.kind === 'ASSET' ? `<span>Register of assets</span>${i.class ? ` <span>Class ${e(i.class)}</span>` : ''} <span>In use from ${e(i.in_service ?? '')}</span>` : `<span>Spread over months</span> <span>${e(i.from ?? '')} to ${e(i.to ?? '')}</span>`}</li>`).join('');
  const entry = r.entry ? `<details class="part"><summary>Entry in the books <span translate="no">${e(r.entry.no)}</span></summary><table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${r.entry.lines.map((l) => `<tr><td translate="no">${e(accountName({ name: l.account, names: l.names }, ctx.lang))}</td><td class="num" translate="no">${e(l.debit ?? '')}</td><td class="num" translate="no">${e(l.credit ?? '')}</td></tr>`).join('')}</table></details>` : '';
  const buttons = !live || x.opening ? '' : r.may ? link(ctx.at({ id: x.id, edit: true }), 'Change', 'edit') : `<button class="quiet" disabled>${icon('edit')}Change</button>`;
  const acts = !live || x.opening ? '' : (x.missing ? actHtml(ctx, r, 'void', 'Take out', 'It no longer counts. The history keeps it.', 'no') : '') + (x.joined ? actHtml(ctx, r, 'apart', 'Part it from its paper', 'The paper becomes a bill of its own, and the bill that was entered by hand waits for its paper again.', 'reset') : '');
  const log = (r.history ?? []).map((y, i, all) => `<li><b>${y.state === 'VOID' ? 'Taken out' : i === all.length - 1 ? 'Booked' : 'Changed'}</b> <small>${e(when(y.at))} ${data(y.by ?? '')}</small> <span translate="no">${e([y.day, y.number, money(y.currency, y.total)].filter(Boolean).join(' · '))}</span>${y.reason ? ` ${reasonText(y.reason)}` : ''}</li>`).join('');
  return `<section class="record" id="record"><p class="back">${link(ctx.at({ ...ctx.q, id: '' }), 'Back to the list', 'back')}</p><h2><span>${x.kind === 'CREDIT' ? 'Credit note' : ctx.w.one}</span> <span translate="no">${e(x.number ?? x.ref)}</span> ${billChip({ ...x, missing: false })}</h2>${missing}${opening}${rows}${buttons ? `<div class="row acts">${buttons}</div>` : ''}${paidHtml(ctx, r)}${x.opening ? '' : `<section class="part"><h3>What it is for</h3>${table}${items ? `<ul class="plain">${items}</ul>` : ''}</section>`}${acts}${entry}<details class="part"><summary>What happened</summary><ul class="log">${log}</ul></details></section>`;
}

// On the page of the invoices from files: what is due next to the suppliers, or the way to the invoices of customers that stand in the books. r: the bills to pay, or the list
export function billStrip(r, cid, side) {
  if (!r?.ok || !r.own_books) return '';
  const base = `/app/c/${e(cid)}`;
  if (side === 'INCOME') return Number(r.all) || Number(r.sums?.waits) ? `<p class="notice"><span>${Number(r.sums?.waits) === 1 ? WORDS.INCOME.wait : Number(r.sums?.waits) ? WORDS.INCOME.waits(r.sums.waits) : 'The accepted invoices from files stand in the books.'}</span> <a href="${e(billLink(base, { side, ...(Number(r.sums?.waits) ? { view: 'waits' } : {}) }))}">Look at them</a></p>` : '';
  if (!Number(r.count)) return '';
  const next = (r.weeks ?? []).slice(0, 2).map((w) => `<dt>${weekOf(w)}</dt><dd translate="no"><b>${e(w.sum)}</b> CAD</dd>`).join('');
  return `<section class="panel" id="due"><h2>What is due next</h2><dl class="tally money">${next}<dt>Open</dt><dd translate="no"><b>${e(r.sum)}</b> CAD</dd></dl><p class="row">${link(billLink(base, { view: 'pay' }), TITLE.pay, 'calendar')}</p></section>`;
}

// got: the answers of billReads; typed: { form, values, faults } of a small form, or { answer, keep, more, pressed } of the form of a bill
export function billHtml({ bills, record }, csrf, cid, q, { lang = 'en', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const shown = typed?.answer ?? record;
  const side = shown?.side ?? q.side ?? 'EXPENSE';
  const ctx = { csrf, cid, q, lang, typed, base, keep: typed?.keep ?? {}, more: typed?.more, side, w: wordsOf(side), kind: shown?.paper ? 'paper' : 'hand', at: (x) => billLink(base, { side, ...x }) };
  const parts = partsHtml(cid, side, side === 'INCOME' ? 'invoices' : q.view === 'pay' ? 'pay' : 'bills');
  const scripts = '<script type="module" src="/app/assets/form.js"></script>';
  const no = (x) => ({ status: 409, body: `${parts}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(billRefusal(x))}.</span></p><p class="row">${link(ctx.at({}), 'Back to the list', 'back')}</p>` });
  if (q.fresh || q.edit || q.source) return shown?.ok ? { status: 200, body: `${parts}${editHtml(ctx, shown)}${scripts}` } : no(shown);
  if (!bills?.ok) return no(bills);
  if (q.view) return { status: 200, body: `${parts}${q.view === 'pay' ? payHtml(ctx, bills) : waitsHtml(ctx, bills)}` };
  if (q.id && !record?.ok) return no(record);
  return { status: 200, body: `${parts}${record ? `<div class="split">${listHtml(ctx, bills)}${shownHtml(ctx, record)}</div>${scripts}` : listHtml(ctx, bills)}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const idOf = (form, k) => (UUID_RE.test(get(form, k)) ? get(form, k).toLowerCase() : '');
const first = (typed, k) => String(typed[k]?.[0] ?? '').trim();
// What stands in the form, as the database takes it. An empty field goes as null, so that a stored value is cleared.
// count: another supplier was chosen, so its usual account and its currency are proposed anew
function valuesOf(typed, paper, count) {
  const moved = count && !paper && typed.was_supplier && first(typed, 'supplier') !== first(typed, 'was_supplier');
  if (moved) { const k = typed.line?.[0]; if (typed.line?.length === 1 && first(typed, `${k}.account`) === first(typed, 'usual')) typed[`${k}.account`] = ['']; delete typed.currency; }
  const v = Object.fromEntries((paper ? PAPER : HEAD).filter((k) => typed[k]).map((k) => [k, first(typed, k) || null]));
  const lines = (typed.line ?? ['k1']).slice(0, 201).map((k) => Object.fromEntries(LINE.filter((f) => typed[`${k}.${f}`]).map((f) => [f, first(typed, `${k}.${f}`)])));
  const one = lines.length === 1 ? lines[0] : null;
  // one line that nobody has changed follows the account of the review. A bill by hand gets the usual account of its supplier while none is chosen
  const auto = one && !one.from && !one.to && (paper ? first(typed, 'auto_line') === `YES:${one.account ?? ''}` : count && !one.account);
  return { ...v, ...(auto && !paper ? {} : { lines }), ...(auto && paper ? { auto: 'YES' } : {}) };
}
const askFor = (form, typed, paper, count = true) => ({ view: 'FORM', ...(idOf(form, 'id') ? { id: idOf(form, 'id') } : paper ? { source: idOf(form, 'source') } : {}), values: valuesOf(typed, paper, count) });
// a line more, a line less, or the lines that stand on the paper
async function step(kind, form, typed, cid, call) {
  const keys = typed.line ?? ['k1'];
  const next = Math.max(0, ...keys.map((x) => Number(String(x).replace(/^k/, '')) || 0)) + 1;
  if (get(form, 'add') && keys.length < 200) { typed.line = [...keys, `k${next}`]; typed.fresh_line = [`k${next}`]; }
  if (get(form, 'drop') && keys.length > 1) {
    typed.line = keys.filter((k) => k !== get(form, 'drop'));
    if (typed.line.length === 1) typed[`${typed.line[0]}.amount`] = [''];  // the only line takes the whole amount
  }
  if (get(form, 'read') && kind === 'paper') {
    const r = await call('bill_list', { company_id: cid, ...askFor(form, typed, true) });
    if (r.ok && r.paper_lines?.length) {
      const account = first(typed, `${keys[0]}.account`);
      typed.line = r.paper_lines.map((_, i) => `k${next + i}`);
      r.paper_lines.forEach((l, i) => { Object.assign(typed, { [`k${next + i}.account`]: [account], [`k${next + i}.amount`]: [l.amount ?? ''], [`k${next + i}.note`]: [l.note ?? ''] }); });
    }
  }
  for (const k of ['add', 'drop', 'read', 'live']) delete typed[k];
  return typed;
}
const steps = (kind) => (Object.hasOwn(BILL_STEPS, kind) ? BILL_STEPS[kind] : []);

// The answer to what is typed: the same form with its figures and what is wrong. Nothing is stored
export async function billLive(kind, form, cid, csrf, { call, lang = 'en' }) {
  if (!steps(kind).includes('check')) return null;
  const typed = await step(kind, form, opened(form), cid, call);
  const r = await call('bill_list', { company_id: cid, ...askFor(form, typed, kind === 'paper') });
  if (!r.ok || r.state === 'OUT') return { ok: false, html: '' };  // the form stays as it is; the press gives the reason
  const base = `/app/c/${e(cid)}`;
  return { ok: true, html: formHtml({ csrf, cid, q: {}, lang, base, keep: { ...typed, line: typed.line ?? ['k1'] }, side: r.side, w: wordsOf(r.side), kind, at: (x) => billLink(base, { side: r.side, ...x }) }, r, { live: true }) };
}

// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function billPost(kind, action, form, cid, { call }) {
  if (!steps(kind).includes(action)) return null;
  const side = get(form, 'side') === 'INCOME' ? 'INCOME' : 'EXPENSE';
  const to = (q) => address({ side, ...q });
  const id = idOf(form, 'id');
  const source = idOf(form, 'source');
  const paper = kind === 'paper';
  const act = (p) => call('bill_do', { company_id: cid, ...p });
  const version = /^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {};
  if (kind === 'all') {
    const r = await act({ action: 'BOOK' });
    return { ok: r.ok, text: !r.ok ? `Nothing was booked: ${billRefusal(r)}.` : Number(r.count) ? booked(r.count) : DONE.none, view: to({ view: 'waits' }) };
  }
  const again = id ? to({ id, edit: true }) : paper ? to({ source }) : to({ fresh: true });
  if (action === 'check') {
    const typed = await step(kind, form, opened(form), cid, call);
    const answer = await call('bill_list', { company_id: cid, ...askFor(form, typed, paper) });
    if (!answer.ok) return { ok: false, text: `Nothing was done: ${billRefusal(answer)}.`, view: to({}) };
    const more = ['add', 'drop', 'read'].some((k) => get(form, k));
    const bad = !more && answer.faults?.length;
    return { ok: !bad, text: more ? '' : bad ? 'Some fields need a correction; the reason stands beside each.' : 'The figures are counted anew. Nothing is saved yet.', view: again, typed: { answer, keep: typed, pressed: !more } };
  }
  if (['record', 'change', 'book'].includes(action)) {
    const typed = kept(form);
    const values = valuesOf(typed, paper, false);
    const r = await act(action === 'change' ? { action: 'CHANGE', id, ...version, values, reason: get(form, 'reason') } : action === 'book' ? { action: 'BOOK', source, values, ...(get(form, 'apart') === 'YES' ? { apart: true } : {}) } : { action: 'RECORD', ...(idOf(form, 'new_id') ? { new_id: idOf(form, 'new_id') } : {}), values, ...(get(form, 'reason') ? { reason: get(form, 'reason') } : {}) });
    if (r.ok && r.outcome !== 'WAIT') {
      const same = r.outcome === 'UNCHANGED';
      const text = same ? (action === 'change' ? 'Nothing was changed.' : 'This was done already.') : `${DONE[action]}${r.joined ? ` ${JOINED}` : ''}`;
      return { ok: true, text, view: to(r.record ? { id: r.record.id, side: r.record.side } : {}) };
    }
    const text = r.ok ? `It is not booked yet. ${WHY[r.why] ?? WHY.FIELDS}` : `Nothing was saved: ${billRefusal(r)}.`;
    if (r.code === 'E-NOT-FOUND') return { ok: false, text, view: to({}) };
    const now = await call('bill_list', { company_id: cid, ...askFor(form, typed, paper, false) });
    if (!now.ok) return { ok: false, text, view: to({}) };
    return { ok: false, text, view: again, typed: { answer: now, keep: opened(form, r), more: (r.faults ?? []).filter((x) => x.field === 'reason'), pressed: true } };
  }
  const r = await act({ action: action.toUpperCase(), id, ...version, ...(action === 'join' ? { source } : { reason: get(form, 'reason') }) });
  if (r.ok && r.outcome !== 'WAIT') return { ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing was changed.' : DONE[action], view: to({ id: r.record?.id ?? id, side: r.record?.side ?? side }) };
  const text = r.ok ? `It is not booked yet. ${WHY[r.why] ?? WHY.FIELDS}` : `Nothing was done: ${billRefusal(r)}.`;
  return { ok: false, text, view: r.code === 'E-NOT-FOUND' ? to({}) : action === 'join' && paper ? to({ source }) : to({ id }), typed: action === 'join' ? null : { form: action, values: kept(form), faults: r.faults ?? [] } };
}
