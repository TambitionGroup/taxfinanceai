// WP-18 (FU-55 to FU-59): the GST/HST page of the web application. It shows gst_list of one company and fiscal year: what to do
// now, each return with its figures and the documents held back, the bank lines with the CRA, the account, the method and the
// instalments. K3 decides and calculates; the page only forwards. Nothing goes to the CRA from here.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { data, field, get, hidden, invoiceRefusal, minor, select, text } from './invoice_view.js';

const PROBLEM = { GST_OVERDUE: 'The return is overdue', GST_DUE: 'The return is to be prepared and handed in', GST_PAYMENT_OPEN: 'The net tax is not paid', GST_REFUND_WAITING: 'The refund is not on the bank statements yet',
  GST_CHANGED_AFTER_FILING: 'Documents changed after the return; ask the CRA for the change', GST_ASSESSED_DIFFERS: 'The assessment differs from the return', GST_BANK_LINES: 'Bank lines with the CRA wait to be recorded',
  GST_BALANCE_DIFFERS: 'The CRA states another balance', GST_METHOD_NO_LETTER: 'Quick Method, but no letter of the CRA', GST_QUICK_LIMIT: 'The sales are above the limit of the Quick Method' };
const STATE = { RUNNING: 'Still running', TO_PREPARE: 'To be prepared', PREPARED: 'Draft is ready', OVERDUE: 'Overdue', TO_PAY: 'To be paid', REFUND_OPEN: 'Refund expected', SETTLED: 'Settled' };
const LINE = { 101: 'Sales and other revenue', 103: 'GST/HST collected or collectible', 104: 'Adjustments to be added', 105: 'Total of tax and adjustments', 106: 'Input tax credits', 107: 'Adjustments to be deducted', 108: 'Total of credits and adjustments', 109: 'Net tax',
  110: 'Instalments of the period', 114: 'Refund claimed', 115: 'Amount owing' };
const HELD = { NO_BUYER: 'The name of the company is missing', NO_SUPPLIER_NUMBER: 'The GST/HST number of the supplier is missing', WRONG_RATE: 'Another tax rate than the place has', DUPLICATE: 'The same document twice', NO_TAX_CHARGED: 'No GST/HST was charged',
  TAX_NOT_REGISTERED: 'Tax before the registration', BAD_ARITHMETIC: 'The amounts do not add up', SMALL_DIFFERENCE: 'The parts and the total differ by a small amount', RATE_MISSING: 'The exchange rate is missing', RATE_FETCHING: 'The exchange rate is being fetched', WRITTEN_OFF: 'Written off: ask the CPA about bad debt relief', OTHER_BUYER: 'Another buyer', NOT_REGISTERED: 'The reading cannot be used',
  ASSET_OR_EXPENSE: 'An asset or an expense?', LEDGER_MISSING: 'Not in the ledger', PAID_NO_LINE: 'No bank line' };
const CHANGE = { SALE_ADDED: 'A sale that was not in it', SALE_GONE: 'A sale that is no longer there', SALE_CHANGED: 'A sale with other amounts', CREDIT_GONE: 'A credit that is no longer supported', CREDIT_CHANGED: 'A credit with another amount' };
const METHOD = { REGULAR: 'Regular method', QUICK: 'Quick Method' };
const CATEGORY = [['SERVICES', 'Services'], ['GOODS', 'Goods bought to sell again']];
const KIND = [['FILED', 'The return was handed in'], ['ASSESSED', 'The CRA assessed it'], ['PAID', 'Net tax was paid'], ['REFUND', 'A refund arrived'], ['INSTALMENT', 'An instalment was paid'], ['ADJUSTMENT', 'An adjustment before the return'], ['BALANCE', 'The balance the CRA states']];
const BASIS = { MONTHLY: 'Monthly', QUARTERLY: 'Quarterly', ANNUAL: 'Yearly' };
const CODES = {
  'E-GST-NOT-REGISTERED': 'the company is not registered for GST/HST', 'E-GST-SETTINGS': 'the GST/HST settings are not complete', 'E-GST-START': 'a method starts on the first day of a reporting period', 'E-GST-FILED': 'the return of this period was handed in already',
  'E-GST-EXCLUDED': 'say that the business is none of the kinds the CRA excludes', 'E-GST-ONE-YEAR': 'a method stays for a year at least', 'E-GST-PERIOD': 'this is no reporting period of the company', 'E-GST-NO-DRAFT': 'prepare the return first, or say that it was prepared elsewhere',
  'E-GST-NOT-FILED': 'record first that the return was handed in', 'E-GST-LINE-USED': 'this bank line is recorded already', 'E-INPUT': 'this entry is not right', 'E-INPUT-AMOUNT': 'this amount is not right', 'E-NOT-FOUND': 'this is not there', NOTHING: 'choose at least one line',
};
const FIELD = { effective_from: 'valid from', method: 'method', category: 'kind of business', associated_sales: 'sales of associated companies', source_id: 'letter of the CRA', reason: 'reason', kind: 'what happened', period_end: 'reporting period', day: 'day', amount: 'amount',
  interest: 'interest', penalty: 'penalty', line: 'line of the return', line_id: 'bank line', event_id: 'entry', not_excluded: 'kind of business' };
