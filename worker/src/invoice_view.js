// WP-13 (FU-47 to FU-50): the Invoices page of the web application. It shows invoice_list of one company, one side and one
// fiscal year: the control total, one list of the real problems with one answer each, and every invoice. K3 decides and
// calculates; the page only forwards. The whole list is answered with one button. Nothing is entered in the ledger here:
// the user enters a correction there, and the next ledger export shows whether it arrived.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
const data = (v) => `<span translate="no">${e(v)}</span>`;  // never put into the language of the page
const digits = (cur) => { try { return new Intl.NumberFormat('en', { style: 'currency', currency: cur }).resolvedOptions().maximumFractionDigits; } catch { return 2; } };
// whole minor units as the page writes an amount
export function minor(n, cur = 'CAD') {
  if (n === null || n === undefined || n === '') return '';
  const d = digits(cur);
  const s = String(Math.abs(Number(n))).padStart(d + 1, '0');
  const whole = s.slice(0, s.length - d).replace(/\B(?=(\d{3})+$)/g, ',');
  return `${Number(n) < 0 ? '-' : ''}${whole}${d ? `.${s.slice(-d)}` : ''}`;
}
const sum = (n, cur, home) => `${minor(n, cur)}${cur && cur !== home ? ` ${e(cur)}` : ''}`;

const PROBLEM = {
  LEDGER_MISSING: 'Not in the ledger', LEDGER_DIFFERENCE: 'The ledger entry differs', LEDGER_PROPOSED: 'Is this its ledger entry?', LEDGER_ONLY: 'Ledger entry without an invoice',
  PAYMENT_PROPOSED: 'Is this its bank line?', PAID_NO_LINE: 'Marked paid, but no bank or card line fits', OVERDUE: 'Overdue', PARTLY_PAID: 'Paid in part, and overdue',
  DUPLICATE: 'The same document twice', ASSET_OR_EXPENSE: 'Asset or expense?', NO_SUPPLIER_NUMBER: 'No GST/HST number of the supplier', NO_BUYER: 'The buyer is not named',
  NO_TAX_STATEMENT: 'Neither the GST/HST nor that it is included is shown', NO_DESCRIPTION: 'What was bought is not described', NO_TERMS: 'No terms of payment', OTHER_BUYER: 'Made out to another name',
  BAD_ARITHMETIC: 'The parts do not add up to the total', WRONG_RATE: 'GST/HST at a rate that was not in force', SUPPLIER_NOT_REGISTERED: 'The supplier is not registered for GST/HST',
  RATE_MISSING: 'No exchange rate for its day', WRONG_FOLDER: 'It lies in the folder of the other side', NO_OWN_NUMBER: 'The GST/HST number of the company is missing',
  WRONG_OWN_NUMBER: 'Another GST/HST number than the one of the company', NO_TAX_CHARGED: 'No GST/HST charged', TAX_NOT_REGISTERED: 'GST/HST charged without a registration',
  NUMBER_GAP: 'A number is missing in the series', AGEING_PAID: 'Open in the ageing report, but settled', AGEING_MISSING: 'Open, but not in the ageing report', AGEING_NO_INVOICE: 'In the ageing report, but no such invoice',
  AGEING_AMOUNT: 'Another amount in the ageing report', NOT_REGISTERED: 'The reading cannot be used; correct it on the Confirmation page', CHECK_REGISTRY: 'Is this number in the GST/HST registry of the CRA?',
};
const DIFF = { AMOUNT: 'another amount', TAX: 'another GST/HST', DATE: 'another date', WRONG_YEAR: 'in the wrong fiscal year', PERSONAL: 'a private cost', ACCOUNT: 'the wrong kind of account' };
const LEDGER = { MATCHED: 'Right', PROPOSED: 'To be confirmed', DIFFERENCE: 'Differs', MISSING: 'Missing', INSTRUCTED: 'Correction waits for the ledger', NOT_NEEDED: 'Not needed', NOT_CHECKED: 'No ledger export for that time' };
const PAYMENT = { PAID: 'Paid', PARTLY_PAID: 'Paid in part', PROPOSED: 'To be confirmed', OWNER_PAID: 'Paid by the owner', NOT_NEEDED: 'Not needed', PAID_NO_LINE: 'No bank line', UNPAID: 'Not due yet', OVERDUE: 'Overdue',
  NOT_CHECKED: 'No statement for that time' };
