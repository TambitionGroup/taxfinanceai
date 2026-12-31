// Quotes, invoices with their credit notes, and recurring invoices of the company (TFAI-DEC-NEXT-007; R-253 to R-257; F-479 to F-493, F-518). One form for all
// three, with the finished paper beside it: the same writer that makes the PDF draws it (store_write.js), so what the person sees is what the customer gets.
// Every figure, rule and check is the database's; the page asks for them again while a person types (salePreview) and never counts itself.
import { UUID_RE, escapeHtml as e, fileUrl } from './util.js';
import { icon, poll, unknown, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { SALE_STEPS } from './role_view.js';
import { mailLinks } from './letter_view.js';
import { BLOCKED } from './cpa_view.js';
import { salePage } from './store_write.js';
import { textIn } from './lang.js';
import { accountName, formTools, kept, link, names, partsHtml, section, taxHint, taxText } from './trade_view.js';

const KINDS = { invoices: 'INVOICE', quotes: 'QUOTE', plans: 'PLAN' };
const PAGE = { INVOICE: 'invoices', CREDIT_NOTE: 'invoices', QUOTE: 'quotes', PLAN: 'plans' };
const TITLE = { invoices: 'Invoices', quotes: 'Quotes', plans: 'Recurring invoices' };
const NEW = { invoices: 'New invoice', quotes: 'New quote', plans: 'New recurring invoice' };
const NAME = { INVOICE: 'Invoice', QUOTE: 'Quote', CREDIT_NOTE: 'Credit note', PLAN: 'Recurring invoice' };
const EMPTY = {
  invoices: 'No invoice was made here yet. An invoice needs a customer and one line. It gets its number and its PDF when you issue it.', quotes: 'No quote was made here yet. A quote needs a customer and one line. When the customer accepts it, one press makes the invoice.',
  plans: 'No recurring invoice is set up yet. It prepares the same invoice every month or in another rhythm; you look at each one and issue it.',
};
// the word of a state and its colour
const STATE = {
  DRAFT: ['Draft', 'waiting'], ISSUED: ['Issued', ''], OVERDUE: ['Overdue', 'rejected'], PARTLY_PAID: ['Paid in part', 'waiting'], PAID: ['Paid', 'accepted'], CREDITED: ['Credited', ''], WRITTEN_OFF: ['Written off', ''],
  OPEN: ['Open', 'waiting'], ACCEPTED: ['Accepted', 'accepted'], DECLINED: ['Declined', 'rejected'], EXPIRED: ['Expired', 'rejected'], CONVERTED: ['Made into an invoice', 'accepted'], ACTIVE: ['Active', 'accepted'], PAUSED: ['Paused', 'waiting'], ENDED: ['Ended', ''],
};
const TABS = {
  invoices: [['', 'All'], ['draft', 'Draft'], ['unpaid', 'Not paid'], ['overdue', 'Overdue'], ['remind', 'Reminder due'], ['credited', 'Credited'], ['credit_note', 'Credit notes']],
  quotes: [['', 'All'], ['draft', 'Draft'], ['open', 'Open'], ['accepted', 'Accepted'], ['declined', 'Declined'], ['expired', 'Expired'], ['converted', 'Made into an invoice']],
  plans: [['', 'All'], ['draft', 'Draft'], ['active', 'Active'], ['paused', 'Paused'], ['ended', 'Ended']],
};
// the first step out of the draft: heading, what follows from it, button, action
const START = {
  invoices: ['Issue the invoice', 'It gets its number and its PDF and is booked, in one step. After that it is not changed any more; a mistake is corrected with a credit note.', 'Issue', 'issue'],
  quotes: ['Open the quote', 'It gets its number and its PDF. You can still change it later: the paper then carries the same number and a new version is kept.', 'Open', 'open'],
  plans: ['Start the recurring invoice', 'On each of its days a draft is prepared. You look at it and issue it; nothing is issued by itself.', 'Start', 'start'],
};
const EVENT = { OPENED: 'Opened', REVISED: 'Changed', ISSUED: 'Issued', SENT: 'Marked as sent', ACCEPTED: 'Accepted by the customer', DECLINED: 'Declined by the customer', STARTED: 'Started', PAUSED: 'Paused', RESUMED: 'Resumed', ENDED: 'Ended', REMINDED: 'Reminder written' };
const ORIGIN = { AI: 'Prepared by the AI assistant. Look at every line before you go on.', PLAN: 'Prepared by a recurring invoice.' };
const SPAN = { DAY: ['Every day', 'Every {n} days', 'Days'], WEEK: ['Every week', 'Every {n} weeks', 'Weeks'], MONTH: ['Every month', 'Every {n} months', 'Months'], YEAR: ['Every year', 'Every {n} years', 'Years'] };
const LANGUAGE = [['EN', 'English'], ['ZH', '简体中文'], ['ZHT', '繁體中文']];
const DONE = {
  issue: 'The invoice is issued. Its PDF is being made.', open: 'The quote is open. Its PDF is being made.', start: 'The recurring invoice is started.', sent: 'It is marked as sent.', remind: 'The reminder is noted.', accept: 'The quote is marked as accepted.', decline: 'The quote is marked as declined.',
  convert: 'The invoice draft is ready. Look at it and issue it.', copy: 'The copy is a new draft.', delete: 'The draft is deleted.', credit: 'The credit note is made. Its PDF is being made.', correct: 'The invoice is credited in full. This draft holds the same lines: correct it and issue it.',
  pause: 'The recurring invoice is paused. No draft is prepared until you go on.', resume: 'The recurring invoice goes on.', end: 'The recurring invoice is ended.', paper: 'The PDF is being made again.',
};
const SAVED = { DRAFT: 'The draft is saved.', QUOTE: 'The quote is changed. Its new PDF is being made.', PLAN: 'The recurring invoice is changed. The change counts for the drafts to come.' };
const CODES = {
  'E-FIELDS': 'some fields need a correction; the reason stands beside each', 'E-STATE-TRANSITION': 'it was changed in the meantime. What you typed is kept; look at it and save again', 'E-NOT-FOUND': 'it is no longer there', 'E-AUTH-ROLE': 'only the owner or the CPA does this',
  'E-USER-ACTION-REQUIRED': 'a person does this in the web application', 'E-BOOK-SOURCE': 'the books of this company are not kept here', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change', 'E-INPUT': 'an entry is not right', 'E-INPUT-TEXT': 'the text is too long or holds a sign that cannot be printed',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
};
const COUNTED = { 'E-SALE-CHANGED': (r) => `the amounts were counted anew and the total is now ${r.next}. Look at the paper and press again`, 'E-SALE-STATE': (r) => `this step does not fit its state. The state is: ${STATE[r.state]?.[0] ?? words(r.state)}` };
export const saleRefusal = (r) => COUNTED[r?.code]?.(r) ?? CODES[r?.code] ?? unknown(String(r?.code ?? 'E-UNAVAILABLE'));
export const saleLabels = () => [TITLE, NEW, NAME, EMPTY, EVENT, ORIGIN, DONE, SAVED, CODES, Object.fromEntries(Object.entries(STATE).map(([k, x]) => [k, x[0]]))].flatMap((x) => Object.values(x)).concat(Object.values(TABS).flat().map((x) => x[1]), Object.values(START).flatMap((x) => x.slice(0, 3)), Object.values(SPAN).flat().map((x) => x.replace('{n}', '2')));
export const saleTitle = (kind) => TITLE[kind];

// ------------------------------------------------------------------------------------------------------ the address
const SHOWN = 50;  // rows of a list on one page; the database gives no more
export function saleQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const kind = Object.hasOwn(KINDS, v('kind')) ? v('kind') : 'invoices';
  const from = /^[1-9][0-9]{0,5}$/.test(v('from')) ? Number(v('from')) : 0;
  return { kind, ...(UUID_RE.test(v('id')) ? { id: v('id').toLowerCase(), ...(v('edit') === '1' ? { edit: true } : {}) } : v('new') === '1' ? { fresh: true, ...(UUID_RE.test(v('customer')) ? { customer: v('customer').toLowerCase() } : {}) } : {}),
    ...(v('state') && TABS[kind].some(([k]) => k === v('state')) ? { state: v('state') } : {}), ...(v('q').trim() ? { q: v('q').trim().slice(0, 120) } : {}), ...(from ? { from } : {}) };
}
const address = (q) => `?${new URLSearchParams(Object.entries({ kind: q.kind, id: q.id, new: q.fresh && '1', customer: q.fresh && q.customer, edit: q.edit && '1', state: q.state, q: q.q, from: q.from || '' }).filter(([, x]) => x))}`;
// what the page asks the database: the list, and beside it the open paper. A form needs the whole width, so no list is read for it
export function saleReads(url) {
  const q = saleQuery(url);
  const kind = KINDS[q.kind];
  const record = q.id || q.fresh ? [['record', 'sale_list', { kind, view: 'FORM', ...(q.id ? { id: q.id } : {}) }]] : [];
  return [...(q.fresh || q.edit ? [] : [['sale', 'sale_list', { kind, ...(q.state ? { state: q.state.toUpperCase() } : {}), ...(q.q ? { q: q.q } : {}), ...(q.from ? { offset: q.from } : {}) }]]), ...record];
}

