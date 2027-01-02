// The CPA area, its list of papers (TFAI-NVR-002: R-093, R-094, R-095, R-097, R-098, R-176, R-177; next version, step 5): what the
// year still waits for, the papers and schedules of the year with their reasons, the accounts that no paper covers, the details of
// the CPA firm, the texts of the letters, the CRA codes of the accounts and the adjusting entries. K3 decides which papers the
// year needs, writes every figure and keeps each choice with its name, time and reason; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, notice, when } from './look.js';
import { data, field, get, hidden, minor, option, select, text } from './invoice_view.js';
import { checkRefusal } from './check_view.js';
import { BLOCKED, TB } from './cpa_view.js';
import { openLink } from './files_view.js';
import { reasonAsk, reasonOf, refusedHtml } from './reason_view.js';
import { OPEN } from './rec_view.js';
import { yearOf } from './years.js';

const STATE = { NEEDED: 'Needed for this year', ADDITIONAL: 'Further paper of this year', NOT_NEEDED: 'Not needed for this year', UNCLEAR: 'Not certain yet' };
const WHY = { FIXED: 'Every year has this paper.', START: 'Part of the standard set.', REGISTERED: 'The company is registered for GST/HST.', INSTALMENTS: 'HST instalments are required for the next year.', NO_GST: 'The company is not registered for GST/HST.',
  NO_INSTALMENTS: 'No HST instalments are required for the next year.', ACCOUNTS: 'Accounts with a balance need this paper.', NO_ACCOUNT: 'No account with a balance needs this paper.' };
// an open point of the year: the text and the place where it is done (a page of the company, or an anchor of this page)
const POINT = { ...OPEN, BANK_ACCOUNT_NOT_LINKED: [OPEN.BANK_ACCOUNT_NOT_LINKED[0], 'ledger#accounts'],
  NO_TRIAL_BALANCE: [TB.NO_TRIAL_BALANCE, 'import'], TB_OTHER_DAY: [TB.TB_OTHER_DAY, 'import'], TB_UNEQUAL: [TB.TB_UNEQUAL, 'import'], OPENING_OPEN: [TB.OPENING_OPEN, 'import'], YEAR_RUNNING: [TB.YEAR_RUNNING, ''],
  ADJUSTMENT_UNCLEAR: [TB.ADJUSTMENT_UNCLEAR, '#entries'], NOT_RECONCILED: ['The year is not reconciled', 'ledger#reconcile'], ACCOUNT_WITHOUT_CODE: ['Accounts have no CRA code', '#codes'],
  TAX_YEAR_UNSUPPORTED: ['This tax year is not supported yet', ''], TAX_NOT_CALCULATED: ['Answers for the tax return are missing', '#missing'], ACCOUNT_WITHOUT_PAPER: ['No paper covers an account', '#uncovered'],
  LINE_NEEDS_ANSWER: ['A bank or card line needs an answer', 'bookkeeping'], INVOICES_NOT_CHECKED: ['The invoices of this year have not been checked', 'invoices'], INVOICES_OPEN: ['Questions about invoices are open', 'invoices'],
  EXCEPTION_OPEN: ['An exception is open', 'exceptions'], RATE_FETCHING: ['An exchange rate is being fetched', 'rates'], RATE_PROVISIONAL: ['An exchange rate is provisional', 'rates'],
  // the books that are kept here (R-267, R-274)
  BOOKS_DIFFERENCE: ['The balance of an account differs from its statement', 'reconcile'], BOOKS_OPENING_OPEN: ['The opening balance of an account is not known', 'reconcile'], OPENING_CLARIFY: ['An amount of the opening balances stands under "To be clarified"', 'transactions'], LINES_NOT_BOOKED: ['Confirmed bank lines are not booked yet', 'reconcile'],
  LINES_CLARIFY: ['Bank lines stand under "To be clarified"', 'transactions?state=clarify'], BILLS_WAIT: ['Accepted invoices are not booked yet', 'bills?view=waits'], PAY_RUNS_NOT_BOOKED: ['Pay runs have no entry in the books yet', 'payroll'], YEAR_END_NOT_BOOKED: ['The year-end entries are not booked as they stand now', 'reconcile#year-end'], SECURITY_SHORT: ['More units of a security were sold than are held', 'reconcile#securities'],
  HOLDING_DIFFERS: ['The units of a security differ from its statement', 'reconcile#securities'], SECURITY_LEFT: ['A security without units still has a cost', 'reconcile#securities'] };
const NOT_RECONCILED = { NO_RUN: 'no reconciliation yet', OUT_OF_DATE: 'something changed after the last reconciliation', DIFFERENCES: 'differences without a reason' };
const FACT = { SETTING: ['Settings', () => 'settings'], PAYROLL: ['Payroll', () => 'payroll'], ANSWER: ['Answers for the tax return', () => 'registers?new=TAX_YEAR#form'], REGISTER: ['Registers', (x) => `registers#${x.toLowerCase()}`], CURRENCY: ['Exchange rates', () => 'rates'],
  INSTALMENTS: ['Instalments', (x) => (x === 'HST' ? 'gst' : '#instalments')], SCHEDULE: ['Schedules of the T2', () => '#schedules'], ACCOUNT: ['Account in the ledger', () => 'ledger'] };
const MADE = { REQUESTED: 'Being written', FAILED: 'Not written' };
const FILE = { SHEET: 'Google Sheets', DOC: 'Google Docs', CSV: 'CSV', PDF: 'PDF', XLSX: 'Excel', JSON: 'JSON', TXT: 'Text' };
const PLACE = { table: 'the table with the figures, on a line of its own', company: 'the name of the company', firm: 'the name of the CPA firm', cpa: 'the name of the CPA', year_start: 'the first day of the fiscal year', year_end: 'the last day of the fiscal year', bn: 'the business number',
  tax_account: 'the account for corporate income tax', hst_account: 'the account for GST/HST', filing_due: 'the last day for the T2 return', balance_due: 'the last day for the balance of the tax', balance: 'the balance of the tax', next_start: 'the first day of the next year', next_end: 'the last day of the next year',
  finding: 'whether instalments are required, and why', net_tax: 'the net tax the instalments are based on', basis_end: 'the last day of the year they are based on', yearly: 'the instalments of a whole year', part: 'one instalment', basis: 'the basis of accounting' };
