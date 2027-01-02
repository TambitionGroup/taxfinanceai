// The reconciliation of a fiscal year with its ledger, on the page Ledger and comparison (TFAI-NVR-002: R-086 to R-092, R-175, R-193;
// next version, step 5): what still has to be confirmed before it, the interim view meanwhile, the report of the differences with
// both sides of each, and the reason a person gives. K3 compares, keeps each report and decides; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { DIFF, data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { driveFile } from './files_view.js';
import { yearFields, yearName, yearOf } from './years.js';

const SOURCE = { BANK: 'Bank and card lines', BALANCE: 'Balances at the end of the year', INVOICES: 'Invoices', COSTS: 'Costs of home and vehicle', PAYROLL: 'Payroll', GST: 'GST/HST', CRA: 'Payments to the CRA', FILES: 'Files of the year', MAILBOX: 'Mailbox' };
const GROUP = { DOCUMENTS_ONLY: 'In the documents, not in the ledger', LEDGER_ONLY: 'In the ledger, no document', DIFFERS: 'Amount or date differs', TWICE: 'Booked twice', OTHER_RATE: 'Other exchange rate',
  MAILBOX_ONLY: 'In the mailbox, not in the Inbox', WAITING: 'Waits for a person', EXPLAINED: 'Explained', AGREES: 'Agrees' };
// what kind of difference it is, beside its amounts
const CODE = { NOT_IN_LEDGER: 'No entry in the ledger', NO_DOCUMENT: 'No document', TWICE: 'Two entries for one document', OTHER_RATE: 'Another exchange rate', SIDE: 'Booked on the wrong side', AMOUNT: 'Another amount', DATE: 'Another date', OTHER_YEAR: 'Booked in another fiscal year',
  BOOKED_BEFORE: 'Booked in the year before', SUM: 'Agrees as a sum', AFTER_YEAR_END: 'After the end of the year', ADJUSTING_ENTRY: 'Adjusting entry of the CPA', ACCEPTED: 'Accepted on the page Invoices', ACCOUNT: 'On another account', ACCOUNT_KIND: 'On the wrong kind of account', PERSONAL: 'A private cost',
  TAX: 'Another GST/HST', MATCH_PROPOSED: 'A match waits for confirmation', CORRECTION_WAITS: 'A correction waits for the ledger', LEDGER_NOT_COVERED: 'The ledger does not reach this day yet', BALANCE_ITEMS: 'Made up of the differences above', BALANCE: 'Another balance', YEAR_TOTAL: 'Agrees over the year',
  PAYROLL_TOTAL: 'Another total for the year', NOT_READ: 'The file is not read yet', NOT_ENTERED: 'Read, but not entered', MAIL_NEW: 'Not taken over yet', MAIL_FAILED: 'It could not be taken over', MAIL_ASKED: 'Waits for a new attempt', NOT_REVIEWED: 'Not reviewed yet', AGREES: 'Agrees' };
const REASON = { ADJUSTING_ENTRY: 'Adjusting entry of the CPA', AFTER_YEAR_END: 'Paid or booked after the end of the year', RATE_ACCEPTED: 'The other exchange rate is accepted', NO_DOCUMENT: 'There is no document', BOOKED_ELSEWHERE: 'Booked in another entry', OTHER: 'Another reason' };
// what keeps the year from being reconciled: the text, the page on which it is done, and the word of the link
export const OPEN = { INBOX_WAITING: ['Files wait in the Inbox', 'inbox'], READING_WAITING: ['Readings wait for a confirmation', 'confirm'], INVOICES_WAITING: ['Invoices wait for the review', 'review'], STATEMENT_OPEN: ['A statement is not in order', 'bookkeeping'],
  LINES_UNCONFIRMED: ['Bank and card lines wait for the confirmation', 'bookkeeping'], OFFICE_AREAS_WAITING: ['The area of the office waits for a confirmation', 'costs'], COST_ITEMS_WAITING: ['Costs of home and vehicle wait for the review', 'costs'], TIMESHEET_WAITING: ['Timesheets wait for the review', 'payroll'],
  DECISION_WAITING: ['Decisions wait for an answer', 'decisions'], REPORT_STOPPED: ['A check stopped a report of the ledger', 'import'], EARLY_ROWS: ['Entries of the ledger lie before the first fiscal year', 'import'], NO_LEDGER: ['No general ledger of this year has been read', 'import'],
  BANK_ACCOUNT_NOT_LINKED: ['A bank account has no account in the ledger', '#accounts'], RATE_MISSING: ['An exchange rate is missing', 'rates'] };
