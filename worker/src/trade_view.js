// The records of Sales and payments and of Purchases (TFAI-DEC-NEXT-007; R-250, R-251; F-468 to F-478, F-494, F-495, F-513): customers, suppliers, products and
// services, sales taxes, and the look and texts of the papers for customers. One page for all five: the list on the left, the open record beside it, on a phone the
// record over the list. K3 checks every value and names every field with a fault; the page puts each message beside its field and keeps what was typed.
import { Buffer } from 'node:buffer';
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { greyFields } from './role_view.js';

const KINDS = { customers: 'CUSTOMER', suppliers: 'SUPPLIER', products: 'PRODUCT', taxes: 'TAX', look: 'LOOK' };
const TITLE = { customers: 'Customers', suppliers: 'Suppliers', products: 'Products and services', taxes: 'Sales taxes', look: 'Look and texts' };
const NEW = { customers: 'Add a customer', suppliers: 'Add a supplier', products: 'Add a product or service', taxes: 'Add a sales tax' };
const SAID = { customers: 'The customer is saved.', suppliers: 'The supplier is saved.', products: 'The product is saved.', taxes: 'The sales tax is saved.', look: 'The look and the texts are saved.' };
const EMPTY = {
  customers: 'No customer is recorded yet. A customer has a name, an address and the currency and terms of its invoices.', suppliers: 'No supplier is recorded yet. A supplier has a name, an address and its GST/HST number.',
  products: 'No product is recorded yet. A product or service has a name, a price and its taxes, and fills a line of an invoice with one choice.', taxes: 'No own sales tax is recorded. GST and HST need no entry: their rates are listed here.',
};
const LABEL = {
  name: 'Name', contact: 'Contact person', email: 'E-mail', phone: 'Phone', phone_2: 'Mobile or second phone', website: 'Website', contacts: 'Further contacts', bill_line1: 'Address', bill_line2: 'Address, second line', bill_city: 'City', bill_province: 'Province or state',
  bill_postal: 'Postal code', bill_country: 'Country', ship_name: 'Name for the delivery', ship_line1: 'Delivery address', ship_line2: 'Delivery address, second line', ship_city: 'City of the delivery', ship_province: 'Province or state of the delivery',
  ship_postal: 'Postal code of the delivery', ship_country: 'Country of the delivery', ship_phone: 'Phone for the delivery', ship_note: 'Note for the delivery', account_number: 'Account number at the supplier', gst_number: 'GST/HST number', description: 'Description',
  unit: 'Unit', price: 'Price', currency: 'Currency', terms: 'Days to pay', language: 'Language of the papers', account: 'Usual account', income_account: 'Income account', cost_account: 'Cost account', taxes: 'Taxes charged', note: 'Note', t4a: 'Needs a T4A', short: 'Short name on the invoice',
  number: 'Registration number', recoverable: 'The company gets this tax back on purchases', on_top: 'Counted on the price with the GST/HST', rates: 'Tax rates', layout: 'Layout', colour: 'Colour', title_quote: 'Title of a quote', title_invoice: 'Title of an invoice',
  column_item: 'Heading of the description', column_quantity: 'Heading of the quantity', column_price: 'Heading of the price', column_amount: 'Heading of the amount', hide: 'Columns left out', notes: 'Notes under every invoice', footer: 'Last line of the page',
  remind: 'Reminder days', mail: 'Texts of the mails', logo: 'Logo',
};
const ORIGIN = { AI: 'Recorded by the AI assistant', FILE: 'From a CSV file', INVOICES: 'From an accepted invoice' };
const PAPER = { QUOTE: 'Mail with a quote', INVOICE: 'Mail with an invoice', REMINDER: 'Reminder', RECEIPT: 'Receipt for a payment', STATEMENT: 'Statement for a customer' };
const LAYOUT = { CLEAR: ['Clear', 'The logo on the left, thin lines, much white'], FRAMED: ['Framed', 'A band in your colour and a framed table'], TWO_LANGUAGES: ['Two languages', 'English with the language of the customer beside it'] };
const HIDE = { UNIT: 'Unit', QUANTITY: 'Quantity', PRICE: 'Price', TAX: 'Tax' };
const WHY = { UNKNOWN: 'Whether the company is registered for the GST/HST is not answered yet. Until then no invoice can carry it.', NOT_REGISTERED: 'The company is not registered for the GST/HST, so no invoice can carry it.' };
const LANGUAGE = [['EN', 'English'], ['ZH', '简体中文'], ['ZHT', '繁體中文']];
const CODES = {
  'E-FIELDS': 'some fields need a correction; the reason stands beside each', 'E-NAME-EXISTS': 'a record with this name exists already', 'E-TRADE-USED': 'it stands on invoices and can be archived, not deleted', 'E-TRADE-ARCHIVED': 'it is archived; take it back into use first',
  'E-STATE-TRANSITION': 'it was changed in the meantime. What you typed is kept; compare it with the present values below and save again', 'E-CSV-EMPTY': 'the file holds no line under its headings', 'E-CSV-SIZE': 'the file is larger than 2 MB', 'E-CSV-NAME': 'choose the column that holds the name',
  'E-CSV-REPLACED': 'a newer file took its place; choose the file again', 'E-NOT-FOUND': 'it is no longer there', 'E-AUTH-ROLE': 'only the owner or the CPA does this', 'E-USER-ACTION-REQUIRED': 'a person does this in the web application', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change',
  'E-INPUT': 'an entry is not right', 'E-INPUT-TEXT': 'write the reason in at least three letters', 'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  FILE: 'choose a file first', UTF8: 'the letters of this file cannot be read. Save it in Excel as "CSV UTF-8 (comma delimited)" and choose it again', NOTHING: 'mark at least one name',
};
const COUNTED = { 'E-CSV-QUOTE': (r) => `a quotation mark is not closed in line ${r.line}`, 'E-CSV-PRIVATE': (r) => `line ${r.line} holds a social insurance number, which does not belong here`, 'E-CSV-LINES': (r) => `the file has ${r.lines} lines; at most 1,000 are taken at once` };
export const tradeRefusal = (r) => COUNTED[r?.code]?.(r) ?? CODES[r?.code] ?? unknown(String(r?.code ?? 'E-UNAVAILABLE'));
export const tradeLabels = () => [TITLE, NEW, SAID, EMPTY, LABEL, ORIGIN, PAPER, HIDE, WHY, CODES, ...Object.values(LAYOUT)].flatMap((x) => Object.values(x));
export const tradeTitle = (kind) => TITLE[kind];
export const tradePart = (kind) => (kind === 'suppliers' ? 'EXPENSE' : 'INCOME');

