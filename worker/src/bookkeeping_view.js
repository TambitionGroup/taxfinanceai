// The page Bookkeeping (TFAI-NVR-002, OD-161: R-195 to R-197; next version, step 4): the lines of all bank and card statements of a
// fiscal year in one list, one line for one transaction, and one press that confirms exactly the lines shown. A person says what a
// line is for, also for many lines at once; an amount, a day or a text is never typed over: it is corrected beside the original, and
// the statement is checked again. K3 adds up, checks and confirms; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, digits, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { filedYears, reasonAsk, reasonFields, reasonOf, reasonRefusal } from './reason_view.js';
import { driveFile } from './files_view.js';
import { WAITS, driveLink } from './review_view.js';
import { OWES, offerText, paysIt, settleLink } from './settle_view.js';
import { entryLink } from './entry_view.js';
import { bookParts } from './trade_view.js';
import { filesHtml } from './bankfile_view.js';
import { yearName } from './years.js';

export const WHAT = { OPERATING_EXPENSE: 'Cost of the business', REVENUE_RECEIPT: 'Income', CARD_SETTLEMENT: 'Credit card payment', TRANSFER: 'Transfer', LOAN_PRINCIPAL: 'Loan', CAPITAL_EXPENDITURE: 'Purchase of an asset',
  INVESTMENT_PURCHASE: 'Investment', TAX_INSTALMENT: 'Tax payment to the CRA' };
const OPEN = 'To be clarified';
const BASIS = { PERSON: 'Confirmed', CLASS: 'Confirmed', BEFORE: 'Accepted before the confirmation was introduced' };
const SAID = { RULE: 'By a rule', PAIRING: 'By the two sides of a transfer', CONFIRMATION: 'By a person' };
const WAIT = { BALANCE_MISMATCH: 'The balances and the lines do not add up', BALANCE_FAILED: 'The balances and the lines do not add up', CONTINUITY_GAP: 'It does not continue the statement before it',
  STATEMENT_CHANGED: 'The file of this statement changed', STATEMENT_OVERLAP: 'Another statement covers a part of the same period', COVERAGE_OVERLAP: 'Another statement covers a part of the same period' };
const CODES = { 'E-CONFIRM-PERSON': 'only the CPA or the owner confirms a line, on this page', 'E-LINE-CHANGED': 'a line changed after this page was opened; it is marked in the list', 'E-STATEMENT-CHECK': 'the lines and the balances of the statement would not add up',
  'E-LINE-USED': 'the line belongs to an entry already; reverse that entry first', 'E-REASON-MISSING': 'choose the reason of the change', 'E-YEAR-LOCKED': 'the fiscal year is closed', 'E-INPUT-DATE': 'the day does not lie in the period of the statement',
  'E-INPUT-AMOUNT': 'this amount is not right', 'E-INPUT-MISSING': 'say what the lines are for, or write a note', 'E-NOT-FOUND': 'this line or paper is not there', NOTHING: 'mark at least one line', SAME: 'no line was changed', EMPTY: 'the text of the line is missing', 'E-INPUT-TEXT': 'write the note in a few words',
  MANY: 'mark at most 500 lines at once' };
// what rests on a line, so that its amount, direction and day stay as they are (tfai_line_used)
const USED = { MATCHED: 'the line is matched with a record; undo the match first', BOOKED: 'the line belongs to an entry already; reverse that entry first', PAYROLL: 'the line pays a payroll; take that payment back first', GST: 'the line pays a GST/HST return; take that payment back first',
  EXCHANGE_RATE: 'the line carries an exchange rate of its own; remove that rate first', SUPPLIER_DOCUMENT: 'the line pays a supplier invoice; change that invoice first' };
const CHANGED = 'This line changed after the page was opened';
const REPEATED = 'The same file again';
const SECOND = 'The second reading is not done yet.';
const NOW = 'Now it reads';
export const bookkeepingLabels = () => [WHAT, { OPEN }, BASIS, SAID, WAIT, CODES, USED, { CHANGED, REPEATED, SECOND, NOW }].flatMap((x) => Object.values(x));
const ownText = (r) => (r?.code === 'E-LINE-USED' ? USED[r.reason] : r?.code === 'E-INPUT-TEXT' && r.row !== undefined ? CODES.EMPTY : undefined);
export const lineRefusal = (r) => `${reasonRefusal(r) ?? ownText(r) ?? CODES[r?.code] ?? (r?.code === 'E-INPUT' ? unknown(r.code) : invoiceRefusal(r))}${r?.row !== undefined ? ` (line ${r.row})` : ''}`;