const CLASS = { MATCHED: 'With an invoice', PROPOSED: 'Probably with an invoice', DIFFERENCE: 'With an invoice, but different', OTHER_YEAR: 'With an invoice of another year', NO_INVOICE_NEEDED: 'No invoice needed (fees, payroll, interest)',
  ANSWERED: 'No invoice, answered by you', REVERSED: 'Entered and reversed', LEDGER_ONLY: 'Without an invoice' };
const KINDS = [['COST', 'Cost'], ['ASSET', 'Asset'], ['INCOME', 'Income'], ['NO_INVOICE', 'Cost without an invoice'], ['TAX', 'Sales tax (GST/HST)'], ['BANK', 'Bank or card'], ['RECEIVABLE', 'Receivable'], ['PAYABLE', 'Payable'],
  ['SHAREHOLDER', 'Shareholder'], ['OTHER', 'Other']];
const SIDE = { EXPENSE: 'Invoices from suppliers', INCOME: 'Invoices to customers' };
const COST = [['COST|COMPANY', 'A cost of the company'], ['COST|MIXED', 'Partly business: the percent below'], ['COST|PERSONAL', 'A private cost'], ['KIND|EXPENSE', 'An expense'], ['KIND|ASSET', 'An asset'], ['KIND|MEALS', 'Meals or entertainment']];
const STATUS = [['STATUS|DISPUTED', 'Disputed'], ['STATUS|WRITTEN_OFF', 'Written off'], ['STATUS|NORMAL', 'Neither disputed nor written off']];

const CODES = {
  'E-INVOICE-SUBJECT': 'this is not in the result any more; check the invoices again', 'E-INVOICE-RATE': 'its exchange rate is missing', 'E-INVOICE-TIE': 'the control total does not agree; nothing was stored',
  'E-INVOICE-ACCOUNT': 'choose the ledger account', 'E-ACCOUNT-UNMAPPED': 'the ledger has no such account', 'E-INPUT-TEXT': 'write the reason in a few words', 'E-INPUT-NUMBER': 'the percent is a number above 0 and below 100',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-INPUT': 'an entry is not right', 'E-STATE-TRANSITION': 'its entry in the ledger is right, or its correction is already on the way',
  'E-NOT-FOUND': 'check the invoices of this year first', 'E-OUTPUT-YEAR': 'the settings have no fiscal period, or more than one, that ends in this year', 'E-LEDGER-UNDESIGNATED': 'choose the ledger of the company first',
  'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)', NOTHING: 'choose at least one answer',
};
const FIELD = { account: 'cost or income account', other_account: 'account on the other side', tax_account: 'GST/HST account', shareholder_account: 'shareholder account', reason: 'reason', percent: 'percent', names: 'names', kinds: 'kinds of the accounts' };
export function invoiceRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  return `${CODES[code] ?? words(code)}${FIELD[r?.field] ? `: ${FIELD[r.field]}` : ''} (${code})`;
}
// every label a page can show by a code; a Node test checks that each one has its Chinese entry
export const invoiceLabels = () => [PROBLEM, DIFF, LEDGER, PAYMENT, CLASS, SIDE, CODES, FIELD, ...[KINDS, COST, STATUS].map(Object.fromEntries)].flatMap((x) => Object.values(x));