// ------------------------------------------------------------------------------------------------------ the address
const SHOWN = 50;  // rows of a list on one page; the database gives no more
export function tradeQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const kind = Object.hasOwn(KINDS, v('kind')) ? v('kind') : 'customers';
  const from = /^[1-9][0-9]{0,4}$/.test(v('from')) ? Number(v('from')) : 0;
  if (kind === 'look') return { kind };
  if (UUID_RE.test(v('file')) && kind !== 'taxes') {
    const map = {};
    const cols = [...url.searchParams.entries()].filter(([k]) => /^c[1-9][0-9]{0,2}$/.test(k));
    for (const [k, f] of cols) if (Object.hasOwn(LABEL, f)) (map[f] ??= []).push(Number(k.slice(1)));
    return { kind, file: v('file'), ...(cols.length ? { map } : {}), ...(from ? { from } : {}) };
  }
  if (v('found') === '1' && ['customers', 'suppliers'].includes(kind)) return { kind, found: true };
  return { kind, ...(UUID_RE.test(v('id')) ? { id: v('id') } : v('new') === '1' ? { fresh: true } : {}), ...(v('state') === 'archived' ? { archived: true } : {}), ...(v('q').trim() ? { q: v('q').trim().slice(0, 120) } : {}), ...(from ? { from } : {}) };
}
const address = (q) => `?${new URLSearchParams(Object.entries({ kind: q.kind, id: q.id, new: q.fresh && '1', found: q.found && '1', file: q.file, state: q.archived && 'archived', q: q.q, from: q.from || '' }).filter(([, x]) => x))}`;
// what the page asks the database: the list and, beside it, the open record or the choices of an empty form
export function tradeReads(url) {
  const q = tradeQuery(url);
  const kind = KINDS[q.kind];
  if (q.file) return [['trade', 'catalog_list', { kind, view: 'FILE', id: q.file, ...(q.map ? { map: q.map } : {}), ...(q.from ? { offset: q.from } : {}) }]];
  if (q.found) return [['trade', 'catalog_list', { kind, view: 'FOUND' }]];
  return [['trade', 'catalog_list', { kind, ...(q.archived ? { state: 'ARCHIVED' } : {}), ...(q.q ? { q: q.q } : {}), ...(q.from ? { offset: q.from } : {}) }],
    ...(q.id ? [['record', 'catalog_list', { kind, id: q.id }], ...(['customers', 'suppliers'].includes(q.kind) ? [['account', 'settle_list', { view: 'CUSTOMER', ...(q.kind === 'suppliers' ? { side: 'EXPENSE' } : {}), customer: q.id }]] : [])] : q.fresh ? [['record', 'catalog_list', { kind, view: 'FORM' }]] : [])];
}

// ------------------------------------------------------------------------------------------------------ parts of the page
// the areas of one side as a line of links; on: the area that is open
export function partsHtml(cid, side, on) {
  const base = `/app/c/${e(cid)}`;
  const records = (kinds) => kinds.map((k) => [k, TITLE[k], `${base}/records?kind=${k}`]);
  const list = side === 'EXPENSE' ? [['invoices', 'Invoices from files', `${base}/invoices?side=EXPENSE`], ['bills', 'Bills', `${base}/bills`], ['pay', 'To pay', `${base}/bills?view=pay`], ['payments', 'Payments made', `${base}/payments?side=EXPENSE`], ...records(['suppliers'])]
    : [['made', 'Invoices', `${base}/sales`], ['quotes', 'Quotes', `${base}/sales?kind=quotes`], ['plans', 'Recurring invoices', `${base}/sales?kind=plans`], ['payments', 'Payments received', `${base}/payments`], ['invoices', 'Invoices from files', `${base}/invoices?side=INCOME`], ...records(['customers', 'products', 'taxes', 'look'])];
  return `<nav class="parts" aria-label="Areas of this page">${list.map(([k, t, href]) => `<a href="${href}"${k === on ? ' aria-current="page"' : ''}>${t}</a>`).join('')}</nav>`;
}
// the areas of Bookkeeping; on: the area that is open
export const bookParts = (cid, on) => `<nav class="parts" aria-label="Areas of this page">${[['entries', 'Transactions', 'transactions'], ['lines', 'Bank lines', 'bookkeeping'], ['accounts', 'Accounts', 'accounts'], ['reconcile', 'Reconcile', 'reconcile'], ['change', 'Change to own books', 'change']].map(([k, t, to]) => `<a href="/app/c/${e(cid)}/${to}"${k === on ? ' aria-current="page"' : ''}>${t}</a>`).join('')}</nav>`;
export const link = (href, label, ic, quiet = true) => `<a class="button${quiet ? ' quiet' : ''}" href="${e(href)}">${icon(ic)}${label}</a>`;
const LOCALE = { zh: 'zh-Hans', zht: 'zh-Hant' };
// the name of a country or a currency in the language of the page, from the tables of the platform
export const names = (type, lang) => { let n = null; try { n = new Intl.DisplayNames([LOCALE[lang] ?? 'en-CA'], { type }); } catch { /* the code alone */ } return (code) => { try { return n?.of(code) ?? code; } catch { return code; } }; };
export const accountName = (a, lang) => a?.names?.[LOCALE[lang]] ?? a?.name ?? '';
const rateNow = (rates, day) => [...(rates ?? [])].filter((r) => r.from <= day).sort((x, y) => (x.from < y.from ? 1 : -1))[0];
const thousands = (v) => String(v ?? '').replace(/^(-?)([0-9]+)/, (_, sign, n) => sign + n.replace(/\B(?=([0-9]{3})+$)/g, ','));
const LISTS = { contacts: ['name', 'email', 'phone'], rates: ['from', 'rate'] };

// the values of a record under the names of its form: contacts_1_email, rates_2_from, QUOTE_EN_subject
function flat(kind, values, mail) {
  const out = {};
  for (const [k, v] of Object.entries(values ?? {})) {
    if (LISTS[k]) v.forEach((x, i) => { for (const f of LISTS[k]) out[`${k}_${i + 1}_${f}`] = x[f] ?? ''; });
    else if (k === 'remind') out[k] = v.join(', ');
    else if (k !== 'mail') out[k] = v;
  }
  if (kind === 'look') for (const [k, d] of Object.entries(mail ?? {})) for (const f of ['subject', 'body']) out[`${k}_${f}`] = values?.mail?.[k]?.[f] ?? d[f];
  return out;
}

// One form: was(name) is what was typed before a refusal, else what is stored. Each field carries the check that the script of the page runs while it is typed.
// last: { values, faults } of the last form; stored: the values of the record under the names of the form; mark: before the ids, when a page has several forms
export function formTools(last, stored, mark = '') {
  const typed = last?.values;
  const fault = new Map((last?.faults ?? []).map((x) => [x.field, x.says]));
  const was = (name, first = '') => String((typed ? typed[name]?.[0] : stored[name]) ?? first);
  const all = (name) => (typed ? typed[name] ?? [] : stored[name] ?? []);
  const wrap = (name, label, input, { hint = '', wide = false } = {}) => `<div class="field${fault.has(name) ? ' bad' : ''}${wide ? ' wide' : ''}"><label for="t-${mark}${name}">${label}</label>${input}${hint ? `<span class="hint">${hint}</span>` : ''}${fault.has(name) ? `<span class="msg" id="m-${mark}${name}">${e(fault.get(name))}</span>` : ''}</div>`;
  const attrs = (name, { check = '', mode = '', follow = '' } = {}) => `id="t-${mark}${name}" name="${name}"${check ? ` data-check="${check}"` : ''}${follow ? ` data-with="${follow}"` : ''}${mode ? ` inputmode="${mode}"` : ''}${fault.has(name) ? ` aria-invalid="true" aria-describedby="m-${mark}${name}"` : ''}`;
  const line = (name, label, max, o = {}) => wrap(name, label, `<input type="text" ${attrs(name, o)} maxlength="${max}" autocomplete="off"${o.list ? ` list="${o.list}"` : ''}${o.place ? ` placeholder="${e(o.place)}"` : ''} value="${e(was(name))}">`, o);
  const area = (name, label, max, o = {}) => wrap(name, label, `<textarea ${attrs(name, o)} maxlength="${max}" rows="${o.rows ?? 3}">${e(was(name))}</textarea>`, { wide: true, ...o });
  // options: [value, text, own]; own: the text is data and keeps its language
  const choose = (name, label, options, o = {}) => { const now = was(name, o.first); return wrap(name, label, `<select ${attrs(name, o)}${o.off ? ' disabled' : ''}>${options.map(([v, t, own]) => `<option value="${e(v)}"${own ? ' translate="no"' : ''}${v === now ? ' selected' : ''}>${e(t)}</option>`).join('')}</select>`, o); };
  return { was, all, wrap, attrs, line, area, choose, fault, typed };
}