const MONTH_RE = /^2[01][0-9]{2}-(0[1-9]|1[0-2])$/;
const lastDay = (m) => new Date(Date.UTC(Number(m.slice(0, 4)), Number(m.slice(5)), 0)).toISOString().slice(0, 10);

// what the address says: the account, the month, the confirmed lines too, the lines with a question only; one line; one statement
export function bookkeepingQuery(url) {
  const id = (k) => { const v = url.searchParams.get(k) ?? ''; return UUID_RE.test(v) ? v : ''; };
  const month = url.searchParams.get('month') ?? '';
  return { line: id('line'), statement: id('statement'), account: id('account'), month: MONTH_RE.test(month) ? month : '', all: url.searchParams.get('state') === 'ALL', question: url.searchParams.get('question') === '1' };
}
// the read of the page: { input, year }. One line and one statement are read whole, also when they reach into another year
export function bookkeepingRead(url) {
  const q = bookkeepingQuery(url);
  if (q.line) return { input: { line_id: q.line }, year: '' };
  if (q.statement) return { input: { statement_id: q.statement, state: 'ALL' }, year: '' };
  return { input: { state: q.all ? 'ALL' : 'WAITING', ...(q.account ? { account_id: q.account } : {}), ...(q.month ? { from: `${q.month}-01`, to: lastDay(q.month) } : {}) }, year: 'FY' };
}
const address = (q) => { const s = Object.entries({ account: q.account, month: q.month, state: q.all ? 'ALL' : '', question: q.question ? '1' : '' }).filter(([, v]) => v).map(([k, v]) => `${k}=${v}`).join('&'); return s ? `?${s}` : ''; };
const monthsOf = (y) => {
  const out = [];
  if (!y) return out;
  for (let [a, m] = y.start.split('-').map(Number); `${a}-${String(m).padStart(2, '0')}` <= y.end.slice(0, 7) && out.length < 24; [a, m] = m === 12 ? [a + 1, 1] : [a, m + 1]) out.push(`${a}-${String(m).padStart(2, '0')}`);
  return out;
};
const money = (v, cur) => (v === undefined || v === null ? '' : minor(v, cur));
const num = (v, cur) => `<td class="num">${money(v, cur)}</td>`;
const cut = (html) => `<details class="cut"><summary>${html}</summary></details>`;
const span = (a, b) => `<span>${e(a)} to ${e(b)}</span>`;

function confirmedHtml(c) {
  if (!c) return '<span class="state waiting">Waits for the confirmation</span>';
  if (c.basis === 'BEFORE') return `<span class="state accepted">${BASIS.BEFORE}</span>`;
  return `<span class="state accepted">Confirmed</span> <small>${c.by ? `${data(c.by)}, ` : ''}${e(when(c.at))}</small>`;
}
const whatHtml = (k) => (WHAT[k] ? `<span>${WHAT[k]}</span>` : `<span class="state waiting">${OPEN}</span>`);
const nameOf = (r, s) => data((r.accounts ?? []).find((a) => a.account_id === s.account_id)?.account ?? '');
const fileOf = (r, id) => { const f = r.originals?.[id]; return f ? driveFile(f.file_id, f.name) : ''; };