// ------------------------------------------------------------------------------------------------------ figures and what is still missing
// the rows under the lines: [label, value, class, the label is data]
function sumRows(f) {
  if (!f) return [];
  const taxes = (f.taxes ?? []).map((t) => (t.code === 'GST_ZERO' ? ['GST/HST at 0 %', t.tax, '', false] : t.code === 'GST_EXEMPT' ? ['Exempt from GST/HST', t.tax, '', false] : [`${t.short} ${t.rate} %`, t.tax, '', true]));
  const cad = f.cad?.state === 'OK' ? [['Value in CAD', f.cad.total, 'soft', false], [f.cad.source === 'Own rate' ? 'Own rate' : 'Rate of the Bank of Canada', `${f.cad.rate} (${f.cad.rate_date})`, 'soft', false]] : [];
  return [['Subtotal', f.subtotal, '', false], ...(f.discount ? [['Discount', `-${f.discount}`, '', false]] : []), ...taxes, ['Total', `${f.currency} ${f.total}`, 'total', false], ...(f.deposit ? [['Deposit asked for', f.deposit, '', false]] : []), ...cad];
}
const sumsHtml = (rows) => rows.map(([label, value, cls, own]) => `<dt${cls ? ` class="${cls}"` : ''}${own ? ' translate="no"' : ''}>${e(label)}</dt><dd${cls ? ` class="${cls}"` : ''} translate="no">${e(value)}</dd>`).join('');
// what stops the first step: the text, and the page where it is put right. A field of the form carries its own words, so its text needs no link
function needsOf(base, list, customer) {
  const to = { company: `${base}/settings`, rate: `${base}/rates`, customer: customer ? `${base}/records?kind=customers&id=${customer}` : '' };
  return [...new Map((list ?? []).map((f) => [f.says, to[f.field] ?? ''])).entries()];
}
const needsHtml = (needs) => needs.map(([says, to]) => `<li><span>${e(says)}</span>${to ? ` <a href="${e(to)}">Open</a>` : ''}</li>`).join('');
// the faults of the database under the names of the form: line 3 is the third line of the form, whatever its key
const faultsOf = (faults, keys) => (faults ?? []).map((f) => { const m = String(f.field).match(/^lines_([0-9]+)_([a-z]+)$/); return m && keys[m[1] - 1] ? { ...f, field: `${keys[m[1] - 1]}.${m[2]}` } : f; });
const amountsOf = (r, keys) => Object.fromEntries((r?.at ?? []).map((n, i) => [keys[n - 1], r.figures?.lines?.[i] ?? '']));

// ------------------------------------------------------------------------------------------------------ the form
const LINE = ['product', 'description', 'quantity', 'unit', 'price', 'account', 'tag'];
const HEAD = {
  invoices: ['customer', 'title', 'subheading', 'date', 'terms', 'due', 'reference', 'currency', 'language', 'discount_kind', 'discount', 'notes', 'footer'], quotes: ['customer', 'title', 'subheading', 'date', 'until', 'reference', 'currency', 'language', 'discount_kind', 'discount', 'deposit', 'notes', 'footer'],
  plans: ['customer', 'title', 'subheading', 'terms', 'reference', 'currency', 'language', 'every', 'unit', 'first', 'end_kind', 'end_day', 'end_count', 'discount_kind', 'discount', 'notes', 'footer'],
};
// the content of a paper under the names of its form; each line has a key of its own (k1, k2 ...), so that lines can be moved
function flat(q, r) {
  const v = r.record?.values;
  if (!v) return { customer: q.customer ?? '', date: r.today, first: r.today, every: '1', unit: 'MONTH', notes: r.choices.notes ?? '', footer: r.choices.footer ?? '', line: r.choices.products.length ? [] : ['k1'], 'k1.quantity': '1' };
  const out = { ...v, line: (v.lines ?? []).map((_, i) => `k${i + 1}`) };
  (v.lines ?? []).forEach((l, i) => { for (const [k, x] of Object.entries(l)) out[`k${i + 1}.${k}`] = x; });
  if (v.terms !== undefined) delete out.due;  // counted from the terms: it stands as a hint, not as a chosen day
  return out;
}
const dateField = (t, name, label, o = {}) => t.wrap(name, label, `<input type="date" ${t.attrs(name)} min="2000-01-01" max="2200-12-31"${o.fixed ? ' readonly' : ''} value="${e(t.was(name))}">`, o);
const attr = (o) => Object.entries(o).filter(([, v]) => v !== undefined && v !== null && v !== '').map(([k, v]) => ` data-${k}="${e(Array.isArray(v) ? v.join(' ') : v)}"`).join('');