const PLACED = { IN_LEDGER: 'In the ledger', IN_BOOKS: 'In the books', NOT_IN_LEDGER: 'Not in the ledger: added in the papers', NONE: 'Added in the papers', UNCLEAR: 'To be clarified', TAX_ONLY: 'For the tax return only' };
const UNCLEAR = { ROW_OLDER: 'The ledger holds a like entry that was there before this one was recorded.', PART: 'The ledger holds only a part of this entry.', OTHER_DAY: 'The ledger holds a like entry on another day.', AMOUNT_DIFFERS: 'The ledger holds an entry with this reference and another amount.',
  ROW_AGE_UNKNOWN: 'It is not known since when the ledger holds a like entry.', BALANCE_OLDER: 'The trial balance is older than this entry.', REFERENCE_DIFFERS: 'The ledger holds a like entry with another reference.', ROWS_CHANGED: 'The entries of these accounts changed in the ledger.',
  NOTHING_TO_COMPARE: 'There is no earlier report of the ledger to compare with.', BALANCE_CHANGED: 'The balance of these accounts changed in the ledger.' };
const KIND = { BOOK: 'For the books and the papers', TAX_ONLY: 'For the tax return only' };
const CODES = { 'E-PAPER-FIXED': 'this paper belongs to every year and stays on the list', 'E-PAPER-REVIEWED': 'the year is reviewed; withdraw the review first', 'E-PAPER-NOT-LISTED': 'this paper is not on the list of this year', 'E-PAPER-WAITS': 'open points come first',
  'E-LETTER-AMOUNT': 'the text of a letter holds no amount and no date; use the places that the system fills in', 'E-LETTER-PLACE': 'a place in curly brackets is not one of this letter, or the place of the table is missing or not on a line of its own', 'E-VER-STALE': 'a newer report of the ledger came in; look at the entry again',
  'E-PERIOD-NONE': 'the settings have no fiscal year for this day', 'E-CONFIRM-PERSON': 'only a person with the right to confirm can do this', 'E-ACCOUNT-UNMAPPED': 'the chart of accounts has no such account; add it in the ledger and import the chart of accounts again', 'E-LEDGER-UNDESIGNATED': 'choose the ledger of the company first', 'E-ACCOUNT-ARCHIVED': 'an account of this entry is archived; take it back into use first' };
const FIELD = { kind: 'choose what the entry is for', reason: 'write the reason in at least three letters', title: 'the title has 3 to 60 letters, digits, spaces, dots or dashes', question: 'write the question that the paper answers', codes: 'choose at least one that is still there', accounts: 'choose at least one account of the trial balance',
  entry_date: 'write the date of the entry', reference: 'write the reference of the entry', description: 'describe the entry in a few words', lines: 'each line has an account and either a debit or a credit, and there are at least two lines', account: 'write the account of each line', amount: 'write the amount', evidence_source_id: 'the document is not there any more',
  evidence: 'write where this can be seen, in at least three letters', firm: 'the name of the firm has 2 to 120 letters', cpa_name: 'the name of the CPA has 2 to 120 letters', address: 'the address has 3 to 300 letters', phone: 'the phone number has 7 to 40 digits, spaces or signs such as + and -', email: 'the e-mail address is not right',
  body: 'the text has 20 to 12000 letters', gifi_code: 'a CRA code has four digits', place: 'choose one of the two answers', report_id: 'a newer report of the ledger came in; look at the entry again' };
// an account that the books do not have yet: its kind and its CRA code come with the entry
const GROUP = { ASSET: 'Asset', LIABILITY: 'Liability', EQUITY: 'Equity', INCOME: 'Income', EXPENSE: 'Expense' };
const NEW = { gifi_code: 'the books do not have this account; enter its kind and its CRA code under New accounts', group: 'choose the kind of the new account', account: 'the name of a new account has at most 60 letters', fit: 'the CRA code does not fit the kind of the new account', kept: 'this account is kept by the invoices and bills; choose another one, or change the invoice' };
const ORDER = { ORDERED: 'ordered', UNCHANGED: 'unchanged', WAITS: 'waiting' };
export const setLabels = () => [STATE, WHY, Object.fromEntries(Object.entries(POINT).map(([k, [t]]) => [k, t])), NOT_RECONCILED, Object.fromEntries(Object.entries(FACT).map(([k, [t]]) => [k, t])), MADE, PLACE, PLACED, UNCLEAR, KIND, CODES, FIELD, GROUP, NEW].flatMap((x) => Object.values(x));

const points = (items) => (items ?? []).map((x) => POINT[x.code]?.[0]).filter(Boolean);
export function setRefusal(r) {
  const c = r?.code;
  if (c === 'E-PAPER-WAITS' || c === 'E-REVIEW-OPEN') {
    const list = [...new Set(points(r.items))];
    if (list.length) return `these points come first: ${list.join(', ')}`;
  }
  if (c === 'E-INPUT' && r.rule === 'BALANCED') return `debits and credits differ by ${minor(r.difference)}`;
  const fresh = !r?.row ? null : r.field === 'gifi_code' ? (r.rule === 'GROUP' ? NEW.fit : NEW.gifi_code) : r.field === 'group' ? NEW.group : r.field === 'account' && r.rule === 'KEPT' ? NEW.kept : r.field === 'account' && r.max === 60 ? NEW.account : null;
  if (fresh) return `line ${r.row}: ${fresh}`;
  if (r?.row && c === 'E-ACCOUNT-ARCHIVED') return `line ${r.row}: ${CODES[c]}`;
  if (r?.row && ['lines', 'account'].includes(r.field) && FIELD[r.field]) return `line ${r.row}: ${FIELD[r.field]}`;
  return CODES[c] ?? (['E-INPUT', 'E-INPUT-TEXT', 'E-INPUT-MISSING', 'E-NOT-FOUND'].includes(c) ? FIELD[r.field] : undefined) ?? checkRefusal(r);
}

