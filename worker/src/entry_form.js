// The form for a transaction that a person enters: money in, money out, a transfer, a purchase that a person paid, something that is used for years, and a journal (TFAI-DEC-NEXT-007;
// R-263, R-264; F-501 to F-507, F-520). Every figure, rule, check and entry is the database's: the form asks for them again while a person types and never counts itself.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { accountName, formTools, link, names } from './trade_view.js';
import { OFFLINE, dateField, sumsHtml } from './paper_view.js';
import { settleLink } from './settle_view.js';
import { CATEGORY } from './bill_view.js';

export const KINDS = { out: 'OUT', in: 'IN', move: 'MOVE', private: 'PRIVATE', journal: 'JOURNAL' };
export const PAGE = Object.fromEntries(Object.entries(KINDS).map(([k, v]) => [v, k]));
export const kindOf = (k) => (k === 'asset' ? 'OUT' : KINDS[k]);
export const NEW = { out: 'Money out', in: 'Money in', move: 'Moved between accounts', private: 'Not paid by the company', asset: 'Asset bought', journal: 'Journal' };
const LEAD = { out: 'For a cost or another payment without a bill. A purchase whose bill comes later is entered under Bills.', in: 'For money that belongs to no invoice of the company, for example interest or a sale in cash.',
  move: 'For money that went from one account of the company to another, also the payment of a credit card.', private: 'For a purchase of the company that a person paid. The company owes the amount to this person.',
  asset: 'For something that is used for years. It goes into the register of assets with its class and its first day of use.', journal: 'For an entry with debit and credit. Both sides must be equal.' };
export const BY = { LAST: 'The account is proposed as it was the last time.', AI: 'The account is proposed by the AI.', PARTY: 'The account is the usual one of this supplier.' };
export const GROUPS = { ASSET: 'Assets', LIABILITY: 'Liabilities', EQUITY: 'Equity', INCOME: 'Income', EXPENSE: 'Costs' };
const TAX = { IN: [['', 'Not a sale'], ['0', 'A sale without GST/HST']], OUT: [['', 'No GST/HST']] };
const RATES = [['5', '5 % in the amount'], ['13', '13 % in the amount'], ['14', '14 % in the amount'], ['15', '15 % in the amount'], ['AMOUNT', 'Another amount']];
export const SOURCE = { OWN: 'Own rate', STATEMENT: 'Bank statement', BANK_OF_CANADA: 'Bank of Canada' };
const WHO = { IN: 'Received from', OUT: 'Paid to', PRIVATE: 'Bought from' };
const SPREAD = { IN: 'For income of several months, for example a service for a year. The part of the time after the year-end is moved to the next year with the year-end entries.', OUT: 'For a cost of several months, for example an insurance for a year. The part of the time after the year-end is moved to the next year with the year-end entries.' };
const NOBODY = 'Nobody of the lists';
export const formLabels = () => [NEW, LEAD, BY, GROUPS, SOURCE, WHO, SPREAD].flatMap((x) => Object.values(x)).concat(NOBODY, 'The owner', TAX.IN.concat(TAX.OUT, RATES).map((x) => x[1]));