// what stays out of the list, with its reason (11.20): the others go on
function outsideHtml(ctx, r) {
  const out = [];
  for (const s of r.failed ?? []) out.push(`<li>${nameOf(r, s)} ${span(s.from, s.to)}: <strong>${WAIT[s.reason] ?? unknown(s.reason)}</strong>${s.difference_minor !== undefined && s.difference_minor !== null ? `, <span>Amount of the difference</span>: <b>${money(s.difference_minor, s.currency)}</b>` : ''} ${fileOf(r, s.source_id)} <a href="${ctx.at}?statement=${e(s.statement_id)}">Correct beside the original</a></li>`);
  for (const x of r.readings ?? []) out.push(`<li>${fileOf(r, x.source_id)}: ${(x.reasons ?? []).map((k) => `<strong>${WAITS[k] ?? (k === 'SECOND_READING' ? SECOND : unknown(k))}</strong>`).join(' ')} <a href="/app/c/${e(ctx.cid)}/confirm/${e(x.record_id)}">Compare with the original</a></li>`);
  for (const m of r.missing ?? []) out.push(`<li>${data(m.account)}: <strong>No statement for these days</strong> ${span(m.from, m.to)}</li>`);
  for (const d of r.repeated ?? []) out.push(`<li>${data(d.name ?? '')}: <strong>${REPEATED}</strong>, <span>counted once</span> ${fileOf(r, d.source_id)}</li>`);
  return out.length ? `<section class="notice warn" id="outside"><h2>Not in the list</h2><ul>${out.join('')}</ul></section>` : '';
}

// what one press will confirm (11.17): statements, lines and sums of each account, and exactly the lines shown
function confirmHtml(ctx, r, q) {
  if (!r.waiting?.length) return r.lines.length || r.statements.length ? '<p class="notice ok">Every line shown here is confirmed.</p>' : '';
  const rows = r.waiting.map((w) => `<tr><td>${data(w.account)}</td><td class="num">${e(w.statements)}</td><td class="num">${e(w.lines)}</td>${num(w.in_minor, w.currency)}${num(w.out_minor, w.currency)}<td>${data(w.currency)}</td><td class="num">${e(w.to_clarify)}</td></tr>`).join('');
  const marks = new Map();
  for (const l of r.lines) if (!l.confirmation) marks.set(l.statement_id, [...(marks.get(l.statement_id) ?? []), l.mark]);
  // the lines that pay an open invoice, or prove a payment that was recorded by hand (R-258, R-259): the person can take each tick off
  const offered = q.question ? [] : r.lines.filter((l) => !l.confirmation && r.offers?.[l.line_id]?.code);
  const unclear = r.lines.filter((l) => !l.confirmation && r.offers?.[l.line_id]?.several);
  const open = unclear.filter((l) => !r.offers[l.line_id].owed);
  const owed = unclear.length - open.length;  // wages, payroll deductions, GST/HST and dividends: more lines fit than were approved or filed, or one line fits several
  const several = open.length;
  const wait = [open.some((l) => l.in_minor) && ['INCOME', 'Money received'], open.some((l) => !l.in_minor) && ['EXPENSE', 'Money paid']].filter(Boolean);
  const pays = offered.length ? `<fieldset class="part offers"><legend><h3>What these lines pay</h3></legend>${offered.map((l) => { const o = r.offers[l.line_id]; return `<label class="tick">${hidden('offer', `${l.statement_id} ${l.mark}.${o.code}`)}<input type="checkbox" name="take" value="${e(`${l.statement_id} ${l.mark}.${o.code}`)}" data-of="offer" checked><span><span>${e(l.date)}</span> <b translate="no">${e(`${l.in_minor ? '' : '-'}${money(l.in_minor ?? l.out_minor, l.currency)} ${l.currency}`)}</b> ${o.kind === 'TRANSFER' || Object.hasOwn(OWES, o.kind) ? '' : `<span>${paysIt(o) ? 'It pays' : 'It proves'}</span> `}${offerText(o, !!l.in_minor)}</span></label>`; }).join('')}<p class="hint">A line without its tick is confirmed too, and stands under "To be clarified" in the books.</p></fieldset>` : '';
  const more = several && !q.question ? `<p class="notice"><span>${several === 1 ? 'For one line several open invoices fit.' : `For ${several} lines several open invoices fit.`} Choose the right one after the confirmation.</span> ${wait.map(([side, t]) => `<a href="${e(settleLink(ctx.at.replace(/\/bookkeeping$/, ''), { side, lines: true }))}">${wait.length > 1 ? t : 'Bank lines that wait'}</a>`).join(' ')}</p>` : '';
  const which = owed && !q.question ? `<p class="notice"><span>${owed === 1 ? 'For one line it is not clear which wages, deductions, GST/HST or dividend it pays.' : `For ${owed} lines it is not clear which wages, deductions, GST/HST or dividend they pay.`} Choose it after the confirmation.</span> <a href="${e(entryLink(ctx.at.replace(/\/bookkeeping$/, ''), { state: 'clarify' }))}">Transactions to be clarified</a></p>` : '';
  const press = q.question ? '<p>The list shows only the lines with a question. Show all lines to confirm them.</p>'
    : `<form method="post" action="/app/lines/confirm">${ctx.head}${hidden('back', address(q))}${[...marks].map(([id, m]) => hidden('statement', `${id} ${m.join(' ')}`)).join('')}${pays}${more}${which}<button>${icon('yes')}Confirm the lines shown</button></form>`;
  return `<section class="panel" id="confirm"><h2>One confirmation</h2><p>These lines wait. Look through the list below, then confirm it once. A line whose purpose is not known is confirmed as a movement of the bank, and its question stays open. Before the confirmation no line counts in a report, a paper or a reconciliation.</p>`
    + `<table class="wide"><tr><th>Account</th><th class="num">Statements</th><th class="num">Lines</th><th class="num">Money in</th><th class="num">Money out</th><th>Currency</th><th class="num">${OPEN}</th></tr>${rows}</table>${r.more ? '<p class="notice warn">There are more lines than one list holds. Confirm these; the others follow.</p>' : ''}${press}</section>`;
}