export function gstRefusal(r) {
  const c = CODES[r?.code];
  return c ? `${c}${FIELD[r.field] ? `: ${FIELD[r.field]}` : ''}${r.row > 1 ? ` (line ${r.row})` : ''}` : invoiceRefusal(r);
}
// every fixed text of the page, for the test of the Chinese page
export const gstLabels = () => [PROBLEM, STATE, LINE, HELD, CHANGE, METHOD, BASIS, CODES, FIELD, ...[CATEGORY, KIND].map(Object.fromEntries)].flatMap((x) => Object.values(x));

const pick = (list, v) => list.map(([k, t]) => `<option value="${e(k)}"${k === v ? ' selected' : ''}>${e(t)}</option>`).join('');
const days = (list, v) => list.map((d) => `<option translate="no" value="${e(d)}"${d === v ? ' selected' : ''}>${e(d)}</option>`).join('');
const date = (name, label, value = '', hint = '') => field(label, (id) => `<input type="date" id="${id}" name="${name}" value="${e(value)}" required>`, hint);
const table = (heads, rows) => `<table><tr>${heads.map((h) => (h.startsWith('#') ? `<th class="num">${e(h.slice(1))}</th>` : `<th>${e(h)}</th>`)).join('')}</tr>${rows.join('')}</table>`;
const num = (n) => `<td class="num">${minor(n)}</td>`;

function nowHtml(ctx, st) {
  const { id } = ctx;
  if (st.state !== 'READY') {
    return `<section class="panel"><p>${st.state === 'NOT_REGISTERED' ? 'The company is not registered for GST/HST, so there is no return.' : 'The start of the registration or the reporting period is missing.'} <a href="/app/c/${id}/settings">Look at the settings</a></p></section>`;
  }
  const list = st.problems ?? [];
  return `<section class="panel"><h2>What to do now</h2>${list.length ? `<ul>${list.map((p) => `<li><span>${e(PROBLEM[p.code] ?? words(p.code))}</span>${p.period_end ? `: <span>period to ${e(p.period_end)}</span>` : ''}${p.code === 'GST_OVERDUE' || p.code === 'GST_DUE' ? `, <span>due ${e(p.date)}</span>` : ''}${p.amount !== undefined && p.amount !== null ? `, ${minor(p.amount)}` : ''}</li>`).join('')}</ul>` : '<p>No open problem.</p>'}`
    + `<p>The draft uses the invoices of now. You or the CPA hand the return in; this system never does.</p>${ctx.form('prepare', '', 'Prepare the next return', 'play')}</section>`;
}

