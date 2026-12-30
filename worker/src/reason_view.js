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
export const reasonSelect = (chosen = '') => `<select name="reason_code" aria-label="Reason of the change"><option value="">Reason of the change</option>${Object.entries(REASONS).map(([k, t]) => `<option value="${k}"${k === chosen ? ' selected' : ''}>${t}</option>`).join('')}</select>`;
// the list with a field for own words: “Another reason” is refused without them, so no form shows the list alone
export const reasonAsk = (chosen = '', typed = '') => `${reasonSelect(chosen)} <input type="text" name="reason" aria-label="Reason in your own words" placeholder="In your own words, needed for “Another reason”" maxlength="400" size="44" autocomplete="off" value="${e(typed)}">`;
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
const linesHtml = (lines, [was, now] = ['On the filed return', 'Today']) => `<table><tr><th>Line</th><th class="num">${was}</th><th class="num">${now}</th><th class="num">Difference</th></tr>${lines.map((x) => `<tr><td><span>${e(FORM[x.form] ?? x.form)}</span> <span translate="no">${e(x.line)}</span></td>${amount(x.stated)}${amount(x.calculated)}${amount(x.difference)}</tr>`).join('')}</table>`;
// the lines of a return before and after a change
export const changedLines = (lines) => linesHtml(lines, ['Until now', 'After the change']);
// filed: the answer of a change in a filed year, one entry for each such year
export function filedHtml(filed) {
  return (filed ?? []).map((y) => `<section class="panel"><h2>The return of this year is filed</h2><p><strong>${yearName(y.year_name)}</strong></p>${!y.lines_recorded ? '<p>The lines of the filed return are not recorded yet, so nothing can be compared.</p>'
    : y.lines.length ? `<p>These lines of the filed return differ from the figures of today:</p>${linesHtml(y.lines)}` : '<p>No line of the filed return differs from the figures of today.</p>'}</section>`).join('');
}
// the refusal of a change without a reason names the filed lines as well
export const refusedHtml = (r) => (r?.code === 'E-REASON-MISSING' && r.items?.length ? `<section class="panel"><h2>The return of this year is filed</h2><p>These lines of the filed return differ from the figures of today:</p>${linesHtml(r.items)}</section>` : '');