function filterHtml(ctx, r, q, y) {
  const months = monthsOf(y);
  const option = (v, t, on) => `<option value="${e(v)}"${on ? ' selected' : ''}>${t}</option>`;
  return `<form method="get" action="${ctx.at}" class="row filter"><select name="account" aria-label="Account">${option('', 'All accounts', !q.account)}${(r.accounts ?? []).map((a) => `<option value="${e(a.account_id)}" translate="no"${a.account_id === q.account ? ' selected' : ''}>${e(a.account)}</option>`).join('')}</select>`
    + `<select name="month" aria-label="Month">${option('', 'The whole year', !q.month)}${months.map((m) => `<option value="${m}" translate="no"${m === q.month ? ' selected' : ''}>${m}</option>`).join('')}</select>`
    + `<select name="state" aria-label="State">${option('', 'Lines that wait', !q.all)}${option('ALL', 'All lines', q.all)}</select><label><input type="checkbox" name="question" value="1"${q.question ? ' checked' : ''}> With a question only</label><button class="quiet">Show</button></form>`;
}

// a statement can begin before the days shown, or end after them: its sums are those of the whole statement, and its other lines are named
function othersHtml(ctx, s) {
  if (!s.others) return '';
  const wait = s.others_waiting ?? 0;
  return `<p class="${wait ? 'notice warn' : 'hint'}"><span>${s.others === 1 ? '1 line of this statement lies outside the days shown here.' : `${e(s.others)} lines of this statement lie outside the days shown here.`}</span>${wait ? ` <span>${wait === 1 ? '1 of them waits for the confirmation.' : `${e(wait)} of them wait for the confirmation.`}</span>` : ''} <a href="${ctx.at}?statement=${e(s.statement_id)}">Show the whole statement</a></p>`;
}

