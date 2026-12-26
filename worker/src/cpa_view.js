// WP-16 (FU-73 to FU-79): the part of the CPA area (one page with papers_view.js) that shows tax_worksheets of one company and one fiscal year: what is
// missing, the figures of the T2 draft, what applies, the returns, and the CPA package with its files. The answers are entered on
// the page Registers. K3 decides and calculates; the page only forwards. Nothing is sent to the CRA or to the CPA from here.
import { escapeHtml as e } from './util.js';
import { icon, notice, poll, when, words } from './look.js';
import { data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';

const DATE_RE = /^2[01][0-9]{2}-[01][0-9]-[0-3][0-9]$/;
const FILE_ID = /^[A-Za-z0-9_-]{1,200}$/;
export const STATE = { CALCULATED: 'Every answer is there. The draft is worked out.', CPA_CONFIRMATION_REQUIRED: 'Answers are missing. The tax is worked out once they are there.', UNSUPPORTED: 'The tax of this year is not worked out here. The CPA does it.' };
const YEAR = { OPEN: 'Open', INTAKE_COMPLETE: 'Documents complete', RECONCILED: 'Reconciled', CPA_PACKAGE_READY: 'Ready for the CPA', FINALIZED: 'Finished: the return is filed' };
const TB = { OK: 'Debits and credits agree', NO_TRIAL_BALANCE: 'No trial balance of the last day of the fiscal year', TB_OTHER_DAY: 'The trial balance is of another day', TB_UNEQUAL: 'Debits and credits differ', ADJUSTMENT_UNCLEAR: 'It is not certain whether the ledger already holds an entry of the CPA' };
const APPLIES = { APPLICABLE: 'Applies', NOT_APPLICABLE: 'Does not apply', UNCERTAIN: 'Not certain yet', YES: 'Applies', NO: 'Does not apply' };
const REQUIRED = { YES: 'Instalments are required', NO: 'No instalments', UNKNOWN: 'Not known yet' };
const RETURN = { T2: 'T2, corporate income tax', GST_HST: 'GST/HST return', T4: 'T4, salaries', T4A: 'T4A, fees for services', T4A_NR: 'T4A-NR, fees to non-residents', T5: 'T5, dividends', NR4: 'NR4, dividends to non-residents' };
const OUTCOME = { NOT_NEEDED: 'Not needed', PREPARED: 'Prepared', FILED_BY_CPA: 'Filed by the CPA', ACCEPTED: 'Accepted', REJECTED: 'Rejected', AMENDED: 'Amended', RECORDED_AS_FILED: 'Recorded as filed on the page GST/HST' };
const COMPARE = { EQUAL: 'Equal', ROUNDING: 'Equal, rounded', DIFFERENT: 'Different', NOT_FILED: 'Not on the return', NOT_CALCULATED: 'Not worked out here' };
const BASIS = { FILED: 'Filed', ASSESSED: 'Assessed' };
const FORM = { GIFI: 'GIFI code', T2: 'T2', S1: 'Schedule 1', S5: 'Schedule 5', S8: 'Schedule 8' };
export const STAGE = { COLLECT: 'The papers are being written', INDEX: 'The index is being written', ZIP: 'The ZIP files are being written', DONE: 'Finished', FAILED: 'Not finished' };
const TYPE = { PACKAGE: 'CPA package', ARCHIVE: 'Archive of the year' };
const PAPER = { WRITTEN: 'Written', SUPERSEDED: 'Written', REQUESTED: 'Being written', FAILED: 'Failed', LEFT_OUT: 'Left out' };
export const BLOCKED = { 'E-OUTPUT-NO-AGENT': 'No automation agent is bound to this company, so nothing can be written to Google Drive.', 'E-OUTPUT-NO-FOLDERS': 'The folders of the company in Google Drive are not known yet. Run the Inbox once.',
  'E-OUTPUT-LAYOUT': 'The folders of the company in Google Drive have another layout.' };
const CODES = { 'E-PACKAGE-YEAR': 'only a finished year goes to the archive', 'E-PACKAGE-EMPTY': 'there is nothing to archive for this year yet: prepare the CPA package first', 'E-PACKAGE-TYPE': 'this is not right', 'E-OUTPUT-YEAR': 'the settings have no such fiscal year',
  'E-PACKAGE-FILE': 'a file of the package was changed or taken away in Google Drive; put its earlier content back in Google Drive, from the versions of the file or from the trash, then order again; the papers of the CPA package itself are also written anew when you prepare the package again', 'E-OUTPUT-CHECKSUM': 'a file arrived in Google Drive with other content; order it again' };
export function cpaRefusal(r) {
  const c = CODES[r?.code];
  return c ? `${c}` : invoiceRefusal(r);
}
// every fixed text the page chooses by a code, for the test of the Chinese page
export const cpaLabels = () => [STATE, YEAR, TB, APPLIES, REQUIRED, RETURN, OUTCOME, COMPARE, BASIS, FORM, STAGE, TYPE, PAPER, BLOCKED, CODES].flatMap((x) => Object.values(x));

const table = (heads, rows) => `<table${heads.length > 4 ? ' class="wide"' : ''}><tr>${heads.map((h) => (h.startsWith('#') ? `<th class="num">${e(h.slice(1))}</th>` : `<th>${e(h)}</th>`)).join('')}</tr>${rows.join('')}</table>`;
const td = (x) => `<td>${x}</td>`;
const num = (n) => `<td class="num">${minor(n)}</td>`;
const says = (x) => `<span>${e(x)}</span>`;
const register = (ctx, more, label) => `<a class="button quiet" href="/app/c/${ctx.id}/registers?year=${ctx.fy}${more}">${icon('link')}${e(label)}</a>`;

// the name of an open point is data (an account, an asset, a person), but for these codes it is a text of ours
const OURS = /^(BALANCE_|LOSS_ABOVE|CCA_OPENING$|CCA_OPENING_ESTIMATE|CCA_CLAIM|CLASS_FOR_CPA|DAYS_OUTSIDE|INSTALMENT_TAX)/;
// where an open point is answered; a point without a place is for the CPA
function where(ctx, p) {
  const c = p.code;
  if (/^(NEED_|INSTALMENT_TAX|QUARTERLY|LOSS_ABOVE|CLAIM_PROPOSED|ACTIVE_|DONATION_)/.test(c)) return register(ctx, '&new=TAX_YEAR#form', 'Answer');
  if (/^CCA_(OPENING|CLAIM)/.test(c)) return register(ctx, '&new=CCA_CLASS#form', 'Answer');
  if (/^(BALANCE_|EXCESS_|REFUND_NO|RDTOH)/.test(c)) return register(ctx, '#tax_balance', 'Look');
  if (/^(ASSET_|CLASS_|CCA_|BOOK_GAIN)/.test(c)) return register(ctx, '#asset', 'Look');
  if (/^GAIN_/.test(c)) return register(ctx, '#investment', 'Look');
  if (c === 'DIVIDEND_OPEN') return register(ctx, '#dividend', 'Look');
  if (/^DIVIDENDS_/.test(c)) return register(ctx, '#slip', 'Look');
  return '';
}

function missingHtml(ctx, st) {
  const need = [...(st.missing ?? []), ...(st.unsupported ?? [])];
  const list = st.questions ?? [];
  const row = (p) => `<tr>${td(says(p.says ?? words(p.code)))}${td([p.name ? (OURS.test(p.code) ? says : data)(p.name) : '', p.amount === undefined ? '' : minor(p.amount), p.day ? e(p.day) : ''].filter(Boolean).join(', '))}${td(where(ctx, p))}</tr>`;
  return `<section class="panel"><h2>What is missing</h2><p>${says(STATE[st.state] ?? words(st.state))}</p>${need.length ? table(['Question', 'Details', ''], need.map(row)) : ''}`
    + (list.length ? `<details${list.length <= 8 ? ' open' : ''}><summary>Open points (${list.length})</summary>${table(['What', 'Details', ''], list.map(row))}</details>` : '<p>No open point.</p>') + '</section>';
}

function packageHtml(ctx, st) {
  const list = st.packages ?? [];
  const running = list.some((k) => !['DONE', 'FAILED'].includes(k.stage));
  const files = (all) => (all ?? []).filter((f) => FILE_ID.test(f.file_id ?? '')).map((f) => `<a translate="no" href="https://drive.google.com/file/d/${f.file_id}/view" target="_blank" rel="noopener noreferrer">${e(f.name ?? f.format)}</a>`).join('<br>');
  const one = (k, i) => {
    const papers = k.papers ?? [];
    const out = papers.filter((p) => p.state === 'LEFT_OUT' || p.state === 'FAILED');
    return `<h3>${says(TYPE[k.type] ?? words(k.type))}: ${says(STAGE[k.stage] ?? words(k.stage))}</h3><p><span>Ordered ${when(k.requested_at)}</span></p>`
      + (k.stage === 'FAILED' ? `<p>${says(`${cpaRefusal(k)}.`)}</p>` : '')
      + ((k.missing ?? []).length ? `<p><strong>Not complete. Missing:</strong> ${k.missing.map((m) => data(m.title)).join(', ')}</p>` : k.complete ? '<p>Every paper that the year needs is in it.</p>' : '')
      + ((k.files ?? []).some((f) => files(f.files)) ? `<ul>${k.files.filter((f) => files(f.files)).map((f) => `<li>${files(f.files)}</li>`).join('')}</ul>` : '')
      + (papers.length ? `<details${i ? '' : ' class="papers"'}><summary>Papers (${papers.length - out.length})</summary>${table(['Part', 'Paper', 'State', 'Written files'], papers.map((p) => `<tr>${td(data(p.part))}${td(data(p.title))}${td(`${says(PAPER[p.state] ?? words(p.state))}${p.why ? `: ${says(p.why)}` : ''}`)}${td(files(p.files))}</tr>`))}</details>` : '');
  };
  const last = Object.values(Object.groupBy(list, (k) => k.type)).map((all) => all[0]);
  const older = list.filter((k) => !last.includes(k));
  return `<section class="panel"><h2 id="package">Package for the CPA</h2>${st.blocked ? notice(BLOCKED[st.blocked] ?? words(st.blocked), 'warn') : ''}<p>All papers of the year with an index and ZIP files, written to 40-CPA-Worksheets in the company folder in Google Drive. You give it to the CPA; this system never sends anything.</p>`
    + `${last.map(one).join('')}${older.length ? `<details><summary>Earlier ones (${older.length})</summary>${older.map((k) => one(k, 1)).join('')}</details>` : ''}`
    + (running ? `<p>The files appear within about half an hour. This page updates by itself.</p>${poll(`/app/c/${ctx.id}/cpa?end=${st.period_end ?? ''}`)}` : `<div class="row">${ctx.form('package', 'Prepare the CPA package', 'play')}${st.year_state === 'FINALIZED' ? ctx.form('archive', 'Archive this year', 'save', true) : ''}</div>`)
    + (st.year_state === 'FINALIZED' ? '' : '<p>The archive of the year opens when the year is finished on the page Settings.</p>') + '</section>';
}

const line = (x) => `<tr><td translate="no">${e(x.code)}</td>${td(x.form === 'S1' && ['296', '396'].includes(x.code) ? data(x.label) : says(x.label))}${num(x.amount)}${td(says(x.rule))}</tr>`;
function figuresHtml(st) {
  const tb = st.trial_balance ?? {};
  const t = st.totals ?? {};
  const cca = st.cca?.lines ?? [];
  const taxed = st.tax ?? [];
  return `<h2 id="figures">Figures of the T2 draft</h2><p>${says(TB[tb.state] ?? words(tb.state))}${tb.state && tb.state !== 'NO_TRIAL_BALANCE' ? `: <span>debits</span> ${minor(tb.debit)}, <span>credits</span> ${minor(tb.credit)}, <span>day ${e(tb.day)}</span>` : ''}</p>`
    + (tb.state === 'OK' ? table(['#Assets', '#Liabilities', '#Equity', '#Revenue', '#Expenses', '#Income tax', '#Net result'], [`<tr>${['assets', 'liabilities', 'equity', 'revenue', 'expenses', 'tax', 'net'].map((k) => num(t[k])).join('')}</tr>`]) : '')
    + (tb.state === 'OK' && (st.schedule_1 ?? []).length ? `<h3>Net income for tax: Schedule 1</h3>${table(['Line', 'What it is', '#Amount', 'Rule'], st.schedule_1.filter((x) => x.amount || ['A', '300'].includes(x.code)).map(line))}` : '')
    + (cca.length ? `<h3>Capital cost allowance: Schedule 8</h3>${table(['CCA class', 'What it is', '#At the start', '#Added', '#Disposed', '#Largest claim', '#Claimed', '#At the end'],
      cca.map((c) => `<tr>${td(e(c.class))}${td(`${says(c.title)}${c.vehicle ? `, ${data(c.vehicle)}` : ''}${c.state === 'OK' ? '' : `<br>${says(c.state === 'FOR_CPA' ? 'Left to the CPA' : 'Open question')}`}`)}${num(c.open)}${num(c.add)}${num(c.out)}${num(c.max)}${num(c.claim)}${num(c.close)}</tr>`))}` : '')
    + (taxed.length ? `<h3>Taxable income and tax</h3>${table(['Line', 'What it is', '#Amount', 'Rule'], taxed.filter((x) => x.amount || ['300', '360', '700', '770', 'B'].includes(x.code)).map(line))}` : '<p>The tax is not worked out yet.</p>');
}

function instalmentsHtml(ctx, st) {
  const show = (title, x) => (x ? `<tr>${td(says(title))}${td(`<span>${e(x.start)} to ${e(x.end)}</span>`)}${td(says(REQUIRED[x.required] ?? words(x.required)))}${td(says(x.why))}</tr>` : '');
  return `<h2 id="instalments">Instalments of the income tax</h2>${table(['Fiscal year', 'Period', 'State', 'Why'], [show('This fiscal year', st.instalments?.this), show('Next fiscal year', st.instalments?.next)])}<p>The dates and amounts are in the paper on instalments.</p>`;
}

function returnsHtml(ctx, st) {
  const rows = (st.returns ?? []).map((r) => `<tr>${td(says(RETURN[r.type] ?? words(r.type)))}${td(/ to /.test(r.period) ? `<span>${e(r.period)}</span>` : e(r.period))}${td(`${says(APPLIES[r.applies] ?? words(r.applies))}<br>${says(r.why)}`)}${td(e(r.due ?? ''))}`
    + `${td(`${r.outcome ? `${says(OUTCOME[r.outcome] ?? words(r.outcome))} ${e(r.outcome_day ?? '')}` : r.open ? '<strong>Due, and no outcome is recorded</strong>' : ''}`)}${td(r.applies === 'NO' && !r.outcome ? '' : register(ctx, `&new=RETURN&type=${e(r.type)}&of=${e(r.year)}#form`, 'Record the outcome'))}</tr>`);
  return `<h2 id="returns">Returns of the year</h2>${table(['Return', 'Period', 'State', 'Due', 'Outcome', ''], rows)}<p>The CPA or you hand the returns in; this system never does.</p>`;
}

function schedulesHtml(st) {
  const all = st.applies ?? [];
  const row = (s) => `<tr><td translate="no">${e(s.schedule)}</td>${td(says(s.title))}${td(says(APPLIES[s.state] ?? words(s.state)))}${td(says(s.why))}</tr>`;
  const heads = ['Schedule', 'What it is', 'State', 'Why'];
  const not = all.filter((s) => s.state === 'NOT_APPLICABLE');
  return `<h2 id="schedules">Schedules of the T2</h2>${table(heads, all.filter((s) => s.state !== 'NOT_APPLICABLE').map(row))}${not.length ? `<details><summary>Schedules that do not apply (${not.length})</summary>${table(heads, not.map(row))}</details>` : ''}`;
}

const TOTALS = new Set(['2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999']);  // the GIFI lines with a label of ours; the others have the name of the account
export function comparedHtml(ctx, st) {
  const list = st.compared ?? [];
  const same = list.filter((c) => c.state === 'EQUAL' || c.state === 'ROUNDING');
  const none = list.filter((c) => c.state === 'NOT_FILED');
  const off = list.filter((c) => !same.includes(c) && !none.includes(c));
  const more = (label, x) => (x.length ? `<details><summary>${label} (${x.length})</summary>${table(heads, x.map(row))}</details>` : '');
  const row = (c) => `<tr>${td(says(BASIS[c.basis]))}${td(`${says(FORM[c.form] ?? words(c.form))} <span translate="no">${e(c.code)}</span>`)}${td((c.form === 'GIFI' && !TOTALS.has(c.code)) || (c.form === 'S1' && ['296', '396'].includes(c.code)) ? data(c.label) : says(c.label))}${num(c.stated)}${num(c.calculated)}${num(c.difference)}${td(says(COMPARE[c.state] ?? words(c.state)))}</tr>`;
  const heads = ['Which return', 'Line', 'What it is', '#On the return', '#Worked out here', '#Differs by', 'State'];
  return `<h2 id="compared">Comparison with the return</h2>${list.length ? (off.length ? table(heads, off.map(row)) : '<p>No line differs.</p>') + more('Lines that agree', same) + more('Lines worked out here that are not entered from the return', none) : '<p>No line of a filed or assessed return is entered.</p>'}`
    + `<p>${register(ctx, '&new=TAX_LINE#form', 'Enter a line of the return')}</p>`;
}

// The CPA area (next version, design section 5) is one page; this gives its parts for one year, and papers_view.js puts them
// together with the reports, the review of the CRA letters, the lock of the year and the working papers.
export function cpaHtml(st, csrf, cid) {
  if (!st.ok) return { status: 409, body: `<p>${e(cpaRefusal(st))}</p>` };
  const id = e(cid);
  if (!(st.years ?? []).length) return { status: 200, body: `<section class="panel"><p>The settings have no fiscal year yet. <a href="/app/c/${id}/settings">Look at the settings</a></p></section>` };
  const end = String(st.period_end);
  const ctx = { id, fy: Number(st.fiscal_year), form: (action, label, ic = 'save', quiet = false) => `<form method="post" action="/app/cpa/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('period_end', end)}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  const nav = `<p class="row" role="group" aria-label="Year">${[...st.years].reverse().map((y) => (y.period_end === end ? `<strong class="pill">Fiscal year to ${e(end)}</strong>` : `<a class="button quiet" translate="no" href="/app/c/${id}/cpa?end=${e(y.period_end)}">${e(y.period_end)}</a>`)).join('')}</p>`;
  return {
    status: 200,
    top: `${nav}<p><strong>Draft for the CPA. Nothing is filed.</strong> <span>Year status</span>: ${says(YEAR[st.year_state] ?? words(st.year_state))}</p>${missingHtml(ctx, st)}${packageHtml(ctx, st)}`,
    figures: `${figuresHtml(st)}${returnsHtml(ctx, st)}${instalmentsHtml(ctx, st)}${schedulesHtml(st)}${comparedHtml(ctx, st)}`,
  };
}

// what the page asks for, from its address: the last day of the fiscal year
const yearOf = (end) => (DATE_RE.test(end ?? '') ? { fiscal_year: Number(end.slice(0, 4)), period_end: end } : {});
export const cpaQuery = (url) => yearOf(url.searchParams.get('end'));

// One form of the page. deps: { call(tool, input) } -> { view, text, ok }
const ACTIONS = { package: 'PACKAGE', archive: 'ARCHIVE' };
export async function cpaPost(action, form, cid, { call }) {
  if (!Object.hasOwn(ACTIONS, action)) return null;
  const year = yearOf(get(form, 'period_end'));
  const view = year.period_end ? `?end=${year.period_end}#package` : '?end=';
  const r = year.period_end ? await call('cpa_package', { company_id: cid, ...year, type: ACTIONS[action] }) : { code: 'E-OUTPUT-YEAR' };
  if (!r.ok) return { view, ok: false, text: `Not done: ${cpaRefusal(r)}.` };
  if (r.running) return { view, ok: true, text: 'It is being written already.' };
  return { view, ok: true, text: action === 'archive' ? 'The archive of the year is ordered.' : 'The CPA package is ordered. Every paper is written again where something changed.' };
}
