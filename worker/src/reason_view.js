// The reason of a change, and a year whose return is filed (TFAI-NVR-002: R-103). A change names its reason from one short list; the
// file of a year whose return is filed can still be decided on, with such a reason, and the page then lists the lines of the filed
// return that differ from today's figures. Pure functions: K3 checks the reason, compares the lines and refuses a closed year.
import { escapeHtml as e } from './util.js';
import { minor } from './invoice_view.js';
import { FORM } from './check_view.js';
import { yearName } from './years.js';

export const REASONS = { WRONG_ACCOUNT: 'Wrong account', WRONG_AMOUNT: 'Wrong amount', WRONG_DATE: 'Wrong date or year', WRONG_TEXT: 'Wrong name or description', RECORDED_TWICE: 'Recorded twice',
  LATE_DOCUMENT: 'A document arrived later', WRONG_DOCUMENT: 'Wrong or unreadable document', CPA_ENTRY: 'Entry of the CPA', CRA_NOTICE: 'Notice of the CRA', OTHER: 'Another reason' };
export const reasonLabels = () => Object.values(REASONS);
// need: without a reason from the list the browser does not send the form (the return of the year is filed, or the file was read already)
export const reasonSelect = (chosen = '', need = true) => `<div class="field"><label><span>Reason of the change</span><select name="reason_code"${need ? ' required' : ''}><option value="">Choose</option>${Object.entries(REASONS).map(([k, t]) => `<option value="${k}"${k === chosen ? ' selected' : ''}>${t}</option>`).join('')}</select></label></div>`;
// the list with a field for own words: “Another reason” is refused without them, so no form shows the list alone
export const reasonFields = (chosen = '', typed = '', need = true) => `${reasonSelect(chosen, need)}<div class="field"><label><span>Reason in your own words</span><input type="text" name="reason" maxlength="400" autocomplete="off" data-if="reason_code:OTHER" value="${e(typed)}"></label><span class="hint">Needed for “Another reason”</span></div>`;
export const reasonAsk = (...a) => `<div class="fields">${reasonFields(...a)}</div>`;
// what a form gave: the reason of the list, when one was chosen, and the own words
export const reasonOf = (form) => {
  const v = String(form.get('reason_code') ?? '');
  const own = String(form.get('reason') ?? '').replace(/\s+/g, ' ').trim();
  return { ...(Object.hasOwn(REASONS, v) ? { reason_code: v } : {}), ...(own ? { reason: own } : {}) };
};
// “Another reason” without own words
export const reasonRefusal = (r) => (r?.code === 'E-INPUT-TEXT' && r.field === 'reason' && r.min ? 'write the reason in your own words, in at least three letters' : undefined);

// the numbers of the years whose return is filed and that are not closed yet
export const filedYears = (years) => new Set((years ?? []).filter((y) => y.filed && !y.closed).map((y) => Number(y.year)));

const amount = (v) => `<td class="num">${v === null || v === undefined ? '' : minor(v)}</td>`;
// each line leads to the comparison of its year, where its figure opens its records
const lineName = (x, cid, year) => { const t = `<span>${e(FORM[x.form] ?? x.form)}</span> <span translate="no">${e(x.line)}</span>`; const y = Number(x.year ?? year); return cid && y ? `<a href="/app/c/${e(cid)}/cpa?year=${y}#compared">${t}</a>` : t; };
const linesHtml = (lines, cid, year, [was, now] = ['On the filed return', 'Today']) => `<table><tr><th>Line</th><th class="num">${was}</th><th class="num">${now}</th><th class="num">Difference</th></tr>${lines.map((x) => `<tr><td>${lineName(x, cid, year)}</td>${amount(x.stated)}${amount(x.calculated)}${amount(x.difference)}</tr>`).join('')}</table>`;
// the lines of a return before and after a change
export const changedLines = (lines, cid) => linesHtml(lines, cid, null, ['Until now', 'After the change']);
// filed: the answer of a change in a filed year, one entry for each such year
export function filedHtml(filed, cid) {
  return (filed ?? []).map((y) => `<section class="panel"><h2>The return of this year is filed</h2><p><strong>${yearName(y.year_name)}</strong></p>${!y.lines_recorded ? '<p>The lines of the filed return are not recorded yet, so nothing can be compared.</p>'
    : y.lines.length ? `<p>These lines of the filed return differ from the figures of today:</p>${linesHtml(y.lines, cid, y.fiscal_year)}` : '<p>No line of the filed return differs from the figures of today.</p>'}</section>`).join('');
}
// the refusal of a change without a reason names the filed lines as well
export const refusedHtml = (r, cid) => (r?.code === 'E-REASON-MISSING' && r.items?.length ? `<section class="panel"><h2>The return of this year is filed</h2><p>These lines of the filed return differ from the figures of today:</p>${linesHtml(r.items, cid)}</section>` : '');