// one open point with the way to its place; ctx.at: the address of the company
export function pointHtml(ctx, x) {
  const [says, to] = POINT[x.code] ?? [];
  if (!says) return '';
  const q = { LINE_NEEDS_ANSWER: x.line_id && `?line=${x.line_id}`, STATEMENT_OPEN: x.statement_id && `?statement=${x.statement_id}`, LINES_UNCONFIRMED: x.statement_id && `?statement=${x.statement_id}`, INVOICES_NOT_CHECKED: x.side && `?side=${x.side}`, INVOICES_OPEN: x.side && `?side=${x.side}`, EARLY_ROWS: `${x.year ? `?year=${x.year}` : ''}#early`, BOOKS_DIFFERENCE: x.account_id && `#a-${x.account_id}`, BOOKS_OPENING_OPEN: x.account_id && `#a-${x.account_id}`, LINES_NOT_BOOKED: x.account_id && `#a-${x.account_id}`, OPENING_CLARIFY: x.account_id && `?account=${x.account_id}` }[x.code] ?? '';
  const href = !to ? '' : to.startsWith('#') ? to : `${ctx.at}/${to}${q}`;
  const more = [x.reason && NOT_RECONCILED[x.reason] ? `<span>${NOT_RECONCILED[x.reason]}</span>` : '', x.day && x.code !== 'NO_TRIAL_BALANCE' ? `<span class="day">${e(x.day)}</span>` : '', x.from ? `<span>${e(x.from)} to ${e(x.to)}</span>` : '', x.text ? data(x.text) : '',
    x.accounts ? data(x.accounts.join(', ')) : '', x.account ? data([x.account, x.name].filter(Boolean).join(' ')) : '', x.name && !x.account ? data(x.name) : '', x.amount_minor !== undefined ? `<span translate="no">${minor(x.amount_minor, x.currency)}${x.currency && x.currency !== 'CAD' ? ` ${e(x.currency)}` : ''}</span>` : '', x.units !== undefined ? `<span translate="no">${e(x.units)} / ${e(x.held)}</span>` : ''].filter(Boolean).join(' ');
  return `<li>${href ? `<a href="${e(href)}"><span>${says}</span></a>` : `<span>${says}</span>`}${more ? `: ${more}` : ''}${x.count > 1 ? ` (${e(x.count)})` : ''}</li>`;
}

const off = (no) => (no ? ' disabled' : '');
const typedIn = (ctx, form) => (ctx.typed?.form === form ? ctx.typed : {});
const formOf = (ctx, action, inner, cls = '') => `<form method="post" action="/app/cpa/${action}"${cls ? ` class="${cls}"` : ''}>${ctx.head}${inner}</form>`;

function factHtml(ctx, key) {
  const [kind, ...rest] = String(key ?? '').split(':');
  const of = rest.join(':');
  const f = Object.hasOwn(FACT, kind) ? FACT[kind] : null;
  if (!f) return '';
  const to = f[1](of);
  return ` <a href="${e(to.startsWith('#') ? to : `${ctx.at}/${to}`)}"><span>${f[0]}</span></a>${['ACCOUNT', 'CURRENCY', 'SCHEDULE'].includes(kind) && of ? ` ${data(of)}` : ''}`;
}
// why a paper or a schedule is on the list, or not: the rule, the AI or a person
function whyHtml(ctx, p) {
  if (p.source === 'RULE') return p.reason_code ? `<span>${WHY[p.reason_code] ?? ''}</span>${p.count ? ` (${e(p.count)})` : ''}` : `<span>${e(p.why ?? '')}</span>`;
  const who = p.source === 'AI' ? `<span>Proposed by the AI</span> ${e(when(p.at))}` : `${p.by ? data(p.by) : ''} ${e(when(p.at))}`;
  return `${p.reason ? `${data(p.reason)}<br>` : ''}${p.fact ? `<small>${factHtml(ctx, p.fact)}</small><br>` : ''}<small>${who}</small>`;
}
// one press; the reason is optional, and a standard sentence stands in its place
const choose = (ctx, kind, code, state, label, { quiet = true, reason = true } = {}) => formOf(ctx, 'choose', `${hidden('kind', kind)}${[code].flat().map((c) => hidden('code', c)).join('')}${hidden('state', state)}<button${quiet ? ' class="quiet"' : ''}${off(!ctx.open)}>${icon(state === 'NEEDED' ? 'yes' : state === 'DEFAULT' ? 'back' : 'no')}${label}</button>`
  + (reason ? `<details><summary>Reason</summary><input name="reason" maxlength="400" autocomplete="off" aria-label="Reason"${off(!ctx.open)}></details>` : ''));

function nameHtml(p) {
  if (p.kind !== 'FREE') return `<span>${e(p.title)}</span>`;
  return `${data(p.title)}${p.question ? `<br><small>${data(p.question)}</small>` : ''}${p.accounts?.length ? `<br><small><span>Accounts</span>: ${data(p.accounts.join(', '))}</small>` : ''}`;
}
function outputHtml(o) {
  if (!o) return '<span>Not made yet</span>';
  const files = (o.files ?? []).map((f) => openLink(f.file_id, `<span translate="no">${e(FILE[f.format] ?? f.format ?? 'File')}</span>`)).filter(Boolean).join(' ');
  return `<span>Version ${e(o.version)}, ${e(when(o.closed_at ?? o.requested_at))}</span>${MADE[o.state] ? `<br><span class="state ${o.state === 'FAILED' ? 'rejected' : 'waiting'}">${MADE[o.state]}</span>` : ''}${o.state === 'FAILED' && o.code ? `<br><small>${e(checkRefusal({ code: o.code }))}</small>` : ''}${o.out_of_date ? '<br><span class="state waiting">Out of date: a figure changed after it was made</span>' : ''}${files ? `<br>${files}` : ''}`;
}
function paperRow(ctx, p) {
  const waits = p.waits ?? [];
  const own = waits.filter((w) => !ctx.gate.has(w.code));
  const wait = !waits.length ? '' : own.length ? `<ul class="open">${own.map((w) => pointHtml(ctx, w)).join('')}</ul>` : '<p><small>Waits for the points above.</small></p>';
  const take = p.fixed ? '' : p.source === 'PERSON' ? choose(ctx, p.kind, p.code, 'DEFAULT', 'Take my choice back', { reason: false }) : '';
  const no = p.fixed || (p.source === 'PERSON' && p.kind === 'FREE' && p.state === 'NOT_NEEDED') ? '' : choose(ctx, p.kind, p.code, 'NOT_NEEDED', 'Take it off the list');
  return `<tr id="p-${e(p.number)}${p.kind === 'FREE' ? `-${ctx.free.indexOf(p) + 1}` : ''}"><td translate="no">${e(p.number)}</td><td>${nameHtml(p)}</td><td>${whyHtml(ctx, p)}</td><td>${outputHtml(p.output)}${wait}</td>`
    + `<td>${formOf(ctx, 'make', `${hidden('code', p.code)}<button${off(waits.length || ctx.closed)}>${icon('play')}${p.output ? 'Make it again' : 'Make this paper'}</button>`)}${no}${take}</td></tr>`;
}

