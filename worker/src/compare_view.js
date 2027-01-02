// The page Reconcile (TFAI-DEC-NEXT-007; R-267, R-274): the balance of the books against the last statement of every bank, card, loan and investment account, what stands on one
// side only, the units of the securities and the year-end entries (yearend_view.js). Every figure is the database's (book_check); nothing here can hide a difference.
import { UUID_RE, escapeHtml as e } from './util.js';
import { data, minor } from './invoice_view.js';
import { accountName, bookParts, link } from './trade_view.js';
import { sumsHtml } from './paper_view.js';
import { entryLink } from './entry_view.js';
import { accountRefusal, accountsLink } from './accounts_view.js';
import { restHtml, yearEndHtml } from './yearend_view.js';

const STATE = { OK: ['Agrees', ' accepted'], DIFFERENCE: ['Difference', ' rejected'], WAITS: ['Lines wait', ' waiting'], NO_STATEMENT: ['No statement', ''], OPENING_OPEN: ['Opening balance open', ' waiting'] };
const HELD = { OK: ['Agrees', ' accepted'], DIFFERS: ['Units differ', ' rejected'], SHORT: ['More sold than held', ' rejected'], LEFT: ['Cost without units', ' rejected'], OPEN: ['Not on a statement', ''] };
const ODD = { AMOUNT: 'The books hold another amount than the statement', JOURNAL: 'Entered by hand, without a line of the statement' };
const KIND = { BANK: 'Bank account', CARD: 'Credit card', OTHER_ASSET: 'Investment account', OTHER_LIABILITY: 'Loan' };
const CODES = { 'E-OUTPUT-YEAR': 'the settings have no fiscal year yet' };
export const compareLabels = () => [...[STATE, HELD].flatMap((o) => Object.values(o).map(([t]) => t)), ...[ODD, KIND, CODES].flatMap((o) => Object.values(o))];
export const compareReads = (url) => { const id = url.searchParams.get('account') ?? ''; return [['compare', 'book_check', UUID_RE.test(id) ? { account_id: id.toLowerCase() } : {}, 'FY']]; };