// ------------------------------------------------------------------------------------------------------ answers
const PRIVATE = ['COST|PERSONAL', 'A private cost'];
const accept = (code, text = 'Accept it as it is') => [`FINDING|ACCEPT|${code}`, text];
// the answers a problem allows; those that fit every problem of its kind come first in `all`
function choices(p, side) {
  const c = p.code;
  if (c === 'NOT_REGISTERED') return { all: [], own: [] };
  if (c === 'CHECK_REGISTRY') return { all: [['REGISTRY|REGISTERED', 'Yes, it is'], ['REGISTRY|NOT_REGISTERED', 'No, it is not']], own: [] };
  if (c === 'LEDGER_ONLY') return { all: [['NO_INVOICE|YES', 'There is no invoice for it'], accept(c)], own: [] };
  if (c === 'ASSET_OR_EXPENSE') return { all: [['KIND|EXPENSE', 'An expense'], ['KIND|ASSET', 'An asset']], own: [] };
  if (c === 'LEDGER_PROPOSED') return { all: [], own: [[`LEDGER|ACCEPT|${p.posting?.key ?? ''}`, 'Yes, it is'], [`LEDGER|REJECT|${p.posting?.key ?? ''}`, 'No, it is not']] };
  if (c === 'PAYMENT_PROPOSED') return { all: [], own: [[`BANK_LINE|ACCEPT|${p.line ?? ''}`, 'Yes, it is'], [`BANK_LINE|REJECT|${p.line ?? ''}`, 'No, it is not']] };
  if (c === 'OVERDUE' || c === 'PARTLY_PAID') return { all: [accept(c), STATUS[0], STATUS[1]], own: [] };
  if (side === 'EXPENSE' && ['LEDGER_MISSING', 'PAID_NO_LINE', 'OTHER_BUYER'].includes(c)) return { all: [accept(c), PRIVATE], own: [] };
  return { all: [accept(c)], own: [] };
}
const option = ([v, t]) => `<option value="${e(v)}">${e(t)}</option>`;
let serial = 0;
const field = (label, box, hint = '', optional = false) => {
  serial += 1;
  const id = `i${serial}`;
  return `<div class="field"><label for="${id}">${e(label)}${optional ? ' <small>(optional)</small>' : ''}</label>${box(id)}${hint ? `<span class="hint">${e(hint)}</span>` : ''}</div>`;
};
const text = (name, label, { hint = '', max = 400, optional = false, value = '', pattern = '' } = {}) => field(label, (id) => `<input type="text" id="${id}" name="${name}" value="${e(value)}" maxlength="${max}"${pattern ? ` pattern="${pattern}" inputmode="decimal"` : ''} autocomplete="off"${optional ? '' : ' required'}>`, hint, optional);
const select = (name, label, options, hint = '', optional = false) => field(label, (id) => `<select id="${id}" name="${name}">${options}</select>`, hint, optional);

function about(ctx, p) {
  const out = [];
  if (p.diffs) out.push(p.diffs.map((d) => `<span>${e(DIFF[d] ?? words(d))}</span>`).join(', '));
  if (p.posting && p.code !== 'LEDGER_ONLY') out.push(`<span>Ledger</span>: ${data(`${p.posting.date} ${p.posting.descr}`)} ${minor(p.posting.gross ?? p.posting.net, ctx.cur)}`);
  if (p.line) {
    const l = ctx.docs.get(p.doc)?.paid?.[0];
    if (l) out.push(`<span>Bank</span>: ${data(`${l.date} ${l.text}`)} ${sum(l.amount, l.cur, ctx.cur)}`);
  }
  if (p.open !== undefined && p.open !== null) out.push(`<span>open by the invoices</span>: ${minor(p.open, ctx.cur)}`);
  if (p.detail && p.code !== 'NOT_REGISTERED') out.push(data(p.detail));
  return out.join('; ');
}

function problemsHtml(ctx, r) {
  const list = [...(r.tasks ?? []).map((t) => ({ ...t, amount: null })), ...(r.problems ?? [])];
  if (!list.length) return '<p>No open problem.</p>';
  const groups = new Map();
  for (const p of list) groups.set(p.code, [...(groups.get(p.code) ?? []), p]);
  let room = 200;  // one call takes 200 answers at most
  const body = [...groups].map(([code, all]) => {
    const rows = all.slice(0, room);
    room -= rows.length;
    if (!rows.length) return '';
    const c = choices(rows[0], ctx.side);
    const every = c.all.length && rows.length > 1 ? `<p><label>All ${rows.length} of them: <select name="all:${e(code)}"><option value="">Answer one by one</option>${c.all.map(option).join('')}</select></label></p>` : '';
    return `<h3>${e(PROBLEM[code] ?? words(code))} (${all.length})</h3>${every}<table><tr><th>Who</th><th>Number</th><th>Date</th><th class="num">Amount</th><th>Details</th><th>Your answer</th></tr>${rows.map((p) => {
      const doc = ctx.docs.get(p.doc);
      const own = choices(p, ctx.side);
      const to = doc?.record_id ?? p.record_id;
      return `<tr><td>${to ? `<a href="/app/c/${ctx.id}/confirm/${e(to)}" translate="no">${e(p.party ?? p.number ?? '…')}</a>` : data(p.party ?? '')}</td><td translate="no">${e(p.number ?? '')}</td><td>${e(p.date ?? '')}</td><td class="num">${sum(p.amount, p.cur, ctx.cur)}</td><td>${about(ctx, p)}</td>`
        + `<td>${p.subject && (own.all.length || own.own.length) ? `${hidden('code', p.code)}${hidden('subject', p.subject)}<select name="answer" aria-label="${e(PROBLEM[code] ?? words(code))}"><option value="">Later</option>${[...own.own, ...own.all].map(option).join('')}</select>` : ''}</td></tr>`;
    }).join('')}</table>`;
  }).join('');
  return ctx.form('answer', `${body}${list.length > 200 ? '<p>The first 200 are shown; the next ones follow after these answers.</p>' : ''}<div class="fields">${text('reason', 'Reason', { hint: 'One reason for all answers, for example: checked with the documents' })}</div>`, 'Save all answers');
}