function returnHtml(ctx, p) {
  const r = p.result;
  const held = r?.checks?.held ?? [];
  const other = p.method === 'QUICK' ? 'REGULAR' : 'QUICK';
  const tie = r?.checks?.tie;
  const agrees = (a, b) => (tie.state === 'NOT_CHECKED' ? 'No ledger export for that time' : a === b ? 'Agrees with the ledger' : 'Differs from the ledger');
  return `<section class="card" id="p${e(p.to)}"><h3><span>${e(p.from)} to ${e(p.to)}</span></h3><dl><dt>State</dt><dd>${e(STATE[p.state] ?? words(p.state))}</dd><dt>Due</dt><dd>${e(p.due)}</dd><dt>Method</dt><dd>${e(METHOD[p.method])}</dd>`
    + `${p.filed ? `<dt>Handed in</dt><dd>${e(p.filed.day)}</dd><dt>Net tax of the return</dt><dd>${minor(p.filed.net)}</dd>` : ''}${p.assessed ? `<dt>Net tax by the CRA</dt><dd>${minor(p.assessed.net)}</dd>` : ''}${p.open !== undefined ? `<dt>Open with the CRA</dt><dd>${minor(p.open)}</dd>` : ''}</dl>`
    + `${p.stale ? '<p>Documents changed since this draft. Prepare it again.</p>' : ''}`
    + (r ? `${table(['Line', 'What it is', '#Amount'], Object.keys(LINE).filter((k) => p.lines[k] || [101, 103, 106, 109].includes(Number(k))).map((k) => `<tr><td>${k}</td><td>${e(LINE[k])}</td>${num(p.lines[k])}</tr>`))}`
      + `<p><span>${e(METHOD[other])}</span>: ${minor(r.checks.compare[other])}. <span>Tax on the sales</span>: <span>${agrees(tie.collected_documents, tie.collected_ledger)}</span>. <span>Tax credits</span>: <span>${agrees(tie.input_documents, tie.input_ledger)}</span>.${Number(r.checks.unconfirmed) ? ` <span>${e(r.checks.unconfirmed)} documents are not confirmed yet.</span>` : ''}</p>`
      + (held.length ? `<details><summary>Documents to look at (${held.length})</summary>${table(['Date', 'Document', '#Tax at stake', 'Why'], held.map((h) => `<tr><td>${e(h.issue)}</td><td>${data(`${h.party} ${h.number ?? ''}`.trim())}</td>${num(h.stake)}<td>${h.codes.filter((c) => HELD[c]).map((c) => `<span>${e(HELD[c])}</span>`).join(', ')}</td></tr>`))}`
        + `<p><a href="/app/c/${ctx.id}/invoices?side=EXPENSE#problems">Answer them on the page Invoices</a></p></details>` : '')
      // step 7: the tax of a write-off on line 107, and of what was paid after all on line 104; each opens its record
      + (r.bad_debts?.length ? `<details><summary>Bad debts in it (${r.bad_debts.length})</summary>${table(['Day', 'What', 'Invoice', '#Tax'], r.bad_debts.map((b) => `<tr><td>${e(b.day)}</td><td>${b.what === 'OFF' ? 'Written off' : 'Paid after all'}</td><td><a href="/app/c/${ctx.id}/payments?id=${e(b.id)}" translate="no">${e(b.number)}</a></td>${num(b.tax)}</tr>`))}</details>` : '') : '')
    + ((p.changes ?? []).length ? `<h4>What the documents say now</h4>${table(['What', 'Document', '#Tax in the return', '#Tax now'], p.changes.map((c) => `<tr><td>${e(CHANGE[c.code] ?? words(c.code))}</td><td>${data(`${c.party} ${c.number ?? ''}`.trim())}</td>${num(c.was)}${num(c.now)}</tr>`))}<p>The return stays as it was handed in. A change is asked for at the CRA.</p>` : '')
    + (p.filed ? ((p.changes ?? []).length ? ctx.form('amend', hidden('period_end', p.to), 'Draft the changed return', 'play', true) : '') : ctx.form('prepare', hidden('period_end', p.to), r ? 'Prepare it again' : 'Prepare it', 'play', true)) + '</section>';
}

function recordHtml(ctx, st) {
  const ends = (st.periods ?? []).map((p) => p.to);
  const lines = st.bank_lines ?? [];
  const first = (st.periods ?? []).find((p) => !p.filed && p.state !== 'RUNNING') ?? st.periods?.[0];
  const kinds = { PAID: 'Paid', REFUND: 'Refund received', INSTALMENT: 'Instalment' };
  const every = [...new Set([...ends, ...lines.map((l) => l.period_end).filter(Boolean)])].sort();
  return `<h2 id="record">Record what happened</h2>${lines.length ? `<h3>Bank lines with the CRA</h3>${ctx.form('bank', table(['Date', 'Bank line', '#Amount', 'What it is', 'Reporting period'], lines.map((l) => `<tr><td>${e(l.day)}</td><td>${data(l.text)}</td>${num(l.amount_minor)}<td>${hidden('line_id', l.line_id)}<select name="line_kind" aria-label="What it is"><option value="">Leave it</option>`
    + `${pick(Object.entries(kinds).filter(([k]) => (k === 'REFUND') === (l.kind === 'REFUND')), l.period_end ? l.kind : '')}</select></td><td><select name="line_period" aria-label="Reporting period">${days(every, l.period_end ?? every.filter((d) => d < l.day).at(-1))}</select></td></tr>`)), 'Record these lines')}` : ''}`
    + (ends.length ? `<details${first && first.result && !first.filed ? ' open' : ''}><summary>Record something else</summary>${ctx.form('record', `<div class="fields">${select('kind', 'What happened', pick(KIND, 'FILED'))}${select('period_end', 'Reporting period', days(ends, first?.to))}${date('day', 'Day')}`
      + `${text('amount', 'Amount', { optional: true, max: 14, hint: 'Empty: the net tax of the draft. A minus is a refund' })}${text('interest', 'Interest', { optional: true, max: 14, hint: 'Of an assessment' })}${text('penalty', 'Penalty', { optional: true, max: 14, hint: 'Of an assessment' })}`
      + `${select('line', 'Line of the return', pick([['104', '104: added to the net tax'], ['107', '107: deducted from it']]), 'Only for an adjustment')}${select('outside', 'Prepared here', pick([['no', 'Yes'], ['yes', 'No, elsewhere']]), 'For a return that was handed in')}${text('reason', 'Note', { optional: true })}</div>`, 'Record it')}</details>` : '');
}