function customerField(ctx, t, r) {
  const now = t.was('customer');
  const list = r.choices.customers;
  const options = list.map((c) => `<option value="${e(c.id)}" translate="no"${attr({ currency: c.currency, terms: c.terms, language: c.language, taxes: c.taxes, account: c.account })}${c.id === now ? ' selected' : ''}>${e(c.name)}</option>`).join('');
  return t.wrap('customer', 'Customer', `<select ${t.attrs('customer', { check: 'NEED:customer' })}><option value="">Choose a customer</option>${options}</select>`,
    { wide: true, hint: list.length ? `<a href="${ctx.base}/records?kind=customers&amp;new=1" target="_blank" rel="noopener">Add a customer</a>` : '' });
}
function lineTaxes(t, r, k) {
  const cra = r.choices.taxes.filter((x) => x.origin === 'CRA');
  const own = r.choices.taxes.filter((x) => x.origin === 'OWN');
  const now = new Set(t.all(`${k}.taxes`));
  const none = cra.some((x) => x.allowed) ? 'Choose the tax' : 'No GST/HST';
  return t.wrap(`${k}.taxes`, 'Tax', `<select ${t.attrs(`${k}.taxes`)}><option value="">${none}</option>${cra.map((x) => { const [s, own_] = taxText(x); return `<option value="${e(x.code)}"${own_ ? ' translate="no"' : ''}${x.allowed ? '' : ' data-off'}${now.has(x.code) ? ' selected' : ''}>${e(s)}</option>`; }).join('')}</select>`)
    + (own.length ? `<div class="field ticks"><b>Own taxes</b>${own.map((x) => `<label class="tick"><input type="checkbox" name="${k}.taxes" value="${e(x.code)}"${x.allowed ? '' : ' data-off'}${now.has(x.code) ? ' checked' : ''}><span translate="no">${e(x.short)} ${e(x.rate ?? '')} %</span></label>`).join('')}</div>` : '');
}
// one line of the paper: what is sold in one row, its figures in the next, the rest behind a word
function lineHtml(ctx, t, r, k, amount = '') {
  const c = r.choices;
  const id = t.was(`${k}.product`);
  const name = t.was(`${k}.name`) || c.products.find((p) => p.id === id)?.name || '';
  const main = c.accounts.find((a) => a.main);
  const options = c.accounts.filter((a) => a !== main).map((a) => [a.id, accountName(a, ctx.lang), true]);
  const more = ['account', 'tag'].some((f) => t.was(`${k}.${f}`) || t.fault.has(`${k}.${f}`));
  const tool = (what, label, sign) => `<button type="button" class="quiet tool" data-line-do="${what}" aria-label="${label}" title="${label}" hidden>${sign}</button>`;
  return `<fieldset class="line" data-line="${k}"><legend class="vh">Line</legend>${hidden('line', k)}${hidden(`${k}.product`, id)}<div class="line-top"><b translate="no" data-name>${e(name)}</b><span class="tools">${tool('up', 'Move the line up', '↑')}${tool('down', 'Move the line down', '↓')}${tool('copy', 'Copy the line', icon('copy'))}${tool('drop', 'Take the line away', icon('no'))}</span></div>`
    + `${t.area(`${k}.description`, 'Description', 500, { rows: 2 })}<div class="figures">${t.line(`${k}.quantity`, 'Quantity', 16, { check: 'QTY', mode: 'decimal' })}${t.line(`${k}.unit`, 'Unit', 20)}${t.line(`${k}.price`, 'Price', 16, { check: 'PRICE:LINE', mode: 'decimal' })}${lineTaxes(t, r, k)}<div class="field amount"><b>Amount</b><output data-amount="${k}" translate="no">${e(amount)}</output></div></div>`
    + `<details${more ? ' open' : ''}><summary>Account and tag</summary><div class="fields">${t.choose(`${k}.account`, 'Income account', [['', main ? accountName(main, ctx.lang) : 'Sales and services', !!main], ...options], { off: !r.own_books, hint: r.own_books ? '' : 'Accounts can be chosen when the company keeps its books here.' })}${t.line(`${k}.tag`, 'Tag', 60, { list: 'tags', hint: 'For the company only, for example a project' })}</div></details></fieldset>`;
}
function linesHtml(ctx, t, r, amounts) {
  const c = r.choices;
  const hint = taxHint(c.taxes);
  const products = c.products.map((p) => `<option value="${e(p.id)}" translate="no"${attr({ name: p.name, price: p.price, unit: p.unit, description: p.description, currency: p.currency, taxes: p.taxes, account: p.account })}>${e(p.name)}</option>`).join('');
  const blank = formTools(null, { '@@.quantity': '1' });
  const wrong = t.fault.get('lines');
  return `<fieldset class="part lines-part"><legend><h3>Lines</h3></legend>${hint ? `<p class="hint">${hint}</p>` : ''}<div data-lines>${t.all('line').map((k) => lineHtml(ctx, t, r, k, amounts[k])).join('')}</div>`
    + `<div class="field${wrong ? ' bad' : ''}">${wrong ? `<span class="msg">${e(wrong)}</span>` : ''}<label for="t-add_product">Add a line</label><span class="row nowrap"><select id="t-add_product" name="add_product"><option value="">Own line without a product</option>${products}</select><button class="quiet" name="add" value="1" formnovalidate>${icon('edit')}Add</button></span></div>`
    + `<datalist id="tags">${c.tags.map((x) => `<option value="${e(x)}"></option>`).join('')}</datalist><template data-new-line>${lineHtml(ctx, blank, r, '@@')}</template></fieldset>`;
}
const every = (n, unit) => (Number(n) === 1 ? SPAN[unit]?.[0] : SPAN[unit]?.[1].replace('{n}', n)) ?? '';
function headHtml(ctx, t, r, count) {
  const { q } = ctx;
  const v = count?.values ?? r.record?.values ?? {};
  const name = names('currency', ctx.lang);
  const currency = t.choose('currency', 'Currency', [...(r.record ? [] : [['', 'Currency of the customer']]), ...r.choices.currencies.map((c) => [c, `${c} ${name(c)}`, true])]);
  const fill = (k, says) => `<span>${says}</span>: <span data-fill="${k}" translate="no">${e(v[k] ?? '')}</span>`;
  const terms = t.line('terms', 'Days to pay', 3, { check: 'INT:0:365', mode: 'numeric', hint: q.kind === 'invoices' ? fill('due', 'Due date') : 'Counted from the date of each invoice' });
  const reference = t.line('reference', 'Reference or PO number', 60);
  if (q.kind !== 'plans') {
    return section('Customer and dates', customerField(ctx, t, r) + dateField(t, 'date', q.kind === 'quotes' ? 'Date' : 'Invoice date') + (q.kind === 'quotes' ? dateField(t, 'until', 'Valid until', { hint: v.until && !t.was('until') ? fill('until', 'If left empty') : 'If left empty, 30 days' }) : terms + dateField(t, 'due', 'Other due date', { hint: 'Only when it does not follow from the days to pay' })) + currency + reference);
  }
  const running = r.record && r.record.state !== 'DRAFT';
  return section('Customer', customerField(ctx, t, r) + terms + currency + reference)
    + section('Rhythm', t.line('every', 'Repeat every', 3, { check: 'COUNT', mode: 'numeric' }) + t.choose('unit', 'Unit of time', Object.entries(SPAN).map(([k, x]) => [k, x[2]]), { first: 'MONTH' }) + dateField(t, 'first', 'First invoice', { fixed: running, hint: running ? 'It stays as it was at the start' : '' })
      + t.choose('end_kind', 'End', [['NEVER', 'No end'], ['DAY', 'On a day'], ['COUNT', 'After a number of invoices']], { first: 'NEVER' }) + dateField(t, 'end_day', 'Last day', { hint: 'For the end on a day' }) + t.line('end_count', 'Number of invoices', 3, { check: 'COUNT', mode: 'numeric', hint: 'For the end after a number of invoices' })
      + `<p class="wide" data-days-box${count?.days ? '' : ' hidden'}><span>The next days</span>: <span data-days translate="no">${e((count?.days ?? []).join(', '))}</span></p>`);
}
function filesHtml(t, r) {
  const known = new Map([...(r.files ?? []), ...r.choices.files].map((f) => [f.id, f.name]));
  const now = t.all('files').filter((x) => known.has(x));
  const ticks = now.map((id) => `<label class="tick"><input type="checkbox" name="files" value="${e(id)}" checked><span translate="no">${e(known.get(id))}</span></label>`).join('');
  return section('Files', `<p class="wide">Files that belong to it, for example an order of the customer. They stay with the company and are not sent. Put a new file into the Inbox first.</p>${hidden('files', '')}${ticks ? `<div class="wide">${ticks}</div>` : ''}`
    + t.wrap('files', 'Add a file', `<select id="t-files" name="files"><option value="">Choose a file</option>${r.choices.files.filter((f) => !now.includes(f.id)).map((f) => `<option value="${e(f.id)}" translate="no">${e(f.name)}</option>`).join('')}</select>`, { wide: true }), { shut: true, open: now.length > 0 || t.fault.has('files') });
}
const OFFLINE = '<p class="notice warn" data-offline role="alert" hidden>There is no connection at present. What you typed stays here; press the button again when the connection is back.</p>';
const formOf = (ctx, action, body, more = '') => `<form method="post" action="/app/sales/${ctx.q.kind}/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
const keyOf = (x) => hidden('id', x.id) + hidden('version_no', x.version_no);
const chip = (x) => { const [t, c] = x.kind === 'CREDIT_NOTE' ? [NAME.CREDIT_NOTE, ''] : STATE[x.state] ?? [words(x.state), '']; return `<span class="state${c ? ` ${c}` : ''}">${t}</span>`; };
const nameOf = (x) => (x.number ? data(x.number) : `<span>${x.kind === 'PLAN' ? 'Recurring invoice' : 'Draft'} ${e(x.no)}</span>`);

// the finished paper in a frame of its own. While a person types, the script asks for it again; without the script it is the saved one
function paperHtml(ctx, x, live) {
  const src = x ? `${ctx.base}/paper/${x.id}?kind=${ctx.q.kind}&v=${x.version_no}` : '';
  return `<section class="view" aria-label="The paper for the customer"><div class="frame" data-paper${live ? '="live"' : ''}>${src && !(live && ctx.typed) ? `<iframe title="The paper for the customer" src="${e(src)}"></iframe>` : '<p class="hint">Save the draft to see the paper.</p>'}</div><p class="hint" data-away hidden>The paper cannot be shown at present. What you typed stays here.</p>${src && !live ? `<p><a href="${e(src)}" target="_blank" rel="noopener">Open the paper in full size</a></p>` : ''}</section>`;
}
// beside the form: what the first step does, what it still needs, and its button
function startHtml(ctx, r, needs, count) {
  const { q } = ctx;
  const x = r.record;
  const f = count?.figures ?? r.figures;
  const [title, says, button, action] = START[q.kind];
  const list = `<div data-needs-box${needs.length ? '' : ' hidden'}><p>Still needed:</p><ul class="findings" data-needs>${needsHtml(needs)}</ul></div>`;
  if (x && x.state !== 'DRAFT') return `<section class="panel start" data-needs-box${needs.length ? '' : ' hidden'}><h3>Still needed</h3><ul class="findings" data-needs>${needsHtml(needs)}</ul></section>`;
  const accounts = new Map(r.choices.accounts.map((a) => [a.id, accountName(a, ctx.lang)]));
  const main = accountName(r.choices.accounts.find((a) => a.main), ctx.lang);
  const used = x && r.own_books ? [...new Set((x.values.lines ?? []).map((l) => accounts.get(l.account) ?? main))].filter(Boolean) : [];
  const v = x?.values ?? {};
  const facts = !x ? '' : `<dl><dt>Customer</dt><dd translate="no">${e(x.customer ?? '')}</dd><dt>Total</dt><dd translate="no"><b data-total>${e(`${f?.currency ?? ''} ${f?.total ?? ''}`)}</b></dd><dt>Tax</dt><dd translate="no" data-tax>${e(f?.tax ?? '')}</dd>${v.due ? `<dt>Due date</dt><dd>${e(v.due)}</dd>` : ''}${v.until ? `<dt>Valid until</dt><dd>${e(v.until)}</dd>` : ''}`
    + `${q.kind === 'plans' ? `<dt>Rhythm</dt><dd>${every(v.every, v.unit)}</dd>` : ''}${q.kind === 'invoices' && used.length ? `<dt>Income account</dt><dd translate="no">${e(used.join(', '))}</dd>` : ''}</dl>`;
  const go = !x ? '<p class="hint">Save the draft first.</p>' : formOf(ctx, action, `${keyOf(x)}${hidden('seal', r.seal ?? '')}<button data-saved${needs.length || ctx.typed ? ' disabled' : ''}>${icon('yes')}${button}</button><p class="hint" data-unsaved${ctx.typed ? '' : ' hidden'}>Save the changes first.</p>`);
  return `<section class="panel start"><h3>${title}</h3>${facts}<p>${says}</p>${list}${go}</section>`;
}

function editHtml(ctx, r) {
  const { q } = ctx;
  const x = r.record;
  const typed = ctx.typed?.form === 'save' ? ctx.typed : null;
  const stored = flat(q, r);
  const keys = typed ? typed.values.line ?? [] : stored.line;
  const t = formTools(typed ?? { faults: faultsOf(r.faults, keys) }, stored);
  const count = typed?.count;
  const needs = needsOf(ctx.base, [...((count ?? r).faults ?? []), ...((count ?? r).missing ?? [])], t.was('customer'));
  const back = ctx.at({ ...q, id: undefined, fresh: undefined, edit: undefined, customer: undefined });
  const draft = !x || x.state === 'DRAFT';
  const words_ = ['title', 'subheading', 'footer', 'language'];
  const amounts = count ? amountsOf(count, keys) : Object.fromEntries(keys.map((k, i) => [k, r.figures?.lines?.[i] ?? '']));
  const say = [['PERCENT', 'Percent'], ['AMOUNT', 'Amount']];
  const form = formOf(ctx, 'save', `<button class="vh" tabindex="-1" aria-hidden="true">Save</button>${OFFLINE}${x ? keyOf(x) : hidden('new_id', t.was('new_id') || crypto.randomUUID())}${hidden('kind', q.kind)}${headHtml(ctx, t, r, count)}${linesHtml(ctx, t, r, amounts)}`
    + section('Sums', `<div class="sum-side"><div class="pair">${t.line('discount', 'Discount', 16, { check: 'AMOUNT', mode: 'decimal' })}${t.choose('discount_kind', 'Kind of discount', say, { first: 'PERCENT' })}</div>${q.kind === 'quotes' ? t.line('deposit', 'Deposit asked for', 16, { check: 'AMOUNT', mode: 'decimal' }) : ''}</div><dl class="sums" data-sums aria-live="polite">${sumsHtml(sumRows((count ?? r).figures))}</dl>`)
    + section('Notes', t.area('notes', 'Notes and terms', 2000, { hint: 'They stand on the paper, for example how to pay' }))
    + section('Words on the paper', t.line('title', 'Title', 60, { place: q.kind === 'quotes' ? 'Quote' : 'Invoice' }) + t.line('subheading', 'Line under the title', 120) + t.choose('language', 'Language of the paper', [...(x ? [] : [['', 'Language of the customer']]), ...LANGUAGE.map(([v, s]) => [v, s, true])]) + t.area('footer', 'Last line of the page', 500, { rows: 2 }),
      { shut: true, open: words_.some((k) => t.fault.has(k)) })
    + filesHtml(t, r) + `<div class="save"><button>${icon('save')}${draft ? 'Save the draft' : 'Save the change'}</button>${link(back, 'Close', 'no')}</div>`, ` data-form data-sale${typed || !x || q.kind === 'plans' ? ' data-now' : ''} autocomplete="off" novalidate`);
  const first = !r.choices.customers.length ? `<p class="notice"><span>The first step is a customer.</span> ${link(`${ctx.base}/records?kind=customers&new=1`, 'Add a customer', 'edit')}</p>` : '';
  const origin = draft && ORIGIN[x?.origin] ? `<p class="notice">${ORIGIN[x.origin]}</p>` : '';
  const acts = x ? `<div class="row acts">${formOf(ctx, 'copy', `${keyOf(x)}${hidden('new_id', crypto.randomUUID())}<button class="quiet">${icon('copy')}Copy into a new draft</button>`)}${draft ? `<details><summary>Delete</summary>${formOf(ctx, 'delete', `${keyOf(x)}<p>The draft leaves the list, and this cannot be taken back.</p><button class="quiet">${icon('no')}Delete the draft</button>`)}</details>` : ''}</div>` : '';
  return `<section class="record" id="record"><p>${link(back, 'Back to the list', 'back')}</p><h2>${x ? nameOf(x) : NEW[q.kind]} ${x ? chip(x) : ''}</h2>${first}${origin}${relatedHtml(ctx, r)}<div class="sale"><div class="write">${form}${acts}</div><aside class="beside">${startHtml(ctx, r, needs, count)}${paperHtml(ctx, x, true)}</aside></div></section>`;
}

// ------------------------------------------------------------------------------------------------------ a paper that has its number
function relatedHtml(ctx, r) {
  const list = r.related ?? [];
  if (!list.length) return '';
  return `<section class="related"><h3>Belongs to it</h3><ul class="records">${list.map((x) => { const kind = PAGE[x.kind]; return `<li><a href="${e(ctx.at({ kind, id: x.id, edit: x.state === 'DRAFT' }))}"><b><span>${NAME[x.kind]}</span> ${x.number ? data(x.number) : data(x.no)}</b><span class="sum" translate="no">${e(x.currency)} ${e(x.total)}</span><small>${chip(x)} <span>${e(x.date ?? x.next_day ?? '')}</span></small></a></li>`; }).join('')}</ul></section>`;
}
function pdfHtml(ctx, r) {
  const x = r.record;
  const o = r.output;
  const f = o?.state === 'WRITTEN' ? o.files?.find((y) => y.format === 'PDF') : null;
  if (f && fileUrl(f.file_id)) return `<a class="button" href="${e(fileUrl(f.file_id))}" target="_blank" rel="noopener noreferrer">${icon('file')}Open the PDF</a>`;
  if (r.desk) return `<p class="notice warn"><span>${BLOCKED[r.desk] ?? e(words(r.desk))}</span> <span>The PDF follows as soon as this is settled. The number is given and stays.</span></p>`;
  if (!o || o.state === 'FAILED') return `<div class="notice warn"><p>The PDF could not be made.</p>${formOf(ctx, 'paper', `${hidden('id', x.id)}<button class="quiet">${icon('refresh')}Make the PDF again</button>`)}</div>`;
  return `<p class="notice">The PDF is being made. The number is given and stays.</p>${poll(ctx.at({ kind: ctx.q.kind, id: x.id }))}`;
}
// the text of a mail for the person's own mailbox; nothing is mailed from here
function mailHtml(m, id, title, open = false) {
  if (!m) return '';
  const to = mailLinks(m.to, m.subject, m.body);
  const go = (x, label, cls) => `<a class="button${cls}" href="${e(x.href)}" target="_blank" rel="noopener noreferrer">${icon('send')}${label}</a>`;
  return `<details class="part"${open ? ' open' : ''}><summary><h3>${title}</h3></summary><p>Your own mailbox opens with this text. Add the PDF, read the mail and send it yourself; nothing is sent from here.</p><dl><dt>Recipient</dt><dd>${m.to ? data(m.to) : '<span>The customer has no e-mail address; enter it in the mail</span>'}</dd><dt>Subject</dt><dd>${data(m.subject)}</dd></dl><div class="letter" id="${id}" translate="no">${e(m.body)}</div>`
    + `<div class="row">${go(to.gmail, 'Open in Gmail', '')}<button type="button" class="quiet" data-copy="${id}" hidden>${icon('copy')}<span>Copy</span></button>${go(to.mail, 'Open in another mail program', ' quiet')}</div>${to.mail.whole ? '' : '<p class="hint">For another mail program press "Copy" first and paste the text there.</p>'}</details>`;
}
// a small form of its own: what was typed in it comes back after a refusal
function actHtml(ctx, r, action, title, says, fields, button, { name = action, extra = '' } = {}) {
  const mine = ctx.typed && ctx.typed.form === name ? ctx.typed : null;
  const t = formTools(mine, { day: r.today }, `${name}-`);
  return `<details class="part"${mine ? ' open' : ''}><summary><h3>${title}</h3></summary>${says ? `<p>${says}</p>` : ''}${formOf(ctx, action, `${OFFLINE}${hidden('id', r.record.id)}${extra}<div class="fields">${fields(t)}</div><div class="row">${button}</div>`, ' data-form novalidate')}</details>`;
}
const press = (label, ic, more = '') => `<button class="quiet"${more}>${icon(ic)}${label}</button>`;
const quick = (ctx, x, action, label, ic) => formOf(ctx, action, `${hidden('id', x.id)}${press(label, ic)}`);

function shownHtml(ctx, r) {
  const { q } = ctx;
  const x = r.record;
  const f = r.figures ?? {};
  const v = x.values ?? {};
  const day = (t) => dateField(t, 'day', 'Day', {});
  const back = ctx.at({ ...q, id: undefined });
  const facts = [['Customer', `<a href="${ctx.base}/records?kind=customers&amp;id=${e(x.customer_id)}" translate="no">${e(x.customer)}</a>`], ['Total', data(`${x.currency} ${x.total}`)], ['Tax', f.tax ? data(f.tax) : ''], ['Not paid yet', x.open ? data(`${x.currency} ${x.open}`) : ''], ['Credited', x.credited ? data(x.credited) : ''],
    [q.kind === 'plans' ? 'First invoice' : 'Date', x.kind === 'PLAN' ? e(v.first ?? '') : e(x.date ?? '')], [x.kind === 'QUOTE' ? 'Valid until' : x.kind === 'PLAN' ? '' : 'Due date', e(x.end ?? '')], ['Rhythm', x.kind === 'PLAN' ? every(v.every, v.unit) : ''], ['Next draft', e(x.next_day ?? '')], ['End', x.kind === 'PLAN' ? (v.end_kind === 'DAY' ? e(v.end_day) : v.end_kind === 'COUNT' ? `<span>${e(v.end_count)} invoices</span>` : 'No end') : ''],
    ['Reference', v.reference ? data(v.reference) : ''], ['Reason', v.reason ? data(v.reason) : ''], ['Value in CAD', f.cad?.total ? data(`${f.cad.total} (${f.cad.rate}, ${f.cad.rate_date}, ${f.cad.source})`) : ''], ['Sent on', x.kind === 'PLAN' ? '' : x.sent_on ? e(x.sent_on) : 'Not marked yet'], ['Entry in the books', r.entry_no ? data(r.entry_no) : ''],
    ['Files', (r.files ?? []).map((y) => data(y.name)).join(', ')]].filter(([k, s]) => k && s);
  const may = r.may ? '' : `<p class="row"><button class="quiet" disabled>${icon('send')}Write the mail</button><span class="hint">The owner or the CPA of the company writes the mail.</span></p>`;
  const sent = x.kind === 'PLAN' ? '' : actHtml(ctx, r, 'sent', 'Mark as sent', '', day, press('Mark as sent', 'yes'));
  const open = Number(String(x.open ?? '0').replaceAll(',', '')) > 0;
  const left = Number(String(r.left ?? '0').replaceAll(',', '')) > 0;
  const copy = x.kind === 'CREDIT_NOTE' ? '' : formOf(ctx, 'copy', `${hidden('id', x.id)}${hidden('new_id', crypto.randomUUID())}${press('Copy into a new draft', 'copy')}`);
  const change = link(ctx.at({ kind: q.kind, id: x.id, edit: true }), 'Change', 'edit');
  let buttons = '';
  let more = '';
  if (x.kind === 'QUOTE') {
    const files = (t) => t.choose('file', 'File with the acceptance', [['', 'No file'], ...(r.choices?.files ?? []).map((y) => [y.id, y.name, true])], { hint: 'Put a new file into the Inbox first' });
    const answer = r.choices ? actHtml(ctx, r, 'accept', 'Answer of the customer', '', (t) => day(t) + t.line('note', 'Note', 400, { wide: true }) + files(t), press('Accepted', 'yes') + press('Declined', 'no', ` formaction="/app/sales/${q.kind}/decline"`), { name: 'answer' }) : '';
    buttons = `${x.state === 'CONVERTED' ? '' : `${x.state === 'DECLINED' ? '' : quick(ctx, x, 'convert', 'Make an invoice', 'invoices')}${change}`}${copy}`;
    more = `${mailHtml(r.mail, 'mail-text', 'Write the mail')}${may}${sent}${answer}`;
  } else if (x.kind === 'PLAN') {
    buttons = x.state === 'ENDED' ? copy : `${x.state === 'PAUSED' ? quick(ctx, x, 'resume', 'Go on', 'refresh') : quick(ctx, x, 'pause', 'Pause', 'lock')}${change}${copy}<details><summary>End it</summary>${formOf(ctx, 'end', `${hidden('id', x.id)}<p>No further draft is prepared, and this cannot be taken back. A copy can be started anew.</p>${press('End it', 'no')}`)}</details>`;
  } else {
    const reason = (t) => t.line('reason', 'Reason', 400, { wide: true, check: 'NEED:reason', hint: 'It stands on the credit note' });
    buttons = copy;
    const due = r.remind?.due;
    more = `${mailHtml(r.mail, 'mail-text', 'Write the mail')}${may}${sent}`
      + (open && r.remind?.mail ? `${mailHtml(r.remind.mail, 'remind-text', 'Write a reminder', !!due)}` : '') + (open ? actHtml(ctx, r, 'remind', 'Note a reminder as written', '', day, press('Reminder written', 'yes')) : '')
      + (x.kind === 'INVOICE' && left ? actHtml(ctx, r, 'correct', 'Correct this invoice', 'A credit note takes the whole rest back, and a new draft with the same lines is made. Correct the draft and issue it.', (t) => reason(t) + day(t), press('Credit it and make a new draft', 'edit'))
        + actHtml(ctx, r, 'credit', 'Credit a part or all', '', (t) => t.line('amount', 'Amount with tax', 16, { check: 'AMOUNT', mode: 'decimal', hint: `<span>If left empty, all that is left</span>: <span translate="no">${e(x.currency)} ${e(r.left)}</span>` }) + day(t) + reason(t), press('Make the credit note', 'yes'), { extra: hidden('new_id', crypto.randomUUID()) }) : '');
    if (due) more = `<p class="notice warn">A reminder has been due since ${e(due)}.</p>${more}`;
  }
  const log = (r.events ?? []).map((y) => `<li><b>${EVENT[y.event] ?? e(words(y.event))}</b> ${y.day && y.day !== String(y.at).slice(0, 10) ? `<span>${e(y.day)}</span> ` : ''}<small>${e(when(y.at))} ${data(y.by ?? '')}</small>${y.note ? ` ${data(y.note)}` : ''}${y.file_name ? ` ${data(y.file_name)}` : ''}</li>`).join('');
  const versions = (r.versions ?? []).length > 1 ? `<h3>Versions</h3><ul class="log">${r.versions.map((y) => `<li><b>${y.paper ? `<a href="${e(`${ctx.base}/paper/${x.id}?kind=${ctx.q.kind}&v=${y.version_no}`)}" target="_blank" rel="noopener">Version ${e(y.version_no)}</a>` : `Version ${e(y.version_no)}`}</b> ${data(`${y.currency} ${y.total}`)} <small>${e(when(y.at))} ${data(y.by ?? '')}</small></li>`).join('')}</ul>` : '';
  return `<section class="record" id="record"><p class="back">${link(back, 'Back to the list', 'back')}</p><h2>${nameOf(x)} ${chip(x)}</h2>${x.kind === 'PLAN' ? '' : pdfHtml(ctx, r)}<dl class="facts-of">${facts.map(([k, s]) => `<dt>${k}</dt><dd>${s}</dd>`).join('')}</dl><div class="row acts">${buttons}</div>${more}${relatedHtml(ctx, r)}`
    + `${paperHtml(ctx, x, false)}<details class="part"><summary>What happened</summary><ul class="log">${log}</ul>${versions}</details></section>`;
}

// ------------------------------------------------------------------------------------------------------ the lists
function rowOf(ctx, x) {
  const now = ctx.q.id === x.id;
  const plan = x.kind === 'PLAN';
  return `<li><a href="${e(ctx.at({ ...ctx.q, id: x.id, edit: x.state === 'DRAFT' }))}"${now ? ' aria-current="true"' : ''}><b translate="no">${e(x.customer)}</b><span class="sum" translate="no">${e(x.currency)} ${e(x.total)}</span>`
    + `<small class="what"><span class="no">${nameOf(x)}</span><span class="day">${plan ? every(x.every, x.unit) : e(x.date ?? '')}</span><span class="end">${plan ? (x.next_day ? `<span>Next draft</span> ${e(x.next_day)}` : '') : x.end ? `<span>${x.kind === 'QUOTE' ? 'Valid until' : 'Due date'}</span> ${e(x.end)}` : ''}</span></small><span class="how">${chip(x)}</span></a></li>`;
}
function listHtml(ctx, r) {
  const { q } = ctx;
  const n = r.states ?? {};
  const count = { '': r.all, unpaid: (n.ISSUED ?? 0) + (n.OVERDUE ?? 0) + (n.PARTLY_PAID ?? 0) };
  const many = (k) => Number(count[k] ?? n[k.toUpperCase()] ?? 0);
  const tabs = TABS[q.kind].filter(([k]) => !k || many(k) || k === q.state).map(([k, t]) => `<a href="${e(ctx.at({ kind: q.kind, state: k, q: q.q }))}"${k === (q.state ?? '') ? ' aria-current="true"' : ''}>${t} <small>${many(k)}</small></a>`).join('');
  const s = r.sums;
  const sums = s && many('unpaid') && !q.id ? `<dl class="tally money">${[['Overdue', s.overdue], ['Due within 30 days', s.due_soon], ['Not paid', s.unpaid], ['GST/HST in it', s.gst]].map(([k, y]) => `<dt>${k}</dt><dd translate="no"><b>${e(y)}</b> CAD</dd>`).join('')}</dl>` : '';
  const total = Number(r.count);
  const from = q.from ?? 0;
  const pages = total > SHOWN || from ? `<p class="row"><span>${from + 1} to ${from + r.rows.length} of ${total}</span>${from ? link(ctx.at({ ...q, from: Math.max(from - SHOWN, 0) }), 'Rows before', 'back') : ''}${from + r.rows.length < total ? link(ctx.at({ ...q, from: from + SHOWN }), 'Next rows', 'link') : ''}</p>` : '';
  const search = Number(r.all) > 7 || q.q ? `<form method="get" action="${ctx.base}/sales" role="search" class="look-for">${hidden('kind', q.kind)}${q.state ? hidden('state', q.state) : ''}<input type="search" name="q" aria-label="Search this list" placeholder="Number, customer, amount" maxlength="120" value="${e(q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></form>` : '';
  const none = q.q ? '<p>Nothing in this list fits your words.</p>' : q.state ? '<p>Nothing is in this state.</p>' : `<p class="lead">${EMPTY[q.kind]}</p>`;
  const away = r.own_books || q.kind === 'quotes' ? '' : `<p class="notice"><span>The books of this company are kept in another program. Drafts can be prepared here; an invoice is issued here when the company keeps its books here.</span> <a href="${ctx.base}/invoices?side=INCOME">Invoices from files</a></p>`;
  const head = q.kind === 'plans' ? ['Recurring invoice', 'Customer', 'Rhythm', 'Next draft', 'State', 'Total'] : ['Number', 'Customer', 'Date', q.kind === 'quotes' ? 'Valid until' : 'Due date', 'State', 'Total'];
  return `<section class="list" id="list"><div class="row">${link(ctx.at({ kind: q.kind, fresh: true }), NEW[q.kind], 'edit', false)}</div>${away}${sums}${search}${Number(r.all) ? `<p class="parts small">${tabs}</p>` : ''}`
    + `${r.rows.length ? `<div class="papers${q.id ? '' : ' wide'}"><p class="heads" aria-hidden="true">${head.map((h) => `<span>${h}</span>`).join('')}</p><ul class="records">${r.rows.map((x) => rowOf(ctx, x)).join('')}</ul></div>` : none}${pages}</section>`;
}