function listHtml(ctx, s) {
  const on = s.papers.filter((p) => p.state !== 'NOT_NEEDED');
  const outside = s.papers.filter((p) => p.state === 'NOT_NEEDED');
  const suggested = outside.filter((p) => p.suggested);
  const rest = outside.filter((p) => !p.suggested);
  const ready = on.filter((p) => !p.waits?.length);
  const addRow = (p) => `<tr><td translate="no">${e(p.number)}</td><td>${nameHtml(p)}</td><td>${whyHtml(ctx, p)}</td><td>${p.output ? outputHtml(p.output) : ''}</td><td>${choose(ctx, p.kind, p.code, 'NEEDED', 'Add this paper')}${p.source === 'PERSON' ? choose(ctx, p.kind, p.code, 'DEFAULT', 'Take my choice back', { reason: false }) : ''}</td></tr>`;
  const table = (rows) => `<table class="wide"><tr><th>No.</th><th>Paper</th><th>Why</th><th>State</th><th></th></tr>${rows.join('')}</table>`;
  return `${table(on.map((p) => paperRow(ctx, p)))}<div class="row">${formOf(ctx, 'make', `<button${off(!ready.length || ctx.closed)}>${icon('play')}Make all papers</button>`)}</div><p class="hint">Only a paper whose figures changed gets a new version. The files go to 40-CPA-Worksheets in the company folder in Google Drive.</p>`
    + (suggested.length ? `<h3>Suggested further papers</h3><p>Accounts of this year have a balance that these papers explain.</p>${table(suggested.map(addRow))}<div class="row">${choose(ctx, 'PAPER', suggested.map((p) => p.code), 'NEEDED', 'Add the suggested papers', { quiet: false, reason: false })}</div>` : '')
    + (rest.length ? `<details><summary>Papers that are not needed (${rest.length})</summary>${table(rest.map(addRow))}</details>` : '');
}

function schedulesHtml(ctx, s) {
  const row = (x) => `<tr><td translate="no">${e(x.code)}</td><td><span>${e(x.title)}</span></td><td><span>${x.state === 'NEEDED' && !x.calculated ? 'Needed, not calculated here' : STATE[x.state] ?? ''}</span></td><td>${whyHtml(ctx, x)}</td>`
    + `<td>${x.fixed ? '' : x.state === 'NOT_NEEDED' ? choose(ctx, 'SCHEDULE', x.code, 'NEEDED', 'Add this schedule') : choose(ctx, 'SCHEDULE', x.code, 'NOT_NEEDED', 'Take it off the list')}${x.source === 'PERSON' ? choose(ctx, 'SCHEDULE', x.code, 'DEFAULT', 'Take my choice back', { reason: false }) : ''}</td></tr>`;
  const table = (list) => `<table class="wide"><tr><th>Schedule</th><th>What it is</th><th>State</th><th>Why</th><th></th></tr>${list.map(row).join('')}</table>`;
  const no = s.schedules.filter((x) => x.state === 'NOT_NEEDED');
  return `<h2 id="schedules">Schedules of the T2</h2><p>A schedule that is needed and not calculated here is filled in by the CPA in the tax software.</p>${table(s.schedules.filter((x) => x.state !== 'NOT_NEEDED'))}${no.length ? `<details><summary>Schedules that are not needed (${no.length})</summary>${table(no)}</details>` : ''}`;
}

function uncoveredHtml(ctx, s) {
  const by = new Map(s.papers.map((p) => [p.code, p]));
  const list = s.uncovered ?? [];
  const row = (x) => `<tr><td><input type="checkbox" name="code" value="${e(x.account)}" aria-label="Choose ${e(x.account)}"${off(!ctx.open)}></td><td translate="no">${e([x.account, x.name === x.account ? '' : x.name].filter(Boolean).join(' '))}</td><td><span>${e(x.group ?? '')}</span></td><td class="num">${minor(x.amount_minor)}</td><td>${by.has(x.paper) ? `<span>${e(by.get(x.paper).title)}</span>` : ''}</td></tr>`;
  const answered = s.answered ?? [];
  return `<h2 id="uncovered">Accounts without a paper</h2><p>Every account of the balance sheet with a balance is explained by a paper, or the CPA answers why it needs none.</p>`
    + (list.length ? formOf(ctx, 'choose', `${hidden('kind', 'ACCOUNT')}${hidden('state', 'NOT_NEEDED')}<table class="wide"><tr><th></th><th>Account</th><th>Group</th><th class="num">Balance</th><th>Paper that would explain it</th></tr>${list.map(row).join('')}</table><div class="fields">${text('reason', 'Reason', { max: 400 })}</div><p><button${off(!ctx.open)}>${icon('yes')}These accounts need no paper</button></p>`) : '<p class="notice ok">Every account with a balance has a paper or an answer.</p>')
    + (answered.length ? `<details><summary>Accounts that need no paper (${answered.length})</summary><table class="wide"><tr><th>Account</th><th>Reason</th><th></th></tr>${answered.map((a) => `<tr><td translate="no">${e(a.account)}</td><td>${data(a.reason)}<br><small>${a.by ? data(a.by) : ''} ${e(when(a.at))}</small></td><td>${choose(ctx, 'ACCOUNT', a.account, 'DEFAULT', 'Take the answer back', { reason: false })}</td></tr>`).join('')}</table></details>` : '');
}

function freeHtml(ctx, s) {
  const t = typedIn(ctx, 'free');
  const chosen = new Set([t.accounts ?? []].flat());
  const accounts = (s.facts ?? []).filter((f) => f.kind === 'ACCOUNT');
  if (!accounts.length) return '';
  const box = (id) => `<select id="${id}" name="accounts" multiple size="8" required>${accounts.map((a) => `<option value="${e(a.account)}" translate="no"${chosen.has(a.account) ? ' selected' : ''}>${e([a.account, a.name === a.account ? '' : a.name].filter(Boolean).join(' '))}</option>`).join('')}</select>`;
  return `<details id="free"${t.form ? ' open' : ''}><summary>Add a paper of your own</summary><p>For a business that needs more than the standard set. The paper shows the chosen accounts with their opening balance, entries and closing balance, and answers one question.</p>${formOf(ctx, 'free', `<div class="fields">${text('title', 'Title', { max: 60, value: t.title ?? '', hint: 'English letters and digits; it becomes a part of the file name' })}${text('question', 'Question that the paper answers', { value: t.question ?? '' })}`
    + `${field('Accounts', box, 'Several accounts can be chosen')}${text('reason', 'Reason', { optional: true, value: t.reason ?? '' })}</div><p><button${off(!ctx.open)}>${icon('save')}Add this paper</button></p>`)}</details>`;
}

