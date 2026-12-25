// The list of the invoices on the page Invoices (Owner order of 2026-12-25): every invoice of all years or of one fiscal year,
// received and issued. The CPA accepts each one, rejects it (it does not count) or asks for a replacement; the last two give
// the client a to-do. K3 decides; the page only forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon } from './look.js';
import { SIDE, data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { openLink } from './files_view.js';

const MARK = { ACCEPTED: 'Accepted', REJECTED: 'Rejected, does not count', REPLACE: 'A replacement is requested', NONE: 'Not reviewed yet' };
const CLASS = { ACCEPTED: 'accepted', REJECTED: 'rejected', REPLACE: 'rejected', NONE: 'waiting' };
export const markLabels = () => Object.values(MARK);

const YEAR_RE = /^2[01][0-9]{2}$/;
const LIMIT = 300;  // rows of one page
// what the page asks for: all invoices, or those of the fiscal year in the address
export function marksQuery(url) {
  const y = url.searchParams.get('year') ?? '';
  const n = url.searchParams.get('from') ?? '';
  return { all: !YEAR_RE.test(y), input: YEAR_RE.test(y) ? { fiscal_year: Number(y) } : {}, from: /^[0-9]{1,5}$/.test(n) ? Number(n) : 0 };
}

// r: invoice_documents; q: marksQuery; side: the side whose details stand below
export function marksHtml(r, q, csrf, cid, side) {
  if (!r.ok) return `<p>${e(invoiceRefusal(r))}</p>`;
  const id = e(cid);
  const at = (y, from = 0) => `/app/c/${id}/invoices?side=${side}${y ? `&amp;year=${y}` : ''}${from ? `&amp;from=${from}` : ''}`;
  const pill = (href, label, on) => (on ? `<strong class="pill">${label}</strong>` : `<a class="button quiet" href="${href}">${label}</a>`);
  const nav = `<p class="row" role="group" aria-label="Year">${pill(at(''), 'All years', q.all)}${[...r.years].sort((a, b) => b - a).map((y) => pill(at(y), `Fiscal year ${y}`, r.fiscal_year === y)).join('')}</p>`;
  const head = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('side', side)}${q.all ? '' : hidden('fiscal_year', r.fiscal_year)}`;
  const form = (d, mark, extra, label, ic, quiet) => `<form method="post" action="/app/invoices/mark">${head}${hidden('source_id', d.source_id)}${hidden('mark', mark)}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></form>`;
  const note = (label) => `<input type="text" name="note" aria-label="${label}" placeholder="${label}" maxlength="400" required autocomplete="off">`;
  const row = (d) => {
    const m = d.mark ?? 'NONE';
    return `<tr><td>${e(d.issue ?? '')}</td><td><span>${SIDE[d.side]}</span><br>${data(d.party ?? '')}</td><td translate="no">${e(d.number ?? '')}</td><td class="num">${minor(d.total_minor, d.currency)}${d.currency && d.currency !== 'CAD' ? ` ${e(d.currency)}` : ''}</td>`
      + `<td>${openLink(d.copy_file_id, 'Open')}</td><td><span class="state ${CLASS[m]}">${MARK[m]}</span>${d.note ? `<br>${data(d.note)}` : ''}</td>`
      + `<td class="acts">${m === 'ACCEPTED' ? '' : form(d, 'ACCEPTED', '', 'Accept', 'yes', false)}${m === 'REJECTED' ? '' : `<details><summary>Reject</summary>${form(d, 'REJECTED', note('Reason'), 'Reject the invoice', 'no', true)}</details>`}`
      + `${m === 'REPLACE' ? '' : `<details><summary>Request a replacement</summary>${form(d, 'REPLACE', note('What must be corrected'), 'Request the replacement', 'refresh', true)}</details>`}</td></tr>`;
  };
  const show = r.documents.slice(q.from, q.from + LIMIT);
  const waits = r.documents.filter((d) => !d.mark).length;
  const y = q.all ? '' : r.fiscal_year;
  const more = r.documents.length > LIMIT ? `<p class="row">${q.from ? `<a class="button quiet" href="${at(y, Math.max(q.from - LIMIT, 0))}">Newer invoices</a>` : ''}${q.from + LIMIT < r.documents.length ? `<a class="button quiet" href="${at(y, q.from + LIMIT)}">Older invoices</a>` : ''}</p>` : '';
  return `<h2 id="list">Invoices</h2><p>A rejected invoice does not count in any report. A rejection and a request for a replacement give the client a to-do.</p>${nav}`
    + `<p><span>${e(r.documents.length)} ${r.documents.length === 1 ? 'invoice' : 'invoices'}</span>, <span>${e(waits)} not reviewed yet</span></p>`
    + (show.length ? `<table class="wide"><tr><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>File</th><th>State</th><th>Review</th></tr>${show.map(row).join('')}</table>${more}` : '<p>No invoice.</p>');
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function markPost(form, cid, { call }) {
  const year = get(form, 'fiscal_year');
  const view = `?side=${get(form, 'side') === 'INCOME' ? 'INCOME' : 'EXPENSE'}${YEAR_RE.test(year) ? `&year=${year}` : ''}`;
  const id = get(form, 'source_id');
  const mark = get(form, 'mark');
  const r = UUID_RE.test(id) ? await call('invoice_mark', { company_id: cid, source_id: id, mark, ...(get(form, 'note') ? { note: get(form, 'note') } : {}) }) : { code: 'E-NOT-FOUND' };
  if (!r.ok) return { view, ok: false, text: `Not done: ${invoiceRefusal(r)}.` };
  return { view, ok: true, text: { ACCEPTED: 'The invoice is accepted.', REJECTED: 'The invoice is rejected. The client has a to-do with the reason.', REPLACE: 'The replacement is requested. The client has a to-do.' }[mark] ?? 'Saved.' };
}
