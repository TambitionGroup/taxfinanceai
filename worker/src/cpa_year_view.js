// The CPA area, the review of the year and its return (TFAI-NVR-002: R-096, R-101, R-138, R-179; next version, step 5): what is open
// before the year can be marked as reviewed, the comparison with the return as it was filed, the steps after a notice of the CRA,
// and the findings on a filed year, which never change its figures. K3 compares and decides; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { data, get, hidden, minor, text } from './invoice_view.js';
import { FORM } from './check_view.js';
import { pointHtml, setRefusal } from './cpa_papers_view.js';
import { itemHtml } from './rec_view.js';
import { STATE, pointRow } from './cpa_view.js';
import { yearOf } from './years.js';

export const YEAR_STAGE = { OPEN: 'Open', REVIEWED: 'Reviewed', FILED: 'The return is filed', CLOSED: 'Closed' };
const ACT = { REVIEWED: 'Reviewed', WITHDRAWN: 'Review withdrawn' };
const REASON = { ADJUSTMENT_MISSING: 'An adjusting entry of the CPA is missing here', OTHER_ANSWER: 'The CPA gave another answer or claimed another amount', ERROR_FILED: 'An error in the filed return', ERROR_SYSTEM: 'An error in this system' };
const FIELD = { lines: 'mark at least one line that differs', output_id: 'choose the paper that shows the reason', reason: 'choose the reason', note: 'write the reason in a few words' };
const CODES = { 'E-STATE-TRANSITION': 'one of these lines does not differ any more, or has no reason to take back; look at the comparison again' };
export const yearLabels = () => [YEAR_STAGE, ACT, REASON, FIELD, CODES].flatMap((x) => Object.values(x));
const yearRefusal = (r) => CODES[r?.code] ?? (['E-INPUT', 'E-INPUT-TEXT', 'E-NOT-FOUND'].includes(r?.code) ? FIELD[r.field] : undefined) ?? setRefusal(r);

const off = (no) => (no ? ' disabled' : '');
const formOf = (ctx, action, inner) => `<form method="post" action="/app/cpa/${action}">${ctx.head}${inner}</form>`;
const by = (x) => `${x.by ? `${data(x.by)} ` : ''}${e(when(x.at))}`;

// r: year_review
export function reviewHtml(ctx, r) {
  const v = r.review;
  const missing = r.missing ?? [];
  const old = r.old_rates ?? [];
  const reviewed = v && !v.out_of_date;
  const total = (r.missing_counts ?? []).reduce((n, x) => n + Number(x.count ?? 1), 0) || missing.length;
  const points = missing.length ? `<p class="notice warn">Before the year can be marked as reviewed, these points have to be done:</p><ul class="open">${missing.slice(0, 20).map((x) => pointHtml(ctx, x)).join('')}</ul>${missing.length > 20 ? `<details><summary>All points (${e(total)})</summary><ul class="open">${missing.slice(20).map((x) => pointHtml(ctx, x)).join('')}</ul></details>` : ''}` : reviewed || ctx.closed ? '' : '<p class="notice ok">Nothing is open. The year can be marked as reviewed.</p>';
  const rates = !old.length ? '' : `<details${reviewed ? '' : ' open'}><summary>Amounts at an old exchange rate (${old.length})</summary><p>The rate is more than seven days older than the amount. The year can be reviewed with it; an own rate is entered on the page Exchange rates.</p><table><tr><th>Date</th><th>What it is</th><th class="num">Amount</th><th class="num">In CAD</th><th>Rate of</th></tr>`
    + `${old.map((x) => `<tr><td>${e(x.day)}</td><td>${x.line_id ? `<a href="${ctx.at}/bookkeeping?line=${e(x.line_id)}">${data(x.text || x.day)}</a>` : data(x.text ?? '')}</td><td class="num">${minor(x.amount_minor, x.currency)} ${e(x.currency)}</td><td class="num">${minor(x.value_minor)}</td><td>${e(x.rate_date)}</td></tr>`).join('')}</table><p><a class="button quiet" href="${ctx.at}/rates">${icon('link')}Exchange rates</a></p></details>`;
  const press = reviewed ? `<details><summary>Withdraw the review</summary>${formOf(ctx, 'review', `${hidden('act', 'WITHDRAWN')}<div class="fields">${text('note', 'Reason', { hint: 'The reason is kept with the year' })}</div><p><button class="quiet"${off(ctx.closed)}>${icon('back')}Withdraw the review</button></p>`)}</details>`
    : formOf(ctx, 'review', `${hidden('act', 'REVIEWED')}<div class="fields">${text('note', 'Note', { optional: true })}</div><p><button${off(ctx.closed)}>${icon('yes')}Reviewed</button></p>`);
  const history = r.history ?? [];
  return `<section class="panel"><h2 id="review">Review of the year</h2><p>The CPA marks the year as reviewed when nothing is open. From then on the list of papers stays as it is; a change in the records of the year sets the review out of date.</p>`
    + `${v ? `<p class="notice ${v.out_of_date ? 'warn' : 'ok'}">${v.out_of_date ? 'The records of the year changed after the review. Look at the year again and press Reviewed again.' : 'This year is reviewed.'}</p><p>${by(v)}${v.note ? `<br>${data(v.note)}` : ''}</p>` : ''}${points}${rates}${press}`
    + `${history.length > 1 || (history.length && !v) ? `<details><summary>History of the review (${history.length})</summary><ul>${history.map((h) => `<li><span>${ACT[h.act] ?? ''}</span> ${by(h)}${h.note ? `: ${data(h.note)}` : ''}</li>`).join('')}</ul></details>` : ''}</section>`;
}

