// The letters of the CPA to a company (R-142): one press opens the CPA's own Gmail with recipient, subject and text; beside it stand "Copy" and a link for
// another mail program. The CPA reads the letter there and mails it. This program mails nothing and reads no mailbox. A letter that is too long for an
// address opens the mail with recipient and subject only; its text is copied and pasted. K3 gives the letters; the page only sets them as text.
import { escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, minor } from './invoice_view.js';

const LONGEST = { gmail: 7600, mail: 1900 };  // characters of the whole address: above that, browsers and mail programs cut it off or refuse it
const cell = (c, v) => (v === null || v === undefined ? '' : c.type === 'MONEY' ? `$${minor(v)}` : String(v));
// the text as it stands in the letter; a table becomes one line for each row
export function letterText(l) {
  return l.sheets.map((s) => (s.text ? s.rows.map((r) => r[0] ?? '').join('\n')
    : s.rows.map((r) => s.columns.map((c, i) => [c.title, cell(c, r[i])]).filter(([, v]) => v !== '').map(([t, v]) => `${t}: ${v}`).join(', ')).join('\n'))).join('\n\n').replace(/\n{3,}/g, '\n\n').trim();
}
const query = (o) => Object.entries(o).filter(([, v]) => v).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
// { href, whole }: whole says whether the text of the letter fits in
export function mailLinks(to, subject, body) {
  const g = (b) => `https://mail.google.com/mail/?${query({ view: 'cm', fs: '1', to, su: subject, body: b })}`;
  const m = (b) => `mailto:${encodeURIComponent(to ?? '').replaceAll('%40', '@')}?${query({ subject, body: b?.replaceAll('\n', '\r\n') })}`;
  const fit = (make, max) => (make(body).length <= max ? { href: make(body), whole: true } : { href: make(''), whole: false });
  return { gmail: fit(g, LONGEST.gmail), mail: fit(m, LONGEST.mail) };
}

export function lettersToHtml(r) {
  if (!r) return '';
  const head = '<h2 id="mail">Letters to the client</h2>';
  if (!r.ok) return `<section class="panel">${head}<p>Not available: ${e(unknown(r.code))}.</p></section>`;
  const one = (l) => {
    const subject = `${l.title}, ${r.company}, year ended ${r.period_end}`;
    const body = letterText(l);
    const to = mailLinks(r.gmail, subject, body);
    const id = `mail-${l.output_id}`;
    const open = (x, label, cls) => `<a class="button${cls}" href="${e(x.href)}" target="_blank" rel="noopener noreferrer">${icon('send')}${label}</a>`;
    return `<details class="card"><summary><b>${e(l.title)}</b> <small>Version ${e(l.version)}, ${e(when(l.written_at))}</small></summary>`
      + `<dl><dt>Recipient</dt><dd>${r.gmail ? data(r.gmail) : '<span>No address is on file; enter it in the mail</span>'}</dd><dt>Subject</dt><dd>${data(subject)}</dd></dl><div class="letter" id="${id}" translate="no">${e(body)}</div>`
      + `<div class="row">${open(to.gmail, 'Open in Gmail', '')}<button type="button" class="quiet" data-copy="${id}" hidden>${icon('copy')}<span>Copy</span></button>${open(to.mail, 'Open in another mail program', ' quiet')}</div>`
      + `${to.gmail.whole ? '' : '<p class="hint">This letter is too long to be filled in. Press "Copy" first, open the mail and paste the text there.</p>'}`
      + `${to.gmail.whole && !to.mail.whole ? '<p class="hint">For another mail program press "Copy" first and paste the text there.</p>' : ''}</details>`;
  };
  return `<section class="panel">${head}<p>Your own mailbox opens with the letter filled in; you read it and mail it yourself. Nothing is mailed from here.</p>`
    + `${r.letters.length ? r.letters.map(one).join('') : '<p>No letter is written for this year yet. Make the letters in the list of papers above.</p>'}</section>${r.letters.length ? '<script type="module" src="/app/assets/home.js"></script>' : ''}`;
}