const GAP = { LEDGER_DAYS: 'The ledger has no entries for these days', YEAR_RUNNING: 'The year is still running: compared up to this day', NO_TRIAL_BALANCE: 'No trial balance of the last day of the year', TB_OTHER_DAY: 'The trial balance is of another day', RATE_MISSING: 'An exchange rate is missing',
  BANK_ACCOUNT_NOT_LINKED: 'The bank account has no account in the ledger', STATEMENT_DAYS: 'No statement for these days', BALANCE_NOT_COMPARED: 'The balance at the end of the year is not compared', PAYROLL_DRAFT: 'Pay that is not final yet', PAYROLL_NOT_KEPT: 'The ledger has wages, but no payroll is kept here',
  MAILBOX_NOT_READ: 'The mailbox has not been looked at since the end of the year', INVESTMENT_NOT_CONFIRMED: 'The investment statement was read once only and is not confirmed' };
const WHY = { RATE_MISSING: 'an exchange rate is missing', OPENING_OPEN: 'the opening balance is not confirmed' };
const PART = { WAGES: 'Gross pay', EMPLOYER: 'Contributions of the employer', INCOME_TAX: 'Corporate income tax', PAYROLL: 'Payroll remittance' };
const WHAT = { PAID: 'GST/HST paid', REFUND: 'GST/HST refund', INSTALMENT: 'Instalment', PAYMENT: 'Payment' };
const MARK = { NEW: 'New', CHANGED: 'Changed' };
const CODES = { 'E-REC-OPEN': 'something of this year still waits for a confirmation or a review', 'E-LEDGER-ACCOUNT-USED': 'this account of the ledger belongs to another bank account already' };
const FIELD = { keys: 'mark at least one difference; one that has its answer already cannot be answered again', reason: 'write the reason in at least three letters', adjustment_id: 'choose the adjusting entry', reason_code: 'choose a reason that fits this kind of difference',
  ledger_account: 'the ledger has no such account', proposed: 'mark only differences that have a proposed reason', answered: 'mark only differences that have a reason or a proposed reason', many: 'mark at most 200 differences at once' };
export const recLabels = () => [SOURCE, GROUP, CODE, REASON, Object.fromEntries(Object.entries(OPEN).map(([k, [t]]) => [k, t])), GAP, WHY, PART, WHAT, MARK, CODES, FIELD].flatMap((x) => Object.values(x));
export const recRefusal = (r) => CODES[r?.code] ?? (['E-INPUT', 'E-INPUT-TEXT', 'E-NOT-FOUND', 'E-STATE-TRANSITION'].includes(r?.code) ? FIELD[r.field] : undefined) ?? invoiceRefusal(r);

const GROUPS = Object.keys(GROUP);
export function recQuery(url) {
  const of = (k) => url.searchParams.get(k) ?? '';
  return { ...(of('interim') === '1' ? { interim: true } : UUID_RE.test(of('run')) ? { run_id: of('run') } : {}), ...(GROUPS.includes(of('group')) ? { group: of('group') } : {}), ...(/^[1-9][0-9]{0,5}$/.test(of('from')) ? { start: Number(of('from')) } : {}) };
}

const amt = (n, cur) => (n === undefined || n === null ? '' : minor(n, cur));
const link = (href, inner) => `<a href="${href}">${inner}</a>`;
const dayLink = (ctx, day, inner) => (day ? link(`${ctx.at}/ledger?day=${e(day)}`, inner) : inner);