const TOTALS = new Set(['1599', '2008', '2009', '2178', '2179', '2589', '2599', '3139', '3450', '3499', '3600', '3620', '3640', '3660', '3680', '3849', '8089', '8299', '8518', '8519', '9367', '9368', '9369', '9970', '9999']);  // the GIFI lines with a label of ours; the others have the name of the account
const label = (x) => (!x.label || /^Line [0-9A-Z]/.test(x.label) || (x.form === 'GIFI' && !TOTALS.has(x.code)) || (x.form === 'S1' && ['296', '396'].includes(x.code)) ? data(x.label ?? '') : `<span>${e(x.label)}</span>`);
const nameOf = (x) => `<span>${FORM[x.form] ?? e(x.form)}</span> <span translate="no">${e(x.code)}</span>`;
const enter = (ctx, says) => `<a class="button quiet" href="${ctx.at}/registers?new=TAX_LINE#form">${icon('link')}${says}</a>`;

// c: tax_compare
export function comparedHtml(ctx, c) {
  const { counts = {}, lines = [], ready } = c.compared ?? {};
  const of = (...s) => lines.filter((x) => s.includes(x.state));
  const differ = of('DIFFERENT');
  const papers = c.papers ?? [];
  const tb = c.trial_balance;
  const pick = differ.length && papers.length && !ctx.client;
  const why = (x) => (x.reason ? `<span>${REASON[x.reason] ?? ''}</span>${x.paper ? `<br><small><span>Paper</span>: ${data(x.paper.name)}</small>` : ''}<br><small>${by(x)}</small>` : '<span class="state waiting">Different, without a reason</span>');
  // R-241: a line that an open question can still change says so
  const line = (x) => `${nameOf(x)}${x.open ? '<br><span class="state waiting">Open question</span>' : ''}`;
  const row = (x) => `<tr>${pick ? `<td><input type="checkbox" name="line" value="${e(`${x.form} ${x.code}`)}" aria-label="Mark ${e(`${x.form} ${x.code}`)}"${off(ctx.closed)}></td>` : ''}<td>${line(x)}</td><td>${label(x)}</td><td class="num">${minor(x.stated_minor)}</td><td class="num">${minor(x.calculated_minor)}</td><td class="num">${minor(x.difference_minor)}</td><td>${why(x)}</td></tr>`;
  const plain = (list) => `<table class="wide"><tr><th>Line</th><th>What it is</th><th class="num">On the return</th><th class="num">Worked out here</th></tr>${list.map((x) => `<tr><td>${line(x)}</td><td>${label(x)}</td><td class="num">${minor(x.stated_minor)}</td><td class="num">${minor(x.calculated_minor)}</td></tr>`).join('')}</table>`;
  const more = (says, list) => (list.length ? `<details><summary>${says} (${list.length})</summary>${plain(list)}</details>` : '');
  const table = `<table class="wide"><tr>${pick ? '<th></th>' : ''}<th>Line</th><th>What it is</th><th class="num">On the return</th><th class="num">Worked out here</th><th class="num">Differs by</th><th>Reason</th></tr>${differ.map(row).join('')}</table>`;
  const acts = `<div class="fields"><label>Reason <select name="reason"${off(ctx.closed)}><option value="">Choose the reason</option>${Object.entries(REASON).map(([k, t]) => `<option value="${k}">${t}</option>`).join('')}</select></label><label>Paper that shows it <select name="output_id"${off(ctx.closed)}><option value="">Choose the paper</option>${papers.map((p) => `<option value="${e(p.output_id)}" translate="no">${e(p.name)}</option>`).join('')}</select></label></div>`
    + `<p class="row"><button name="do" value="explain"${off(ctx.closed)}>${icon('yes')}Record the reason</button>${differ.some((x) => x.reason) ? `<button name="do" value="withdraw" class="quiet"${off(ctx.closed)}>${icon('back')}Take the reason back</button>` : ''}</p>`;
  const state = !counts.filed ? '<p>No line of the filed return is entered yet. Enter its lines, then every line is compared with the figures worked out here.</p>'
    : `<p class="notice ${ready ? 'ok' : 'warn'}">${ready ? 'Every line of the filed return agrees, or its difference has a reason.' : 'Not every line of the filed return is settled.'}</p><p><span>Equal: ${e(counts.equal)}, rounding: ${e(counts.rounding)}, different with a reason: ${e(counts.explained)}, different without a reason: ${e(counts.unexplained)}, not worked out here: ${e(counts.not_calculated)}.</span></p>`
      + `${counts.system ? '<p class="notice warn">A line is marked as an error in this system. It stays open until the error is corrected.</p>' : ''}`;
  const open = (c.tax?.questions ?? []).filter((q) => q.open);
  const asked = !open.length ? '' : `<p class="notice warn">${STATE[c.tax.state] ?? e(words(c.tax.state))}</p><table><tr><th>Question</th><th>Details</th><th></th></tr>${open.map((q) => pointRow(ctx, q)).join('')}</table>`;
  const waits = !(c.waits ?? []).length ? '' : `<p class="notice warn">The comparison waits for the second reading of these documents:</p><ul>${c.waits.map((w) => `<li><span>${e(words(w.kind))}</span>: <a href="${ctx.at}/confirm/${e(w.record_id)}" translate="no">${e(w.name)}</a></li>`).join('')}</ul>`;
  return `<section class="panel"><h2 id="compared">Compare with the filed return</h2>${waits}${asked}${tb ? `<p><span>Trial balance used</span>: ${data(tb.name ?? '')} <span class="day">${e(tb.day)}</span></p>` : ''}${state}${counts.filed && !differ.length ? '<p>No line differs.</p>' : ''}${differ.length ? (pick ? formOf(ctx, 'reason', `${table}${acts}`) : `${table}${ctx.client ? '' : '<p>A reason names the paper that shows it. Make the papers of the year first.</p>'}`) : ''}`
    + `${of('NOT_CALCULATED').length ? `<h3>Lines not worked out here</h3>${plain(of('NOT_CALCULATED'))}` : ''}${more('Lines that agree', of('EQUAL', 'ROUNDING'))}${more('Lines worked out here that are not entered from the return', of('NOT_FILED'))}<p>${enter(ctx, 'Enter a line of the return')}</p></section>`;
}