function linesHtml(ctx, r, lines, s, bad) {
  const notes = new Map((r.notes ?? []).map((n) => [n.line_id, n]));
  const papers = new Map();
  for (const p of r.papers ?? []) papers.set(p.line_id, [...(papers.get(p.line_id) ?? []), p]);
  const row = (l) => {
    const n = notes.get(l.line_id);
    const own = n?.source_id ? [fileOf(r, n.source_id)] : [];
    const paper = [...own, ...(papers.get(l.line_id) ?? []).map((p) => { const f = r.originals?.[p.source_id]; return driveFile(f?.file_id, [p.party, p.number].filter(Boolean).join(' ') || f?.name || ''); })].filter(Boolean).join(', ');
    const wrong = bad.has(`${l.statement_id} ${l.line_no}`);
    return `<tr${wrong ? ' class="bad"' : ''}><td><input type="checkbox" name="line" value="${e(l.line_id)}" aria-label="Mark this line"></td><td>${e(l.date)}</td><td class="cut">${cut(`${data(l.description)}${n?.note ? ` <i translate="no">${e(n.note)}</i>` : ''}`)}</td>${num(l.in_minor, l.currency)}${num(l.out_minor, l.currency)}<td>${whatHtml(l.class)}</td>`
      + `<td class="paper">${paper}</td><td>${wrong ? `<span class="state rejected">${CHANGED}</span> ` : ''}<a class="state ${l.confirmation ? 'accepted' : 'waiting'}" href="${ctx.at}?line=${e(l.line_id)}" title="History">${!l.confirmation ? 'Waits' : l.confirmation.basis === 'BEFORE' ? 'Accepted earlier' : 'Confirmed'}</a>${l.corrected ? ' <span class="state">Corrected</span>' : ''}</td></tr>`;
  };
  return `<section class="statement"><h3>${nameOf(r, s)} ${span(s.from, s.to)}</h3><p class="tally"><span><span>Opening balance</span> <b>${money(s.opening_minor, s.currency)}</b></span><span><span>Money in</span> <b>${money(s.in_minor, s.currency)}</b></span><span><span>Money out</span> <b>${money(s.out_minor, s.currency)}</b></span>`
    + `<span><span>Closing balance</span> <b>${money(s.closing_minor, s.currency)}</b> ${data(s.currency)}</span><span>${fileOf(r, s.source_id)}</span><a href="${ctx.at}?statement=${e(s.statement_id)}">Correct beside the original</a></p>${othersHtml(ctx, s)}`
    + `<table class="lines"><tr><th></th><th>Date</th><th>Text</th><th class="num">Money in</th><th class="num">Money out</th><th>What for</th><th>Invoice or receipt</th><th>State</th></tr>${lines.map(row).join('')}</table></section>`;
}

// what a person says about the marked lines, one or many (R-197); a client can say it, the CPA or the owner confirms with it
function answerHtml(ctx, docs) {
  const doc = (d) => `<option value="${e(d.source_id)}" translate="no">${e([d.party, d.number, d.issue, minor(d.total_minor, d.currency), d.currency].filter(Boolean).join(' '))}</option>`;
  return `<div class="panel answer"><h2>Marked lines</h2><p>Mark one line or many, say what they are for, and save. An amount, a day or a text is corrected beside the original only.</p><div class="fields"><div class="field"><label for="what">What for</label><select id="what" name="class"><option value="">No change</option>${Object.entries(WHAT).map(([k, t]) => `<option value="${k}">${t}</option>`).join('')}</select></div>`
    + `<div class="field"><label for="note">Note</label><input type="text" id="note" name="note" maxlength="400"></div>${docs.length ? `<div class="field"><label for="paper">Invoice or receipt</label><select id="paper" name="source_id"><option value="">No change</option><option value="NONE">No paper</option>${docs.map(doc).join('')}</select></div>` : ''}`
    + `${ctx.filed ? reasonFields('', '', false) : ''}</div><button class="quiet" data-some="line" data-one="class note source_id">${icon('yes')}Save for the marked lines</button></div>`;
}

// one line with everything it said, who confirmed it, what it is for and the notes
function lineHtml(ctx, r) {
  const list = (title, rows) => (rows.length ? `<h2>${title}</h2><table class="wide">${rows.join('')}</table>` : '');
  const by = (x) => `<td>${x.by ? data(x.by) : ''}</td><td>${e(when(x.at))}</td>`;
  return `<p class="row"><a class="button quiet" href="${ctx.at}">${icon('back')}Bookkeeping</a> <a class="button quiet" href="${ctx.at}?statement=${e(r.statement_id)}">${icon('file')}Correct beside the original</a></p><h2>The line and its versions</h2><p><span>Line ${e(r.line_no)}</span> ${fileOf(r, r.source_id)}</p>`
    + `<table class="wide"><tr><th class="num">Version</th><th>Date</th><th>Text</th><th class="num">Amount</th><th>State</th><th>Replaced</th></tr>${r.versions.map((v) => `<tr><td class="num">${e(v.version_no)}</td><td>${e(v.date)}</td><td>${data(v.description)}</td>${num(v.amount_minor, v.currency)}<td>${confirmedHtml(v.confirmation)}</td><td>${v.replaced_at ? `${e(when(v.replaced_at))} ${data(v.reason ?? '')}` : ''}</td></tr>`).join('')}</table>`
    + list('What for', (r.classes ?? []).map((c) => `<tr><td>${whatHtml(c.class)}</td><td>${SAID[c.basis] ? `<span>${SAID[c.basis]}</span>` : ''}</td><td>${data(c.reason ?? '')}</td>${by(c)}</tr>`))
    + list('Notes and papers', (r.notes ?? []).map((n) => `<tr><td>${data(n.note ?? '')}</td><td>${n.source_id ? fileOf(r, n.source_id) : ''}</td>${by(n)}</tr>`));
}