// one document of a difference, with the way to it
function docHtml(ctx, d) {
  const name = [d.text, d.number].filter(Boolean).join(' ');
  const to = { DOC: !ctx.client && d.source_id ? `review?id=${d.source_id}` : 'invoices', LINE: `bookkeeping?line=${d.id}`, STATEMENT: `bookkeeping?statement=${d.id}`, PAYRUN: `payroll/${d.id}`, GST: 'gst', REMITTANCE: 'payroll', CRA: 'registers', MAIL: 'inbox' }[d.type];
  const said = { PAYRUN: PART[d.part], GST: WHAT[d.what], REMITTANCE: PART[d.part], CRA: [PART[d.part], WHAT[d.what]].filter(Boolean).join(': ') }[d.type];
  if (d.type === 'FILE') return driveFile(d.copy_file_id, d.text);
  return `${d.day ? `<span class="day">${e(d.day)}</span> ` : ''}${to ? link(`${ctx.at}/${e(to)}`, name ? data(name) : `<span>${e(said ?? 'Show')}</span>`) : data(name)}${d.party ? `<br>${data(d.party)}` : ''}`;
}
const rowHtml = (ctx, x) => dayLink(ctx, x.day, `<span class="day">${e(x.day)}</span> <span translate="no">${e([x.account, x.text].filter(Boolean).join(' '))}</span>`);
const few = (list, one) => (list.length > 6 ? `${list.slice(0, 5).map(one).join('<br>')}<details><summary>All (${list.length})</summary>${list.slice(5).map(one).join('<br>')}</details>` : list.map(one).join('<br>'));

function sideHtml(ctx, x, which) {
  const cur = ctx.currency;
  if (which === 'docs') {
    const foreign = x.famt !== undefined && x.cur && x.cur !== cur ? `<br><small>${data(x.cur)} ${minor(x.famt, x.cur)}${x.rate ?? x.rates?.paper ? ` <span>at</span> ${e(x.rate ?? x.rates.paper)}${x.rate_day ? ` <span>of ${e(x.rate_day)}</span>` : ''}` : ''}</small>` : '';
    return `${few(x.docs ?? [], (d) => docHtml(ctx, d))}${x.amount !== undefined ? `<br><b class="sum">${amt(x.amount, cur)}</b>` : ''}${foreign}${x.taxes?.paper !== undefined ? `<br><small><span>GST/HST</span> ${amt(x.taxes.paper, cur)}</small>` : ''}`;
  }
  // entries of the CPA that leave a difference, or make one: the sum is the one after them, and they are named with their amount
  const moved = x.adjusted !== undefined ? `<br><small><span>Of this, entries of the CPA</span> ${amt(x.adjusted, cur)}${(x.entries ?? []).map((n) => ` <span>Entry ${e(n.no)}</span>`).join('')}</small>` : '';
  return `${few(x.rows ?? [], (d) => rowHtml(ctx, d))}${x.ledger !== undefined ? `<br><b class="sum">${amt(x.ledger, cur)}</b>` : ''}${moved}${x.rates?.ledger ? `<br><small><span>at</span> ${e(x.rates.ledger)}</small>` : ''}${x.taxes?.ledger !== undefined ? `<br><small><span>GST/HST</span> ${amt(x.taxes.ledger, cur)}</small>` : ''}`;
}

const stateHtml = (x) => {
  const why = x.said && x.said.kind !== 'WITHDRAW' ? `<span>${REASON[x.said.reason_code] ?? ''}</span>${(x.entries ?? []).map((n) => ` <span>Entry ${e(n.no)}</span>`).join('')}${x.said.reason ? `<br>${data(x.said.reason)}` : ''}${x.said.by ? `<br><small>${data(x.said.by)} ${e(when(x.said.at))}</small>` : ''}`
    : x.state === 'EXPLAINED' && x.entries?.length ? `<span>${CODE[x.code] ?? ''}</span>${x.entries.map((n) => ` <span>Entry ${e(n.no)}</span>`).join('')}` : '';
  return `${x.state === 'PROPOSED' ? '<span class="state waiting">Proposed by the AI, open</span><br>' : ''}${why}${x.back && x.state !== 'EXPLAINED' ? '<small>The earlier answer was taken back.</small>' : ''}`;
};
const kindHtml = (ctx, x) => {
  const diffs = (x.diffs ?? []).map((d) => DIFF[d]).filter(Boolean);
  return `<span>${CODE[x.code] ?? ''}</span>${diffs.length ? `<br><small>${diffs.map((d) => `<span>${d}</span>`).join(', ')}</small>` : ''}${x.payer === 'OWNER' ? '<br><small>Paid by the owner</small>' : ''}${x.rest ? `<br><small><span>Not explained by them</span> ${amt(x.rest, ctx.currency)}</small>` : ''}${x.open ? '<br><span class="state waiting">Not confirmed yet</span>' : ''}`;
};