const chip = ([says, cls] = ['', '']) => `<span class="state${cls}">${says}</span>`;
const more = (count, rows) => (Number(count) > rows.length ? `<p class="hint">The first ${rows.length} are shown.</p>` : '');
// entries that stand in the books only; one that is older than 60 days is named
function openHtml(ctx, a) {
  if (!Number(a.open_count)) return '';
  const old = Number(a.old_count);
  const rows = a.open.map((x) => `<tr><td>${e(x.day)}</td><td class="cut"><a href="${e(entryLink(ctx.base, { id: String(x.entry_no) }))}" translate="no">${e([x.party, x.says].filter(Boolean).join(' · ') || x.entry_no)}</a>${x.old ? ` <span class="state waiting">${e(x.days)} days</span>` : ''}</td><td class="num" translate="no">${ctx.money(a, x.amount_minor)}</td></tr>`).join('');
  return `<details class="part"${old ? ' open' : ''}><summary>${Number(a.open_count) === 1 ? 'One entry that no statement shows yet' : `${Number(a.open_count)} entries that no statement shows yet`}</summary>${old ? `<p class="notice warn">${old === 1 ? 'One of them is older than 60 days. Look whether the money moved at all.' : `${old} of them are older than 60 days. Look whether the money moved at all.`}</p>` : ''}<table><tr><th>Date</th><th>What</th><th class="num">Amount</th></tr>${rows}</table>${more(a.open_count, a.open)}</details>`;
}
function waitsHtml(ctx, a) {
  if (!Number(a.waits_count)) return '';
  const book = `${ctx.base}/bookkeeping`;
  const rest = Number(a.waits_count) - Number(a.confirmed_count);
  const says = [rest ? `<span>${rest === 1 ? 'One line waits for the confirmation.' : `${rest} lines wait for the confirmation.`}</span>` : '', Number(a.confirmed_count) ? `<span>${Number(a.confirmed_count) === 1 ? 'One confirmed line is not booked yet, for example because an exchange rate is missing or more units were sold than are held.' : `${Number(a.confirmed_count)} confirmed lines are not booked yet, for example because an exchange rate is missing or more units were sold than are held.`}</span>` : ''].filter(Boolean).join(' ');
  const rows = a.waits.map((x) => `<tr><td>${e(x.day)}</td><td class="cut"><a href="${book}?statement=${e(x.statement_id)}&amp;line=${e(x.line_id)}" translate="no">${e(x.says || x.line_no)}</a> ${x.confirmed ? '<span class="state">Confirmed</span>' : '<span class="state waiting">Waits</span>'}</td><td class="num" translate="no">${ctx.money(a, x.amount_minor)}</td></tr>`).join('');
  return `<details class="part"><summary>${Number(a.waits_count) === 1 ? 'One line of the statement that is not booked yet' : `${Number(a.waits_count)} lines of the statement that are not booked yet`}</summary><p>${says} <a href="${book}">Bank lines</a></p><table><tr><th>Date</th><th>Text</th><th class="num">Amount</th></tr>${rows}</table>${more(a.waits_count, a.waits)}</details>`;
}
// what can explain a difference: an entry with another amount than its line, or one that no line proves
function oddHtml(ctx, a) {
  if (!a.odd?.length) return '';
  const rows = a.odd.map((x) => `<tr><td>${e(x.day)}</td><td><a href="${e(entryLink(ctx.base, { id: String(x.entry_no) }))}" translate="no">${e([x.party, x.says].filter(Boolean).join(' · ') || x.entry_no)}</a><br><small>${ODD[x.why] ?? ''}</small></td><td class="num" translate="no">${ctx.money(a, x.amount_minor)}</td><td class="num" translate="no">${x.shown_minor === undefined ? '' : ctx.money(a, x.shown_minor)}</td></tr>`).join('');
  return `<details class="part"${a.state === 'DIFFERENCE' ? ' open' : ''}><summary>${a.odd.length === 1 ? 'One entry to look at' : `${a.odd.length} entries to look at`}</summary><table><tr><th>Date</th><th>What</th><th class="num">Books</th><th class="num">Statement</th></tr>${rows}</table></details>`;
}
function cardHtml(ctx, a) {
  const m = (n) => ctx.money(a, n);
  const calc = a.expected_minor !== undefined ? [[`Balance of the books on ${a.day}`, m(a.books_minor)], ...(Number(a.open_count) ? [['Entries that no statement shows yet, taken off', m(a.taken_minor)]] : []), ...(Number(a.waits_count) ? [['Lines of the statement that are not booked yet, added', m(a.waits_minor)]] : []), ['The statement should show', m(a.expected_minor)], ['Balance of the statement', m(a.balance_minor)], ['Amount of the difference', m(a.difference_minor), 'total']]
    : [...(a.balance_minor !== undefined ? [[`Balance of the statement on ${a.day}`, m(a.balance_minor)]] : []), ...(a.books_minor !== undefined ? [[`Balance of the books on ${a.day}`, m(a.books_minor)]] : [])];
  const says = [a.opening ? `<p class="notice warn">The difference was there at the beginning: on ${e(a.opening.day)} the statement opens with ${m(a.opening.statement_minor)} and the books with ${m(a.opening.books_minor)}. Look at the opening balance of this account.</p>` : '',
    a.state === 'OPENING_OPEN' ? '<p class="notice warn">The opening balance of this account is not known, because the closing balances of the year before are missing.</p>' : '', a.opening_from ? '<p class="hint">The opening balance is the one of the first statement of this account.</p>' : '',
    a.state === 'NO_STATEMENT' ? `<p>No statement of this fiscal year is here yet. <a href="${ctx.base}/inbox">Inbox</a></p>` : '',
    Number(a.stopped) ? `<p class="notice warn"><span>${Number(a.stopped) === 1 ? 'One statement of this account is not in order and does not count.' : `${Number(a.stopped)} statements of this account are not in order and do not count.`}</span> <a href="${ctx.base}/bookkeeping?account=${e(a.account_id)}">Bank lines</a></p>` : ''].join('');
  const about = [KIND[a.kind] ? `<span>${KIND[a.kind]}</span>` : '', a.institution ? data(a.institution) : '', a.last4 ? data(`**** ${a.last4}`) : '', data(a.currency)].filter(Boolean).join(' ');
  const go = [a.statement_id ? `<a href="${ctx.base}/bookkeeping?statement=${e(a.statement_id)}">Statement from ${e(a.statement_from)} to ${e(a.statement_to)}</a>` : '', `<a href="${e(accountsLink(ctx.base, { id: a.chart_id }))}">Account</a>`, `<a href="${e(entryLink(ctx.base, { account: a.chart_id }))}">Transactions</a>`].filter(Boolean).join(' ');
  return `<section class="card account" id="a-${e(a.account_id)}"><h3><span translate="no">${e(accountName(a, ctx.lang))}</span> ${chip(STATE[a.state])}</h3><p class="hint">${about}</p><dl class="sums">${sumsHtml(calc)}</dl>${says}${oddHtml(ctx, a)}${waitsHtml(ctx, a)}${openHtml(ctx, a)}<p class="row">${go}</p></section>`;
}
function heldHtml(ctx, rows) {
  if (!rows?.length) return '';
  const m = (x, n) => (n === undefined ? '' : minor(n, x.currency));
  return `<section class="part" id="securities"><h2>Securities</h2><p>Units and cost are counted from the confirmed lines of the investment accounts and from the register of investments. The cost of a sale is the average cost on its day.</p><table class="wide"><tr><th>Security</th><th>Currency</th><th class="num">Units</th><th class="num">Average cost</th><th class="num">Cost of the units</th><th class="num">Units on the statement</th><th>State</th></tr>`
    + `${rows.map((x) => `<tr><td>${data(x.name)}</td><td>${data(x.currency)}</td><td class="num" translate="no">${e(x.units)}</td><td class="num" translate="no">${e(x.average ?? '')}</td><td class="num" translate="no">${m(x, x.cost_minor)}${x.cost_cad_minor === undefined ? '' : `<br><small>${minor(x.cost_cad_minor, 'CAD')} CAD</small>`}</td><td class="num" translate="no">${e(x.stated ?? '')}</td><td>${chip(HELD[x.state])}${x.short_day ? ` <small>${e(x.short_day)}</small>` : ''}</td></tr>`).join('')}</table><p class="row">${link(`${ctx.base}/registers#investment`, 'Register of investments', 'registers')}</p></section>`;
}