const accounts = (ctx, kinds) => ctx.accounts.filter((a) => kinds.includes(a.kind)).map((a) => option([a.account, `${a.account}${a.name ? ` ${a.name}` : ''}`])).join('');
const chooser = (ctx, name, label, kinds, hint) => select(name, label, `<option value="">Choose it for me</option>${accounts(ctx, kinds).replace(/<option /g, '<option translate="no" ')}`, hint, true);
function correctionsHtml(ctx, r) {
  const wait = (r.instructions ?? []).map((c) => {
    const d = ctx.docs.get(c.document_id) ?? {};
    return `<section class="card"><h3 translate="no">${e(`${d.party ?? ''} ${d.number ?? ''}`)}</h3><dl><dt>Date</dt><dd>${e(c.instructions.entry_date)}</dd><dt>Write in the memo</dt><dd translate="no">${e(c.token)}</dd></dl>`
      + `<table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${c.instructions.lines.map((l) => `<tr><td translate="no">${e(l.account)} ${e(ctx.accounts.find((a) => a.account === l.account)?.name ?? '')}</td><td class="num">${l.side === 'DEBIT' ? e(l.amount) : ''}</td><td class="num">${l.side === 'CREDIT' ? e(l.amount) : ''}</td></tr>`).join('')}</table>`
      + `${d.posting ? `<p>It replaces this entry, which you take out or reverse: ${data(`${d.posting.date} ${d.posting.descr}`)}</p>` : ''}</section>`;
  }).join('');
  const open = [...ctx.docs.values()].filter((d) => d.ledger === 'MISSING' || d.ledger === 'DIFFERENCE');
  if (!wait && !open.length) return '';
  const main = ctx.side === 'INCOME' ? ['INCOME'] : ['COST', 'ASSET'];
  return `<h2 id="corrections">Corrections for the ledger</h2>${wait ? `<p>Enter these in the ledger yourself. The next ledger export closes them by the word in the memo.</p>${wait}` : ''}`
    + `${open.length ? `<details><summary>Draft a correction</summary>${ctx.form('correct', `<div class="fields">${select('document_id', 'Invoice', open.slice(0, 300).map((d) => option([d.id, `${d.issue} ${d.party} ${d.number ?? ''} ${minor(d.total, d.cur)} ${d.cur}`]).replace('<option ', '<option translate="no" ')).join(''))}`
      + `${chooser(ctx, 'account', ctx.side === 'INCOME' ? 'Income account' : 'Cost or asset account', main, 'Needed when the ledger has several')}${chooser(ctx, 'other_account', 'Account on the other side', ctx.side === 'INCOME' ? ['RECEIVABLE', 'BANK'] : ['BANK', 'PAYABLE', 'SHAREHOLDER'], 'Normally the account that paid')}`
      + `${chooser(ctx, 'tax_account', 'GST/HST account', ['TAX'])}${ctx.side === 'EXPENSE' ? chooser(ctx, 'shareholder_account', 'Shareholder account', ['SHAREHOLDER'], 'For the private part') : ''}</div>`, 'Draft the entry')}</details>` : ''}`;
}

