// The parts that the pages of quotes and invoices (sale_view.js) and of payments and statements (settle_view.js) share: the state of a PDF, the text of a
// mail for the person's own mailbox, a day, the sums. Pure functions; nothing is mailed from here (R-255, R-258, R-260).
import { escapeHtml as e, fileUrl } from './util.js';
import { icon, poll, words } from './look.js';
import { data } from './invoice_view.js';
import { mailLinks } from './letter_view.js';
import { BLOCKED } from './cpa_view.js';

export const OFFLINE = '<p class="notice warn" data-offline role="alert" hidden>There is no connection at present. What you typed stays here; press the button again when the connection is back.</p>';
export const dateField = (t, name, label, o = {}) => t.wrap(name, label, `<input type="date" ${t.attrs(name, o)} min="2000-01-01" max="2200-12-31"${o.fixed ? ' readonly' : ''} value="${e(t.was(name))}">`, o);
// rows: [label, value, class, the label is data]
export const sumsHtml = (rows) => rows.map(([label, value, cls, own]) => `<dt${cls ? ` class="${cls}"` : ''}${own ? ' translate="no"' : ''}>${e(label)}</dt><dd${cls ? ` class="${cls}"` : ''} translate="no">${e(value)}</dd>`).join('');
export const press = (label, ic, more = '') => `<button class="quiet"${more}>${icon(ic)}${label}</button>`;

// r: { output, desk } of the database; at: the page that looks again while the PDF is made; again: the form that asks for it once more
// none: what stands there when no PDF was asked for; follow, wait: the two sentences while it is not there yet
export function pdfHtml(r, at, { again, none = '', follow, wait }) {
  const o = r.output;
  const f = o?.state === 'WRITTEN' ? o.files?.find((y) => y.format === 'PDF') : null;
  if (f && fileUrl(f.file_id)) return `<a class="button" href="${e(fileUrl(f.file_id))}" target="_blank" rel="noopener noreferrer">${icon('file')}Open the PDF</a>`;
  if (!o && none) return none;
  if (r.desk) return `<p class="notice warn"><span>${BLOCKED[r.desk] ?? e(words(r.desk))}</span> <span>${follow}</span></p>`;
  if (!o || o.state === 'FAILED') return `<div class="notice warn"><p>The PDF could not be made.</p>${again}</div>`;
  return `<p class="notice">${wait}</p>${poll(at)}`;
}

// the text of a mail for the person's own mailbox; nothing is mailed from here
export function mailHtml(m, id, title, open = false) {
  if (!m) return '';
  const to = mailLinks(m.to, m.subject, m.body);
  const go = (x, label, cls) => `<a class="button${cls}" href="${e(x.href)}" target="_blank" rel="noopener noreferrer">${icon('send')}${label}</a>`;
  return `<details class="part"${open ? ' open' : ''}><summary><h3>${title}</h3></summary><p>Your own mailbox opens with this text. Add the PDF, read the mail and send it yourself; nothing is sent from here.</p><dl><dt>Recipient</dt><dd>${m.to ? data(m.to) : '<span>The customer has no e-mail address; enter it in the mail</span>'}</dd><dt>Subject</dt><dd>${data(m.subject)}</dd></dl><div class="letter" id="${id}" translate="no">${e(m.body)}</div>`
    + `<div class="row">${go(to.gmail, 'Open in Gmail', '')}<button type="button" class="quiet" data-copy="${id}" hidden>${icon('copy')}<span>Copy</span></button>${go(to.mail, 'Open in another mail program', ' quiet')}</div>${to.mail.whole ? '' : '<p class="hint">For another mail program press "Copy" first and paste the text there.</p>'}</details>`;
}
export const noMail = `<p class="row"><button class="quiet" disabled>${icon('send')}Write the mail</button><span class="hint">The owner or the CPA of the company writes the mail.</span></p>`;
