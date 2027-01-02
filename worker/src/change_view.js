// The page "Change to own books" (TFAI-DEC-NEXT-007; R-269; F-507, F-510, F-511): the fiscal year, the trial balance of its last day before, the accounts, the open invoices and bills, and
// the checks; then one press opens the books, and it can be taken back while nothing else is booked. It can be left at every step. Every figure, proposal and check is the database's.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { CHANGE_STEPS, greyFields } from './role_view.js';
import { accountName, bookParts, formTools, kept, link } from './trade_view.js';
import { OFFLINE, dateField, sumsHtml } from './paper_view.js';
import { settleRefusal } from './settle_view.js';
import { entryLink } from './entry_view.js';
import { GROUPS, facts, reasonField } from './entry_form.js';
import { driveFile } from './files_view.js';
import { accountsLink } from './accounts_view.js';

const STEPS = { WAVE: [['year', 'Fiscal year'], ['trial', 'Trial balance'], ['accounts', 'Accounts'], ['papers', 'Open invoices and bills'], ['checks', 'Checks']], NEW: [['year', 'Fiscal year'], ['new', 'Bank accounts and shares'], ['checks', 'Checks']] };
const BOOKS = { WAVE: 'The books were kept in Wave or another program', NEW: 'A new company without earlier books' };
const WHY = { OWN: 'Kept here', WAVE: 'Reports of the earlier program cover it', CLOSED: 'Closed', FILED: 'The return is filed', REVIEWED: 'Marked as reviewed', WITHDRAWN: 'No longer in the settings' };
const CHOSEN = { OWN: 'The books are kept here already.', WAVE: 'Reports of the earlier program reach into this fiscal year.', CLOSED: 'This fiscal year is closed.', FILED: 'The return of this fiscal year is filed.', REVIEWED: 'This fiscal year is marked as reviewed.', WITHDRAWN: 'This fiscal year is no longer in the settings.' };
const TRIAL = { READ: ['Read', ' accepted'], UNEQUAL: ['The two sides differ', ' rejected'], STOPPED: ['Not taken over', ' rejected'], WAITING: ['Waits for the confirmation', ' waiting'], MISSING: ['Not here yet', ' waiting'] };
const NEXT = { UNEQUAL: 'Correct the trial balance in the earlier program, or download it again, and import it anew.', STOPPED: 'The trial balance was read, but it was not taken over. The reason stands on the page Import the year.', WAITING: 'The trial balance was read from a picture. Confirm it on the page Import the year.', MISSING: 'Download it from the earlier program as CSV or PDF and import it.' };
const BASIS = { CHOSEN: 'Chosen', MATCH: 'As before', PURPOSE: 'By what it is for', BANK: 'By the bank account', NAME: 'Same name', WORDS: 'By its name', CODE: 'Same CRA code', NEW: 'New, under its own name' };
const SIDES = {
  INCOME: { key: 'income', title: 'Open invoices of customers', who: 'Customer', none: 'No open invoice.', report: 'The report of the overdue and open invoices (aged receivables) is not here. Import it, or enter the invoices by hand.', edit: 'Correct the open invoices', account: 'Customers owe us' },
  EXPENSE: { key: 'expense', title: 'Open bills of suppliers', who: 'Supplier', none: 'No open bill.', report: 'The report of the overdue and open bills (aged payables) is not here. Import it, or enter the bills by hand.', edit: 'Correct the open bills', account: 'We owe suppliers' },
};
const FROM = { KNOWN: 'From the invoices that are here and were not paid by that day.', AGING: 'From the report of the earlier program.', PERSON: 'Corrected by a person.' };
const MISSING = { party: 'Name missing', day: 'Day missing', amount: 'Amount missing', cad: 'Value in Canadian dollars missing' };
const BANKS = { OK: ['Equal', ' accepted'], NOTE: ['Stays as a question', ' waiting'], STOP: ['Stops the change', ' rejected'] };
const CHECK = { OK: ['In order', ' accepted'], NOTE: BANKS.NOTE, STOP: BANKS.STOP };
const CHECKS = { YEAR: 'The fiscal year can be taken', TRIAL: 'Both sides of the trial balance are equal', ACCOUNTS: 'Every account has its place here', INVOICES: 'The open invoices equal the account "Customers owe us"', BILLS: 'The open bills equal the account "We owe suppliers"',
  BANK: 'The balance of each bank account and card equals its first statement', PRIOR: 'The balances equal the closing balances of the year before in this system', CLARIFY: 'Nothing stands on "To be clarified"', CODES: 'Every account has a CRA code' };
const DONE = { start: 'The fiscal year is set. Go on with the next step.', accounts: 'The accounts are set.', papers: 'The list is saved.', again: 'The reports were read again.', cpa: 'The entry of the CPA is taken over.', left: 'The entry of the CPA is not added to the opening balances.', new: 'The entries are saved.',
  take: 'The books are kept here from now on.', undo: 'The change is taken back. The books are kept in the earlier program as before.', same: 'Nothing was changed.' };