export const section = (title, body, { open = true, shut = false } = {}) => (shut ? `<details class="part"${open ? ' open' : ''}><summary><h3>${title}</h3></summary><div class="fields">${body}</div></details>` : `<fieldset class="part"><legend><h3>${title}</h3></legend><div class="fields">${body}</div></fieldset>`);

function addressFields(ctx, t, r, a) {
  const country = names('region', ctx.lang);
  const codes = r.choices.countries;
  const rest = codes.filter((c) => !['CA', 'US'].includes(c)).map((c) => [c, country(c), true]).sort((x, y) => x[1].localeCompare(y[1], LOCALE[ctx.lang] ?? 'en'));
  const typedOrNamed = r.choices.provinces.find((p) => p.code === t.was(`${a}_province`) && t.was(`${a}_country`, 'CA') === 'CA')?.name ?? t.was(`${a}_province`);
  return t.line(`${a}_line1`, 'Street', 120) + t.line(`${a}_line2`, 'Second line', 120) + t.line(`${a}_city`, 'City', 80)
    + t.wrap(`${a}_province`, 'Province or state', `<input type="text" ${t.attrs(`${a}_province`)} maxlength="80" autocomplete="off" list="provinces" value="${e(typedOrNamed)}">`)
    + t.line(`${a}_postal`, 'Postal code', 20, { check: 'POSTAL', follow: `${a}_country` }) + t.choose(`${a}_country`, 'Country', [['CA', country('CA'), true], ['US', country('US'), true], ...rest], { first: 'CA' });
}
export const taxText = (x) => (Number(x.rate) > 0 ? [`${x.name} ${x.rate} %`, true] : [x.name, false]);
// why the GST/HST cannot be charged on the day the list was made for; '' when it can
export function taxHint(taxes) {
  const why = taxes.find((x) => x.origin === 'CRA' && !x.allowed)?.why;
  return WHY[why] ?? (/^[0-9]{4}-/.test(why ?? '') ? `The registration for the GST/HST counts from ${why}. An invoice of an earlier day cannot carry it.` : '');
}
function taxFields(ctx, t, r) {
  const taxes = r.choices.taxes;
  const now = new Set(t.all('taxes'));
  const cra = taxes.filter((x) => x.origin === 'CRA');
  const own = taxes.filter((x) => x.origin === 'OWN');
  const hint = ctx.q.kind === 'suppliers' ? '' : taxHint(taxes);
  return t.wrap('taxes', 'GST/HST', `<select id="t-taxes" name="taxes">${[['', 'Choose on each invoice'], ...cra.map((x) => [x.code, ...taxText(x)])].map(([v, s, data_]) => `<option value="${e(v)}"${data_ ? ' translate="no"' : ''}${v && now.has(v) ? ' selected' : ''}>${e(s)}</option>`).join('')}</select>`, { hint })
    + (own.length ? `<div class="field"><b>Own taxes</b>${own.map((x) => `<label class="tick"><input type="checkbox" name="taxes" value="${e(x.code)}"${now.has(x.code) ? ' checked' : ''}><span translate="no">${e(x.rate === null || x.rate === undefined ? x.name : taxText(x)[0])}</span></label>`).join('')}</div>` : '');
}
const accountField = (ctx, t, r, name, label, groups) => t.choose(name, label, [['', 'Choose an account'], ...r.choices.accounts.filter((a) => groups.includes(a.grp)).map((a) => [a.id, accountName(a, ctx.lang), true])], { off: !r.own_books, hint: r.own_books ? '' : 'Accounts can be chosen when the company keeps its books here.' });
const currencyField = (ctx, t, r) => { const name = names('currency', ctx.lang); return t.choose('currency', 'Currency', r.choices.currencies.map((c) => [c, `${c} ${name(c)}`, true]), { first: 'CAD' }); };