// n: the lines of the notice of assessment beside the filed ones (13.6)
export function noticeHtml(ctx, n) {
  const lines = n?.lines ?? [];
  if (!n?.stated) return `<section class="panel"><h2 id="notice">Adjust after a CRA notice</h2><p>No line of a notice of the CRA is entered for this year. When a notice differs from the filed return, enter its lines first.</p><p>${enter(ctx, 'Enter a line of the notice')}</p></section>`;
  return `<section class="panel"><h2 id="notice">Adjust after a CRA notice</h2>${!lines.length ? '<p class="notice ok">Every line entered from the notice agrees with the filed return.</p>'
    : `<p class="notice warn">The notice of the CRA differs from the filed return in these lines:</p><table class="wide"><tr><th>Line</th><th class="num">On the filed return</th><th class="num">On the notice</th><th class="num">Difference</th></tr>${lines.map((x) => `<tr><td>${nameOf(x)}</td><td class="num">${minor(x.filed_minor)}</td><td class="num">${minor(x.assessed_minor)}</td><td class="num">${minor(x.difference_minor)}</td></tr>`).join('')}</table>`
      + `<h3>What to do</h3><ol><li><strong>Accept</strong> <span>The notice is right. Enter on the page Registers what it changes for later years, for example a loss or a balance.</span> <a href="${ctx.at}/registers"><span>Registers</span></a></li>`
      + '<li><strong>Object</strong> <span>The notice is wrong. The CPA files a notice of objection with the CRA; the last day for it stands in the notice.</span></li>'
      + '<li><strong>Adjust</strong> <span>The books of the year were wrong. Enter an adjusting entry that names the notice as its reference.</span> <a href="#new-entry"><span>Enter an adjusting entry</span></a></li></ol><p>The system changes no figure by itself.</p>'}<p>${enter(ctx, 'Enter a line of the notice')}</p></section>`;
}