export const money = (cur, v) => `${cur} ${v}`;
export const formOf = (ctx, kind, action, body, more = '') => `<form method="post" action="/app/entries/${kind}/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
export const facts = (rows, cls = '') => `<dl${cls ? ` class="${cls}"` : ''}>${rows.filter(([, v]) => v).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('')}</dl>`;
export const tick = (name, on, label, value = 'YES', own = false) => `<label class="tick"><input type="checkbox" name="${name}" value="${e(value)}"${on ? ' checked' : ''}><span${own ? ' translate="no"' : ''}>${own ? e(label) : label}</span></label>`;
export const booksHtml = (ctx) => `<p class="notice"><span>The books of this company are kept in another program. Entries are made there.</span> <a href="${ctx.base}/bookkeeping">Bank lines</a></p>`;

const HEAD = ['day', 'what', 'account', 'to', 'amount', 'to_amount', 'currency', 'person', 'party', 'no_paper', 'note'];
const PART = ['account', 'amount', 'tax', 'gst', 'tag', 'note', 'from', 'to', 'category', 'class', 'in_service', 'name'];
const SIDE = ['account', 'debit', 'credit', 'currency', 'foreign', 'rate', 'source', 'party', 'tag', 'note'];
const fieldsOf = (kind) => (kind === 'journal' ? SIDE : PART);
const most = (kind) => (kind === 'journal' ? 200 : 50);
const least = (kind) => (kind === 'journal' ? 2 : 1);
const first = (typed, k) => String(typed?.[k]?.[0] ?? '').trim();
export const idOf = (form, k) => (UUID_RE.test(get(form, k)) ? get(form, k).toLowerCase() : '');

// ------------------------------------------------------------------------------------------------------ what stands in the form
// The content under the names of the form. What was typed stands as it was typed; what a bank line shows is never typed over. The amount of the only part stays empty: it follows the whole amount.
function flat(ctx, r) {
  const typed = ctx.keep;
  const fixed = new Set(r.fixed ?? []);
  const items = r.items ?? [];
  const out = Object.fromEntries(HEAD.map((k) => [k, fixed.has(k) || !typed ? r.values?.[k] ?? '' : typed[k] ? typed[k][0] : k === 'no_paper' && typed.paper_on ? '' : r.values?.[k] ?? '']));
  out.files = typed?.files_on ? typed.files ?? [] : r.values?.files ?? [];
  const keys = typed?.line ?? items.map((_, i) => `k${i + 1}`);
  out.line = keys.length ? keys : ['k1'];
  out.filled = [];
  out.line.forEach((k, i) => {
    for (const f of fieldsOf(ctx.kind)) out[`${k}.${f}`] = typed ? typed[`${k}.${f}`]?.[0] ?? '' : f === 'amount' && keys.length < 2 ? '' : items[i]?.[f] ?? '';
    const cur = ctx.kind === 'journal' && !out[`${k}.currency`] ? r.choices?.accounts?.find((a) => a.id === out[`${k}.account`])?.currency : '';
    if (cur) { out[`${k}.currency`] = cur; out.filled.push(`${k}.currency`); }  // an account in another currency takes only this one
  });
  return out;
}
const faultsOf = (r, keys, extra = []) => [...(r.faults ?? []), ...extra].map((f) => {
  const m = String(f.field).match(/^(?:parts|lines)_([0-9]+)_([a-z_]+)$/);
  return m && keys[m[1] - 1] ? { ...f, field: `${keys[m[1] - 1]}.${m[2]}` } : f;
});
// While a person has not pressed yet, only what was filled in is found wrong; an empty field is asked for at the press
const softly = (list, t) => list.filter((f) => !t.filled.includes(f.field) && (['parts', 'lines', 'files'].includes(f.field) || String(t[f.field] ?? '') !== ''));

// The same, as the database takes it. An empty field goes as null, so that a stored value is cleared
export function valuesOf(kind, typed) {
  const v = Object.fromEntries(HEAD.filter((k) => typed[k]).map((k) => [k, first(typed, k) || null]));
  if (typed.paper_on) v.no_paper = first(typed, 'no_paper') || null;
  if (typed.files_on) v.files = typed.files ?? [];
  if (kind === 'move') return v;
  const keys = (typed.line ?? ['k1']).slice(0, most(kind) + 1);
  const rows = keys.map((k) => Object.fromEntries(fieldsOf(kind).filter((f) => first(typed, `${k}.${f}`) && !(f === 'amount' && keys.length < 2) && !(f === 'gst' && first(typed, `${k}.tax`) !== 'AMOUNT')).map((f) => [f, first(typed, `${k}.${f}`)])));
  return { ...v, [kind === 'journal' ? 'lines' : 'parts']: rows };
}
export const askFor = (kind, form, typed) => ({ view: 'FORM', ...(idOf(form, 'id') ? { id: idOf(form, 'id') } : { kind: KINDS[kind], ...(UUID_RE.test(first(typed, 'bank')) ? { line: first(typed, 'bank') } : {}) }), values: valuesOf(kind, typed) });
export const STEPS = ['add', 'drop', 'take'];
// a part more, a part less, or the bank line that shows the amount already
export function step(kind, form, typed) {
  const keys = typed.line ?? ['k1'];
  const next = Math.max(0, ...keys.map((x) => Number(String(x).replace(/^k/, '')) || 0)) + 1;
  if (get(form, 'add') && keys.length < most(kind)) {
    typed.line = [...keys, `k${next}`];
    typed.fresh_line = [`k${next}`];
  }
  if (get(form, 'drop') && keys.length > least(kind)) typed.line = keys.filter((k) => k !== get(form, 'drop'));
  if (typed.line?.length === 1) typed[`${typed.line[0]}.amount`] = [''];  // the only part takes the whole amount
  if (UUID_RE.test(get(form, 'take'))) { typed.bank = [get(form, 'take').toLowerCase()]; delete typed.separate; }
  for (const k of [...STEPS, 'live']) delete typed[k];
  return typed;
}

// ------------------------------------------------------------------------------------------------------ the parts of the form
const named = (ctx, a) => `${accountName(a, ctx.lang)}${a.currency && a.currency !== 'CAD' ? ` (${a.currency})` : ''}`;
// the accounts of the ledger under the names of their groups
export function accountField(ctx, t, name, label, list, firstText, o = {}) {
  const now = t.was(name);
  const one = (a) => `<option value="${e(a.id)}" translate="no"${a.id === now ? ' selected' : ''}>${e(named(ctx, a))}</option>`;
  const groups = [...new Set(list.map((a) => a.group))].map((g) => `<optgroup label="${GROUPS[g] ?? ''}">${list.filter((a) => a.group === g).map(one).join('')}</optgroup>`).join('');
  return t.wrap(name, label, `<select ${t.attrs(name, o)}><option value="">${firstText}</option>${o.more ?? ''}${groups}</select>`, o);
}
const lineTop = (ctx, k, shown, can) => `<div class="line-top"><b translate="no">${e(shown)}</b><span class="tools">${can ? `<button class="quiet tool" name="drop" value="${k}" formaction="/app/entries/${ctx.kind}/check" formnovalidate data-live aria-label="Take the line away" title="Take the line away">${icon('no')}</button>` : ''}</span></div>`;

// one part: what the money was for. An account of things that are used for years asks for the class and the first day of use
function partHtml(ctx, t, r, k, i, many) {
  const x = r.items?.[i] ?? {};
  const f = (y) => `${k}.${y}`;
  const side = r.kind === 'IN' ? 'IN' : 'OUT';
  const cur = r.figures?.currency ?? '';
  const only = ctx.asset ? r.choices.accounts.filter((a) => a.asset || a.id === t.was(f('account'))) : [];
  const list = only.length ? only : r.choices.accounts;
  const chosen = r.choices.accounts.find((a) => a.id === t.was(f('account')));
  const asks = side === 'OUT' ? chosen?.asset : null;
  // the class that belongs to the account stands there until a person writes another one
  const follow = (y, now) => { const v = t.was(f(y)); return !v || v === first(ctx.keep, f(`${y}_was`)) ? now ?? '' : v; };
  const cls = asks ? follow('class', asks.class) : '';
  const cat = asks ? follow('category', asks.category) : '';
  const asset = !asks ? '' : `<div class="wide question asset" id="asset-${k}"><b>This is used for years</b><p class="hint">It goes into the register of assets with its class and its first day of use. The CPA counts the depreciation from there.</p><div class="fields">${dateField(t, f('in_service'), 'First day of use', { check: 'NEED:use' })}`
    + `${asks.needs_class ? t.wrap(f('class'), 'Class for the tax (CCA)', `<input type="text" ${t.attrs(f('class'), { check: 'NEED:cca CLASS', mode: 'decimal' })} maxlength="6" autocomplete="off" value="${e(cls)}">${hidden(f('class_was'), asks.class ?? '')}`, { hint: 'For example 50 for computers, 8 for furniture, 10 for vehicles' }) : ''}`
    + `${t.wrap(f('category'), 'Kind', `<select ${t.attrs(f('category'))}>${Object.entries(CATEGORY).map(([v, s]) => `<option value="${v}"${v === cat ? ' selected' : ''}>${s}</option>`).join('')}</select>${hidden(f('category_was'), asks.category)}`)}${t.line(f('name'), 'Name in the register', 120, { hint: 'If left empty, the words of the transaction' })}</div></div>`;
  const spread = chosen?.group === (side === 'IN' ? 'INCOME' : 'EXPENSE') ? `<details class="wide" id="spread-${k}"${['from', 'to'].some((y) => t.was(f(y)) || t.fault.has(f(y))) ? ' open' : ''}><summary>Spread over months</summary><p class="hint">${SPREAD[side]}</p><div class="fields">${dateField(t, f('from'), 'First day')}${dateField(t, f('to'), 'Last day')}</div></details>` : '';
  const amount = many ? t.line(f('amount'), 'Amount with GST/HST', 24, { check: 'PART', mode: 'decimal', place: t.was(f('amount')) ? '' : x.gross ?? '', hint: 'One part may stay empty; it takes the rest' }) : '';
  const taxed = (r.gst?.registered || t.was(f('tax'))) && (!chosen || ['ASSET', side === 'IN' ? 'INCOME' : 'EXPENSE'].includes(chosen.group) || t.was(f('tax')));
  const tax = taxed ? t.choose(f('tax'), 'GST/HST', [...TAX[side], ...RATES]) + (t.was(f('tax')) === 'AMOUNT' ? t.line(f('gst'), 'GST/HST in it', 24, { check: 'AMOUNT', mode: 'decimal' }) : '') : '';
  return `<fieldset class="line" id="line-${k}"${first(ctx.keep, 'fresh_line') === k ? ' data-fresh' : ''}><legend class="vh">Part</legend>${hidden('line', k)}${many ? lineTop(ctx, k, x.gross ? money(cur, x.gross) : '', true) : ''}`
    + `<div class="fields" id="fields-${k}">${accountField(ctx, t, f('account'), side === 'IN' ? 'Income or other account' : 'Cost or other account', list, 'Choose an account', { check: 'NEED:cost' })}${amount}${tax}${many ? t.line(f('note'), 'What it is', 300) : ''}${t.line(f('tag'), 'Tag', 60, { hint: 'For the company only, for example a project', list: 'tags' })}${asset}${spread}</div></fieldset>`;
}
// one line of a journal: an account with a debit or a credit
function sideHtml(ctx, t, r, k, can) {
  const f = (y) => `${k}.${y}`;
  const chosen = r.choices.accounts.find((a) => a.id === t.was(f('account')));
  const open = (list) => (list.some((y) => t.was(f(y)) || t.fault.has(f(y))) ? ' open' : '');
  const name = names('currency', ctx.lang);
  const foreign = `<details class="wide" id="foreign-${k}"${open(['currency', 'foreign', 'rate', 'source'])}><summary>In another currency</summary><div class="fields">${t.choose(f('currency'), 'Currency', [['', 'Canadian dollars'], ...r.choices.currencies.filter((c) => c !== 'CAD').map((c) => [c, `${c} ${name(c)}`, true])])}${t.line(f('foreign'), 'Amount in this currency', 24, { check: 'AMOUNT', mode: 'decimal' })}`
    + `${t.line(f('rate'), 'Rate', 16, { mode: 'decimal', hint: 'Canadian dollars for one unit' })}${t.choose(f('source'), 'Where the rate comes from', [['', 'Choose the source'], ...Object.entries(SOURCE)])}</div></details>`;
  const more = `<details class="wide" id="more-${k}"${open(['party', 'tag', 'note'])}><summary>Name, tag and note</summary><div class="fields">${t.line(f('party'), 'Customer, supplier or person', 120)}${t.line(f('tag'), 'Tag', 60, { list: 'tags' })}${t.line(f('note'), 'Note', 300, { wide: true })}</div></details>`;
  return `<fieldset class="line" id="line-${k}"${first(ctx.keep, 'fresh_line') === k ? ' data-fresh' : ''}><legend class="vh">Line</legend>${hidden('line', k)}${lineTop(ctx, k, chosen ? named(ctx, chosen) : '', can)}`
    + `<div class="fields" id="fields-${k}">${accountField(ctx, t, f('account'), 'Account', r.choices.accounts, 'Choose an account', { check: 'NEED:cost', wide: true })}${t.line(f('debit'), 'Debit', 24, { check: 'AMOUNT', mode: 'decimal' })}${t.line(f('credit'), 'Credit', 24, { check: 'AMOUNT', mode: 'decimal' })}${foreign}${more}</div></fieldset>`;
}
function listHtml(ctx, t, r) {
  if (r.kind === 'MOVE') return '';
  const keys = t.all('line');
  const journal = r.kind === 'JOURNAL';
  const many = keys.length > 1;
  const name = journal ? 'lines' : 'parts';
  const wrong = t.fault.get(name);
  const add = `<button class="quiet" name="add" value="1" formaction="/app/entries/${ctx.kind}/check" formnovalidate data-live>${icon('edit')}${journal ? 'Add a line' : many ? 'Add a part' : 'Divide it into parts'}</button>`;
  return `<section class="part" id="lines"><h3>${journal ? 'Debit and credit' : r.kind === 'IN' ? 'What it came for' : 'What it was for'}</h3>${keys.map((k, i) => (journal ? sideHtml(ctx, t, r, k, keys.length > 2) : partHtml(ctx, t, r, k, i, many))).join('')}${wrong ? `<p class="msg" id="m-${name}">${e(wrong)}</p>` : ''}<div class="row" id="lines-more">${keys.length < most(ctx.kind) ? add : ''}</div></section>`;
}
function filesHtml(ctx, t, r) {
  const chosen = new Set(t.all('files'));
  const list = r.choices.files ?? [];
  const wrong = t.fault.get('files');
  return `<details class="wide" id="files"${chosen.size || wrong ? ' open' : ''}><summary>Papers${chosen.size ? ` <small>${chosen.size}</small>` : ''}</summary>${hidden('files_on', '1')}${list.length ? `<p class="hint">At most 20 files. They come from the Inbox.</p><div class="files-of">${list.map((x) => tick('files', chosen.has(x.id), x.name, x.id, true)).join('')}</div>` : '<p class="hint">No file of this company is there yet. Put it into the Inbox first.</p>'}${wrong ? `<p class="msg" id="m-files">${e(wrong)}</p>` : ''}</details>`;
}
// who gave or got the money, from the lists of suppliers and customers
export function partyField(t, label, list, more = '', o = {}) {
  const now = t.was('party');
  const group = (kind, title) => { const xs = list.filter((x) => x.kind === kind); return xs.length ? `<optgroup label="${title}">${xs.map((x) => `<option value="${e(x.id)}" translate="no"${x.id === now ? ' selected' : ''}>${e(x.name)}</option>`).join('')}</optgroup>` : ''; };
  const order = list[0]?.kind === 'CUSTOMER' ? [['CUSTOMER', 'Customers'], ['SUPPLIER', 'Suppliers']] : [['SUPPLIER', 'Suppliers'], ['CUSTOMER', 'Customers']];
  return t.wrap('party', label, `<select ${t.attrs('party')}><option value="">${o.first ?? NOBODY}</option>${more}${order.map(([k, title]) => group(k, title)).join('')}</select>`, o);
}
// day, account, amount and party. What a bank line shows stands there as a fact
function headHtml(ctx, t, r) {
  const { kind } = r;
  const c = r.choices ?? {};
  const fixed = new Set(r.fixed ?? []);
  const of = (id) => c.money?.find((a) => a.id === id);
  const cur = of(t.was('account'))?.currency;
  const cur2 = of(t.was('to'))?.currency;
  const free = (k, html) => (fixed.has(k) ? '' : html);
  const options = (c.money ?? []).map((a) => [a.id, named(ctx, a), true]);
  const other = cur && cur !== 'CAD' ? `<span>In the currency of the account:</span> <span translate="no">${e(cur)}</span>` : '';
  const amount = (name, label, hint = '') => free(name, t.line(name, label, 24, { check: 'AMOUNT:above', mode: 'decimal', hint }));
  const money_ = kind === 'JOURNAL' ? '' : kind === 'PRIVATE'
    ? t.choose('person', 'Who paid', [['', 'Choose the person'], ...(c.persons ?? []).map((p) => [p.key, p.name, p.key !== 'OWNER'])], { check: 'NEED:person' }) + amount('amount', 'Amount with GST/HST') + t.choose('currency', 'Currency', (c.currencies ?? []).map((x) => [x, `${x} ${names('currency', ctx.lang)(x)}`, true]), { first: 'CAD' })
    : kind === 'MOVE' ? free('account', t.choose('account', 'From account', [['', 'Choose the account of the money'], ...options], { check: 'NEED:account' })) + free('to', t.choose('to', 'To account', [['', 'Choose the account of the money'], ...options], { check: 'NEED:account' }))
      + amount('amount', 'Amount', other) + (cur && cur2 && cur !== cur2 ? amount('to_amount', 'Amount that arrives', `<span>In the currency of the account:</span> <span translate="no">${e(cur2)}</span>`) : '')
      : free('account', t.choose('account', kind === 'IN' ? 'Into account' : 'From account', [['', 'Choose the account of the money'], ...options], { check: 'NEED:account' })) + amount('amount', kind === 'IN' ? 'Amount received' : 'Amount with GST/HST', other);
  const shown = fixed.size ? `<div class="notice" id="from-bank"><p>The bank statement shows these. They are not typed over.</p>${facts([['Day', fixed.has('day') ? data(t.was('day')) : ''], [kind === 'MOVE' ? 'From account' : 'Account', fixed.has('account') ? data(named(ctx, of(t.was('account')) ?? { name: '' })) : ''], ['Amount', fixed.has('amount') ? data(money(cur ?? '', r.figures?.amount ?? t.was('amount'))) : ''],
    ['To account', fixed.has('to') ? data(named(ctx, of(t.was('to')) ?? { name: '' })) : ''], ['Amount that arrives', fixed.has('to_amount') ? data(money(cur2 ?? '', r.figures?.to_amount ?? t.was('to_amount'))) : '']], 'facts-of')}</div>` : '';
  const what = t.line('what', kind === 'JOURNAL' ? 'What the entry is for' : 'What it is', 200, { check: kind === 'JOURNAL' ? 'NEED:for' : '', wide: true });
  const party = WHO[kind] ? partyField(t, WHO[kind], c.parties ?? [], '', { hint: kind === 'IN' ? '' : `<a href="${ctx.base}/records?kind=suppliers&amp;new=1" target="_blank" rel="noopener">Add a supplier</a>` }) : '';
  const paper = kind === 'MOVE' ? '' : `${hidden('paper_on', '1')}${tick('no_paper', t.was('no_paper') === 'YES', 'There is no paper and none will come')}`;
  return `${shown}<section class="part"><div class="fields" id="head">${free('day', dateField(t, 'day', 'Day', { check: 'NEED:day' }))}${money_}${party}${what}${t.area('note', 'Note', 1000, { rows: 2 })}${filesHtml(ctx, t, r)}</div>${paper}</section>`;
}
// the same money may stand here already: as a bank line that waits, recorded by hand, or as an open invoice
function sameHtml(ctx, r) {
  const other = tick('separate', first(ctx.keep, 'separate') === 'YES', 'No, this is other money');
  const said = (x) => [x.day, x.amount, x.account, x.says].filter(Boolean).join(' · ');
  if (ctx.items?.length) {
    const to = (x) => (x.kind === 'BOOKING' ? ctx.at({ id: x.id }) : settleLink(ctx.base, { side: (x.kind === 'PAYMENT') === (r.kind === 'IN') ? 'INCOME' : 'EXPENSE', id: x.id }));
    return `<div class="notice warn same" id="entry-same"><p>This amount is recorded already and waits for its proof by the bank. Open it and take the bank line there.</p>${ctx.items.map((x) => `<p class="row">${link(to(x), 'Open it', 'link')}<span translate="no">${e([x.day, x.number, x.customer].filter(Boolean).join(' · '))}</span></p>`).join('')}${other}</div>`;
  }
  const fits = r.fits?.length && !r.id ? `<div class="notice warn same" id="entry-same"><p>The bank statement shows this amount already. Take the bank line, then the transaction is proved at once.</p>${r.fits.map((x) => `<p class="row">${r.kind === 'JOURNAL' ? link(ctx.at({ line: x.line }), 'Open this bank line', 'link') : `<button class="quiet" name="take" value="${e(x.line)}" formaction="/app/entries/${ctx.kind}/check" formnovalidate data-live>${icon('yes')}Take this bank line</button>`}<span translate="no">${e(said(x))}</span></p>`).join('')}${other}</div>` : '';
  const bills = r.bills?.length ? `<div class="notice same" id="entry-bills"><p>${r.kind === 'IN' ? 'An open invoice has exactly this amount.' : 'An open bill has exactly this amount.'}</p>${r.bills.map((x) => `<p class="row">${link(settleLink(ctx.base, { side: r.kind === 'IN' ? 'INCOME' : 'EXPENSE', fresh: 'payment', line: r.line?.line, invoice: x.id }), r.kind === 'IN' ? 'It pays this invoice' : 'It pays this bill', 'yes')}<span translate="no">${e([x.number, x.customer, x.day].filter(Boolean).join(' · '))}</span></p>`).join('')}</div>` : '';
  return fits + bills;
}
// the figures of the database, and what stands in the books afterwards
function besideHtml(ctx, r) {
  const f = r.figures ?? {};
  const cad = (v) => money('CAD', v);
  if (r.kind === 'JOURNAL') {
    const even = !worth(r.difference);
    return `<aside class="beside"><section class="panel"><h3>What is booked</h3><dl class="sums">${sumsHtml([['Debit', cad(r.debit ?? '0.00')], ['Credit', cad(r.credit ?? '0.00')], ['Difference', cad(r.difference ?? '0.00'), 'total']])}</dl><p class="hint">${even ? 'Both sides are equal.' : r.higher === 'DEBIT' ? 'The debit is higher.' : 'The credit is higher.'}</p></section></aside>`;
  }
  const two = f.to_amount && (f.to_amount !== f.amount || f.to_currency !== f.currency);
  const head = f.amount ? [['Amount', money(f.currency, f.amount), 'total'], ...(two ? [['Amount that arrives', money(f.to_currency, f.to_amount)]] : []), ...(f.cad ? [['Value in CAD', cad(f.cad), 'soft']] : []), ...(f.rate ? [['Rate', String(f.rate), 'soft']] : [])] : [];
  const rows = (r.items ?? []).filter((x) => x.net && x.account_name).map((x) => [accountName({ name: x.account_name, names: x.account_names }, ctx.lang), cad(x.net), '', true]);
  const tax = [...(f.hst ? [['GST/HST to claim or owed', cad(f.hst), '']] : []), ...(f.cost_hst ? [['GST/HST in the cost', money(f.currency, f.cost_hst), 'soft']] : [])];
  const hint = f.hst && r.kind !== 'IN' ? '<p class="hint">The GST/HST counts in the return when a complete invoice is there.</p>' : '';
  const paper = f.paper === 'MISSING' ? '<p class="hint">The paper is missing. The transaction stands in the list of missing papers until it is there.</p>' : '';
  return `<aside class="beside"><section class="panel"><h3>What is booked</h3>${head.length ? `<dl class="sums">${sumsHtml(head)}</dl>${f.source ? `<p class="hint">${SOURCE[f.source] ?? ''}</p>` : ''}` : '<p class="hint">The figures stand here as soon as day, account and amount are there.</p>'}${rows.length ? `<h4>In the books</h4><dl class="sums">${sumsHtml([...rows, ...tax])}</dl>` : ''}${hint}${paper}</section></aside>`;
}
export const worth = (n) => Number(String(n ?? '0').replaceAll(',', ''));
export const reasonField = (t, value) => t.wrap('reason', 'Reason', `<input type="text" ${t.attrs('reason', { check: 'NEED:why' })} maxlength="400" autocomplete="off" value="${e(value)}">`, { wide: true });

// The whole form, also as the answer to what is typed in it: the script of the page puts the new one over the old one. A part that comes and goes has an id, so that
// the parts around it are known again and the field in which the person is stays the same.
// ctx.keep: what was typed, or null; ctx.more: faults that only the press finds; ctx.items: what is recorded already
export function formHtml(ctx, r, { live = false } = {}) {
  const values = flat(ctx, r);
  const list = faultsOf(r, values.line, ctx.more ?? []);
  const t = formTools({ faults: ctx.pressed && !live ? list : softly(list, values) }, values);
  const change = !!r.id;
  const key = change ? hidden('id', r.id) + hidden('version_no', first(ctx.keep, 'version_no') || r.version_no) : hidden('new_id', first(ctx.keep, 'new_id') || crypto.randomUUID()) + (r.line ? hidden('bank', r.line.line) : '');
  const shut = r.may && r.own_books ? '' : ' disabled';
  // a change says why; a new entry only when its year was reviewed or filed
  const asks = change || first(ctx.keep, 'ask_reason') || t.fault.has('reason');
  const reason = asks ? `<section class="part" id="why"><h3>${change ? 'Why it is changed' : 'Why it is entered now'}</h3>${hidden('ask_reason', '1')}<div class="fields">${reasonField(t, first(ctx.keep, 'reason'))}</div></section>` : '';
  const tags = `<datalist id="tags">${(r.choices.tags ?? []).map((x) => `<option value="${e(x)}">`).join('')}</datalist>`;
  return formOf(ctx, ctx.kind, change ? 'change' : 'record', `<button class="vh" tabindex="-1" aria-hidden="true"${shut}>Save</button>${key}${ctx.asset ? hidden('asset', '1') : ''}`
    + `<div class="settle" id="settle"><div class="write" id="settle-write">${OFFLINE}${headHtml(ctx, t, r)}${sameHtml(ctx, r)}${listHtml(ctx, t, r)}${reason}${tags}</div>${besideHtml(ctx, r)}</div>`
    + `<div class="save"><button${shut}>${icon('save')}${change ? 'Save the change' : 'Record it'}</button><button class="quiet" data-count formaction="/app/entries/${ctx.kind}/check" formnovalidate>${icon('refresh')}Count anew</button>${link(change ? ctx.at({ id: r.id }) : ctx.at({}), 'Close', 'no')}</div>`,
  ' data-form data-settle autocomplete="off" novalidate');
}
// The form with its title, the choice of the kind and, for a bank line, what the statement shows
export function editHtml(ctx, r) {
  const on = ctx.asset ? 'asset' : PAGE[r.kind];
  const list = r.line ? [r.line.incoming ? 'in' : 'out', 'move'] : Object.keys(NEW);
  const title = r.id ? `<span>Change the transaction</span> <span translate="no">${e(r.ref ?? '')}</span>` : r.copy ? `<span>Copy of</span> <span translate="no">${e(r.copy)}</span>` : 'Enter a transaction';
  const strip = r.id || r.copy ? '' : `<p class="parts small">${list.map((k) => `<a href="${e(ctx.at({ fresh: k, line: r.line?.line }))}"${k === on ? ' aria-current="true"' : ''}>${NEW[k]}</a>`).join('')}</p>`;
  const bank = r.line ? `<p class="says"><b translate="no">${e(r.line.says ?? '')}</b></p>` : '';
  const lead = r.copy ? '<p class="lead">The day is today and no paper is taken over.</p>' : r.id ? '' : `<p class="lead">${LEAD[on]}</p>`;
  return `<section class="record"><h2>${title}</h2>${r.own_books ? '' : booksHtml(ctx)}${strip}${bank}${lead}${r.proposed ? `<p class="hint">${BY[r.proposed] ?? ''}</p>` : ''}${formHtml(ctx, r)}</section>`;
}