const oneLine = (v) => String(v ?? '').replace(/\s*[\r\n]+\s*/g, ' ').trim();  // a field of one line keeps no line break: the text is compared as the field shows it
// the reading of one statement beside its original (11.23): every line that is changed gets a new version and waits again
function correctHtml(ctx, r) {
  const s = (r.statements ?? [])[0] ?? (r.failed ?? [])[0];
  if (!s) return `<p>${e(lineRefusal({ code: 'E-NOT-FOUND' }))}</p>`;
  const cur = s.currency;
  const plain = (n) => minor(n, cur).replaceAll(',', '');
  const AMOUNT = digits(cur) === 0 ? '[0-9]{1,12}' : '[0-9]{1,12}([.][0-9]{1,2})?';  // as many decimals as the currency has
  const was = ctx.typed?.was ?? {};
  const own = new Set(ctx.typed?.own ?? []);
  const row = (l) => {
    const dir = l.in_minor ? 'IN' : 'OUT';
    const amount = plain(l.in_minor ?? l.out_minor);
    const text = oneLine(l.description);
    const k = e(l.line_no);
    const version = Number(l.mark.split('.')[1]);
    const changed = was[l.line_no] !== undefined && was[l.line_no] !== version;  // somebody else corrected this line while the page was open
    const now = changed && own.has(l.line_no) ? ` <span>${NOW}</span>: ${data([l.date, text, `${dir === 'OUT' ? '-' : ''}${amount}`].join(' '))}` : '';
    const field = (n, v, label, more = '') => `<input type="text" name="${n}_${k}" value="${e(v)}" aria-label="${label}" autocomplete="off"${more}${v ? ' required' : ''}>`;
    return `<tr${changed ? ' class="bad"' : ''}><td class="num">${k}${hidden(`w_${l.line_no}`, JSON.stringify([version, l.date, amount, dir, text]))}${changed ? `<br><span class="state rejected">${CHANGED}</span>${now}` : ''}</td><td>${field('d', l.date, 'Date', ' pattern="[0-9]{4}-[0-9]{2}-[0-9]{2}" size="10"')}</td><td>${field('t', text, 'Text', ' maxlength="500"')}</td>`
      + `<td><select name="r_${k}" aria-label="Direction"><option value="IN"${dir === 'IN' ? ' selected' : ''}>Money in</option><option value="OUT"${dir === 'OUT' ? ' selected' : ''}>Money out</option></select></td><td>${field('a', amount, 'Amount', ` pattern="${AMOUNT}" inputmode="decimal" size="12"`)}</td></tr>`;
  };
  const view = driveLink(r.originals?.[s.source_id]?.file_id, 'preview');
  const form = `<form method="post" action="/app/lines/correct" class="correct">${ctx.head}${hidden('statement_id', s.statement_id)}<table class="correct"><tr><th class="num">Line</th><th>Date</th><th>Text</th><th>Direction</th><th>Amount</th></tr>${r.lines.map(row).join('')}</table>${reasonAsk('WRONG_AMOUNT')}<div class="row"><button>${icon('yes')}Save the correction</button></div></form>`;
  return `<p><a class="button quiet" href="${ctx.at}">${icon('back')}Bookkeeping</a></p><h2>${nameOf(r, s)} ${span(s.from, s.to)}</h2><p>Change only what was read wrongly. The statement is then checked again, and the changed lines wait for the confirmation; the others keep theirs.</p>`
    + `${s.reason ? `<p class="notice bad"><span>${WAIT[s.reason] ?? unknown(s.reason)}</span>${s.difference_minor ? `<br><span>Amount of the difference</span>: <b>${money(s.difference_minor, cur)}</b>` : ''}</p>` : ''}<dl><dt>Opening balance</dt><dd>${money(s.opening_minor, cur)}</dd><dt>Closing balance</dt><dd>${money(s.closing_minor, cur)}</dd></dl>`
    + `${view ? `<div class="review"><div class="document"><iframe src="${e(view)}" title="The original" width="640" height="820" sandbox="allow-scripts allow-same-origin allow-popups" referrerpolicy="no-referrer"></iframe></div><div>${form}</div></div>` : `<p>${fileOf(r, s.source_id)}</p>${form}`}`;
}