// got: the answers of saleReads; q: saleQuery; typed: { form, values, faults, count } of the last form after a refusal
export function saleHtml({ sale, record }, csrf, cid, q, { lang = 'en', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const ctx = { csrf, cid, q, lang, typed, base, at: (x) => `${base}/sales${address(x)}` };
  const parts = partsHtml(cid, 'INCOME', q.kind === 'invoices' ? 'made' : q.kind);
  const scripts = '<script type="module" src="/app/assets/form.js"></script>';
  const no = (x) => ({ status: 409, body: `${parts}<p class="notice warn">${e(saleRefusal(x))}</p><p class="row">${link(ctx.at({ kind: q.kind }), 'Back to the list', 'back')}</p>` });
  if (q.id || q.fresh) {
    if (!record?.ok) return no(record);
    // a draft, a new paper and one that is being changed take the whole width: the form on the left, the paper on the right
    if (record.choices && (q.fresh || q.edit || record.record.state === 'DRAFT')) return { status: 200, body: `${parts}${editHtml(ctx, record)}${scripts}` };
  }
  if (q.edit && record) return { status: 200, body: `${parts}${shownHtml(ctx, record)}${scripts}<script type="module" src="/app/assets/home.js"></script>` };
  if (!sale?.ok) return no(sale);
  return { status: 200, body: `${parts}${record ? `<div class="split">${listHtml(ctx, sale)}${shownHtml(ctx, record)}</div>${scripts}<script type="module" src="/app/assets/home.js"></script>` : listHtml(ctx, sale)}` };
}

// ------------------------------------------------------------------------------------------------------ the paper in its frame
const drawn = async (paper, company_id, call) => {
  const logo = paper.sale?.logo ? await call('catalog_logo', { company_id, version_no: paper.sale.logo.version_no }) : null;
  return salePage(paper, logo?.ok ? `data:${logo.type};base64,${logo.data}` : null);
};
// for the screen the page gets the margin that the printer gives it; count travels with it, for the form beside it
const onScreen = (html, count) => html.replace('</head>', () => '<style>html{background:#fff}body{padding:58px}</style></head>').replace('<body', () => `<body${count ? ` data-count="${e(JSON.stringify(count))}"` : ''}`);
// GET: the paper as it is stored
export async function saleFile(url, company_id, id, call) {
  const v = url.searchParams.get('v') ?? '';
  const r = await call('sale_list', { company_id, kind: KINDS[saleQuery(url).kind], id, ...(/^[1-9][0-9]{0,5}$/.test(v) ? { version_no: Number(v) } : {}) });
  return !r.ok ? r : r.paper ? { ok: true, html: onScreen(await drawn(r.paper, company_id, call)) } : { ok: false, code: 'E-NOT-FOUND' };
}
// POST: the paper of what stands in the form now, with its figures and its faults. Nothing is stored
export async function salePreview(form, cid, { call, lang = 'en' }) {
  const kind = get(form, 'kind');
  if (!Object.hasOwn(KINDS, kind)) return null;
  const id = get(form, 'id');
  const values = saleValues(kind, form);
  const r = await call('sale_count', { company_id: cid, kind: KINDS[kind], ...(UUID_RE.test(id) ? { id } : {}), values });
  if (!r.ok) return { ok: false, code: r.code, html: onScreen('<html><head><meta charset="utf-8"></head><body></body></html>', { refused: textIn(`The paper cannot be shown: ${saleRefusal(r)}.`, lang) }) };
  const keys = form.getAll('line').map(String);
  const say = (x) => textIn(x, lang);
  const base = `/app/c/${cid}`;
  const count = {
    lines: amountsOf(r, keys), sums: sumRows(r.figures).map(([label, value, cls, own]) => [own ? label : say(label), value, cls]), faults: Object.fromEntries(faultsOf(r.faults, keys).map((f) => [f.field, say(f.says)])),
    needs: needsOf(base, [...(r.faults ?? []), ...(r.missing ?? [])], r.values?.customer).map(([says, to]) => [say(says), to]), open: say('Open'), fill: { due: r.values?.due ?? '', until: r.values?.until ?? '' }, days: r.days ?? [], total: `${r.figures.currency} ${r.figures.total}`, tax: r.figures.tax,
  };
  return { ok: true, html: onScreen(await drawn(r.paper, cid, call), count) };
}

// ------------------------------------------------------------------------------------------------------ actions
// The fields of the form as the database takes them: an empty one is taken away, and one that the form does not hold is not sent
export function saleValues(kind, form) {
  const v = {};
  const text = (k) => get(form, k).replace(/\r\n?/g, '\n') || null;
  for (const f of HEAD[kind]) if (form.has(f)) v[f] = text(f);
  if (form.has('files')) v.files = [...new Set(form.getAll('files').map(String).filter(Boolean))];
  v.lines = form.getAll('line').map(String).slice(0, 400).map((k) => ({ ...Object.fromEntries(LINE.filter((f) => form.has(`${k}.${f}`)).map((f) => [f, text(`${k}.${f}`) ?? ''])), ...(form.has(`${k}.taxes`) ? { taxes: form.getAll(`${k}.taxes`).map(String).filter(Boolean) } : {}) }));
  return v;
}
const no = (r, view, more = {}) => ({ ok: false, text: `Nothing was saved: ${saleRefusal(r)}.`, view, ...more });

// one more line without the script of the page: the database fills it from the product, and nothing is stored
async function addLine(kind, form, base, values) {
  const typed = kept(form);
  const keys = typed.line ?? [];
  const k = `k${Math.max(0, ...keys.map((x) => Number(x.replace(/^k/, '')) || 0)) + 1}`;
  const product = get(form, 'add_product');
  const count = await base.call('sale_count', { ...base.which, values: { ...values, lines: [...values.lines, UUID_RE.test(product) ? { product } : {}] } });
  const l = UUID_RE.test(product) && count.ok && count.at?.at(-1) === keys.length + 1 ? count.values.lines.at(-1) : { quantity: '1' };
  typed.line = [...keys, k];
  for (const [f, x] of Object.entries({ product: '', ...l })) typed[`${k}.${f}`] = Array.isArray(x) ? x : [x];
  delete typed.add_product;
  return { typed, count: count.ok ? { ...count, faults: (count.faults ?? []).filter((f) => !String(f.field).startsWith(`lines_${keys.length + 1}_`)) } : null };
}

// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function salePost(kind, action, form, cid, { call }) {
  if (!Object.hasOwn(KINDS, kind) || !SALE_STEPS[kind].includes(action)) return null;
  const id = get(form, 'id');
  const fresh = get(form, 'new_id');
  const at = (q = {}) => address({ kind, ...q });
  const own = UUID_RE.test(id) ? { id } : {};
  const version = /^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {};
  if (action === 'save') {
    const values = saleValues(kind, form);
    const which = { company_id: cid, kind: KINDS[kind], ...own };
    const again = own.id ? at({ id, edit: true }) : at({ fresh: true });
    if (get(form, 'add')) {
      const { typed, count } = await addLine(kind, form, { call, which }, values);
      return { ok: true, text: '', view: again, typed: { form: 'save', values: typed, faults: [], count } };
    }
    const r = await call('sale_set', { ...which, ...version, ...(!own.id && UUID_RE.test(fresh) ? { new_id: fresh } : {}), values });
    if (r.ok) {
      const draft = r.record.state === 'DRAFT';
      return { ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing was changed.' : SAVED[draft ? 'DRAFT' : KINDS[kind]], view: at({ id: r.record.id, edit: draft }) };
    }
    // the first press arrived already: its draft opens
    if (r.code === 'E-STATE-TRANSITION' && !own.id) return no(r, at({ id: fresh, edit: true }));
    const count = await call('sale_count', { ...which, values });
    return no(r, again, { typed: { form: 'save', values: kept(form), faults: faultsOf(r.faults, form.getAll('line').map(String)), stale: r.code === 'E-STATE-TRANSITION', count: count.ok ? count : null } });
  }
  const given = Object.fromEntries(['day', 'amount', 'reason', 'note', 'file', 'seal'].filter((k) => get(form, k)).map((k) => [k, get(form, k)]));
  const r = await call('sale_do', { company_id: cid, ...own, action: action.toUpperCase(), ...version, ...given, ...(UUID_RE.test(fresh) ? { new_id: fresh } : {}) });
  if (r.ok) {
    if (action === 'delete') return { ok: true, text: DONE.delete, view: at() };
    const x = r.record;
    const same = r.outcome === 'UNCHANGED';
    const text = same && ['issue', 'open'].includes(action) && r.by ? `This was done already, by ${r.by} at ${when(r.at)}.` : same && ['sent', 'remind', 'accept', 'decline', 'start', 'pause', 'resume', 'end'].includes(action) ? 'Nothing was changed.' : DONE[action];
    return { ok: true, text, view: address({ kind: PAGE[x.kind], id: x.id, edit: x.state === 'DRAFT' }) };
  }
  const starts = ['issue', 'open', 'start'].includes(action);
  const view = own.id && r.code !== 'E-NOT-FOUND' ? at({ id, edit: starts }) : at();
  if (r.code === 'E-FIELDS' && starts) return { ok: false, text: 'Nothing was done: something is still needed. It stands beside the paper.', view };
  return { ok: false, text: `Nothing was done: ${saleRefusal(r)}.`, view, typed: { form: action === 'decline' || action === 'accept' ? 'answer' : action, values: kept(form), faults: r.faults ?? [] } };
}