// name and contact, address, invoices: a customer and a supplier
function partyFields(ctx, t, r) {
  const customer = ctx.q.kind === 'customers';
  const rows = Object.keys(t.typed ?? {}).filter((k) => /^contacts_[0-9]+_name$/.test(k)).length || Math.min((r.record?.values.contacts?.length ?? 0) + 2, 10);
  const contacts = Array.from({ length: rows }, (_, i) => `contacts_${i + 1}`).map((k) => `${t.line(`${k}_name`, 'Name', 120)}${t.line(`${k}_email`, 'E-mail', 254, { check: 'EMAIL', mode: 'email' })}${t.line(`${k}_phone`, 'Phone', 40, { check: 'PHONE', mode: 'tel' })}`).join('');
  const has = (re) => (t.typed ? Object.entries(t.typed).some(([k, v]) => re.test(k) && !k.endsWith('_country') && v[0]) : Object.keys(r.record?.values ?? {}).some((k) => re.test(k)));
  return `<datalist id="provinces">${r.choices.provinces.map((p) => `<option value="${e(p.name)}"></option>`).join('')}</datalist>`
    + section('Name and contact', t.line('name', 'Name', 120, { check: 'NEED:need', wide: true }) + t.line('contact', 'Contact person', 120) + t.line('email', 'E-mail', 254, { check: 'EMAIL', mode: 'email' }) + t.line('phone', 'Phone', 40, { check: 'PHONE', mode: 'tel' })
      + t.line('phone_2', 'Mobile or second phone', 40, { check: 'PHONE', mode: 'tel' }) + t.line('website', 'Website', 254, { check: 'URL', mode: 'url', place: 'https://' }))
    + section(customer ? 'Billing address' : 'Address', addressFields(ctx, t, r, 'bill'))
    + (customer ? section('Delivery address', t.line('ship_name', 'Name', 120) + t.line('ship_phone', 'Phone', 40, { check: 'PHONE', mode: 'tel' }) + addressFields(ctx, t, r, 'ship') + t.line('ship_note', 'Note for the delivery', 200, { wide: true }), { shut: true, open: has(/^ship_/) }) : '')
    + section(customer ? 'Quotes and invoices' : 'Bills and invoices', currencyField(ctx, t, r) + t.line('terms', 'Days to pay', 3, { check: 'INT:0:365', mode: 'numeric', hint: 'Counted from the date of the invoice, 0 to 365' })
      + (customer ? t.choose('language', 'Language of the papers', LANGUAGE.map(([v, s]) => [v, s, true]), { first: 'EN' }) : t.line('account_number', 'Account number at the supplier', 40) + t.line('gst_number', 'GST/HST number', 24, { check: 'GSTNO', place: '123456782RT0001' }))
      + taxFields(ctx, t, r) + accountField(ctx, t, r, 'account', 'Usual account', customer ? ['INCOME'] : ['EXPENSE', 'ASSET'])
      + (customer ? '' : t.choose('t4a', 'Needs a T4A', [['', 'Not answered'], ['YES', 'Yes'], ['NO', 'No']], { first: t.typed ? '' : r.record?.t4a ?? '', hint: 'Yes for services, no for goods. The CPA decides in doubt' })))
    + section('Further contacts', `<div class="triple">${contacts}</div>`, { shut: true, open: has(/^contacts/) })
    + section('Note', t.area('note', 'Note', 1000, { hint: 'For the company only. It stands on no paper' }));
}
function productFields(ctx, t, r) {
  return section('What it is', t.line('name', 'Name', 120, { check: 'NEED:need', wide: true }) + t.area('description', 'Description', 500, { hint: 'It stands under the name on the invoice' }) + t.line('unit', 'Unit', 20, { hint: 'For example hour, day, piece' }))
    + section('Price and taxes', t.line('price', 'Price', 16, { check: 'NEED:noprice PRICE', mode: 'decimal', hint: 'For one unit, without tax' }) + currencyField(ctx, t, r) + taxFields(ctx, t, r))
    + section('Accounts in the books', accountField(ctx, t, r, 'income_account', 'Income account', ['INCOME']) + accountField(ctx, t, r, 'cost_account', 'Cost account', ['EXPENSE', 'ASSET']));
}
function taxRecordFields(ctx, t, r) {
  const rows = Object.keys(t.typed ?? {}).filter((k) => /^rates_[0-9]+_from$/.test(k)).length || Math.min((r.record?.values.rates?.length ?? 0) + (r.record ? 1 : 2), 40);
  const rates = Array.from({ length: rows }, (_, i) => `rates_${i + 1}`).map((k) => t.wrap(`${k}_from`, 'Valid from', `<input type="date" ${t.attrs(`${k}_from`)} min="2000-01-01" max="2200-12-31" value="${e(t.was(`${k}_from`))}">`) + t.line(`${k}_rate`, 'Rate in percent', 8, { check: 'RATE', mode: 'decimal' })).join('');
  const yes = [['NO', 'No'], ['YES', 'Yes']];
  return section('The tax', t.line('name', 'Name', 120, { check: 'NEED:need', wide: true }) + t.line('short', 'Short name on the invoice', 12, { check: 'NEED:short', hint: 'For example PST' }) + t.line('number', 'Registration number', 40, { hint: 'It stands on the invoice beside the tax' }) + t.line('description', 'Description', 200, { wide: true })
      + t.choose('on_top', 'Counted on the price with the GST/HST', yes, { first: 'NO', hint: 'Yes: the GST/HST is added first, then this tax' }) + t.choose('recoverable', 'The company gets this tax back on purchases', yes, { first: 'NO', hint: 'No: the tax becomes part of the cost' }))
    + section('Tax rates', `<p class="wide">A rate counts from its first day until the next one begins. Earlier invoices keep their rate.</p><div class="pairs">${rates}</div>`);
}
// three small drawings of a page, in the colour that is chosen
const sheet = (k) => `<svg class="sheet" viewBox="0 0 60 78" aria-hidden="true"><rect x=".5" y=".5" width="59" height="77" fill="#fff" stroke="#9aa5b1"/>${{
  CLEAR: '<path d="M7 9h14v7H7z" fill="#1F4E79"/><path d="M36 10h17M41 14h12M7 27h20M7 31h15M7 42h46M7 49h46M7 56h46M38 64h15" stroke="#8a96a3"/><path d="M38 69h15" stroke="#1F4E79" stroke-width="2"/>',
  FRAMED: '<path d="M1 1h58v16H1z" fill="#1F4E79"/><path d="M8 9h16M44 9h8" stroke="#fff" stroke-width="2"/><path d="M7 24h20M7 28h15" stroke="#8a96a3"/><path d="M7.5 36.5h45v24h-45zM7.5 43.5h45M7.5 52h45M38 36.5v24" fill="none" stroke="#1F4E79"/><path d="M38 68h15" stroke="#1F4E79" stroke-width="2"/>',
  TWO_LANGUAGES: '<path d="M7 9h10v7H7z" fill="#1F4E79"/><path d="M34 10h19" stroke="#1F4E79" stroke-width="2"/><path d="M40 15h13M7 26h18M33 26h20M7 30h13M33 30h14M7 41h20M33 41h20M7 48h20M33 48h20M7 55h20M33 55h20" stroke="#8a96a3"/><path d="M30 24v34" stroke="#c9d0d7"/><path d="M33 67h20" stroke="#1F4E79" stroke-width="2"/>' }[k]}</svg>`;
function lookFields(ctx, t, r) {
  const layout = t.was('layout', 'CLEAR');
  const hide = new Set(t.all('hide'));
  const known = ['customer', 'number', 'date', 'due', 'total', 'open', 'paid', 'company'].map((w) => `<code>{${w}}</code>`).join(' ');
  const texts = Object.entries(PAPER).map(([p, title]) => {
    const wrong = [...t.fault.keys()].some((f) => f.startsWith(`${p}_`));
    return `<details class="part"${wrong ? ' open' : ''}><summary>${title}</summary>${LANGUAGE.map(([l, name]) => `<fieldset><legend translate="no">${name}</legend>${t.line(`${p}_${l}_subject`, 'Subject', 150, { wide: true })}${t.area(`${p}_${l}_body`, 'Body of the mail', 3000, { rows: 7 })}</fieldset>`).join('')}</details>`;
  }).join('');
  return section('Layout', `<div class="picks" role="radiogroup" aria-label="Layout">${Object.entries(LAYOUT).map(([k, [name, says]]) => `<label class="pick"><input type="radio" name="layout" value="${k}"${k === layout ? ' checked' : ''}>${sheet(k)}<b>${name}</b><small>${says}</small></label>`).join('')}</div>`
      + t.wrap('colour', 'Colour', `<input type="color" ${t.attrs('colour', { check: 'COLOUR' })} value="#${e(t.was('colour', '1F4E79').replace('#', ''))}">`, { hint: 'For the title and the lines. It must be readable on white paper' }))
    + section('Words on the paper', t.line('title_quote', 'Title of a quote', 60, { place: 'Quote' }) + t.line('title_invoice', 'Title of an invoice', 60, { place: 'Invoice' }) + t.line('column_item', 'Heading of the description', 30, { place: 'Description' }) + t.line('column_quantity', 'Heading of the quantity', 30, { place: 'Quantity' })
      + t.line('column_price', 'Heading of the price', 30, { place: 'Price' }) + t.line('column_amount', 'Heading of the amount', 30, { place: 'Amount' })
      + `<div class="field wide"><b>Columns left out</b>${hidden('hide', '')}<span class="row">${Object.entries(HIDE).map(([k, s]) => `<label class="tick"><input type="checkbox" name="hide" value="${k}"${hide.has(k) ? ' checked' : ''}>${s}</label>`).join('')}</span></div>`
      + t.area('notes', 'Notes under every invoice', 2000, { hint: 'For example how to pay. An invoice can carry its own words instead' }) + t.area('footer', 'Last line of the page', 500, { rows: 2 }))
    + section('Reminders', t.line('remind', 'Reminder days', 60, { check: 'DAYS', place: '-3, 7, 14', hint: 'Days after the due date, with a minus before it. The reminder is prepared; you send it', wide: true }))
    + section('Texts of the mails', `<div class="wide"><p>The program prepares each mail in the language of the customer. You read it and send it from your own mailbox. These words are filled in:</p><p>${known}</p>${texts}</div>`);
}