const REASON = { OWN: 'the books are kept here already', TRIAL: 'the trial balance comes first', STOPS: 'the checks that are marked come first', ONE: 'one entry was booked after the change' };
const CODES = { 'E-STATE-TRANSITION': 'the page showed an older state. Look at it again', 'E-VALUE-CHANGED': 'the figures changed in the meantime. Look at the checks and press again', 'E-NOT-FOUND': 'it is no longer there' };
export const changeRefusal = (r) => (r?.code === 'E-CHANGE-OVER' ? (r.reason === 'BOOKED' ? (Number(r.number) === 1 ? REASON.ONE : `${Number(r.number)} entries were booked after the change`) : REASON[r.reason]) : CODES[r?.code]) ?? settleRefusal(r);
export const changeLabels = () => [BOOKS, WHY, CHOSEN, NEXT, BASIS, FROM, MISSING, CHECKS, DONE, REASON, CODES].flatMap((o) => Object.values(o)).concat(Object.values(STEPS).flat().map((x) => x[1]), [TRIAL, BANKS, CHECK, PLACED].flatMap((o) => Object.values(o)).map((x) => x[0]), Object.values(SIDES).flatMap((s) => Object.values(s).slice(1)), changeRefusal({ code: 'E-CHANGE-OVER', reason: 'BOOKED', number: 3 }));

// ------------------------------------------------------------------------------------------------------ the address
const EDIT = ['accounts', 'income', 'expense'];
export const changeQuery = (url) => (EDIT.includes(url.searchParams.get('edit')) ? { edit: url.searchParams.get('edit') } : {});
export const changeReads = () => [['change', 'change_over_get', {}]];
export const CHANGE_TITLE = 'Change to own books';

// ------------------------------------------------------------------------------------------------------ parts of the page
const cad = (n) => minor(n, 'CAD');
const fig = (n, cur = 'CAD') => `<span translate="no">${minor(n, cur)}</span>`;
const chip = ([says, cls]) => `<span class="state${cls}">${says}</span>`;
const fileOf = (ctx, id) => { const x = ctx.r.originals?.[id]; return x ? driveFile(x.file_id, x.name) : ''; };
const form = (ctx, step, body, more = '') => { const html = `<form method="post" action="/app/change/${step}"${more}>${ctx.head}${body}</form>`; return ctx.may ? html : greyFields(html); };
const checked = ' data-form novalidate';
// what stands in a form: the typed values of a refused press, else the stored ones
const tools = (ctx, name, stored, mark, faults) => formTools(ctx.typed?.form === name ? ctx.typed : faults ? { faults } : null, stored, mark);
const part = (id, title, body, state = '') => `<section class="part" id="${id}"><h2>${title}${state ? ` ${state}` : ''}</h2>${body}</section>`;
const imports = (ctx, day) => { const y = ctx.years.find((x) => x.end === day); return `${ctx.base}/import${y ? `?year=${e(y.name)}` : ''}`; };

// the first step: the year and the kind of the earlier books. Only a year that can be taken stands in the list
function startForm(ctx, now) {
  const { r } = ctx;
  const free = (r.years ?? []).filter((y) => !y.why);
  const t = tools(ctx, 'start', { first_day: now?.first_day ?? r.next_day ?? '', books: now?.kind ?? r.books ?? 'WAVE' }, 'start-');
  const not = (r.years ?? []).filter((y) => y.why);
  const others = not.length ? `<details class="part"><summary>Fiscal years that cannot be taken</summary><table><tr><th>Fiscal year</th><th>Reason</th></tr>${not.map((y) => `<tr><td><span translate="no">${e(y.fiscal_year)}</span> <small><span>${e(y.from)} to ${e(y.to)}</span></small></td><td>${WHY[y.why] ?? ''}</td></tr>`).join('')}</table></details>` : '';
  if (!free.length) {
    const says = r.next_day ? `The next possible day is ${r.next_day}. Add this fiscal year in the settings first.` : 'Add the fiscal year in the settings first.';
    return `<p class="notice warn">${e(says)}</p><p class="row">${link(`${ctx.base}/settings`, 'Open the settings', 'settings')}</p>${others}`;
  }
  const on = t.was('first_day');
  const wrong = free.some((y) => y.from === on) ? '' : `<option value="" selected>Choose a fiscal year</option>`;
  const years = t.wrap('first_day', 'First day of the books here', `<select ${t.attrs('first_day')}>${wrong}${free.map((y) => `<option value="${e(y.from)}" translate="no"${y.from === on ? ' selected' : ''}>${e(y.from)} (${e(y.fiscal_year)})</option>`).join('')}</select>`, { hint: 'The first day of a fiscal year that is not reviewed or closed' });
  return `${form(ctx, 'start', `${OFFLINE}<div class="fields">${years}${t.choose('books', 'Earlier books', Object.entries(BOOKS), { wide: true })}</div><div class="row"><button>${icon('yes')}${now ? 'Take this fiscal year' : 'Begin the change'}</button></div>`, checked)}${others}`;
}

// the second step: the trial balance of the last day before, as it was read
function trialHtml(ctx, p) {
  const t = p.trial ?? { state: 'MISSING' };
  const sums = t.debit_minor === undefined ? '' : `<dl class="sums">${sumsHtml([['Debit', cad(t.debit_minor)], ['Credit', cad(t.credit_minor)], ...(Number(t.difference_minor) ? [['Amount of the difference', cad(t.difference_minor), 'total']] : [])])}</dl>`;
  const file = t.source_id && fileOf(ctx, t.source_id) ? `<p><span>File:</span> ${fileOf(ctx, t.source_id)}</p>` : '';
  const todo = NEXT[t.state] ? `<p>${NEXT[t.state]}</p><p class="row">${link(imports(ctx, p.last_day), 'Import the year', 'file')}</p>` : '';
  return part('trial', 'Trial balance', `<p>Trial balance of ${e(p.last_day)}, the last day before the books here.</p>${file}${sums}${todo}`, chip(TRIAL[t.state] ?? TRIAL.MISSING));
}