function firmHtml(ctx, s) {
  const f = ctx.typed?.form === 'firm' ? ctx.typed : s.firm ?? {};
  const one = (k, label, max) => text(k, label, { max, optional: true, value: f[k] ?? '' });
  return `<details id="firm"${ctx.typed?.form === 'firm' ? ' open' : ''}><summary>Details of the CPA firm</summary><p>They stand in the head of the letters and in the reports. A place without an entry stays empty for the signature or for writing by hand.</p>${formOf(ctx, 'firm', `<div class="fields">${one('firm', 'Name of the firm', 120)}${one('cpa_name', 'Name of the CPA', 120)}${one('address', 'Address', 300)}${one('phone', 'Phone', 40)}${one('email', 'E-mail', 120)}</div><p><button>${icon('save')}Save the details</button></p>`)}</details>`;
}

function lettersHtml(ctx, s) {
  const list = s.letters ?? [];
  if (!list.length) return '';
  const one = (l) => {
    const t = ctx.typed?.form === 'letter' && ctx.typed.code === l.code ? ctx.typed : null;
    const box = (id) => `<textarea id="${id}" name="body" rows="16" maxlength="12000" translate="no">${e(t?.body ?? l.body)}</textarea>`;
    return `<details${t ? ' open' : ''}><summary><span>${e(l.title)}</span>: <span>${l.standard ? 'standard text' : `own text, version ${e(l.version)}`}</span></summary>${formOf(ctx, 'letter', `${hidden('code', l.code)}<div class="fields">${field('Text', box, 'Amounts and dates are never typed here; the system fills them in at the places in curly brackets.')}</div>`
      + `<details><summary>Places that the system fills in</summary><dl>${l.places.map((p) => `<dt translate="no">{${e(p)}}</dt><dd>${PLACE[p] ?? ''}</dd>`).join('')}</dl></details><p class="row"><button name="do" value="save">${icon('save')}Save the text</button>${l.standard ? '' : `<button name="do" value="standard" class="quiet">${icon('back')}Use the standard text</button>`}</p>`)}</details>`;
  };
  return `<details id="letters"${ctx.typed?.form === 'letter' ? ' open' : ''}><summary>Texts of the letters and reports</summary><p>A changed text is used from the next version of its paper on, for every year of this company.</p>${list.map(one).join('')}</details>`;
}

// s: paper_list
export function setHtml(ctx, s) {
  const gate = s.gate ?? [];
  const c = { ...ctx, gate: new Set(gate.map((g) => g.code)), free: s.papers.filter((p) => p.kind === 'FREE') };
  const ai = !s.ai ? '<p>No proposal of the AI for this year yet. The standard set applies.</p>' : `<p><span>The AI looked at the list on ${e(when(s.ai.at))}.</span>${s.ai.current ? '' : ' <span>The facts of the year changed after that; the next AI task looks at it again.</span>'}</p>`;
  return `<section class="panel" id="set"><h2>Papers for the CPA</h2><p>The papers of this year with the reason for each. The AI proposes the list from the facts of the company; the CPA adds a paper or takes one off until the year is reviewed. Every figure is calculated by the system.</p>`
    + `${s.blocked ? notice(BLOCKED[s.blocked] ?? checkRefusal({ code: s.blocked }), 'warn') : ''}${gate.length ? `<p class="notice warn">Before a paper with figures can be made, this has to be done:</p><ul class="open">${gate.map((g) => pointHtml(c, g)).join('')}</ul>` : ''}${ai}`
    + `${ctx.closed ? '<p>This fiscal year is closed. Its papers stay as they are.</p>' : !ctx.open ? '<p>The list can be changed again when the review is withdrawn.</p>' : ''}${listHtml(c, s)}${ctx.client ? '' : `${freeHtml(c, s)}${firmHtml(c, s)}${lettersHtml(c, s)}`}</section>`
    + `<section class="panel">${uncoveredHtml(c, s)}</section><section class="panel">${schedulesHtml(c, s)}</section>`;
}

// the CRA codes of the accounts (R-095, 12.13): those without a code come first
export function codesHtml(ctx, s) {
  const chart = s.chart ?? [];
  if (ctx.client) return '';
  if (s.own) {
    const bare = chart.filter((a) => !a.gifi);
    const named = (a) => `<li>${a.id ? `<a href="${ctx.at}/accounts?id=${e(a.id)}&amp;edit=1" translate="no">${e(a.account)}</a>` : data(a.account)}</li>`;
    return `<section class="panel"><h2 id="codes">CRA codes of the accounts</h2><p>The T2 return and the financial statements use the four-digit codes of the CRA (GIFI). Every account with a balance needs one.</p>${bare.length ? `<p>These accounts of the books have no code:</p><ul>${bare.map(named).join('')}</ul>` : '<p>Every account of the chart of accounts has a code.</p>'}<p><a class="button quiet" href="${ctx.at}/accounts">${icon('link')}Accounts</a></p></section>`;
  }
  const t = typedIn(ctx, 'codes');
  const without = (s.gate ?? []).find((g) => g.code === 'ACCOUNT_WITHOUT_CODE')?.accounts ?? [];
  const known = new Set(chart.map((a) => a.account));
  const lost = without.filter((a) => !known.has(a) && !chart.some((c) => a === [c.account, c.name].filter(Boolean).join(' ') || a.startsWith(`${c.account} `)));
  const row = (a) => `<tr><td translate="no">${e(a.account)}</td><td translate="no">${e(a.name ?? '')}</td><td translate="no">${e(a.type ?? '')}</td><td>${hidden('account', a.account)}${hidden('was', a.gifi ?? '')}<input name="gifi" value="${e(t[`gifi ${a.account}`] ?? a.gifi ?? '')}" maxlength="4" pattern="[0-9]{4}" inputmode="numeric" size="5" autocomplete="off" aria-label="CRA code of ${e(a.account)}"></td><td><span>${a.gifi ? (a.basis === 'USER' ? 'Entered here' : 'From the chart of accounts') : 'Without a code'}</span></td></tr>`;
  const form = (list) => formOf(ctx, 'codes', `<table class="wide"><tr><th>Account</th><th>Name</th><th>Type</th><th>CRA code</th><th>Origin</th></tr>${list.map(row).join('')}</table><div class="fields">${text('reason', 'Reason', { optional: true })}</div><p><button>${icon('save')}Save the codes</button></p>`);
  const none = chart.filter((a) => !a.gifi);
  const coded = chart.filter((a) => a.gifi);
  return `<section class="panel"><h2 id="codes">CRA codes of the accounts</h2><p>The T2 return and the financial statements use the four-digit codes of the CRA (GIFI). Every account with a balance needs one.</p>`
    + `${lost.length ? `<p class="notice warn">These accounts of the trial balance are not in the chart of accounts. Import the chart of accounts first:</p><p>${data(lost.join(', '))}</p><p><a class="button quiet" href="${ctx.at}/import">${icon('link')}Import</a></p>` : ''}`
    + `${!chart.length ? '<p>The chart of accounts of the ledger has not been read yet.</p>' : none.length ? form(none) : '<p>Every account of the chart of accounts has a code.</p>'}${coded.length ? `<details><summary>Accounts with a code (${coded.length})</summary>${form(coded)}</details>` : ''}</section>`;
}