const YEAR_RE = /^2[01][0-9]{2}$/;
// The Invoices page; `st` is the result of invoice_list with the details of one side
export function invoicesHtml(st, csrf, cid, side) {
  if (!st.ok) return { status: 409, body: `<p>${e(invoiceRefusal(st))}</p>` };
  const r = st.sides[0];
  const id = e(cid);
  const fy = Number(r.fiscal_year);
  const cur = r.currency ?? 'CAD';
  const ctx = { id, side, cur, docs: new Map((r.documents ?? []).map((d) => [d.id, d])), accounts: st.accounts ?? [],
    form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/invoices/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('side', side)}${hidden('fiscal_year', fy)}`
      + `${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  const at = (s, y) => `/app/c/${id}/invoices?side=${s}&amp;year=${y}`;
  const years = [...new Set([...(st.years ?? []), fy])].sort();
  const nav = `<p class="row">${Object.entries(SIDE).map(([k, t]) => `<a class="button${k === side ? '' : ' quiet'}" href="${at(k, fy)}"${k === side ? ' aria-current="true"' : ''}>${e(t)}</a>`).join('')}</p>`
    + `<p class="row">${years.map((y) => (y === fy ? `<strong>Fiscal year ${y}</strong>` : `<a class="button quiet" href="${at(side, y)}">${y}</a>`)).join('')}</p>`;
  const state = { NOTHING_YET: 'No confirmed invoice of this year yet.', NOT_RUN: 'There are confirmed invoices that were not checked yet.', STALE: 'Something changed since the last check. Check again.', CURRENT: 'This is the present state.' }[r.state];
  const top = `${nav}<section class="panel"><h2>What to do now</h2><p>${e(state ?? '')}${r.run_at ? ` <span>Last check: ${e(when(r.run_at))}.</span>` : ''}</p>`
    + `${r.counts?.unconfirmed ? `<p><a href="/app/c/${id}/confirm">${e(r.counts.unconfirmed)} readings wait for your confirmation first</a></p>` : ''}${ctx.form('check', '', 'Check the invoices of this year', 'play', r.state === 'CURRENT')}</section>`;
  if (!r.run_id) return { status: 200, body: top };
  const income = side === 'INCOME';
  const docs = [...ctx.docs.values()];
  const classes = Object.entries(r.tie.classes).filter(([, n]) => Number(n)).map(([k, n]) => `<tr><td>${e(CLASS[k] ?? words(k))}</td><td class="num">${minor(n, cur)}</td></tr>`).join('');
  const rows = docs.map((d) => `<tr><td>${e(d.issue)}</td><td><a href="/app/c/${id}/confirm/${e(d.record_id)}" translate="no">${e(d.party)}</a></td><td translate="no">${e(d.number ?? '')}</td><td class="num">${sum(d.total, d.cur, cur)}</td>`
    + `<td class="num">${minor(income ? d.tax_value : d.itc, cur)}</td><td>${e(LEDGER[d.ledger] ?? words(d.ledger))}</td><td>${e(PAYMENT[d.payment] ?? words(d.payment))}</td></tr>`).join('');
  return { status: 200, body: `${top}<h2 id="problems">Open problems</h2>${problemsHtml(ctx, r)}${correctionsHtml(ctx, r)}`
    + `<h2 id="control">Control total</h2><p>${income ? 'The income of the ledger export' : 'The costs and assets of the ledger export'}: <strong>${minor(r.tie.ledger, cur)}</strong>. Each ledger entry is in one line.</p>${classes ? `<table><tr><th>Ledger entries</th><th class="num">Amount</th></tr>${classes}</table>` : ''}`
    + `<h2 id="invoices">All invoices of the year</h2>${rows ? `<table><tr><th>Date</th><th>${income ? 'Customer' : 'Supplier'}</th><th>Number</th><th class="num">Total</th><th class="num">${income ? 'GST/HST charged' : 'GST/HST the document supports'}</th><th>Ledger</th><th>Payment</th></tr>${rows}</table>` : '<p>None.</p>'}`
    + `${rows ? `<details><summary>Say something about one invoice</summary>${ctx.form('one', `<div class="fields">${select('document_id', 'Invoice', docs.slice(0, 500).map((d) => option([d.id, `${d.issue} ${d.party} ${d.number ?? ''} ${minor(d.total, d.cur)} ${d.cur}`]).replace('<option ', '<option translate="no" ')).join(''))}`
      + `${select('answer', 'It is', [...(income ? [] : COST), ...STATUS].map(option).join(''))}${income ? '' : text('percent', 'Percent for the business', { optional: true, max: 5, pattern: '[0-9]{1,2}(\\.[0-9]{1,2})?', hint: 'Only for a cost that is partly business' })}${text('reason', 'Reason')}</div>`, 'Save this answer')}</details>` : ''}`
    + '<p>The register with every invoice, problem and ledger entry is written to the company folder in Google Drive with each check.</p>'
    + `<h2 id="settings">How the ledger accounts are read</h2><details><summary>Change it</summary>${ctx.form('settings', `<table><tr><th>Account</th><th>Kind</th></tr>${ctx.accounts.map((a) => `<tr><td translate="no">${hidden('account', a.account)}${e(a.account)} ${e(a.name)}</td>`
      + `<td><select name="kind" aria-label="Kind"><option value="AUTO"${a.basis === 'USER' ? '' : ' selected'}>${e(`By its name: ${KINDS.find(([k]) => k === a.kind)?.[1] ?? a.kind}`)}</option>${KINDS.map(([k, t]) => `<option value="${k}"${a.basis === 'USER' && a.kind === k ? ' selected' : ''}>${e(t)}</option>`).join('')}</select></td></tr>`).join('')}</table>`
      + `<div class="fields">${text('names', 'Other names on the invoices of the company', { optional: true, max: 1000, value: (st.names ?? []).join('; '), hint: 'Trade names, with ; between them' })}${text('reason', 'Reason')}</div>`, 'Save the kinds')}</details>` };
}

// ------------------------------------------------------------------------------------------------------ actions
const get = (f, k) => String(f.get(k) ?? '').trim();
const part = (subject, v, more = {}) => { const [question, answer, target] = v.split('|'); return { subject, question, answer, ...(target ? { target } : {}), ...more }; };
const some = (f, keys) => Object.fromEntries(keys.map((k) => [k, get(f, k)]).filter(([, v]) => v));
const ACTIONS = {
  check: () => ({ tool: 'invoice_reconcile', input: {}, say: (r) => `Checked: ${r.sides[0].counts.documents} invoices, ${r.sides[0].counts.problems} open problems.` }),
  answer: (f) => {
    const [codes, subjects, own] = ['code', 'subject', 'answer'].map((k) => f.getAll(k).map(String));
    const answers = subjects.slice(0, 200).map((s, i) => [s, own[i] || get(f, `all:${codes[i]}`)]).filter(([, v]) => v).map(([s, v]) => part(s, v));
    return answers.length ? { tool: 'invoice_answer', input: { answers, reason: get(f, 'reason') }, say: (r) => `${r.answers} answers are saved; ${r.counts.problems} open problems are left.` } : { refused: 'NOTHING' };
  },
  one: (f) => ({ tool: 'invoice_answer', input: { answers: [part(`DOC:${get(f, 'document_id')}`, get(f, 'answer'), get(f, 'answer') === 'COST|MIXED' ? { percent: get(f, 'percent') } : {})], reason: get(f, 'reason') },
    say: (r) => `The answer is saved; ${r.counts.problems} open problems are left.` }),
  correct: (f) => ({ tool: 'invoice_correct', input: some(f, ['document_id', 'account', 'other_account', 'tax_account', 'shareholder_account']), say: (r) => `The entry is drafted with the word ${r.token}. Enter it in the ledger; it is listed below.` }),
  settings: (f) => {
    const kinds = f.getAll('kind').map(String);
    return { tool: 'invoice_settings_set', year: false, input: { kinds: Object.fromEntries(f.getAll('account').map((a, i) => [String(a), kinds[i] ?? 'AUTO'])), names: get(f, 'names').split(';').map((x) => x.trim()).filter(Boolean), reason: get(f, 'reason') },
      say: () => 'The kinds of the accounts are saved. Check the invoices again.' };
  },
};

// One form of the page. deps: { call(tool, input) } -> { view, text, ok }
export async function invoicePost(action, form, cid, { call }) {
  const side = get(form, 'side') === 'INCOME' ? 'INCOME' : 'EXPENSE';
  const year = get(form, 'fiscal_year');
  const view = `?side=${side}${YEAR_RE.test(year) ? `&year=${year}` : ''}`;
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  if (a.refused || (a.input.document_id !== undefined && !UUID_RE.test(a.input.document_id))) return { view, ok: false, text: `Not done: ${CODES[a.refused ?? 'E-INPUT']}.` };
  const r = await call(a.tool, { company_id: cid, ...(a.year === false ? {} : { side, ...(YEAR_RE.test(year) ? { fiscal_year: Number(year) } : {}) }), ...a.input });
  return r.ok ? { view, ok: true, text: a.say(r) } : { view, ok: false, text: `Not done: ${invoiceRefusal(r)}.` };
}

// what the page asks for: the side and the fiscal year of its address
export function invoiceQuery(url) {
  const side = url.searchParams.get('side') === 'INCOME' ? 'INCOME' : 'EXPENSE';
  const year = url.searchParams.get('year') ?? '';
  return { side, details: true, ...(YEAR_RE.test(year) ? { fiscal_year: Number(year) } : {}) };
}