// one difference: a line of the table, and under it the other places in which the same thing shows
export function itemHtml(ctx, x, pick) {
  const mark = x.mark ? ` <span class="state">${MARK[x.mark] ?? ''}</span>` : '';
  const parts = (x.parts ?? []).map((p) => `<li><span>${SOURCE[p.source] ?? ''}</span>: <span>${CODE[p.code] ?? ''}</span> ${data(p.text ?? '')} ${amt(p.difference, ctx.currency)}</li>`).join('');
  const text = [x.text, x.number].filter(Boolean).join(' ');
  return `<tr>${pick ? `<td><input type="checkbox" name="key" value="${e(x.key)}" aria-label="Mark ${e(text || x.key)}"></td>` : ''}<td><span>${SOURCE[x.source] ?? ''}</span>${mark}<br><strong translate="no">${e(text)}</strong><br>${kindHtml(ctx, x)}${parts ? `<details><summary>The same thing in other places (${x.parts.length})</summary><ul>${parts}</ul></details>` : ''}</td>`
    + `<td>${sideHtml(ctx, x, 'docs')}</td><td>${sideHtml(ctx, x, 'rows')}</td><td class="num">${x.difference ? amt(x.difference, ctx.currency) : ''}</td><td>${stateHtml(x)}</td></tr>`;
}

const answerable = (x) => !['WAITING', 'AGREES'].includes(x.group) && x.state !== 'EXPLAINED';
const returnable = (x) => x.state === 'EXPLAINED' && (x.said || x.code === 'ACCEPTED');
function groupHtml(ctx, group, items, r) {
  const may = ctx.latest && !ctx.client && !ctx.closed;
  const picks = may ? items.filter(group === 'EXPLAINED' ? returnable : answerable) : [];
  const table = `<table class="wide"><tr>${picks.length ? '<th></th>' : ''}<th>About</th><th>In the documents</th><th>In the ledger</th><th class="num">Difference</th><th>Reason</th></tr>${items.map((x) => (picks.length && !picks.includes(x) ? itemHtml(ctx, x, false).replace('<tr>', '<tr><td></td>') : itemHtml(ctx, x, picks.length > 0))).join('')}</table>`;
  const reasons = Object.entries(REASON).filter(([k]) => (k !== 'RATE_ACCEPTED' || group === 'OTHER_RATE') && (k !== 'ADJUSTING_ENTRY' || r.entries?.length));
  const acts = !picks.length ? '' : group === 'EXPLAINED' ? '<p class="row"><button name="do" value="withdraw" class="quiet" data-some="key">Take the reason back</button></p>'
    : `<div class="fields"><div class="field"><label><span>Reason</span><select name="reason_code" required><option value="">Choose the reason</option>${reasons.map(([k, t]) => `<option value="${k}">${t}</option>`).join('')}</select></label></div>`
      + `${r.entries?.length ? `<div class="field"><label><span>Adjusting entry</span><select name="adjustment_id" data-if="reason_code:ADJUSTING_ENTRY"><option value="">None</option>${r.entries.map((n) => `<option value="${e(n.id)}" translate="no">${e(n.no)}: ${e(n.day)} ${e(n.text)} ${minor(n.amount, ctx.currency)}</option>`).join('')}</select></label></div>` : ''}`
      + '<div class="field"><label><span>Reason in your own words</span><input type="text" name="reason" maxlength="400" autocomplete="off" data-if="reason_code:OTHER"></label><span class="hint">Needed for “Another reason”</span></div></div>'
      + `<p class="row"><button name="do" value="explain" data-some="key">${icon('yes')}Mark as explained</button>${picks.some((x) => x.state === 'PROPOSED') ? `<button name="do" value="accept" class="quiet" data-some="key" data-free="reason_code! reason! adjustment_id!">${icon('yes')}Accept the proposed reason</button><button name="do" value="withdraw" class="quiet" data-some="key" data-free="reason_code! reason! adjustment_id!">Do not accept the proposal</button>` : ''}</p>`;
  const inner = acts ? `<form method="post" action="/app/ledger/explain">${ctx.head}${yearFields(ctx.y)}${table}${acts}</form>` : table;
  const all = r.groups?.[group] ?? items.length;
  return `<details class="group" open><summary><b>${GROUP[group]}</b><span>${e(all)}</span></summary>${inner}</details>`;
}