const amount = (v) => e(String(v ?? '').replace(/\B(?=(\d{3})+(?!\d))(?<!\.\d*)/g, ','));
const LINES = 8;
const MORE = 20;
const FRESH = 4;
// the adjusting entries of the CPA of this year (R-090, R-101): where each one stands, the question, and an entry typed in
export function entriesHtml(ctx, s, { filed = false, sources = [] } = {}) {
  const list = s.entries ?? [];
  const t = typedIn(ctx, 'entry');
  const place = (x) => {
    if (x.state === 'WITHDRAWN') return `<span class="state">Withdrawn</span>${x.withdrawal?.reason ? `<br>${data(x.withdrawal.reason)}` : ''}${x.withdrawal?.at ? `<br><small>${e(when(x.withdrawal.at))}</small>` : ''}`;
    const p = x.kind === 'TAX_ONLY' ? 'TAX_ONLY' : x.ledger?.place ?? 'NONE';
    return `<span class="state${p === 'UNCLEAR' ? ' waiting' : ['IN_LEDGER', 'IN_BOOKS'].includes(p) ? ' accepted' : ''}">${PLACED[p] ?? ''}</span>${x.entry_no ? ` <a href="${ctx.at}/transactions?id=${e(x.entry_no)}"><span>Transaction</span></a>` : ''}${p === 'UNCLEAR' && UNCLEAR[x.ledger.why] ? `<br><span>${UNCLEAR[x.ledger.why]}</span>` : ''}`;
  };
  const lines = (x) => (x.lines ? `<table><tr><th>Account</th><th class="num">Debit</th><th class="num">Credit</th></tr>${x.lines.map((l) => `<tr><td translate="no">${e(l.account)}</td><td class="num">${l.side === 'DEBIT' ? amount(l.amount) : ''}</td><td class="num">${l.side === 'CREDIT' ? amount(l.amount) : ''}</td></tr>`).join('')}</table>` : `<span>Amount</span> ${amount(x.amount)}`);
  const ask = (x) => (ctx.client || x.state === 'WITHDRAWN' || x.ledger?.place !== 'UNCLEAR' ? '' : formOf(ctx, 'place', `${hidden('adjustment_id', x.adjustment_id)}${hidden('report_id', x.ledger.report_id)}<p><strong>Does the ledger already hold this entry?</strong></p><label>Reason <input name="reason" maxlength="400" required autocomplete="off"${off(ctx.closed)}></label><p class="row"><button name="place" value="IN_LEDGER"${off(ctx.closed)}>${icon('yes')}Yes, it is in the ledger</button><button name="place" value="NOT_IN_LEDGER" class="quiet"${off(ctx.closed)}>${icon('no')}No, add it in the papers</button></p>`));
  const back = (x) => (ctx.client || x.state === 'WITHDRAWN' ? '' : `<details><summary>Withdraw</summary>${formOf(ctx, 'withdraw', `${hidden('adjustment_id', x.adjustment_id)}<div class="fields">${text('reason', 'Reason', {})}${text('evidence', 'Where this can be seen', { hint: 'For example the letter or message of the CPA' })}</div><p><button class="quiet"${off(ctx.closed)}>${icon('back')}Withdraw the entry</button></p>`)}</details>`);
  const row = (x) => `<tr id="entry-${e(x.no)}"><td><strong class="nb">Entry ${e(x.no)}</strong><br><span class="day">${e(x.entry_date)}</span><br>${data(x.reference ?? x.locator ?? '')}</td><td>${data(x.description)}<br>${lines(x)}</td><td>${place(x)}${ask(x)}${back(x)}</td></tr>`;
  const unclear = list.filter((x) => x.state !== 'WITHDRAWN' && x.ledger?.place === 'UNCLEAR').length;
  const at = (k, i) => [t[k] ?? []].flat()[i] ?? '';
  const line = (i) => `<tr><td><input name="account" value="${e(at('account', i))}" maxlength="120" list="chart" autocomplete="off" aria-label="Account of line ${i + 1}"></td><td><input name="debit" value="${e(at('debit', i))}" maxlength="20" inputmode="decimal" autocomplete="off" aria-label="Debit of line ${i + 1}"></td><td><input name="credit" value="${e(at('credit', i))}" maxlength="20" inputmode="decimal" autocomplete="off" aria-label="Credit of line ${i + 1}"></td></tr>`;
  const grid = (from, to) => `<table><tr><th>Account</th><th>Debit</th><th>Credit</th></tr>${Array.from({ length: to - from }, (_, i) => line(from + i)).join('')}</table>`;
  const beyond = Array.from({ length: MORE - LINES }, (_, i) => at('account', LINES + i)).some(Boolean);
  // where only trial balances were imported, an entry can bring an account that they do not hold
  const bare = s.own || ((s.chart ?? []).length > 0 && s.chart.every((a) => !a.type));
  const fresh = (i) => `<tr><td><input name="new_account" value="${e(at('new_account', i))}" maxlength="60" autocomplete="off" aria-label="Name of new account ${i + 1}"></td><td><select name="new_group" aria-label="Kind of new account ${i + 1}"><option value="">Not chosen</option>${Object.entries(GROUP).map(([k, v]) => `<option value="${k}"${at('new_group', i) === k ? ' selected' : ''}>${v}</option>`).join('')}</select></td>`
    + `<td><input name="new_code" value="${e(at('new_code', i))}" maxlength="4" pattern="[0-9]{4}" inputmode="numeric" size="5" autocomplete="off" aria-label="CRA code of new account ${i + 1}"></td></tr>`;
  const accounts = bare ? `<details id="new-accounts"${['gifi_code', 'group'].includes(ctx.refusal?.field) || Array.from({ length: FRESH }, (_, i) => at('new_account', i)).some(Boolean) ? ' open' : ''}><summary>New accounts</summary><p>${s.own ? 'Only for an account that the books do not hold: its name as in the line above, its kind and its four-digit CRA code (GIFI).' : 'Only for an account that the trial balance does not hold: its name as in the line above, its kind and its four-digit CRA code (GIFI).'}</p><table><tr><th>Account</th><th>Kind</th><th>CRA code</th></tr>${Array.from({ length: FRESH }, (_, i) => fresh(i)).join('')}</table></details>` : '';
  const entry = ctx.client ? '' : `<details id="new-entry"${t.form ? ' open' : ''}><summary>Enter an adjusting entry</summary><p>${s.own ? 'For example the depreciation, the income tax or an entry that follows from a notice of the CRA. It goes into the books at once and stays marked as an entry of the CPA.' : 'For example an entry that follows from a notice of the CRA. The system never changes the ledger; the entry is added in the papers and stays marked until a new report of the ledger holds it.'}</p>${ctx.refusal?.code === 'E-REASON-MISSING' ? refusedHtml(ctx.refusal) : ''}`
    + formOf(ctx, 'entry', `<div class="fields">${select('kind', 'What the entry is for', Object.entries(KIND).map(([k, v]) => `<option value="${k}"${t.kind === k ? ' selected' : ''}>${v}</option>`).join(''))}${field('Date of the entry', (id) => `<input type="date" id="${id}" name="entry_date" value="${e(t.entry_date ?? ctx.y.end)}" min="${e(ctx.y.start)}" max="${e(ctx.y.end)}" required>`)}`
      + `${text('reference', 'Reference', { max: 120, value: t.reference ?? '', hint: 'The number of the entry, or the notice of the CRA with its date' })}${text('description', 'Description', { value: t.description ?? '' })}`
      + `${sources.length ? select('evidence_source_id', 'Notice that it follows from', `${option(['', 'None'])}${sources.map((x, i) => `<option value="${e(x)}"${t.evidence_source_id === x ? ' selected' : ''}>Notice of the CRA ${i + 1}</option>`).join('')}`, '', true) : ''}</div>`
      + `${grid(0, LINES)}<details${beyond ? ' open' : ''}><summary>More lines</summary>${grid(LINES, MORE)}</details><datalist id="chart">${(s.chart ?? []).map((a) => `<option value="${e(a.account)}" translate="no">${e(a.name ?? '')}</option>`).join('')}</datalist>${accounts}`
      + `<div class="fields">${text('amount', 'Amount, only for an entry for the tax return', { max: 20, optional: true, value: t.amount ?? '', hint: 'It raises the income for tax; with a minus sign it lowers it' })}</div>${filed ? `<p>${reasonAsk(t.reason_code ?? '', t.reason ?? '')}</p>` : ''}<p><button${off(ctx.closed)}>${icon('save')}Record the entry</button></p>`) + '</details>';
  return `<section class="panel"><h2 id="entries">Adjusting entries of the CPA</h2><p>${s.own ? 'The books of this year are kept here. Each entry stands in the books; the papers show it as an adjustment.' : 'Each entry is counted once: it is added in the papers as long as the ledger does not hold it.'}</p>${unclear ? `<p class="notice warn">${unclear === 1 ? '1 entry has to be clarified before the papers can be made.' : `${unclear} entries have to be clarified before the papers can be made.`}</p>` : ''}`
    + `${list.length ? `<table class="wide"><tr><th>Entry</th><th>Content</th><th>State</th></tr>${list.map(row).join('')}</table>` : '<p>No adjusting entry of this year.</p>'}${entry}</section>`;
}

