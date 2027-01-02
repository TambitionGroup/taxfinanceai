// The page Messages of one company (OD-172; R-140 to R-142, R-151): what the CPA and the user write to each other, in the order of time. A
// question of the user stands open until its answer. An answer drafted by the AI is seen by the CPA alone; the user sees "in progress" until the CPA
// has read it, changed it if needed and released it. Nothing is mailed. K3 decides; the page only forwards.
import { escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, field, get, hidden } from './invoice_view.js';

const CODES = { 'E-MESSAGE-NOBODY': 'nobody else has access to this company yet', 'E-MESSAGE-ANSWERED': 'this question is answered already', 'E-NOT-FOUND': 'this question is not there any more',
  'E-INPUT-TEXT': 'write between 1 and 4,000 characters', 'E-INPUT-PRIVATE': 'a social insurance number does not belong here' };
const SIDE = { CPA: 'CPA', USER: 'Company' };
export const messageLabels = () => [CODES, SIDE].flatMap((x) => Object.values(x));
export const messageRefusal = (r) => CODES[r?.code] ?? unknown(r?.code);
const MAX = 4000;
const box = (name, label, hint, value = '') => field(label, (id) => `<textarea id="${id}" name="${name}" rows="4" maxlength="${MAX}" required>${e(value)}</textarea>`, hint);

// r: message_list; ctx: { csrf, cid }
export function messagesHtml(r, { csrf, cid }) {
  if (!r?.ok) return { status: 409, body: `<p>${e(messageRefusal(r))}</p>` };
  const cpa = r.side === 'CPA';
  const form = (action, body, buttons) => `<form method="post" action="/app/messages/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p class="row">${buttons}</p></form>`;
  const text = new Map(r.messages.map((m) => [m.message_id, m.body]));
  const cut = (t) => (t.length > 90 ? `${t.slice(0, 90)}…` : t);
  const answer = (m) => (cpa ? `<details${m.draft ? ' open' : ''}><summary>${m.draft ? 'Read the drafted answer and release it' : 'Answer'}</summary>${m.draft ? '<p class="hint">The AI drafted this answer. Only you see it before you release it.</p>' : ''}`
    + `${form('approve', hidden('message_id', m.message_id) + box('body', 'Answer', '', m.draft ?? ''), `<button>${icon('yes')}Release the answer</button>`)}</details>` : '<p class="hint">The answer is in progress.</p>');
  const one = (m) => `<li class="msg${m.you ? ' own' : ''}${m.new ? ' new' : ''}"${m.kind === 'QUESTION' && !m.answered ? ' id="open"' : ''}><p class="who"><strong>${data(m.from)}</strong> <small>${SIDE[m.side]}</small> <time>${e(when(m.at))}</time>`
    + `${m.kind === 'QUESTION' ? (m.answered ? ' <span class="state accepted">Answered</span>' : ' <span class="state waiting">Question</span>') : m.kind === 'ANSWER' ? ' <span class="state accepted">Answer</span>' : ''}${m.new ? ' <span class="state waiting">New</span>' : ''}</p>`
    + `${m.answer_to && text.has(m.answer_to) ? `<blockquote translate="no">${e(cut(text.get(m.answer_to)))}</blockquote>` : ''}<p class="text" translate="no">${e(m.body)}</p>${m.kind === 'QUESTION' && !m.answered ? answer(m) : ''}</li>`;
  const write = r.others ? `<section class="panel" id="write"><h2>Write a message</h2>${form('add', box('body', 'Message', 'The other people with access to this company can read it here. No e-mail is sent.')
    + (cpa ? '' : '<p><label><input type="checkbox" name="question" value="true"> <span>This is a question to the CPA</span></label></p>'), `<button>${icon('send')}Save the message</button>`)}</section>`
    : '<section class="panel"><p>Nobody else has access to this company, so there is nobody to write to.</p></section>';
  return { status: 200, body: `${r.open_questions ? `<p class="notice warn">${cpa ? `<span>Questions without an answer:</span> ${e(r.open_questions)}` : `<span>Your questions in progress:</span> ${e(r.open_questions)}`} <a href="#open">Show the first one</a></p>` : ''}`
    + `${r.messages.length ? `<ol class="talk">${r.messages.map(one).join('')}</ol>` : '<p>No message yet.</p>'}${write}${r.messages.length >= 100 ? '<p class="hint">The last 100 messages are shown. Earlier ones stay in the records.</p>' : ''}` };
}

export async function messagePost(action, form, cid, { call }) {
  const body = get(form, 'body');
  const id = get(form, 'message_id');
  const no = (r) => ({ ok: false, text: `Not done: ${messageRefusal(r)}.` });
  if (!['add', 'approve'].includes(action)) return null;
  if (!body || body.length > MAX) return no({ code: 'E-INPUT-TEXT' });
  const r = action === 'add' ? await call('message_add', { company_id: cid, body, ...(form.get('question') === 'true' ? { question: true } : {}) }) : await call('message_approve', { company_id: cid, message_id: id, body });
  return r.ok ? { ok: true, text: action === 'add' ? 'The message is saved.' : 'The answer is released.' } : no(r);
}
