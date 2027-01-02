// The list of the invoices on the page Invoices (Owner order of 2026-12-25; review by TFAI-NVR-002, OD-160): every invoice of all years
// or of one fiscal year, received and issued, with the state of its review and its number. The decision is made on the page Review of the
// invoices, where the original stands beside the values.
import { escapeHtml as e } from './util.js';
import { SIDE, data, invoiceRefusal, minor } from './invoice_view.js';
import { CARRIED, REVIEW_CLASS as CLASS, REVIEW_STATE as MARK } from './invoice_review_view.js';
import { driveFile } from './files_view.js';
import { icon, words } from './look.js';

const LIMIT = 300;  // rows of one page
// what the address says, besides the fiscal year: the row the page begins with
export const marksQuery = (url) => { const n = url.searchParams.get('from') ?? ''; return { from: /^[0-9]{1,5}$/.test(n) ? Number(n) : 0 }; };

// r: invoice_documents; q: marksQuery; side: the side whose details stand below
export function marksHtml(r, q, cid, side, client = false) {
  if (!r.ok) return `<p>${e(invoiceRefusal(r))}</p>`;
  const id = e(cid);
  const at = (from = 0) => `/app/c/${id}/invoices?side=${side}${from ? `&amp;from=${from}` : ''}`;
  const row = (d) => `<tr><td>${e(d.issue ?? '')}</td><td><span>${SIDE[d.side]}</span><br>${data(d.party ?? '')}</td><td translate="no">${d.given ? `<strong>${e(d.given)}</strong><br>` : ''}${e(d.number ?? '')}</td><td class="num">${minor(d.total_minor, d.currency)}${d.currency && d.currency !== 'CAD' ? ` ${e(d.currency)}` : ''}</td>`
    + `<td>${driveFile(d.copy_file_id, d.name)}</td><td><span class="state ${CLASS[d.mark] ?? ''}">${MARK[d.mark] ?? e(words(d.mark ?? ''))}</span>${d.note ? `<br>${data(d.note)}` : ''}${CARRIED[d.carried] ? `<br><small>${CARRIED[d.carried]}</small>` : ''}${d.changed ? '<br><small>Another person changed your decision</small>' : ''}</td>`
    + `${client ? '' : `<td>${d.made ? `<a href="/app/c/${id}/sales?kind=invoices&amp;id=${e(d.source_id)}">Open it</a>` : `<a href="/app/c/${id}/review?id=${e(d.source_id)}">Review</a>`}</td>`}</tr>`;  // an invoice made here has its own page (R-254)
  const show = r.documents.slice(q.from, q.from + LIMIT);
  const waits = r.documents.filter((d) => d.mark === 'WAITING').length;
  const more = r.documents.length > LIMIT ? `<p class="row">${q.from ? `<a class="button quiet" href="${at(Math.max(q.from - LIMIT, 0))}">Newer invoices</a>` : ''}${q.from + LIMIT < r.documents.length ? `<a class="button quiet" href="${at(q.from + LIMIT)}">Older invoices</a>` : ''}</p>` : '';
  return `<h2 id="list">Invoices</h2><p>An invoice counts, and gets its number, when the owner or the CPA has accepted it. A rejection and a request for a correction give the client a to-do.</p>`
    + `<p><span>${e(r.documents.length)} ${r.documents.length === 1 ? 'invoice' : 'invoices'}</span>, <span>${e(waits)} not reviewed yet</span></p>${client ? '' : `<p><a class="button${waits ? '' : ' quiet'}" href="/app/c/${id}/review">${icon('yes')}Review the invoices</a></p>`}`
    + (show.length ? `<table class="wide"><tr><th>Date</th><th>Supplier or customer</th><th>Number</th><th class="num">Total</th><th>File</th><th>State</th>${client ? '' : '<th>Review</th>'}</tr>${show.map(row).join('')}</table>${more}` : '<p>No invoice.</p>');
}