function openHtml(ctx, r) {
  const point = (x) => {
    const [says, to] = OPEN[x.code] ?? [];
    if (!says) return '';
    const href = to === '#accounts' ? '#accounts' : `${ctx.at}/${to}${x.statement_id ? `?statement=${e(x.statement_id)}` : x.code === 'EARLY_ROWS' ? `${x.year ? `?year=${e(x.year)}` : ''}#early` : ''}`;
    return `<li>${link(href, `<span>${says}</span>`)}${x.name ? `: ${data(x.name)}` : ''}${x.currency ? `: ${data(x.currency)}` : ''}${x.from ? ` <span>${e(x.from)} to ${e(x.to)}</span>` : ''}${x.count > 1 ? ` (${e(x.count)})` : ''}</li>`;
  };
  return `<ul class="open">${r.open.map(point).join('')}</ul>`;
}

const gapHtml = (r) => (r.gaps?.length ? `<details><summary>Not compared (${r.gaps.length})</summary><ul>${r.gaps.map((g) => `<li><span>${GAP[g.code] ?? ''}</span>${g.name ? `: ${data(g.name)}` : ''}${g.from && g.to ? ` <span>${e(g.from)} to ${e(g.to)}</span>` : g.to || g.day ? ` ${e(g.to ?? g.day)}` : ''}${g.why ? `: <span>${WHY[g.why] ?? ''}</span>` : ''}${g.count > 1 ? ` (${e(g.count)})` : ''}</li>`).join('')}</ul></details>` : '');

// the number compared for each source, whether something differs or not
function countsHtml(r) {
  const rows = Object.keys(SOURCE).filter((k) => r.counts?.[k]?.n).map((k) => { const c = r.counts[k]; return `<tr><td>${SOURCE[k]}</td><td class="num">${e(c.n)}</td><td class="num">${e(c.agrees)}</td><td class="num">${e(c.open)}</td><td class="num">${e(c.explained)}</td></tr>`; });
  return rows.length ? `<table><tr><th>Compared</th><th class="num">Items</th><th class="num">Agree</th><th class="num">Differ</th><th class="num">Explained</th></tr>${rows.join('')}</table>` : '<p>There was nothing to compare.</p>';
}

function sinceHtml(ctx, r) {
  const s = r.since;
  if (!s) return '';
  return `<p><span>Since the report of ${e(when(s.run_at))}:</span> <span>new ${e(s.new)}, changed ${e(s.changed)}, settled ${e(s.settled.length)}.</span></p>`
    + `${s.settled.length ? `<details><summary>Settled since then (${s.settled.length})</summary><ul>${s.settled.slice(0, 200).map((x) => `<li><span>${SOURCE[x.source] ?? ''}</span>: <span>${GROUP[x.group] ?? CODE[x.code] ?? ''}</span> ${data([x.text, x.number].filter(Boolean).join(' '))} ${amt(x.difference, ctx.currency)}</li>`).join('')}</ul></details>` : ''}`;
}

function accountsHtml(ctx, r) {
  const list = (r.accounts ?? []).filter((a) => !a.own);
  if (!list.length || !r.choices) return '';
  const missing = list.some((a) => !a.linked);
  const form = (a) => `<form method="post" action="/app/ledger/account" class="row">${ctx.head}${hidden('account_id', a.account_id)}<label>${data(`${a.name} (${a.currency})`)} <select name="ledger_account"><option value="">Not chosen</option>${a.ledger && !r.choices.some((c) => c.account === a.ledger) ? `<option value="${e(a.ledger)}" translate="no" selected>${e(a.ledger)}</option>` : ''}`
    + `${r.choices.map((c) => `<option value="${e(c.account)}" translate="no"${c.account === a.ledger ? ' selected' : ''}>${e([c.account, c.name].filter(Boolean).join(' '))}</option>`).join('')}</select></label><button class="quiet">${icon('save')}Save</button></form>`;
  return `<details id="accounts"${missing ? ' open' : ''}><summary>Bank accounts and their accounts in the ledger</summary><p>The lines of a bank account or a card are compared with the account of the ledger chosen here.</p>${list.map(form).join('')}</details>`;
}