// r: the answer of compareReads; typed: { form, values, faults } of a refused press
export function compareHtml(r, cid, { lang = 'en', csrf = '', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const ctx = { base, lang, cid, csrf, typed, may: Boolean(r?.may), money: (a, n) => minor(n, a.currency) };
  const parts = bookParts(cid, 'reconcile');
  if (!r?.ok) return { status: 409, body: `${parts}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(CODES[r?.code] ?? accountRefusal(r))}.</span></p><p class="row">${link(`${base}/settings`, 'Open the settings', 'settings')}</p>` };
  const y = r.year;
  const lead = '<p class="lead">The balance of the books against the last statement of each account. The fiscal year can be marked as reviewed when every difference is 0.00.</p>';
  if (!y.own) return { status: 200, body: `${parts}${lead}<p class="notice"><span>The books of this fiscal year are kept in another program. They are compared on the page Ledger and comparison.</span> <a href="${base}/ledger#reconcile">Ledger and comparison</a></p>${heldHtml(ctx, r.securities)}` };
  const wrong = r.accounts.filter((a) => a.state === 'DIFFERENCE').length;
  const rest = r.accounts.filter((a) => !['OK', 'DIFFERENCE'].includes(a.state)).length;
  const says = !r.accounts.length ? '<p>The company has no bank account in its books yet.</p>' : wrong ? `<p class="notice bad">${wrong === 1 ? 'The balance of one account differs from its statement.' : `The balances of ${wrong} accounts differ from their statements.`}</p>` : rest ? `<p class="notice warn">${rest === 1 ? 'One account cannot be compared to the end yet.' : `${rest} accounts cannot be compared to the end yet.`}</p>` : '<p class="notice ok">Every balance agrees with its statement.</p>';
  const clarify = Number(r.clarify) ? `<p class="notice warn"><span>${Number(r.clarify) === 1 ? 'One bank line of this year stands under "To be clarified".' : `${Number(r.clarify)} bank lines of this year stand under "To be clarified".`}</span> <a href="${base}/transactions?state=clarify">Say what they are for</a></p>` : '';
  return { status: 200, body: `${parts}${lead}<p class="hint">Fiscal year from ${e(y.from)} to ${e(y.to)}.</p>${says}${clarify}${restHtml(ctx, y, r.rest)}<div class="cards wide">${r.accounts.map((a) => cardHtml(ctx, a)).join('')}</div>${heldHtml(ctx, r.securities)}${yearEndHtml(ctx, y, r.year_end)}<p class="row">${link(`${base}/cpa`, 'Review of the year', 'cpa')}</p>` };
}