const BODY = { customers: partyFields, suppliers: partyFields, products: productFields, taxes: taxRecordFields, look: lookFields };
const formOf = (ctx, action, body, more = '') => `<form method="post" action="/app/records/${ctx.q.kind}/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
const FILES = ' enctype="multipart/form-data"';

// what one version says that the one before did not
function changesHtml(ctx, r) {
  const v = r.versions ?? [];
  if (!v.length) return '';
  const accounts = new Map((r.choices?.accounts ?? []).map((a) => [a.id, accountName(a, ctx.lang)]));
  const show = (k, x) => (x === undefined ? '…' : /account$/.test(k) && accounts.has(x) ? accounts.get(x) : Array.isArray(x) && x.every((y) => typeof y !== 'object') ? x.join(', ') : typeof x === 'object' ? null : String(x));
  const rows = v.map((n, i) => {
    const o = v[i + 1];
    const keys = o ? [...new Set([...Object.keys(o.values), ...Object.keys(n.values)])].filter((k) => JSON.stringify(o.values[k]) !== JSON.stringify(n.values[k])) : [];
    const what = n.version_no === 1 ? 'Added' : n.state === 'ARCHIVED' ? 'Archived' : o?.state === 'ARCHIVED' ? 'Taken back into use' : 'Changed';
    const list = keys.map((k) => { const [a, b] = [show(k, o.values[k]), show(k, n.values[k])]; return `<li><span>${LABEL[k] ?? e(words(k))}</span>${a === null || b === null ? '' : `: ${data(a)} → ${data(b)}`}</li>`; }).join('');
    return `<li><b>${what}</b> <small>${e(when(n.set_at))} ${data(n.set_by ?? '')}${ORIGIN[n.origin] ? ` · <span>${ORIGIN[n.origin]}</span>` : ''}</small>${n.reason ? ` ${data(n.reason)}` : ''}${list ? `<ul>${list}</ul>` : ''}</li>`;
  }).join('');
  return `<details class="part" id="changes"${ctx.typed?.stale ? ' open' : ''}><summary>Changes</summary><ul class="log">${rows}</ul></details>`;
}

function recordHtml(ctx, r) {
  const { q } = ctx;
  const x = r.record;
  const t = formTools(ctx.typed, flat(q.kind, r.record?.values, r.mail));
  const twin = ctx.typed?.exists;
  const ask = twin ? `<div class="notice warn" role="alert"><p>${data(twin.name)} ${x ? 'exists already. Open it, or keep both?' : 'exists already. Open it, or add a second one?'}</p><p class="row">${link(ctx.at({ kind: q.kind, id: twin.id }), 'Open it', 'link')}<button name="second" value="${e(t.was('name'))}">${x ? 'Keep both' : 'Add a second one'}</button></p></div>` : '';
  const archived = x?.state === 'ARCHIVED';
  const save = `<div class="save"><button>${icon('save')}Save</button>${q.kind === 'look' ? '' : link(ctx.at({ ...q, id: undefined, fresh: undefined }), 'Close', 'no')}</div>`;
  const form = formOf(ctx, 'save', `${ask}<p class="notice warn" data-offline role="alert" hidden>There is no connection at present. What you typed stays here; press the button again when the connection is back.</p>${x ? hidden('id', x.id) + hidden('version_no', x.version_no) : ''}${BODY[q.kind](ctx, t, r)}${archived ? '' : save}`, ' data-form novalidate');
  const keep = x ? hidden('id', x.id) + hidden('version_no', x.version_no) + hidden('name', x.name ?? '') : '';
  const uses = Number(r.papers ?? 0);
  const [used, many] = q.kind === 'taxes' ? ['It is chosen in 1 record.', `It is chosen in ${uses} records.`] : ['It stands on 1 accepted invoice.', `It stands on ${uses} accepted invoices.`];
  const write = x && q.kind === 'customers' && !archived ? link(`${ctx.base}/sales?new=1&customer=${x.id}`, 'Write an invoice', 'edit') : '';
  const acts = !x || q.kind === 'look' ? '' : `<div class="row acts">${write}${uses ? `<span>${uses === 1 ? used : many}</span>` : ''}${archived ? formOf(ctx, 'restore', `${keep}<button class="quiet">${icon('refresh')}Take back into use</button>`) : formOf(ctx, 'archive', `${keep}<button class="quiet">${icon('reset')}Archive</button>`)}`
    + `${uses ? '' : `<details><summary>Delete</summary>${formOf(ctx, 'delete', `${keep}<p>It leaves every list, and this cannot be taken back. Its history is kept.</p><button class="quiet">${icon('no')}Delete</button>`)}</details>`}</div>`;
  const head = q.kind === 'look' ? '' : `<p class="back">${link(ctx.at({ ...q, id: undefined, fresh: undefined }), 'Back to the list', 'back')}</p><h2>${x ? data(x.name) : NEW[q.kind]}${archived ? ' <span class="state">Archived</span>' : ''}</h2>${x ? '' : `<p class="lead">${q.kind === 'products' ? 'A name and a price are enough.' : q.kind === 'taxes' ? 'A name, a short name and one rate are enough.' : 'Only the name is required.'}</p>`}`;
  const may = r.may && !archived;
  return `<section class="record" id="record">${head}${x ? ctx.account ?? '' : ''}${may ? form : greyFields(form)}${r.may ? acts : greyFields(acts)}${changesHtml(ctx, r)}</section>`;
}

// one row of a list: what a person looks for on the left, the figure on the right
function rowOf(ctx, r, x) {
  const v = x.values;
  const [left, right] = ctx.q.kind === 'products' ? [[v.description?.split('\n')[0]], `${thousands(v.price)} ${v.currency}${v.unit ? ` / ${v.unit}` : ''}`]
    : ctx.q.kind === 'taxes' ? [[v.short, v.number], ((n) => (n ? `${n.rate} %` : ''))(rateNow(v.rates, r.day))] : [[v.contact, v.email, v.phone], v.currency];
  const now = ctx.q.id === x.id;
  return `<li><a href="${e(ctx.at({ ...ctx.q, id: x.id, fresh: undefined }))}"${now ? ' aria-current="true"' : ''}><b translate="no">${e(x.name)}</b><span class="sum" translate="no">${e(right)}</span><small translate="no">${e(left.filter(Boolean).join(' · '))}</small></a></li>`;
}
function listHtml(ctx, r) {
  const { q } = ctx;
  const plain = { kind: q.kind };
  const tab = (on, href, label, n) => `<a href="${e(href)}"${on ? ' aria-current="true"' : ''}>${label} <small>${e(n)}</small></a>`;
  const add = r.may ? link(ctx.at({ ...plain, fresh: true }), NEW[q.kind], 'edit', false) : `<button disabled>${icon('edit')}${NEW[q.kind]}</button>`;
  const file = q.kind === 'taxes' ? '' : ((body) => `<details class="csv"><summary>Take a list from a CSV file</summary>${r.may ? body : greyFields(body)}</details>`)(formOf(ctx, 'file', `<p>Excel, Wave and other programs save such a file. Each line is checked before anything is taken; the lines with a question are listed with the reason.</p><div class="field"><label for="csv">CSV file, up to 1,000 lines and 2 MB</label><input type="file" id="csv" name="file" accept=".csv,text/csv,.txt" data-csv></div><button class="quiet">${icon('file')}Check the file</button>`, FILES));
  const found = Number(r.found ?? 0);
  const names_ = found && r.may ? `<p class="notice">${found === 1 ? '1 name on your accepted invoices has no record yet.' : `${found} names on your accepted invoices have no record yet.`} <a href="${e(ctx.at({ ...plain, found: true }))}">Look at the names</a></p>` : '';
  const total = Number(r.count);
  const from = q.from ?? 0;
  const pages = total > SHOWN || from ? `<p class="row"><span>${from + 1} to ${from + r.rows.length} of ${total}</span>${from ? link(ctx.at({ ...q, from: Math.max(from - SHOWN, 0) }), 'Rows before', 'back') : ''}${from + r.rows.length < total ? link(ctx.at({ ...q, from: from + SHOWN }), 'Next rows', 'link') : ''}</p>` : '';
  const search = Number(r.active) + Number(r.archived) > 7 || q.q ? `<form method="get" action="${ctx.base}/records" role="search" class="look-for">${hidden('kind', q.kind)}${q.archived ? hidden('state', 'archived') : ''}<input type="search" name="q" aria-label="Search this list" placeholder="${['products', 'taxes'].includes(q.kind) ? 'Name' : 'Name, e-mail, city'}" maxlength="120" value="${e(q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></form>` : '';
  const none = q.q ? '<p>Nothing in this list fits your words.</p>' : q.archived ? '<p>Nothing is archived.</p>' : `<p class="lead">${EMPTY[q.kind]}</p>`;
  return `<section class="list" id="list"><div class="row">${add}</div>${names_}${search}${Number(r.archived) || q.archived ? `<p class="parts small">${tab(!q.archived, ctx.at(plain), 'In use', r.active)}${tab(q.archived, ctx.at({ ...plain, archived: true }), 'Archived', r.archived)}</p>` : ''}`
    + `${r.rows.length ? `<ul class="records">${r.rows.map((x) => rowOf(ctx, r, x)).join('')}</ul>` : none}${pages}${file}</section>`;
}