// r: line_confirm_list; q: bookkeepingQuery; docs: the invoices of the year; bad: the lines a refusal names; y: the fiscal year of the page
export function bookkeepingHtml(r, csrf, cid, q, { y, years = [], docs = [], bad = [], typed = null } = {}) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(lineRefusal(r))}</p>` };
  const ctx = { cid, at: `/app/c/${e(cid)}/bookkeeping`, head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}`, filed: y ? filedYears(years).has(Number(y.year)) : false, typed };
  if (q.line) return { status: 200, body: lineHtml(ctx, r) };
  if (q.statement) return { status: 200, frame: true, body: correctHtml(ctx, r) };
  const marked = new Set(bad.map((x) => `${x.statement_id} ${x.line_no}`));
  const shown = r.lines.filter((l) => !q.question || !WHAT[l.class] || marked.has(`${l.statement_id} ${l.line_no}`));
  const by = new Map();
  for (const l of shown) by.set(l.statement_id, [...(by.get(l.statement_id) ?? []), l]);
  const list = r.statements.filter((s) => by.has(s.statement_id)).map((s) => linesHtml(ctx, r, by.get(s.statement_id), s, marked)).join('');
  return { status: 200, body: `${bookParts(cid, 'lines')}<p class="lead">All bank and card statements of the fiscal year in one list. The system reads and checks them; you look through the lines and confirm them once.</p>${y ? `<p>${yearName(y)}</p>` : ''}${outsideHtml(ctx, r)}${filesHtml(ctx, r)}${confirmHtml(ctx, r, q)}${filterHtml(ctx, r, q, y)}`
    + `${list ? `<form method="post" action="/app/lines/answer" class="book">${ctx.head}${hidden('back', address(q))}${list}${answerHtml(ctx, docs)}</form>` : `<p>${q.all || q.question || q.month || q.account ? 'No line fits this choice.' : 'No line waits.'}</p>`}`
    + `<p>The books of a company on Wave stand on the page Ledger and comparison, read-only, with the date of each report. <a href="/app/c/${e(cid)}/ledger">Ledger and comparison</a></p>` };
}