// the third step: an account of the earlier books against one here. Open ones are asked for; the others stand in a table and can be changed
function accountSelect(t, name, accounts, lang) {
  const now = t.was(name);
  const one = (v, text, own = true) => `<option value="${e(v)}"${own ? ' translate="no"' : ''}${v === now ? ' selected' : ''}>${e(text)}</option>`;
  const of = (g) => accounts.filter((a) => a.group === g);
  return `<select ${t.attrs(name)}>${one('', 'Choose an account', false)}<optgroup label="New, under its own name">${Object.entries(GROUPS).map(([g, says]) => one(`NEW:${g}`, says, false)).join('')}</optgroup>${Object.entries(GROUPS).map(([g, says]) => (of(g).length ? `<optgroup label="${says}">${of(g).map((a) => one(a.account_id, accountName(a, lang) + (a.gifi_code ? ` (${a.gifi_code})` : ''))).join('')}</optgroup>` : '')).join('')}</select>`;
}
const isOpen = (x) => !x.ref && Number(x.amount_minor) !== 0;
const cpaPart = (x) => (Number(x.cpa_minor) ? `<small><span>Of it from the CPA:</span> ${fig(x.cpa_minor)}</small>` : '');
function accountsHtml(ctx, p) {
  const all = p.rows ?? [];
  if (!p.trial?.report_id) return part('accounts', 'Accounts', '<p class="hint">The accounts stand here as soon as the trial balance is read.</p>');
  const edit = ctx.q.edit === 'accounts' || ctx.typed?.form === 'accounts' && ctx.typed.values.all;
  const open = all.filter(isOpen);
  const rows = edit ? all : open;
  const foreign = (p.banks ?? []).filter((b) => b.account_id && b.currency !== 'CAD');
  const stored = Object.fromEntries([...rows.map((x, i) => [`account_${i + 1}`, x.value ?? '']), ...foreign.map((b, i) => [`foreign_${i + 1}`, b.typed ?? ''])]);
  const t = tools(ctx, 'accounts', stored, 'set-');
  const bad = (name) => (t.fault.has(name) ? `<span class="msg" id="m-set-${name}">${e(t.fault.get(name))}</span>` : '');
  const row = (x, i) => { const name = `account_${i + 1}`; return `<li class="share${t.fault.has(name) ? ' bad' : ''}"><label for="t-set-${name}"><b translate="no">${e(x.name)}</b>${x.code ? ` <small translate="no">${e(x.code)}</small>` : ''}${cpaPart(x)}</label><span class="open">${fig(x.amount_minor)}</span>${hidden(`key_${i + 1}`, x.key)}${accountSelect(t, name, ctx.r.accounts ?? [], ctx.lang)}${bad(name)}</li>`; };
  const money = (b, i) => { const name = `foreign_${i + 1}`; return `${hidden(`bank_${i + 1}`, b.account_id)}${t.line(name, `<span translate="no">${e(accountName(b, ctx.lang))} (${e(b.currency)})</span>`, 24, { check: 'PART', mode: 'decimal', hint: b.statement_minor === undefined ? '' : `The first statement shows ${minor(b.statement_minor, b.currency)}. Empty takes this amount.` })}`; };
  const ask = rows.length || foreign.length ? form(ctx, 'accounts', `${OFFLINE}${edit ? hidden('all', '1') : ''}${rows.length ? `<ul class="shares set-to">${rows.map(row).join('')}</ul>` : ''}`
    + `${foreign.length ? `<h3>Balances in another currency</h3><p class="hint">The trial balance is in Canadian dollars. Enter what each of these accounts held in its own currency on ${e(p.last_day)}.</p><div class="fields">${foreign.map(money).join('')}</div>` : ''}<div class="row"><button>${icon('save')}Save the accounts</button>${edit ? link(`${ctx.at}#accounts`, 'Back without a change', 'back') : ''}</div>`, checked) : '';
  const set = all.filter((x) => !isOpen(x));
  const table = !edit && set.length ? `<details class="part"${open.length ? '' : ' open'}><summary>${set.length === 1 ? 'One account has its place' : `${set.length} accounts have their place`}</summary><table class="wide"><tr><th>Account of the earlier books</th><th class="num">Balance, CAD</th><th>Account here</th><th>How it was found</th></tr>${set.map((x) => `<tr><td>${data(x.name)}${x.code ? ` <small translate="no">${e(x.code)}</small>` : ''}</td><td class="num">${fig(x.amount_minor)}${cpaPart(x) && `<br>${cpaPart(x)}`}</td><td>${x.own ? data(accountName({ name: x.own, names: x.names }, ctx.lang)) : ''}</td><td>${BASIS[x.basis] ?? ''}</td></tr>`).join('')}</table></details>` : '';
  const says = open.length ? `<p class="notice warn">${open.length === 1 ? 'One account needs a decision: choose the account here that takes its balance.' : `${open.length} accounts need a decision: choose the account here that takes each balance.`}</p>` : '<p>Each account of the earlier books has its place here. Income and costs of the earlier years go into the retained earnings.</p>';
  const change = edit || !ctx.may || !set.length ? '' : `<p class="row">${link(`${ctx.at}?edit=accounts#accounts`, 'Change the accounts', 'edit')}</p>`;
  return part('accounts', 'Accounts', `${says}${ask}${table}${change}`, chip(open.length ? CHECK.STOP : CHECK.OK));
}

// the fourth step: what customers and suppliers owe on the last day before, each invoice by itself
const FIELDS = ['party', 'number', 'day', 'due', 'currency', 'amount', 'cad', 'source_id'];
const MOST = 300;
const at = (n, f) => `rows_${n}_${f}`;
function papersEdit(ctx, p, side, s) {
  const typed = ctx.typed?.form === s.key ? ctx.typed.values : null;
  const count = typed ? Math.max(0, ...Object.keys(typed).map((k) => Number(k.match(/^rows_([0-9]+)_/)?.[1] ?? 0))) : Math.min(p.rows.length + 3, MOST);
  const stored = Object.fromEntries(p.rows.flatMap((x, i) => FIELDS.map((f) => [at(i + 1, f), f === 'cad' && x.rated ? '' : x[f] ?? ''])));
  const t = tools(ctx, s.key, stored, `${s.key}-`, p.faults);
  const one = (n) => `<fieldset class="line"><legend class="vh">Line</legend>${hidden(at(n, 'source_id'), t.was(at(n, 'source_id')))}<div class="fields">${t.line(at(n, 'party'), s.who, 120)}${t.line(at(n, 'number'), 'Number', 120)}${dateField(t, at(n, 'day'), 'Day')}${dateField(t, at(n, 'due'), 'Due date')}`
    + `${t.line(at(n, 'currency'), 'Currency', 3, { list: 'currencies', place: 'CAD' })}${t.line(at(n, 'amount'), 'Open amount', 24, { check: 'PART', mode: 'decimal' })}${t.line(at(n, 'cad'), 'Value in Canadian dollars', 24, { check: 'PART', mode: 'decimal', place: 'Only for another currency' })}</div></fieldset>`;
  return form(ctx, 'papers', `${OFFLINE}${hidden('side', side)}<p class="hint">A credit has a minus before its amount. Empty lines are left out; after saving there are new ones. For another currency the rate of the day counts when no value is entered.</p>${Array.from({ length: count }, (_, i) => one(i + 1)).join('')}<datalist id="currencies">${(ctx.r.currencies ?? []).map((c) => `<option value="${e(c)}"></option>`).join('')}</datalist><div class="row save"><button>${icon('save')}Save the list</button>${link(`${ctx.at}#${s.key}`, 'Back without a change', 'back')}</div>`, checked);
}
function papersHtml(ctx, plan, side) {
  const s = SIDES[side];
  const p = plan.papers?.[side] ?? { from: 'NONE', rows: [], faults: [] };
  const equal = Number(p.sum_minor) === Number(p.account_minor);
  const body = (html) => `<section class="part" id="${s.key}"><h3>${s.title}${plan.trial?.report_id ? ` ${chip(equal && !Number(p.missing) && !p.faults.length ? CHECK.OK : CHECK.STOP)}` : ''}</h3>${html}</section>`;
  if (ctx.q.edit === s.key || ctx.typed?.form === s.key) return body(papersEdit(ctx, p, side, s));
  const wrong = new Set(p.faults.map((f) => Number(f.field.split('_')[1])));
  const other = p.rows.some((x) => x.currency !== 'CAD');
  const row = (x, i) => `<tr><td>${data(x.party ?? '')}</td><td>${data(x.number ?? '')}${x.source_id && fileOf(ctx, x.source_id) ? `<br><small>${fileOf(ctx, x.source_id)}</small>` : ''}</td><td>${e(x.day ?? '')}</td><td>${e(x.due ?? '')}</td><td class="num" translate="no">${x.currency === 'CAD' ? '' : `${e(x.currency)} `}${minor(x.amount_minor, x.currency)}</td>${other ? `<td class="num">${x.currency === 'CAD' ? '' : fig(x.cad_minor)}${x.rated ? '<br><small>Rate of the day</small>' : ''}</td>` : ''}<td>${[...(x.missing ?? []).map((k) => MISSING[k]), ...(wrong.has(i + 1) ? ['Needs a correction'] : [])].filter(Boolean).map((k) => `<span class="state waiting">${k}</span>`).join(' ')}</td></tr>`;
  const table = p.rows.length ? `<table class="wide"><tr><th>${s.who}</th><th>Number</th><th>Day</th><th>Due date</th><th class="num">Open amount</th>${other ? '<th class="num">Value, CAD</th>' : ''}<th>State</th></tr>${p.rows.map(row).join('')}</table>` : p.from === 'NONE' && Number(p.account_minor) ? `<p>${s.report}</p><p class="row">${link(imports(ctx, plan.last_day), 'Import the year', 'file')}</p>` : `<p>${s.none}</p>`;
  const sums = plan.trial?.report_id ? `<dl class="sums">${sumsHtml([['Sum of this list', cad(p.sum_minor)], [`Account "${s.account}"`, cad(p.account_minor)], ...(equal ? [] : [['Amount of the difference', cad(Number(p.sum_minor) - Number(p.account_minor)), 'total']])])}</dl>` : '';
  const from = FROM[p.from] ? `<p class="hint"><span>${FROM[p.from]}</span>${p.source_id && fileOf(ctx, p.source_id) ? ` ${fileOf(ctx, p.source_id)}` : ''}</p>` : '';
  const acts = `${ctx.may ? link(`${ctx.at}?edit=${s.key}#${s.key}`, s.edit, 'edit') : ''}${p.from === 'PERSON' ? form(ctx, 'again', `${hidden('side', side)}<button class="quiet">${icon('refresh')}Read the reports again</button>`) : ''}`;
  return body(`${from}${table}${sums}${acts ? `<div class="row acts">${acts}</div>` : ''}`);
}

// a new company: its bank accounts, what the shares cost, and the beginning of the invoice numbers
function newHtml(ctx, p) {
  const series = ctx.r.series ?? {};
  const t = tools(ctx, 'new', { shares: Number(p.shares_minor) ? cad(p.shares_minor) : '', income: p.series?.income ?? series.INCOME?.prefix ?? '', expense: p.series?.expense ?? series.EXPENSE?.prefix ?? '' }, 'new-');
  const beginning = (name, label) => { const x = series[name.toUpperCase()]; return x?.used && !t.fault.has(name) ? `<div class="field"><span>${label}</span><span class="fixed" translate="no">${e(x.prefix)}</span><span class="hint">Numbers with this beginning were given, so it stays.</span></div>` : t.line(name, label, 6); };
  const banks = (p.banks ?? []).filter((b) => b.account_id);
  const list = banks.length ? `<ul class="files">${banks.map((b) => `<li><div><b translate="no">${e(accountName(b, ctx.lang))}</b> <span translate="no">${e(b.currency)}</span></div>${chip(BANKS[b.state] ?? BANKS.NOTE)}</li>`).join('')}</ul>` : '<p>The company has no bank account yet.</p>';
  return part('new', 'Bank accounts and shares', `<h3>Bank accounts and cards</h3>${list}<p class="row">${link(`${ctx.base}/settings`, 'Add an account in the settings', 'settings')}</p>`
    + form(ctx, 'new', `${OFFLINE}<div class="fields">${t.line('shares', 'Price of the shares that were issued', 24, { check: 'AMOUNT', mode: 'decimal', hint: 'The owner owes this amount until it arrives on a bank account. Empty means 0.00.' })}${beginning('income', 'Beginning of the numbers for sales')}${beginning('expense', 'Beginning of the numbers for purchases')}</div><div class="row"><button>${icon('save')}Save</button></div>`, checked));
}

// ------------------------------------------------------------------------------------------------------ the checks, each with its figures
const count = (n, one, many) => (Number(n) === 1 ? one : many(Number(n)));
function bankSays(ctx, b) {
  const [here, there] = [minor(b.books_minor, b.currency), minor(b.statement_minor, b.currency)];
  const says = { FOREIGN_MISSING: `Its balance in ${b.currency} is not known. Enter it with the accounts.`, FOREIGN_VALUE: 'Its balance in its own currency and its value in Canadian dollars stand on different sides.', NO_STATEMENT: `No statement yet. The books begin with ${here}; the comparison follows with the first statement.`,
    LATER: `The first statement begins later, on ${b.from}, with ${there}. The books begin with ${here}.`, DIFFERENCE: `The books begin with ${here}, the statement shows ${there}. The difference is ${minor(b.difference_minor, b.currency)}.`, NOT_LINKED: `It belongs to no account of the settings, so its ${here} cannot be compared with a statement.` }[b.why]
    ?? `The books and the statement show ${here}.`;
  return `<li><div><b translate="no">${e(accountName(b, ctx.lang))}</b>${b.currency === 'CAD' ? '' : ` <span translate="no">${e(b.currency)}</span>`}<br><span>${e(says)}</span>${b.source_id && fileOf(ctx, b.source_id) ? ` ${fileOf(ctx, b.source_id)}` : ''}</div>${chip(BANKS[b.state] ?? BANKS.NOTE)}</li>`;
}
function checkBody(ctx, p, k) {
  const p_ = (...xs) => xs.filter(Boolean).map((x) => `<p>${x}</p>`).join('');
  const go = (id, label) => `<a href="${ctx.at}#${id}">${label}</a>`;
  const text = (x) => `<span>${e(x)}</span>`;
  const papers = (word, key) => p_(text(`${word} are ${cad(k.papers_minor)}, the account shows ${cad(k.account_minor)}.`), Number(k.missing) ? `${text(count(k.missing, 'Something is missing on one line.', (n) => `Something is missing on ${n} lines.`))} ${go(key, 'Open the list')}` : '');
  switch (k.code) {
    case 'YEAR': return p_(text(CHOSEN[k.why] ?? CHOSEN.WITHDRAWN), k.next_day ? text(`The next possible day is ${k.next_day}.`) : '', go('year', 'Choose another fiscal year'));
    case 'TRIAL': return ['READ', 'UNEQUAL'].includes(k.why) || Number(k.difference_minor) ? p_(text(`Debit is ${cad(k.debit_minor)}, credit is ${cad(k.credit_minor)}.`), Number(k.difference_minor) ? text(`The difference is ${cad(k.difference_minor)}.`) : '') : p_(`<span>${NEXT[k.why] ?? NEXT.MISSING}</span>`);
    case 'ACCOUNTS': return p_(Number(k.open) ? `${text(count(k.open, 'One account needs a decision.', (n) => `${n} accounts need a decision.`))} ${go('accounts', 'Open the accounts')}` : '', Number(k.lines) > 200 ? text(`The opening entry would have ${k.lines} lines, and at most 200 are possible. Put several small accounts on the same account here.`) : '');
    case 'INVOICES': return papers('Open invoices', 'income');
    case 'BILLS': return papers('Open bills', 'expense');
    case 'BANK': return k.items?.length ? `<ul class="files">${k.items.map((b) => bankSays(ctx, b)).join('')}</ul>` : p_('<span>The company has no bank account yet.</span>');
    case 'PRIOR': return p_(k.why === 'NONE' ? '<span>There are no balances of the year before in this system, so nothing can be compared.</span>' : '', k.until ? text(`The ledger of the year before reaches only up to ${k.until}. The difference can come from the days after it.`) : '')
      + p_(k.open ? text(count(k.open, 'The balance of one account of the year before is not known in this system. It was not compared.', (n) => `The balances of ${n} accounts of the year before are not known in this system. They were not compared.`)) : '')
      + (k.items?.length ? `<table class="wide"><tr><th>Account</th><th class="num">Trial balance</th><th class="num">Year before in this system</th><th class="num">Amount of the difference</th></tr>${k.items.map((x) => `<tr><td>${data(accountName(x, ctx.lang))}</td><td class="num">${fig(x.here_minor)}</td><td class="num">${fig(x.prior_minor)}</td><td class="num">${fig(x.difference_minor)}</td></tr>`).join('')}</table>` : '')
      + (Number(k.cpa) ? p_(`${text(count(k.cpa, 'One entry of the CPA is not in the trial balance.', (n) => `${n} entries of the CPA are not in the trial balance.`))} ${go('cpa', 'Open the entries of the CPA')}`) : '')
      + (Number(k.ask) ? p_(`${text(count(k.ask, 'For one entry of the CPA it is not clear whether the trial balance has it.', (n) => `For ${n} entries of the CPA it is not clear whether the trial balance has them.`))} ${go('cpa', 'Open the entries of the CPA')}`) : '');
    case 'CLARIFY': return Number(k.amount_minor) ? p_(text(`${cad(k.amount_minor)} stand on "To be clarified". The amount is taken over and stays as a question.`)) : '';
    case 'CODES': return k.names?.length ? p_(`<span>Accounts without a code:</span> ${data(k.names.join(', '))}`, `<span>The papers of the CPA wait for it.</span> <a href="${e(accountsLink(ctx.base))}">Accounts</a>`) : '';
    default: return '';
  }
}
// the entries of the CPA that the trial balance does not hold, or of which it is not clear: each can be taken over into the opening balances, and where it is not clear a person can say that it is there
const PLACED = { taken: ['Taken over', ' accepted'], left: ['In the trial balance', ' accepted'], ask: ['To be clarified', ' waiting'], missing: ['Not in the trial balance', ' waiting'] };
function cpaHtml(ctx, p) {
  if (!p.cpa?.length) return '';
  const placed = (x) => (x.taken ? 'taken' : x.left ? 'left' : x.place === 'UNCLEAR' ? 'ask' : 'missing');
  const press = (x, take) => `<form method="post" action="/app/change/cpa">${ctx.head}${hidden('entry', x.id)}${hidden('take', take)}<button class="quiet">${take === 'YES' ? `${icon('yes')}Take it over` : x.taken ? `${icon('no')}Leave it out` : `${icon('no')}The trial balance has it`}</button></form>`;
  const steps = (x) => { const html = `<div class="row">${(x.taken ? ['NO'] : x.left || x.place !== 'UNCLEAR' ? ['YES'] : ['YES', 'NO']).map((t) => press(x, t)).join('')}</div>`; return ctx.may ? html : greyFields(html); };
  const one = (x) => `<li class="wait-line"><div class="line-top"><b translate="no">${e(x.text ?? x.reference ?? x.day)}</b>${chip(PLACED[placed(x)])}</div><p class="hint"><span>${e(x.day)}</span>${x.reference ? ` <span translate="no">${e(x.reference)}</span>` : ''}${x.source_id && fileOf(ctx, x.source_id) ? ` ${fileOf(ctx, x.source_id)}` : ''}</p>`
    + `<table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${(x.lines ?? []).map((l) => `<tr><td>${data(l.account ?? '')}</td><td class="num">${l.debit_minor === undefined ? '' : fig(l.debit_minor)}</td><td class="num">${l.credit_minor === undefined ? '' : fig(l.credit_minor)}</td></tr>`).join('')}</table>`
    + `${steps(x)}</li>`;
  return `<section class="part" id="cpa"><h3>Entries of the CPA</h3><p>These entries of the CPA were made for the years before. The trial balance does not have them, or it is not clear. What is taken over changes the opening balances; an answer holds for the trial balance that is here now.</p><ul class="wait-lines">${p.cpa.map(one).join('')}</ul></section>`;
}
function checksHtml(ctx, p) {
  const list = `<ul class="files">${p.checks.map((k) => `<li id="check-${e(k.code.toLowerCase())}"><div class="check"><b>${CHECKS[k.code] ?? ''}</b>${checkBody(ctx, p, k)}</div>${chip(CHECK[k.state] ?? CHECK.NOTE)}</li>`).join('')}</ul>`;
  const stops = p.checks.filter((k) => k.state === 'STOP').length;
  const says = stops ? `<p class="notice warn">${stops === 1 ? 'One check stops the change.' : `${stops} checks stop the change.`}</p>` : '<p class="notice ok">Nothing stops the change.</p>';
  const go = form(ctx, 'take', `${hidden('seen', p.seen)}<p>${p.kind === 'NEW' ? 'One press opens the books.' : `One press books the opening balances of ${e(p.first_day)} and opens the books. The years before stay in the earlier program and can be read here as before.`} The change can be taken back as long as nothing else is booked.</p>${Number(p.total_minor) ? `<dl class="sums">${sumsHtml([['Each side of the opening entry', cad(p.total_minor), 'total']])}</dl>` : ''}<div class="row"><button${p.ready ? '' : ' disabled'}>${icon('yes')}Take over</button></div>`);
  return part('checks', 'Checks', `${says}${list}${cpaHtml(ctx, p)}${go}`);
}

// ------------------------------------------------------------------------------------------------------ the page
function wayHtml(ctx, p) {
  const stops = new Set(p.checks.filter((k) => k.state === 'STOP').map((k) => k.code));
  const read = p.kind === 'NEW' || p.trial?.report_id;
  const done = { year: !stops.has('YEAR'), trial: !stops.has('TRIAL'), accounts: read && !stops.has('ACCOUNTS'), papers: read && !stops.has('INVOICES') && !stops.has('BILLS'), new: !stops.has('ACCOUNTS'), checks: p.ready };
  const list = STEPS[p.kind] ?? STEPS.WAVE;
  return `<ol class="way" aria-label="Steps of the change">${list.map(([k, says], i) => `<li${done[k] ? ' class="done"' : ''}><a href="${ctx.at}#${k}"><b aria-hidden="true">${done[k] ? icon('yes') : i + 1}</b><span>${says}</span><span class="vh">${done[k] ? 'Done' : 'Open'}</span></a></li>`).join('')}</ol>`;
}
function draftHtml(ctx, p) {
  const open = ctx.typed?.form === 'start' || p.checks.some((k) => k.code === 'YEAR');
  const year = part('year', 'Fiscal year', `${facts([['First day of the books here', e(p.first_day)], ['Last day of this fiscal year', e(p.end_day)], ['Earlier books', `<span>${BOOKS[p.kind] ?? ''}</span>`]], 'facts-of')}<details class="part"${open ? ' open' : ''}><summary>Choose another fiscal year</summary>${startForm(ctx, p)}</details>`);
  return wayHtml(ctx, p) + year + (p.kind === 'NEW' ? newHtml(ctx, p) : trialHtml(ctx, p) + accountsHtml(ctx, p) + `<section class="part" id="papers"><h2>Open invoices and bills</h2><p>What customers owed and what was owed to suppliers on ${e(p.last_day)}. Each one can be paid here later.</p>${papersHtml(ctx, p, 'INCOME')}${papersHtml(ctx, p, 'EXPENSE')}</section>`) + checksHtml(ctx, p);
}
function takenHtml(ctx, r) {
  const x = r.taken;
  const entry = (no) => `<a href="${e(entryLink(ctx.base, { id: String(no) }))}" translate="no">${e(no)}</a>`;
  const t = tools(ctx, 'undo', {}, 'undo-');
  const later = Number(x.later);
  const undo = later ? `<p class="notice"><span>${later === 1 ? 'One entry was booked after the change, so it can no longer be taken back.' : `${later} entries were booked after the change, so it can no longer be taken back.`}</span> <br>${(x.later_nos ?? []).map(entry).join(' ')}</p>`
    : `<details class="part"${ctx.typed?.form === 'undo' ? ' open' : ''}><summary>Take the change back</summary><p>The opening entry and the open invoices and bills leave the books, and the books are kept in the earlier program as before. What was chosen here stays and can be taken over again.</p>${form(ctx, 'undo', `${OFFLINE}<div class="fields">${reasonField(t, t.was('reason'))}</div><div class="row"><button class="quiet">${icon('reset')}Take it back</button></div>`, checked)}</details>`;
  return `<p class="notice ok">The books are kept here since ${e(x.first_day)}.</p>${facts([['Opening entry', x.entry_no ? entry(x.entry_no) : ''], ['Each side of it', Number(x.total_minor) ? fig(x.total_minor) : ''], ['Open invoices taken over', x.kind === 'NEW' ? '' : `<a href="${ctx.base}/bills?side=INCOME">${e(x.invoices ?? 0)}</a>`], ['Open bills taken over', x.kind === 'NEW' ? '' : `<a href="${ctx.base}/bills">${e(x.bills ?? 0)}</a>`], ['Taken over on', e(when(x.at))], ['By', x.by ? data(x.by) : '']], 'facts-of')}${undo}`;
}
// r: the answer of change_over_get; years: the fiscal years of the page; typed: { form, values, faults } of a refused press
export function changeHtml(r, cid, q = {}, { lang = 'en', csrf = '', typed = null, years = [] } = {}) {
  const base = `/app/c/${e(cid)}`;
  const parts = bookParts(cid, 'change');
  if (!r?.ok) return { status: 409, body: `${parts}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(changeRefusal(r))}.</span></p>` };
  const ctx = { r, q, lang, typed, years, base, at: `${base}/change`, may: Boolean(r.may), head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}${r.version_no ? hidden('version_no', r.version_no) : ''}` };
  const lead = '<p class="lead">The books of the company are kept here instead of in Wave or another program, from the first day of a fiscal year. The change can be left at every step and continued later.</p>';
  const back = r.undone ? `<p class="notice"><span>The change was taken back on ${e(when(r.undone.at))}.</span>${r.undone.by ? `<br><small><span>By</span> ${data(r.undone.by)}</small>` : ''}${r.undone.reason ? `<br><small><span>Reason</span>: ${data(r.undone.reason)}</small>` : ''}</p>` : '';
  const body = r.state === 'TAKEN' ? takenHtml(ctx, r) : r.state === 'OWN' ? `<p class="notice ok">The books are kept here since ${e(r.taken?.first_day ?? '')}.</p>` : r.state === 'DRAFT' ? draftHtml(ctx, r.plan) : back + part('year', 'Fiscal year', startForm(ctx, null));
  return { status: 200, body: `${parts}${lead}<div class="record">${body}</div>${body.includes(' data-form') ? '<script type="module" src="/app/assets/form.js"></script>' : ''}` };
}

// ------------------------------------------------------------------------------------------------------ the presses
const rowsOf = (f, key, make) => { const out = []; for (let n = 1; n <= 1000 && f.has(`${key}_${n}`); n += 1) out.push(make(n)); return out; };
function paperRows(f) {
  const last = Math.max(0, ...[...f.keys()].map((k) => Number(k.match(/^rows_([0-9]{1,3})_/)?.[1] ?? 0)));
  const rows = Array.from({ length: last }, (_, i) => Object.fromEntries(FIELDS.map((k) => [k, get(f, at(i + 1, k))]).filter(([, v]) => v)));
  const filled = (x) => Object.keys(x).some((k) => !['currency', 'source_id'].includes(k));
  while (rows.length && !filled(rows.at(-1))) rows.pop();
  return rows.map((x) => (x.currency ? { ...x, currency: x.currency.toUpperCase() } : x));
}
const ACTION = { start: 'START', accounts: 'ACCOUNTS', papers: 'PAPERS', again: 'PAPERS', cpa: 'CPA', new: 'NEW', take: 'TAKE', undo: 'UNDO' };
// deps.call: one tool of K3. The answer names what is shown on the page that follows
export async function changePost(step, f, cid, { call }) {
  if (!CHANGE_STEPS.includes(step)) return null;
  const side = get(f, 'side') === 'EXPENSE' ? 'EXPENSE' : 'INCOME';
  const key = SIDES[side].key;
  const entry = get(f, 'entry');
  const given = {
    start: () => ({ first_day: get(f, 'first_day'), books: get(f, 'books') }),
    accounts: () => ({ rows: rowsOf(f, 'key', (n) => ({ key: get(f, `key_${n}`), account: get(f, `account_${n}`) })), foreign: rowsOf(f, 'bank', (n) => ({ account_id: get(f, `bank_${n}`), amount: get(f, `foreign_${n}`) })) }),
    papers: () => ({ side, rows: paperRows(f) }), again: () => ({ side }),
    cpa: () => ({ entry: UUID_RE.test(entry) ? entry.toLowerCase() : '', take: get(f, 'take') === 'NO' ? 'NO' : 'YES' }),
    new: () => ({ values: Object.fromEntries(['shares', 'income', 'expense'].filter((k) => f.has(k)).map((k) => [k, get(f, k)])) }),
    take: () => ({ seen: get(f, 'seen') }), undo: () => ({ reason: get(f, 'reason') }),
  }[step]();
  const version = get(f, 'version_no');
  const r = await call('change_over_do', { company_id: cid, action: ACTION[step], ...(step !== 'start' && /^[0-9]{1,8}$/.test(version) ? { version_no: Number(version) } : {}), ...given });
  const where = { start: '', accounts: '#accounts', papers: `#${key}`, again: `#${key}`, cpa: '#checks', new: '#checks', take: '', undo: '' }[step];
  if (r.ok) return { ok: true, view: where, text: r.outcome === 'UNCHANGED' ? DONE.same : step === 'cpa' && given.take === 'NO' ? DONE.left : DONE[step] };
  const name = step === 'papers' ? key : step;
  const view = step === 'papers' ? `?edit=${key}#${key}` : step === 'accounts' && f.has('all') ? '?edit=accounts#accounts' : step === 'take' ? '#checks' : step === 'start' ? '#year' : where;
  return { ok: false, view, text: `Nothing was done: ${changeRefusal(r)}.`, typed: { form: name, values: kept(f), faults: r.faults ?? [] } };
}