// f: what the last reconciliation found in a year whose return is filed (12.6)
export function findingsHtml(ctx, f) {
  if (!f) return '';
  const items = f.items ?? [];
  const c = { ...ctx, currency: 'CAD' };
  return `<section class="panel"><h2 id="findings">Findings on the filed year</h2><p>What the documents show and the filed return does not hold. The filed figures stay as they are; the CPA decides whether an amended return is needed.</p><p><span>Reconciled ${e(when(f.run_at))}.</span>${f.current ? '' : ' <span>Something changed after that.</span>'} <a href="${ctx.at}/ledger#reconcile"><span>Ledger and comparison</span></a></p>`
    + `${items.length ? `<table class="wide"><tr><th>About</th><th>In the documents</th><th>In the ledger</th><th class="num">Difference</th><th>Reason</th></tr>${items.slice(0, 100).map((x) => itemHtml(c, x, false)).join('')}</table>${items.length > 100 ? `<p>Lines 1 to 100 of ${items.length}</p>` : ''}` : '<p>Nothing was found.</p>'}</section>`;
}

// deps: { call(tool, input) } -> { view, text, ok, refusal? }; null: not a form of this part
export async function yearPost(action, form, cid, { call }) {
  if (action !== 'review' && action !== 'reason') return null;
  const y = yearOf(form);
  const view = action === 'review' ? '#review' : '#compared';
  const no = (r) => ({ view, ok: false, text: `Not done: ${yearRefusal(r)}.`, refusal: r });
  if (!y.period_end) return no({ code: 'E-OUTPUT-YEAR' });
  if (action === 'review') {
    const [act, note] = ['act', 'note'].map((k) => get(form, k));
    const r = await call('year_review_set', { company_id: cid, ...y, act, ...(note ? { note } : {}) });
    return r.ok ? { view, ok: true, text: act === 'WITHDRAWN' ? 'The review is withdrawn.' : 'The year is marked as reviewed.' } : no(r);
  }
  const lines = [...new Set(form.getAll('line').map(String).filter((x) => /^[A-Z0-9]{1,8} [A-Z0-9]{1,8}$/.test(x)))].slice(0, 200);
  const back = get(form, 'do') === 'withdraw';
  const [reason, paper] = ['reason', 'output_id'].map((k) => get(form, k));
  if (!lines.length) return no({ code: 'E-INPUT', field: 'lines' });
  if (!back && !Object.hasOwn(REASON, reason)) return no({ code: 'E-INPUT', field: 'reason' });
  if (!back && !UUID_RE.test(paper)) return no({ code: 'E-INPUT', field: 'output_id' });
  const r = await call('tax_difference_explain', { company_id: cid, ...y, lines, reason: back ? '' : reason, ...(back ? {} : { output_id: paper }) });
  return r.ok ? { view, ok: true, text: back ? 'The reason is taken back.' : 'The reason is recorded with its paper.' } : no(r);
}