const BACK = /^\?[a-zA-Z0-9=&-]{1,200}$/;
// deps: { call(tool, input) } -> { view, text, ok, bad }
export async function linesPost(action, form, cid, { call }) {
  const back = BACK.test(get(form, 'back')) ? get(form, 'back') : '';
  // why: the field of the form that the refusal speaks of; a line of a statement has its own fields
  const PART = { date: 'd', amount: 'a', direction: 'r', description: 't' };
  const no = (r, view = back) => ({ view, ok: false, text: `Not done: ${lineRefusal(r)}.`, bad: r.code === 'E-LINE-CHANGED' ? r.items ?? [] : [], why: r.row !== undefined ? { code: r.code, field: `${PART[r.field] ?? 't'}_${r.row}` } : r });
  if (action === 'confirm') {
    // a ticked offer goes with the mark of its line: <line>.<version>.<class>.<offer>
    const taken = new Map(form.getAll('take').map(String).filter((x) => /^[0-9a-f-]{36} [0-9]+\.[0-9]+\.[0-9]+\.[IPBTWRGD][0-9]{1,9}$/.test(x)).map((x) => [x.slice(0, x.lastIndexOf('.')), x.slice(37)]));
    const statements = form.getAll('statement').map((x) => { const [id, ...m] = String(x).split(' '); return { statement_id: id, lines: m.map((k) => taken.get(`${id} ${k}`) ?? k).join(' ') }; });
    if (!statements.length) return no({ code: 'NOTHING' });
    const r = await call('line_confirm', { company_id: cid, statements });
    if (!r.ok) return no(r);
    if (r.outcome === 'UNCHANGED') return { view: back, ok: true, text: 'These lines were confirmed already. Nothing changed.' };
    return { view: back, ok: true, text: `Lines confirmed: ${r.lines}, in statements: ${r.statements}.${r.to_clarify ? ` To be clarified: ${r.to_clarify}.` : ''}`, ...(taken.size ? { more: `<p class="notice ok"><span>Payments and transfers recorded or proved with it: ${taken.size}.</span> <a href="/app/c/${e(cid)}/payments">Payments received</a> <a href="/app/c/${e(cid)}/payments?side=EXPENSE">Payments made</a> <a href="/app/c/${e(cid)}/transactions">Transactions</a></p>` } : {}) };
  }
  if (action === 'answer') {
    const ids = [...new Set(form.getAll('line').map(String).filter((x) => UUID_RE.test(x)))];
    if (!ids.length) return no({ code: 'NOTHING' });
    if (ids.length > 500) return no({ code: 'MANY', field: 'line' });
    const [what, note, paper] = ['class', 'note', 'source_id'].map((k) => get(form, k));
    if (!what && !note && !paper) return no({ code: 'E-INPUT-MISSING', field: 'class' });
    const r = await call('line_answer', { company_id: cid, line_ids: ids, ...(Object.hasOwn(WHAT, what) ? { class: what } : {}), ...(note ? { note } : {}), ...(paper ? { source_id: paper === 'NONE' ? '' : paper } : {}), ...reasonOf(form) });
    if (!r.ok) return no(r);
    return { view: back, ok: true, text: r.changed ? `Lines changed: ${r.changed}.${r.confirmed ? ` Confirmed with it: ${r.confirmed}.` : ''}` : 'Nothing changed.' };
  }
  if (action === 'correct') {
    const id = get(form, 'statement_id');
    const view = UUID_RE.test(id) ? `?statement=${id}` : '';
    const lines = [];
    const typed = { was: {}, own: [] };  // the versions that the page held, and the lines that the person changed
    const same = [];
    let wrong = null;
    for (const [k, v] of [...form.entries()]) {
      const no_ = /^w_([0-9]{1,9})$/.exec(k)?.[1];
      if (!no_) continue;
      let was;
      try { was = JSON.parse(String(v)); } catch { was = []; }
      const [version, date, amount, direction, description] = Array.isArray(was) ? was : [];
      const now = { date: get(form, `d_${no_}`), amount: get(form, `a_${no_}`), direction: get(form, `r_${no_}`), description: get(form, `t_${no_}`) };
      const change = {};
      for (const [f, old] of Object.entries({ date, amount, direction, description })) if (now[f] !== String(old ?? '').trim()) change[f] = now[f]; else same.push(`${PART[f]}_${no_}`);
      for (const f of ['date', 'amount', 'description']) if (change[f] === '') wrong ??= { code: f === 'description' ? 'EMPTY' : `E-INPUT-${f.toUpperCase()}`, field: f, row: Number(no_) };
      typed.was[no_] = version;
      if (Object.keys(change).length) { lines.push({ line_no: Number(no_), version_no: version, ...change }); typed.own.push(Number(no_)); }
    }
    // the page that comes back shows every field as the database has it now; only what this person changed stands in it again
    const back_ = (r) => { for (const k of same) form.delete(k); return { ...no(r, view), typed }; };
    if (wrong) return back_(wrong);
    if (!lines.length) return back_({ code: 'SAME' });
    const r = await call('line_correct', { company_id: cid, statement_id: id, lines, ...reasonOf(form) });
    if (!r.ok) return back_(r);
    if (r.outcome === 'UNCHANGED') return back_({ code: 'SAME' });
    return r.balance_state && r.balance_state !== 'BALANCED' ? { view, ok: true, text: `Lines corrected: ${r.lines}. The statement still does not add up.` } : { view: '', ok: true, text: `Lines corrected: ${r.lines}. They wait for the confirmation.` };
  }
  return null;
}