// r: reconcile_list; y: the fiscal year of the page; asked: what the address asked for (recQuery)
export function recHtml(r, csrf, cid, { y, client = false, asked = {} } = {}) {
  if (!r?.ok) return r && r.code !== 'E-OUTPUT-YEAR' ? `<section class="panel check" id="reconcile"><h2>Reconciliation</h2><p>${e(recRefusal(r))}</p></section>` : '';
  const at = `/app/c/${e(cid)}`;
  // OD-173: kept from the user of a CPA until the CPA releases a version of it
  if (r.held) return `<section class="panel outline" id="reconcile"><h2>Reconciliation</h2><p class="notice">Your CPA reconciles the books of this year. You see the report as soon as the CPA releases it.</p><p><a class="button quiet" href="${at}/reports">${icon('file')}Company reports</a></p></section>`;
  const closed = r.stage === 'CLOSED';
  const run = r.run;
  const ctx = { at, y, client, closed, latest: !!run?.latest && !r.interim, currency: r.currency ?? 'CAD', head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}` };
  const waits = r.open_count > 0;
  const button = `<form method="post" action="/app/ledger/reconcile">${ctx.head}${yearFields(y)}<p><button${waits || closed ? ' disabled' : ''}>${icon('play')}Reconcile</button> ${yearName(y ?? r.year_name)}</p></form>`;
  const wait = !waits ? '' : `<p class="notice warn">Before the year can be reconciled, this has to be done:</p>${openHtml(ctx, r)}<p>${r.interim ? link(`${at}/ledger#reconcile`, 'Back to the last report') : link(`${at}/ledger?interim=1#reconcile`, 'Show the interim view')}</p>`;
  const top = `<section class="panel check" id="reconcile"><h2>Reconciliation</h2><p>Compares the ledger of the fiscal year with the confirmed bank and card lines, the reviewed invoices and costs, the payroll, the payments to the CRA and the files of the year. A difference is corrected in the Inbox, in Confirmation or in the ledger; then press Reconcile again.</p>`
    + `${closed ? '<p>This fiscal year is closed. Its last report stays as it is.</p>' : button}${wait}`;
  const from = r.start ?? 0;
  const next = new URLSearchParams({ ...(r.interim ? { interim: '1' } : run && !run.latest ? { run: run.run_id } : {}), ...(asked.group ? { group: asked.group } : {}), from: String(r.next) });
  const more = r.next ? `<p><a class="button quiet" href="${at}/ledger?${e(next)}#reconcile">Next lines</a></p>` : '';
  const groups = [...Map.groupBy(r.items, (x) => (x.state === 'EXPLAINED' ? 'EXPLAINED' : x.group))];
  const list = groups.map(([g, items]) => groupHtml(ctx, g, items, r)).join('');
  const pages = r.total > r.items.length ? `<p>Lines ${e(from + 1)} to ${e(from + r.items.length)} of ${e(r.total)}</p>` : '';
  let body = '';
  if (r.interim) {
    body = `<h3>Not complete, ${e(r.open_count)} open</h3><p>This view shows the state of now. It cannot be used for a paper, for the review or for the closing of the year.</p>${countsHtml(r)}${list || '<p>Nothing differs so far.</p>'}${pages}${more}${gapHtml(r)}`;
  } else if (run) {
    const agrees = r.groups?.AGREES;
    const keep = run.latest ? '' : `run=${e(run.run_id)}&amp;`;
    body = `<h3>${run.latest ? 'Last report' : 'Earlier report'}</h3><p><span>Reconciled ${e(when(run.run_at))}.</span>${run.by ? ` ${data(run.by)}` : ''}</p>${!run.latest ? `<p class="notice warn">A later report has taken its place. ${link(`${at}/ledger#reconcile`, 'Show the last report')}</p>` : !run.current && !closed ? '<p class="notice warn">The ledger or a document changed after this report. Press Reconcile again.</p>' : ''}`
      + `<p class="notice ${r.left ? 'warn' : 'ok'}">${r.left === 1 ? '1 difference' : `${e(r.left)} differences`}</p>${r.proposed ? `<p>${r.proposed === 1 ? 'For 1 of them the AI proposes a reason. It stays open until a person accepts it.' : `For ${e(r.proposed)} of them the AI proposes a reason. They stay open until a person accepts them.`}</p>` : ''}`
      + `${countsHtml(r)}${sinceHtml(ctx, r)}${asked.group ? `<p>${link(`${at}/ledger${run.latest ? '' : `?run=${e(run.run_id)}`}#reconcile`, 'Show all differences')}</p>` : ''}${list}${pages}${more}${agrees && asked.group !== 'AGREES' ? `<p>${link(`${at}/ledger?${keep}group=AGREES#reconcile`, `Show what agrees (${e(agrees)})`)}</p>` : ''}${gapHtml(r)}`;
  } else if (!waits) body = '<p>Not reconciled yet for this year.</p>';
  const older = (r.runs ?? []).filter((x) => x.run_id !== run?.run_id);
  return `${top}${body}${older.length ? `<details><summary>Other reports (${older.length})</summary><ul>${older.map((x) => `<li>${link(`${at}/ledger?run=${e(x.run_id)}#reconcile`, e(when(x.run_at)))}: <span>differences found: ${e(x.found)}</span></li>`).join('')}</ul></details>` : ''}${accountsHtml(ctx, r)}</section>`;
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function recPost(action, form, cid, { call }) {
  const view = '#reconcile';
  const no = (r) => ({ view, ok: false, text: `Not done: ${recRefusal(r)}.`, why: r.field === 'keys' ? { ...r, field: 'key' } : r });
  if (action === 'account') {
    const ledger = get(form, 'ledger_account');
    const r = await call('ledger_account_link', { company_id: cid, account_id: get(form, 'account_id'), ...(ledger ? { ledger_account: ledger } : {}) });
    return r.ok ? { view, ok: true, text: ledger ? 'The account of the ledger is saved.' : 'The bank account has no account in the ledger any more.' } : no(r);
  }
  if (action !== 'reconcile' && action !== 'explain') return null;
  const year = yearOf(form);
  if (!year.fiscal_year) return no({ code: 'E-OUTPUT-YEAR' });
  if (action === 'reconcile') {
    const r = await call('reconcile_year', { company_id: cid, ...year });
    return r.ok ? { view, ok: true, text: r.open_differences === 1 ? 'The year is reconciled: 1 difference.' : `The year is reconciled: ${r.open_differences} differences.` } : no(r);
  }
  const keys = form.getAll('key').map(String).filter((k) => k && k.length <= 120);
  const at = (r, field) => ({ ...no({ ...r, field }), why: { ...r, field: 'key' } });
  if (!keys.length) return no({ code: 'E-INPUT', field: 'keys' });
  if (keys.length > 200) return at({ code: 'E-INPUT' }, 'many');
  const how = get(form, 'do');
  const [code, reason, entry] = ['reason_code', 'reason', 'adjustment_id'].map((k) => get(form, k));
  if (how === 'explain' && !Object.hasOwn(REASON, code)) return no({ code: 'E-INPUT', field: 'reason_code' });
  const said = how === 'accept' ? { accept: true } : how === 'withdraw' ? { withdraw: true } : { reason_code: code, ...(reason ? { reason } : {}), ...(code === 'ADJUSTING_ENTRY' && entry ? { adjustment_id: entry } : {}) };
  const r = await call('difference_explain', { company_id: cid, ...year, keys, ...said });
  if (!r.ok) return r.code === 'E-STATE-TRANSITION' && r.field === 'keys' && ['accept', 'withdraw'].includes(how) ? at(r, how === 'accept' ? 'proposed' : 'answered') : no(r);
  return { view, ok: true, text: `${how === 'withdraw' ? 'The answer is taken back' : 'The reason is recorded'}. Differences left: ${r.open_differences}.` };
}