// the rates of the CRA that the program holds, and from which day an invoice may carry them
function craHtml(ctx, r) {
  const g = r.registration ?? {};
  const says = g.registered === true ? g.since ? `The company is registered for the GST/HST from ${e(g.since)}. An invoice of an earlier day cannot carry it.` : 'The company is registered for the GST/HST.' : g.registered === false ? WHY.NOT_REGISTERED : WHY.UNKNOWN;
  const rows = (r.ready ?? []).map((x) => `<tr><td>${Number(x.rate) > 0 ? data(x.name) : `<span>${e(x.name)}</span>`}</td><td class="num">${e(x.rate)} %</td><td translate="no">${e((x.places ?? []).join(', '))}</td></tr>`).join('');
  return `<section class="panel" id="cra-rates"><h2>GST and HST</h2><p>${says}</p>${g.registered === true ? '' : `<p>${link(`${ctx.base}/settings`, 'Open the company settings', 'settings')}</p>`}<table><tr><th>Tax</th><th class="num">Rate today</th><th>Provinces and territories</th></tr>${rows}</table>`
    + `<p><small>Source: <a href="${e(r.source?.url)}" target="_blank" rel="noopener noreferrer">Canada Revenue Agency, GST/HST rates</a> <span>(read on ${e(r.source?.read_on)})</span></small></p></section>`;
}
function foundHtml(ctx, r) {
  const back = `<p class="row">${link(ctx.at({ kind: ctx.q.kind }), 'Back to the list', 'back')}</p>`;
  if (!r.found.length) return `${back}<p>Every name on your accepted invoices has a record.</p>`;
  const rows = r.found.map((x) => `<tr><td><label class="tick"><input type="checkbox" name="keys" value="${e(x.key)}" checked><strong translate="no">${e(x.name)}</strong></label></td><td class="num">${e(x.papers)}</td><td translate="no">${e(x.currency ?? '')}</td><td>${e(x.last_day ?? '')}</td></tr>`).join('');
  const form = formOf(ctx, 'take', `<p>Each marked name becomes a record. Two spellings of one name stand here twice: mark only one of them.</p><p><label><input type="checkbox" data-marks="keys" checked> All names</label></p><table><tr><th>Name</th><th class="num">Invoices</th><th>Currency</th><th>Last invoice</th></tr>${rows}</table>`
    + `${Number(r.count) > r.found.length ? `<p>The first ${r.found.length} of ${e(r.count)} names are shown.</p>` : ''}<div class="save"><button>${icon('yes')}Take the marked names</button></div>`);
  return `${back}<h2>Names on your accepted invoices</h2>${r.may ? form : greyFields(form)}`;
}
const faultText = (f) => `<li><span>${LABEL[f.field] ?? e(words(f.field))}</span>: <span>${e(f.says)}</span></li>`;
const linesHtml = (list) => `<table class="wide"><tr><th class="num">Line</th><th>Name</th><th>Reason</th></tr>${list.map((x) => `<tr><td class="num">${e(x.line)}</td><td>${data(x.name ?? '')}</td><td><ul class="findings">${x.faults.map(faultText).join('')}</ul></td></tr>`).join('')}</table>`;
function fileHtml(ctx, r) {
  const { q } = ctx;
  const f = r.file;
  const back = `<p class="row">${link(ctx.at({ kind: q.kind }), 'Back to the list', 'back')}</p><h2>${data(f.name)}</h2>`;
  if (f.replaced) return `${back}<p class="notice">A newer file took its place. Nothing was taken from this one.</p>`;
  if (f.taken_at) {
    const n = f.left.length;
    return `${back}<p class="notice ok">${f.taken === 1 ? '1 line was taken' : `${e(f.taken)} lines were taken`}, <span>${n === 1 ? '1 was left' : `${n} were left`}</span></p>`
      + (n ? `<p>Correct these lines in the file with the reasons and take that file next, or type them in.</p><p class="row">${link(`${ctx.base}/records/${f.id}.csv?kind=${q.kind}`, 'Download the lines that were left', 'file')}</p>${linesHtml(f.left.slice(0, 100))}${n > 100 ? '<p>The file holds all of them; the first 100 are shown.</p>' : ''}` : '');
  }
  const of = new Map(Object.entries(f.map ?? {}).flatMap(([k, cols]) => cols.map((c) => [c, k])));
  const columns = `<form method="get" action="${ctx.base}/records" class="columns">${hidden('kind', q.kind)}${hidden('file', f.id)}<div class="fields">${f.columns.map((c, i) => `<div class="field"><label for="c${i + 1}">${data(c || `${i + 1}`)}</label><select id="c${i + 1}" name="c${i + 1}"><option value="">Leave out</option>${f.fields.map((k) => `<option value="${e(k)}"${of.get(i + 1) === k ? ' selected' : ''}>${LABEL[k]}</option>`).join('')}</select></div>`).join('')}</div><p><button class="quiet">${icon('refresh')}Check again with these columns</button></p></form>`;
  const left = f.columns.filter((c, i) => !of.has(i + 1)).length;
  const cols = `<details class="part"${f.nameless ? ' open' : ''}><summary>Columns of the file</summary><p>${left ? (left === 1 ? '1 column is left out.' : `${left} columns are left out.`) : 'Every column has its field.'}</p>${columns}</details>`;
  if (f.nameless) return `${back}<p class="notice warn">Choose the column that holds the name.</p>${cols}`;
  const bad = Number(f.lines) - Number(f.good);
  const shown = [...new Set(f.sample.flatMap((x) => Object.keys(x.values)))].filter((k) => f.fields.includes(k)).slice(0, 8);
  const sample = f.sample.length ? `<h3>The first lines as they will be recorded</h3><table class="wide"><tr><th class="num">Line</th>${shown.map((k) => `<th>${LABEL[k]}</th>`).join('')}</tr>${f.sample.map((x) => `<tr><td class="num">${e(x.line)}</td>${shown.map((k) => `<td translate="no">${e(Array.isArray(x.values[k]) ? x.values[k].join(', ') : x.values[k] ?? '')}</td>`).join('')}</tr>`).join('')}</table>` : '';
  const take = f.good ? formOf(ctx, 'filetake', `${hidden('file_id', f.id)}${hidden('map', JSON.stringify(f.map))}<div class="save"><button>${icon('yes')}${f.good === 1 ? 'Take 1 line' : `Take ${e(f.good)} lines`}</button></div>`) : '';
  const from = q.from ?? 0;
  const at = (n) => `${ctx.base}/records?${new URLSearchParams([['kind', q.kind], ['file', f.id], ...[...of].map(([c, k]) => [`c${c}`, k]), ...(n ? [['from', n]] : [])])}`;
  const more = bad > 100 ? `<p class="row"><span>${from + 1} to ${from + f.doubtful.length} of ${bad}</span>${from ? link(at(Math.max(from - 100, 0)), 'Rows before', 'back') : ''}${from + f.doubtful.length < bad ? link(at(from + 100), 'Next rows', 'link') : ''}</p>` : '';
  return `${back}<p class="notice${bad ? ' warn' : ' ok'}"><span>${f.lines === 1 ? 'The file has 1 line' : `The file has ${e(f.lines)} lines`}</span>, <span>${f.good === 1 ? '1 is ready' : `${e(f.good)} are ready`}</span>, <span>${bad === 1 ? '1 has a question' : `${bad} have a question`}</span></p>${cols}${bad ? `<h3>Lines with a question</h3><p>They are not taken. After the others are taken you can download them with the reasons.</p>${linesHtml(f.doubtful)}${more}` : ''}${sample}${r.may ? take : greyFields(take)}`;
}
function logoHtml(ctx, r) {
  const logo = r.logo;
  const says = ctx.typed?.faults?.find((f) => f.field === 'logo')?.says;
  const send = formOf(ctx, 'logo', `<div class="field${says ? ' bad' : ''}"><label for="logo">${logo ? 'Another logo' : 'Logo'}</label><input type="file" id="logo" name="logo" accept="image/png,image/jpeg" data-picture><span class="hint">PNG or JPG, at most 5 MB. A large picture is made smaller before it is sent</span>${says ? `<span class="msg">${e(says)}</span>` : ''}</div><button class="quiet">${icon('save')}Use this logo</button>`, FILES);
  return `<section class="panel logo" id="logo-box"><h2>Logo</h2>${logo ? `<p class="paper"><img src="${ctx.base}/logo?v=${e(logo.version_no)}" alt="Logo" width="${e(logo.width)}" height="${e(logo.height)}"></p>${formOf(ctx, 'logoremove', `<button class="quiet">${icon('no')}Remove the logo</button>`)}` : '<p>Without a logo the name of the company stands there.</p>'}${send}</section>`;
}