// ------------------------------------------------------------------------------------------------------ the forms
// what a refused form gives back to the page: every field as it was typed
export function typedOf(name, form) {
  const out = { form: name };
  for (const k of new Set(form.keys())) if (!['csrf', 'company_id', 'fiscal_year', 'period_end'].includes(k)) { const v = form.getAll(k).map(String); out[k] = v.length > 1 ? v : v[0]; }
  return out;
}
const plainAmount = (v) => String(v ?? '').trim().replace(/[\s,]/g, '');
const STANDARD = { NEEDED: 'Added in the CPA area', NOT_NEEDED: 'Taken off the list in the CPA area' };

// deps: { call(tool, input) } -> { view, text, ok, typed?, refusal? }; null: not a form of this part
export async function setPost(action, form, cid, { call }) {
  const y = yearOf(form);
  const no = (view, r, typed) => ({ view, ok: false, text: `Not done: ${setRefusal(r)}.`, refusal: r, ...(typed ? { typed: typedOf(typed, form) } : {}) });
  const yes = (view, says) => ({ view, ok: true, text: says });
  const needsYear = ['make', 'choose', 'free', 'entry'].includes(action);
  if (needsYear && !y.period_end) return no('#set', { code: 'E-OUTPUT-YEAR' });
  if (action === 'make') {
    const codes = form.getAll('code').map(String).filter(Boolean).slice(0, 60);
    const r = await call('paper_make', { company_id: cid, ...y, ...(codes.length ? { codes } : {}) });
    if (!r.ok) return no('#set', r);
    if (r.blocked) return { view: '#set', ok: false, text: BLOCKED[r.blocked] ?? `Not done: ${setRefusal({ code: r.blocked })}.` };
    const n = (s) => r.papers.filter((p) => p.state === s).length;
    const said = Object.entries(ORDER).filter(([k]) => n(k)).map(([k, w]) => `${w}: ${n(k)}`);
    return yes('#set', codes.length === 1 ? (n('ORDERED') ? 'The paper is ordered. It appears here as soon as it is written.' : n('UNCHANGED') ? 'Nothing changed since the last version; it stays.' : 'The paper does not apply to this year.') : `Papers of the year: ${said.join(', ')}.`);
  }
  if (action === 'choose') {
    const [kind, state, reason] = ['kind', 'state', 'reason'].map((k) => get(form, k));
    const codes = [...new Set(form.getAll('code').map(String).filter(Boolean))].slice(0, 60);
    const view = kind === 'ACCOUNT' ? '#uncovered' : kind === 'SCHEDULE' ? '#schedules' : '#set';
    if (!codes.length) return no(view, { code: 'E-INPUT', field: 'codes' });
    const why = state === 'DEFAULT' ? '' : reason || (kind === 'ACCOUNT' ? '' : STANDARD[state] ?? '');
    const r = await call('paper_choose', { company_id: cid, ...y, kind, codes, state, ...(why ? { reason: why } : {}) });
    if (!r.ok) return no(view, r);
    return yes(view, kind === 'ACCOUNT' ? (state === 'DEFAULT' ? 'The answer is taken back.' : 'The answer is recorded.') : state === 'DEFAULT' ? 'Your choice is taken back. The rule or the proposal of the AI counts again.' : 'The list is changed. Your name, the time and the reason are kept.');
  }
  if (action === 'free') {
    const [title, question, reason] = ['title', 'question', 'reason'].map((k) => get(form, k));
    const accounts = [...new Set(form.getAll('accounts').map(String).filter(Boolean))].slice(0, 40);
    if (!accounts.length) return no('#free', { code: 'E-INPUT', field: 'accounts' }, 'free');
    const r = await call('paper_choose', { company_id: cid, ...y, kind: 'FREE', state: 'NEEDED', title, question, accounts, reason: reason || STANDARD.NEEDED });
    return r.ok ? yes('#set', 'The paper is on the list.') : no('#free', r, 'free');
  }
  if (action === 'firm') {
    const r = await call('cpa_firm_set', { company_id: cid, ...Object.fromEntries(['firm', 'cpa_name', 'address', 'phone', 'email'].map((k) => [k, get(form, k)])) });
    return r.ok ? yes('#firm', 'The details of the CPA firm are saved.') : no('#firm', r, 'firm');
  }
  if (action === 'letter') {
    const standard = get(form, 'do') === 'standard';
    const r = await call('letter_text_set', { company_id: cid, code: get(form, 'code'), body: standard ? '' : String(form.get('body') ?? '').trim() });
    return r.ok ? yes('#letters', r.standard ? 'The standard text is in use.' : 'The text is saved. The next version of its paper uses it.') : no('#letters', r, 'letter');
  }
  if (action === 'codes') {
    const [accounts, was, now] = ['account', 'was', 'gifi'].map((k) => form.getAll(k).map((v) => String(v).trim()));
    const changed = accounts.map((a, i) => [a, was[i] ?? '', now[i] ?? '']).filter(([a, w, v]) => a && w !== v);
    const typed = { form: 'codes', ...Object.fromEntries(changed.map(([a, , v]) => [`gifi ${a}`, v])) };
    if (!changed.length) return yes('#codes', 'No code was changed.');
    const reason = get(form, 'reason') || 'Entered in the CPA area';
    let done = 0;
    for (const [a, , v] of changed.slice(0, 40)) {
      const r = v && !/^[0-9]{4}$/.test(v) ? { code: 'E-INPUT', field: 'gifi_code' } : await call('coa_gifi_set', { company_id: cid, account_code: a, gifi_code: v || null, reason });
      if (!r.ok) return { view: '#codes', ok: false, text: `Codes saved: ${done}. Not saved for the account ${a}: ${setRefusal(r)}.`, typed };
      done += 1;
    }
    return { view: '#codes', ok: true, text: `Codes saved: ${done}.${changed.length > 40 ? ' More than 40 were changed; press Save again for the others.' : ''}`, ...(changed.length > 40 ? { typed } : {}) };
  }
  if (action === 'entry') {
    const [kind, date, reference, description, source] = ['kind', 'entry_date', 'reference', 'description', 'evidence_source_id'].map((k) => get(form, k));
    const [acc, dr, cr] = ['account', 'debit', 'credit'].map((k) => form.getAll(k).map(String));
    const [names, groups, gifis] = ['new_account', 'new_group', 'new_code'].map((k) => form.getAll(k).map((v) => String(v).trim()));
    const brought = new Map(names.map((a, i) => [a.toLowerCase(), { group: groups[i] ?? '', gifi_code: gifis[i] ?? '' }]).filter(([a]) => a));
    const lines = acc.map((a, i) => ({ account: a.trim(), debit: plainAmount(dr[i]), credit: plainAmount(cr[i]), ...brought.get(a.trim().toLowerCase()) })).filter((l) => l.account || l.debit || l.credit).map((l) => Object.fromEntries(Object.entries(l).filter(([k, v]) => v || k === 'account')));
    const r = await call('cpa_adjustment_record', { company_id: cid, action: 'ENTER', kind, entry_date: date, reference, description, ...(kind === 'TAX_ONLY' ? { amount: plainAmount(form.get('amount')) } : { lines }), ...(UUID_RE.test(source) ? { evidence_source_id: source } : {}), ...reasonOf(form) });
    return r.ok ? yes('#entries', r.outcome === 'UNCHANGED' ? 'This entry is recorded already.' : r.entry_no ? 'The entry is recorded and stands in the books.' : 'The entry is recorded and counts in the papers.') : no('#new-entry', r, 'entry');
  }
  if (action === 'place') {
    const r = await call('adjustment_place_set', { company_id: cid, adjustment_id: get(form, 'adjustment_id'), report_id: get(form, 'report_id'), place: get(form, 'place'), reason: get(form, 'reason') });
    return r.ok ? yes('#entries', 'The answer is recorded.') : no('#entries', r);
  }
  if (action === 'withdraw') {
    const r = await call('cpa_adjustment_record', { company_id: cid, action: 'WITHDRAW', adjustment_id: get(form, 'adjustment_id'), reason: get(form, 'reason'), evidence: get(form, 'evidence') });
    return r.ok ? yes('#entries', 'The entry is withdrawn. It counts nowhere any more.') : no('#entries', r);
  }
  return null;
}