function accountHtml(ctx, st) {
  const rows = st.account ?? [];
  const events = [...(st.events ?? [])].reverse();
  const name = Object.fromEntries(KIND);
  const entryOf = Object.fromEntries(events.map((x) => [x.event_id, x.entry_no]));
  return `<h2 id="account">Account with the CRA</h2>${rows.length ? `<p>A plus is owed to the CRA, a minus to the company.</p>${table(['Day', 'What', 'Reporting period', '#Amount', '#Balance'], rows.map((a) => `<tr><td>${e(a.day)}</td><td>${e(name[a.kind])}${entryOf[a.event_id] ? `<br><a href="/app/c/${ctx.id}/transactions?id=${e(entryOf[a.event_id])}">Entry in the books</a>` : ''}</td><td>${e(a.period_end ?? '')}</td>${num(a.amount)}${num(a.balance)}</tr>`))}` : '<p>Nothing is recorded yet.</p>'}`
    + (events.length ? `<details><summary>Take a record back</summary>${ctx.form('void', `<div class="fields">${select('event_id', 'Record', events.map((x) => `<option translate="no" value="${e(x.event_id)}">${e(`${x.day} ${x.kind} ${x.period_end ?? ''}`)} ${minor(x.amount_minor)}</option>`).join(''))}${text('reason', 'Reason')}</div>`, 'Take it back')}</details>` : '');
}

function methodHtml(ctx, st) {
  const list = st.methods ?? [];
  const now = list[0];
  const starts = st.starts ?? [];
  return `<h2 id="method">Method</h2><dl><dt>GST/HST account</dt><dd translate="no">${e(st.registration.number ?? '')}</dd><dt>Registered since</dt><dd>${e(st.registration.since)}</dd><dt>Reporting period</dt><dd>${e(BASIS[st.registration.basis])}</dd><dt>Method</dt><dd>${now ? `<span>${e(METHOD[now.method])}</span> <span>from ${e(now.effective_from)}</span>` : 'Regular method'}</dd></dl>`
    + `<details><summary>Change the method</summary><p>Set the Quick Method only after the CRA confirmed your election. It starts on the first day of a reporting period and stays for a year at least.</p>${ctx.form('method', `<div class="fields">${select('method', 'Method', pick(Object.entries(METHOD), now?.method ?? 'REGULAR'))}${select('effective_from', 'Valid from', days(starts))}`
      + `${select('category', 'Kind of business', pick(CATEGORY, now?.category ?? 'SERVICES'))}${select('not_excluded', 'None of the kinds the CRA excludes', pick([['no', 'Not said'], ['yes', 'Yes, none of them']]), 'Excluded are for example lawyers, accountants, bookkeepers, financial consultants and tax preparers')}`
      + `${text('associated_sales', 'Yearly sales of associated companies', { optional: true, max: 14 })}${select('source_id', 'Letter of the CRA', `<option value="">None yet</option>${(st.letters ?? []).map((l) => `<option translate="no" value="${e(l.source_id)}">${e(l.name)}</option>`).join('')}`, 'From the Inbox folder of the CRA notices', true)}${text('reason', 'Reason')}</div>`, 'Save the method')}</details>`;
}

function instalmentsHtml(ctx, st) {
  const show = (title, x) => (x?.state === 'REQUIRED' ? `<h3>${title}</h3>${table(['Quarter end', 'Due', '#Amount', '#Recorded'], x.dates.map((d) => `<tr><td>${e(d.quarter_end)}</td><td>${e(d.due)}</td>${num(d.amount)}${num(d.paid)}</tr>`))}` : '');
  const body = show('This fiscal year', st.instalments) + show('Next fiscal year', st.next_instalments);
  return st.registration.basis === 'ANNUAL' ? `<h2 id="instalments">Instalments</h2>${body || '<p>None: the net tax of a year is below $3,000.</p>'}` : '';
}

