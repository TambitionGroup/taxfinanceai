// The to-dos of a client (Owner order of 2026-12-25). On the page Worklist the client says of each one whether it is done,
// rejects it or postpones it to a day, with a note; on the page Decisions the CPA closes it or sends it back. Only the CPA closes a to-do. K3 decides.
import { escapeHtml as e } from './util.js';
import { icon, unknown, when, words } from './look.js';
import { data, field, get, hidden, text } from './invoice_view.js';
import { openLink } from './files_view.js';

const CODES = { 'E-TODO-CLOSED': 'this to-do is closed already', 'E-NOT-FOUND': 'this to-do does not exist any more', 'E-INPUT-MISSING': 'write a note in a few words', 'E-INPUT-TEXT': 'the text is too long', 'E-AUTH-ROLE': 'only the CPA can do this',
  'E-TODO-DATE': 'choose a day after today, at most one year ahead', 'E-STATE-TRANSITION': 'the client has not answered it yet', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)' };
export const todoRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
const STATE = { OPEN: 'Open', DONE: 'Reported as done', DECLINED: 'Rejected by the client', LATER: 'Postponed', POSTPONED: 'Postponed', CLOSED: 'Closed' };
const MAIL = { QUEUED: 'The reminder e-mail is about to be sent.', SENT: 'Last reminder e-mail', FAILED: 'The last reminder e-mail could not be sent.' };
export const todoLabels = () => [CODES, STATE, MAIL, Object.fromEntries(TITLES)].flatMap((x) => Object.values(x));

// the titles the system writes: our words, then the name of the file or the invoice
const TITLES = [['Correct the file in the Inbox: ', 'Correct the file in the Inbox'], ['Send a corrected invoice: ', 'Send a corrected invoice'], ['Invoice rejected: ', 'Invoice rejected'],
  ['File rejected: ', 'File rejected'], ['Enter the office areas again: fiscal year ', 'Enter the office areas again, fiscal year'],
  ['Statement missing: ', 'Statement missing'], ['Invoice or receipt missing: ', 'Invoice or receipt missing']];
export function titleHtml(t) {
  const own = t.kind === 'MANUAL' ? null : TITLES.find(([k]) => t.title.startsWith(k));
  return own ? `<span>${own[1]}</span>: ${data(t.title.slice(own[0].length))}` : data(t.title);
}
const about = (t) => `${t.detail ? `<p>${data(t.detail)}</p>` : ''}${t.file_id || t.copy_file_id ? `<p>${openLink(t.file_id ?? t.copy_file_id, 'Open the file')}</p>` : ''}`
  + `${t.back_note ? `<p class="notice warn"><span>Sent back by the CPA</span>: ${data(t.back_note)}</p>` : ''}`;
const said = (t) => (t.answered_at ? `<p><strong>${STATE[t.answer] ?? ''}</strong>${t.later_on ? ` <span>until ${e(t.later_on)}</span>` : ''}, <span>${e(when(t.answered_at))}</span>${t.note ? `: ${data(t.note)}` : ''}</p>` : '');
const post = (action, csrf, cid, t, body) => `<form method="post" action="/app/todo/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('todo_id', t.todo_id)}${body}</form>`;
const answer = (csrf, cid, t) => post('answer', csrf, cid, t, `<div class="fields">${text('note', 'Note', { max: 1000, hint: 'Required when you reject it' })}</div>`
  + `<div class="row"><button name="answer" value="DONE" data-free="note">${icon('yes')}Done</button><button class="quiet" name="answer" value="DECLINED">${icon('no')}Reject</button></div>`)
  + `<details><summary>Postpone</summary>${post('answer', csrf, cid, t, `${hidden('answer', 'LATER')}<div class="fields">${field('Postpone to', (id) => `<input type="date" id="${id}" name="later_on" required>`, 'You are reminded again on this day')}${text('note', 'Note', { optional: true, max: 1000 })}</div><p><button class="quiet">${icon('later')}Postpone</button></p>`)}</details>`;