// got: the answers of tradeReads; q: tradeQuery; typed: what the last form held (values, faults, exists, stale)
// account: the account of the open customer, as settle_view.js draws it
export function tradeHtml({ trade: r, record, account = '' }, csrf, cid, q, { lang = 'en', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const ctx = { csrf, cid, q, lang, typed, base, account, at: (x) => `${base}/records${address(x)}` };
  const parts = partsHtml(cid, tradePart(q.kind), q.kind);
  const script = '<script type="module" src="/app/assets/form.js"></script>';
  const no = (x) => ({ status: 409, body: `${parts}<p class="notice warn">${e(tradeRefusal(x))}</p><p class="row">${link(q.file ? ctx.at({ kind: q.kind, file: q.file }) : ctx.at({ kind: q.kind }), q.file && q.map ? 'Back to the columns' : 'Back to the list', 'back')}</p>` });
  if (!r?.ok) return no(r);
  if (q.file) return { status: 200, body: `${parts}${fileHtml(ctx, r)}` };
  if (q.found) return { status: 200, body: `${parts}${foundHtml(ctx, r)}` };
  if (q.kind === 'look') return { status: 200, body: `${parts}<div class="look">${recordHtml(ctx, r)}${r.may ? logoHtml(ctx, r) : greyFields(logoHtml(ctx, r))}</div>${script}` };
  if (record && !record.ok) return no(record);
  const list = `${listHtml(ctx, r)}`;
  const cra = q.kind === 'taxes' && !record ? craHtml(ctx, r) : '';
  return { status: 200, body: `${parts}${record ? `<div class="split">${list}${recordHtml(ctx, record)}</div>` : `${list}${cra}`}${script}` };
}
// What a browser fetches on its own: the logo (no id), or the lines of a CSV file that were left, each with its reasons
export async function tradeFile(url, company_id, id, call) {
  if (!id) {
    const r = await call('catalog_logo', { company_id });
    return r.ok ? { media_type: r.type, name: r.type === 'image/png' ? 'logo.png' : 'logo.jpg', bytes: new Uint8Array(Buffer.from(r.data, 'base64')) } : r;
  }
  const r = await call('catalog_list', { company_id, kind: KINDS[tradeQuery(url).kind], view: 'LEFT', id });
  return r.ok ? { media_type: 'text/csv', name: `left-${r.name.replace(/\.[A-Za-z0-9]{1,5}$/, '')}.csv`, bytes: new TextEncoder().encode(`\ufeff${r.csv}`) } : r;
}

// ------------------------------------------------------------------------------------------------------ actions
const FORM = {
  customers: ['name', 'contact', 'email', 'phone', 'phone_2', 'website', 'bill_line1', 'bill_line2', 'bill_city', 'bill_province', 'bill_postal', 'bill_country', 'ship_name', 'ship_line1', 'ship_line2', 'ship_city', 'ship_province', 'ship_postal', 'ship_country', 'ship_phone', 'ship_note', 'currency', 'terms', 'language', 'account', 'note'],
  suppliers: ['name', 'contact', 'email', 'phone', 'phone_2', 'website', 'bill_line1', 'bill_line2', 'bill_city', 'bill_province', 'bill_postal', 'bill_country', 'account_number', 'gst_number', 'currency', 'terms', 'account', 't4a', 'note'],
  products: ['name', 'description', 'unit', 'price', 'currency', 'income_account', 'cost_account'],
  taxes: ['name', 'short', 'description', 'number', 'recoverable', 'on_top'],
  look: ['layout', 'colour', 'title_quote', 'title_invoice', 'column_item', 'column_quantity', 'column_price', 'column_amount', 'notes', 'footer'],
};
// The fields of the form as K3 takes them; a field that the form does not hold is not sent and stays as it is, an empty one is taken away
export function tradeValues(kind, form, mail = {}) {
  const v = {};
  for (const f of FORM[kind]) if (form.has(f)) v[f] = get(form, f) || null;
  for (const [k, fields] of Object.entries(LISTS)) {
    if (!form.has(`${k}_1_${fields[0]}`)) continue;
    v[k] = [];
    for (let n = 1; n <= 40 && form.has(`${k}_${n}_${fields[0]}`); n += 1) v[k].push(Object.fromEntries(fields.map((f) => [f, get(form, `${k}_${n}_${f}`)])));
  }
  for (const f of ['taxes', 'hide']) if (form.has(f)) v[f] = form.getAll(f).map(String).filter(Boolean);
  if (form.has('remind')) v.remind = get(form, 'remind').split(/[,;\s]+/).filter(Boolean);
  // a text that is the one of the program is not kept as an own text, so that a better one of a later version arrives
  for (const [k, d] of Object.entries(mail)) {
    if (!form.has(`${k}_subject`)) continue;
    const own = Object.fromEntries(['subject', 'body'].map((f) => [f, get(form, `${k}_${f}`).replace(/\r\n?/g, '\n')]).filter(([f, x]) => x && x !== d[f]));
    v.mail = { ...v.mail, [k]: Object.keys(own).length ? own : null };
  }
  return v;
}
export const kept = (form) => { const out = {}; for (const [k, x] of form.entries()) if (typeof x === 'string' && !['csrf', 'company_id', 'page_year', 'id', 'version_no', 'second'].includes(k)) (out[k] ??= []).push(x); return out; };
// The same with the version that was opened: a form that is counted anew must not take over the version of somebody else’s change. Only the refusal that names that change shows the new one
export const opened = (form, r) => ({ ...kept(form), ...(r?.code !== 'E-STATE-TRANSITION' && /^[0-9]{1,9}$/.test(String(form.get('version_no') ?? '')) ? { version_no: [String(form.get('version_no'))] } : {}) });
const no = (r, view, more = {}) => ({ ok: false, text: `Nothing was saved: ${tradeRefusal(r)}.`, view, ...more });
// the bytes of a CSV file as text: UTF-8, or the "Unicode text" of Excel; null when its letters cannot be read
export function csvText(bytes) {
  const wide = bytes[0] === 0xff && bytes[1] === 0xfe;
  try { const t = new TextDecoder(wide ? 'utf-16le' : 'utf-8', { fatal: true }).decode(bytes); return t.includes('\u0000') ? null : t; } catch { return null; }
}
const fileOf = (form, name) => { const f = form.get(name); return f && typeof f === 'object' && f.size ? f : null; };

// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function tradePost(kind, action, form, cid, { call }) {
  if (!Object.hasOwn(KINDS, kind)) return null;
  const base = { company_id: cid, kind: KINDS[kind] };
  const id = get(form, 'id');
  const at = (q = {}) => address({ kind, ...q });
  const which = { ...(UUID_RE.test(id) ? { id } : {}), ...(/^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {}) };
  if (action === 'save') {
    const mail = kind === 'look' ? (await call('catalog_list', base)).mail ?? {} : {};
    const r = await call('catalog_set', { ...base, ...which, values: tradeValues(kind, form, mail), ...(get(form, 'second') && get(form, 'second') === get(form, 'name') ? { second: true } : {}) });
    if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing was changed.' : SAID[kind], view: kind === 'look' ? at() : at({ id: r.record.id }) };
    const view = kind === 'look' ? at() : which.id ? at({ id: which.id }) : at({ fresh: true });
    const typed = { values: kept(form), faults: r.code === 'E-FIELDS' ? r.faults ?? [] : [], stale: r.code === 'E-STATE-TRANSITION', ...(r.code === 'E-NAME-EXISTS' ? { exists: { id: r.id, name: r.name, state: r.state } } : {}) };
    return no(r, view, { typed });
  }
  if (['archive', 'restore', 'delete'].includes(action) && kind !== 'look') {
    const r = await call('catalog_set', { ...base, ...which, action: action.toUpperCase() });
    if (!r.ok) return { ...no(r, which.id && r.code !== 'E-NOT-FOUND' ? at({ id: which.id }) : at()), ...(r.faults?.length ? { text: r.faults[0].says } : {}) };
    return { ok: true, text: { archive: 'It is archived. It keeps its history and is no longer offered in a new form.', restore: 'It is in use again.', delete: 'It is deleted.' }[action], view: action === 'restore' ? at({ id: which.id }) : at() };
  }
  if (action === 'take' && ['customers', 'suppliers'].includes(kind)) {
    const keys = form.getAll('keys').map(String).filter(Boolean).slice(0, 200);
    const r = keys.length ? await call('catalog_take', { ...base, keys }) : { code: 'NOTHING' };
    return r.ok ? { ok: true, text: r.taken === 1 ? '1 name was taken.' : `${r.taken} names were taken.`, view: at() } : no(r, at({ found: true }));
  }
  if (action === 'file' && ['customers', 'suppliers', 'products'].includes(kind)) {
    const f = fileOf(form, 'file');
    if (!f) return no({ code: 'FILE' }, at());
    if (f.size > 2097152) return no({ code: 'E-CSV-SIZE' }, at());
    const text = csvText(new Uint8Array(await f.arrayBuffer()));
    if (text === null) return no({ code: 'UTF8' }, at());
    const r = await call('catalog_csv_add', { ...base, name: String(f.name || 'list.csv').slice(0, 200), text });
    return r.ok ? { ok: true, text: '', view: at({ file: r.file.id }) } : no(r, at());
  }
  if (action === 'filetake' && ['customers', 'suppliers', 'products'].includes(kind)) {
    const file = get(form, 'file_id');
    let map = null;
    try { map = JSON.parse(get(form, 'map')); } catch { /* K3 finds the columns itself */ }
    const r = await call('catalog_csv_take', { company_id: cid, file_id: file, ...(map && typeof map === 'object' && !Array.isArray(map) ? { map } : {}) });
    return r.ok ? { ok: true, text: '', view: at({ file }) } : no(r, UUID_RE.test(file) ? at({ file }) : at());
  }
  if (kind === 'look' && ['logo', 'logoremove'].includes(action)) {
    const f = action === 'logo' ? fileOf(form, 'logo') : null;
    if (action === 'logo' && !f) return no({ code: 'FILE' }, at());
    const big = f && f.size > 524288;
    const r = big ? { code: 'E-FIELDS', faults: [{ field: 'logo', says: 'The picture could not be made smaller here. Choose a picture of at most 0.5 MB.' }] }
      : await call('catalog_logo_set', { company_id: cid, ...(f ? { data: Buffer.from(await f.arrayBuffer()).toString('base64') } : { remove: true }) });
    if (r.ok) return { ok: true, text: f ? 'The logo is saved.' : 'The logo is removed.', view: at() };
    return no(r, at(), { typed: { values: null, faults: r.faults ?? [] } });
  }
  return null;
}