// the fiscal year of the page stands in its head (years.js); a form here names the reporting period it is about
export function gstHtml(st, csrf, cid) {
  if (!st.ok) return { status: 409, body: `<p>${e(gstRefusal(st))}</p>` };
  // OD-173: the user of a CPA reads the figures in the versions that the CPA released; none is in this answer of the server
  if (st.held) return { status: 200, body: `<p class="notice">Your CPA prepares the GST/HST returns here. You see the figures as soon as the CPA releases them.</p><p class="row"><a class="button quiet" href="/app/c/${e(cid)}/reports">${icon('file')}Company reports</a> <a class="button quiet" href="/app/c/${e(cid)}/calendar">${icon('calendar')}Calendar</a></p>` };
  const ctx = { id: e(cid), form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/gst/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  if (st.state !== 'READY') return { status: 200, body: nowHtml(ctx, st) };
  const returns = `<h2 id="returns">Returns of the year</h2>${(st.periods ?? []).length ? st.periods.map((p) => returnHtml(ctx, p)).join('') : '<p>No reporting period of this year has begun.</p>'}<p>The working papers are written to 40-CPA-Worksheets and 50-Corp-Reports in the company folder in Google Drive.</p>`;
  return { status: 200, body: nowHtml(ctx, st) + returns + [recordHtml, accountHtml, methodHtml, instalmentsHtml].map((f) => f(ctx, st)).join('') };
}

// ------------------------------------------------------------------------------------------------------ actions
const money = (v) => v.replaceAll(',', '').replace('$', '');
const given = (f, keys) => Object.fromEntries(keys.map((k) => [k, get(f, k)]).filter(([, v]) => v));
const drafted = (r) => `The draft to ${r.to} is ready: net tax ${minor(r.lines['109']).replace(/<[^>]*>/g, '')}.`;
const ACTIONS = {
  prepare: (f) => ({ tool: 'gst_prepare', input: given(f, ['period_end']), say: drafted }),
  amend: (f) => ({ tool: 'gst_prepare', input: { ...given(f, ['period_end']), amend: true }, say: drafted }),
  bank: (f) => {
    const [ids, kinds, ends] = ['line_id', 'line_kind', 'line_period'].map((k) => f.getAll(k).map(String));
    const entries = ids.map((line_id, i) => ({ kind: kinds[i], period_end: ends[i], line_id })).filter((x) => x.kind).slice(0, 60);
    return entries.length ? { tool: 'gst_record', input: { entries }, say: (r) => `Recorded: ${r.entries.length}.` } : { refused: 'NOTHING' };
  },
  record: (f) => {
    const kind = get(f, 'kind');
    const x = { kind, day: get(f, 'day'), ...(kind === 'BALANCE' ? {} : given(f, ['period_end'])), ...(get(f, 'amount') ? { amount: money(get(f, 'amount')) } : {}), ...given(f, ['reason']) };
    if (kind === 'ASSESSED') for (const k of ['interest', 'penalty']) if (get(f, k)) x[k] = money(get(f, k));
    if (kind === 'ADJUSTMENT') x.line = get(f, 'line');
    if (kind === 'FILED' && get(f, 'outside') === 'yes') x.outside = true;
    return { tool: 'gst_record', input: { entries: [x] }, say: (r) => `Recorded: ${r.entries.length}.` };
  },
  void: (f) => ({ tool: 'gst_record', input: { entries: [{ kind: 'VOID', event_id: Number(get(f, 'event_id')), reason: get(f, 'reason') }] }, say: () => 'The record is taken back.' }),
  method: (f) => {
    const quick = get(f, 'method') === 'QUICK';
    return { tool: 'gst_method_set', input: { method: get(f, 'method'), effective_from: get(f, 'effective_from'), ...(quick ? { category: get(f, 'category'), not_excluded: get(f, 'not_excluded') === 'yes', ...(get(f, 'associated_sales') ? { associated_sales: money(get(f, 'associated_sales')) } : {}) } : {}),
      ...given(f, ['source_id']), reason: get(f, 'reason') }, say: () => 'The method is saved. Prepare the returns again.' };
  },
};

// One form of the page. deps: { call(tool, input) } -> { view, text, ok }
export async function gstPost(action, form, cid, { call }) {
  const view = '';
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  if (a.refused || (a.input.source_id !== undefined && !UUID_RE.test(a.input.source_id))) return { view, ok: false, text: `Not done: ${gstRefusal(a.refused ? { code: a.refused } : { code: 'E-INPUT', field: 'source_id' })}.` };
  const r = await call(a.tool, { company_id: cid, ...a.input });
  return r.ok ? { view, ok: true, text: a.say(r) } : { view, ok: false, text: `Not done: ${gstRefusal(r)}.` };
}