// the section of the Worklist: what the client has to do, and what was closed
// store: the files of the company are uploaded on the website; no mail is written for it, the notice on the phone and the number in the menu tell the user
export function todosHtml(r, csrf, cid, owner, store = '') {
  if (!r?.ok) return '';
  const mail = r.mail ? `<p class="hint">${r.mail.state === 'SENT' ? `<span>${MAIL.SENT}</span>: ${e(when(r.mail.at))}` : MAIL[r.mail.state] ?? ''}</p>` : '';
  const open = r.open.map((t) => `<section class="card todo"><h3>${titleHtml(t)}</h3><p><small>${e(when(t.created_at))}</small></p>${about(t)}${said(t)}${t.state === 'ANSWERED' ? '<p>The CPA reviews the answer.</p>' : ''}${t.kind === 'PAPER' && t.state !== 'ANSWERED' ? `<p><a class="button" href="/app/c/${e(cid)}/inbox#upload">${icon('inbox')}Add the document</a> <small>This request ends by itself as soon as the document is read.</small></p>` : ''}${answer(csrf, cid, t)}</section>`).join('');
  const add = owner ? `<details${r.open.length ? '' : ' open'}><summary>Give the client a to-do</summary>${addForm(csrf, cid)}${r.client && store ? '<p class="hint">The client sees it at the next sign-in, and at once as a notice on every device where notices are switched on. No e-mail is written.</p>' : r.client ? '<p class="hint">The client is reminded by e-mail.</p>' : '<p class="hint">This company has no active client account, so no e-mail is sent.</p>'}</details>` : '';
  const closed = r.closed.length ? `<details><summary>Closed (${r.closed.length})</summary><table><tr><th>To-do</th><th>Answer</th><th>Closed</th></tr>${r.closed.map((t) => `<tr><td>${titleHtml(t)}</td><td>${t.answer ? `<span>${STATE[t.answer] ?? ''}</span>` : ''}${t.note ? `: ${data(t.note)}` : ''}</td><td>${e(when(t.closed_at))}</td></tr>`).join('')}</table></details>` : '';
  return `<h2 id="todos">${owner ? 'To-dos of the client' : 'Your to-dos'}</h2>${open || '<p>No open to-do.</p>'}${mail}${add}${closed}`;
}
export const addForm = (csrf, cid, back = '') => `<form method="post" action="/app/todo/add">${hidden('csrf', csrf)}${hidden('company_id', cid)}${back ? hidden('back', back) : ''}<div class="fields">${text('title', 'What is needed', { max: 300 })}${text('detail', 'Details', { max: 1000, optional: true })}</div><p><button>${icon('send')}Give this to-do</button></p></form>`;

// the section of the Decisions page: the answers of the client that the CPA confirms
export function answeredHtml(r, csrf, cid) {
  const list = (r?.open ?? []).filter((t) => t.state === 'ANSWERED');
  if (!list.length) return '';
  return `<h2>Answers of the client</h2>${list.map((t) => `<section class="card todo"><h3>${titleHtml(t)}</h3>${about(t)}${said(t)}<div class="row">${post('close', csrf, cid, t, `${hidden('decision', 'CLOSE')}<button>${icon('yes')}Confirm and close</button>`)}</div>`
    + `<details><summary>Send it back</summary>${post('close', csrf, cid, t, `${hidden('decision', 'BACK')}<div class="fields">${text('note', 'What is still missing', { max: 1000 })}</div><p><button class="quiet">${icon('back')}Send it back</button></p>`)}</details></section>`).join('')}`;
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function todoPost(action, form, cid, { call }) {
  const input = (keys) => Object.fromEntries(keys.map((k) => [k, get(form, k)]).filter(([, v]) => v));
  const page = get(form, 'back');
  const [tool, keys, view, say] = {
    answer: ['todo_answer', ['todo_id', 'answer', 'note', 'later_on'], 'exceptions', (r) => (r.state === 'POSTPONED' ? 'The to-do is postponed. You are reminded on that day.' : 'Your answer is recorded. The CPA reviews it.')],
    add: ['todo_add', ['title', 'detail'], /^(invoices|ledger|payroll|cpa)$/.test(page) ? page : 'exceptions', () => 'The client has the to-do.'],
    close: ['todo_close', ['todo_id', 'decision', 'note'], 'decisions', () => (get(form, 'decision') === 'BACK' ? 'The to-do is open again; the client sees your note.' : 'The to-do is closed.')],
  }[action] ?? [];
  if (!tool) return null;
  const x = input(keys);
  const r = await call(tool, { company_id: cid, ...x, ...(x.todo_id ? { todo_id: Number(x.todo_id) } : {}) });
  return r.ok ? { view, ok: true, text: say(r) } : { view, ok: false, text: `Not done: ${todoRefusal(r)}.` };
}
