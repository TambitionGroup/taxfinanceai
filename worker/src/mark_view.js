// The list of the invoices on the page Invoices (Owner order of 2026-12-25): every invoice of all years or of one fiscal year,
// received and issued. The CPA accepts each one, rejects it (it does not count) or asks for a correction; the last two give
// the client a to-do. An invoice whose file was accepted in the Inbox is accepted already. K3 decides; the page only forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { SIDE, data, get, hidden, invoiceRefusal, minor } from './invoice_view.js';
import { choiceHtml, driveFile, noteOf } from './files_view.js';
import { yearFields } from './years.js';

const MARK = { ACCEPTED: 'Accepted', REJECTED: 'Rejected, does not count', REPLACE: 'Correction requested', NONE: 'Not reviewed yet' };
const CLASS = { ACCEPTED: 'accepted', REJECTED: 'rejected', REPLACE: 'rejected', NONE: 'waiting' };
export const markLabels = () => Object.values(MARK);

const LIMIT = 300;  // rows of one page
// what the address says, besides the fiscal year: the row the page begins with
export const marksQuery = (url) => { const n = url.searchParams.get('from') ?? ''; return { from: /^[0-9]{1,5}$/.test(n) ? Number(n) : 0 }; };

// r: invoice_documents; q: marksQuery with y, the fiscal year chosen, and all, when every year is shown; side: the side whose details stand below
export function marksHtml(r, q, csrf, cid, side) {
  if (!r.ok) return `<p>${e(invoiceRefusal(r))}</p>`;
  const id = e(cid);
  const at = (from = 0) => `/app/c/${id}/invoices?side=${side}${from ? `&amp;from=${from}` : ''}`;
  const head = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('side', side)}${q.all ? '' : yearFields(q.y)}`;
  const row = (d) => {
    const m = d.mark ?? 'NONE';
    const choice = choiceHtml('/app/invoices/mark', `${head}${hidden('source_id', d.source_id)}`, 'mark', ['ACCEPTED', 'REPLACE', 'REJECTED'], 'note', d.mark ? [d.mark] : []);
    return `<tr><td>${e(d.issue ?? '')}</td><td><span>${SIDE[d.side]}</span><br>${data(d.party ?? '')}</td><td translate="no">${e(d.number ?? '')}</td><td class="num">${minor(d.total_minor, d.currency)}${d.currency && d.currency !== 'CAD' ? ` ${e(d.currency)}` : ''}</td>`
      + `<td>${driveFile(d.copy_file_id, d.name)}</td><td><span class="state ${CLASS[m]}">${MARK[m]}</span>${d.note ? `<br>${data(d.note)}` : ''}</td>`
      + `<td class="acts">${d.mark ? `<details><summary>Change the decision</summary>${choice}</details>` : choice}</td></tr>`;
  };
  const show = r.documents.slice(q.from, q.from + LIMIT);
  const waits = r.documents.filter((d) => !d.mark).length;
  const more = r.documents.length > LIMIT ? `<p class="row">${q.from ? `<a class="button quiet" href="${at(Math.max(q.from - LIMIT, 0))}">Newer invoices</a>` : ''}${q.from + LIMIT < r.documents.length ? `<a class="button quiet" href="${at(q.from + LIMIT)}">Older invoices</a>` : ''}</p>` : '';
  return `<h2 id="list">Invoices</h2><p>A rejected invoice does not count in any report. A rejection and a request for a correction give the client a to-do.</p>`
    + `<p><span>${e(r.documents.length)} ${r.documents.length === 1 ? 'invoice' : 'invoices'}</span>, <span>${e(waits)} not reviewed yet</span></p>`
    + (show.length ? `<table class="wide"><tr><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>File</th><th>State</th><th>Review</th></tr>${show.map(row).join('')}</table>${more}` : '<p>No invoice.</p>');
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function markPost(form, cid, { call }) {
  const view = `?side=${get(form, 'side') === 'INCOME' ? 'INCOME' : 'EXPENSE'}`;
  const id = get(form, 'source_id');
  const mark = get(form, 'mark');
  const r = UUID_RE.test(id) ? await call('invoice_mark', { company_id: cid, source_id: id, mark, ...(noteOf(form, 'note') ? { note: noteOf(form, 'note') } : {}) }) : { code: 'E-NOT-FOUND' };
  if (!r.ok) return { view, ok: false, text: `Not done: ${invoiceRefusal(r)}.` };
  return { view, ok: true, text: { ACCEPTED: 'The invoice is accepted.', REJECTED: 'The invoice is rejected. The client has a to-do with your note.', REPLACE: 'The correction is requested. The client has a to-do with your note.' }[mark] ?? 'Saved.' };
}
