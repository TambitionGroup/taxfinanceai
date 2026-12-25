// The pages Inbox and Processed (Owner order of 2026-12-25). The Inbox page lists the files of the company's Inbox folder in
// Google Drive by year and folder. The CPA accepts or rejects each one; one button then processes the accepted files. The
// Processed page lists the copies that carry the standard names; every report is made from these. A file of the client is
// never changed, moved or deleted. K3 decides; the page only forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { KIND_TEXT, OPEN, folderLink, inboxProgress, intakeRefusal, setupHtml } from './inbox_view.js';

const STATE = { WAITING: 'Waiting for review', ACCEPTED: 'Accepted', REJECTED: 'Rejected' };
const FILTER = [['', 'All files'], ['WAITING', 'Waiting for review'], ['ACCEPTED', 'Accepted'], ['REJECTED', 'Rejected']];
const COPY = { VERIFIED: 'Copied and verified', PENDING: 'Being verified' };
const CODES = {
  'E-INBOX-CHANGED': 'the file changed after this page was opened; look at it again', 'E-INBOX-PROCESSED': 'the file is processed already; its copy is on the page Processed',
  'E-INBOX-FILE-CHANGED': 'a processed file was changed in place; ask for a new file under another name', 'E-INPUT-MISSING': 'write the reason in a few words', 'E-INPUT-TEXT': 'write it in at most 400 characters',
  'E-NOT-FOUND': 'the file is no longer in the Inbox', 'E-AUTH-ROLE': 'only the CPA can do this', 'E-STATE-TRANSITION': 'the file is not in a state that allows it', 'E-INPUT-FOLDER': 'this is not the link of a folder in Google Drive',
};
export function filesRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  return CODES[code] ? `${CODES[code]}${r.name ? `: ${r.name}` : ''}` : intakeRefusal(r);
}
export const filesLabels = () => [STATE, COPY, SHARE, { SHARE_FAILED }, CODES, KIND_TEXT, Object.fromEntries(FILTER)].flatMap((x) => Object.values(x));

const DRIVE_ID = /^[A-Za-z0-9_-]{1,200}$/;
export const driveFile = (id, name) => (DRIVE_ID.test(id ?? '') ? `<a translate="no" href="https://drive.google.com/open?id=${e(id)}" target="_blank" rel="noopener noreferrer">${e(name)}</a>` : data(name));
export const openLink = (id, label) => (DRIVE_ID.test(id ?? '') ? `<a href="https://drive.google.com/open?id=${e(id)}" target="_blank" rel="noopener noreferrer">${label}</a>` : '');

// the address of a file page: the year, the folder and the state it shows
const FOLDER = /^[^\u0000-\u001f\\]{1,400}$/;
export function filesQuery(url) {
  const [year, folder, state] = ['year', 'folder', 'state'].map((k) => url.searchParams.get(k) ?? '');
  return { ...(/^(none|2[01][0-9]{2})$/.test(year) ? { year } : {}), ...(FOLDER.test(folder) ? { folder } : {}), ...(Object.hasOwn(STATE, state) ? { state } : {}) };
}
const query = (q) => { const s = new URLSearchParams(Object.entries(q).filter(([, v]) => v)).toString(); return s ? `?${s}` : ''; };
const pill = (href, label, on, plain = false) => (on ? `<strong class="pill"${plain ? ' translate="no"' : ''}>${label}</strong>` : `<a class="button quiet"${plain ? ' translate="no"' : ''} href="${href}">${label}</a>`);
function yearsHtml(at, q, years) {
  return `<p class="row" role="group" aria-label="Year">${pill(at({ ...q, year: '', folder: '' }), 'All years', !q.year)}${years.map((y) => pill(at({ ...q, year: String(y), folder: '' }), e(y), q.year === String(y), true)).join('')}`
    + `${pill(at({ ...q, year: 'none', folder: '' }), 'No year', q.year === 'none')}</p>`;
}
const count = (n) => `<span>${e(n)} ${Number(n) === 1 ? 'file' : 'files'}</span>`;
// the files of each folder under its year; `row` writes one file
function foldersHtml(files, q, at, heads, row, { all = false } = {}) {
  const years = [...Map.groupBy(files, (f) => f.year ?? 0)].sort((a, b) => b[0] - a[0]);
  let room = 400;  // a page of more rows is slow to open; the folder names lead to the rest
  return years.map(([y, mine]) => `<h2>${y ? `<span translate="no">${e(y)}</span>` : 'No year in the folder name'}</h2>${[...Map.groupBy(mine, (f) => f.folder ?? '')].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([folder, list]) => {
    const name = y && folder.startsWith(`${y}/`) ? folder.slice(5) : folder;
    const show = list.slice(0, Math.max(room, 0));
    room -= show.length;
    const kind = KIND_TEXT[list[0].kind];
    const wait = list.filter((f) => f.state === 'WAITING').length;
    return `<details class="group"${all || q.folder || files.length <= 60 || wait ? ' open' : ''}><summary><b${name ? ' translate="no"' : ''}>${e(name || 'Directly in the Inbox')}</b>${kind ? `<span>${kind}</span>` : ''}${count(list.length)}${wait ? `<span class="wait">${wait} waiting</span>` : ''}</summary>`
      + `${show.length ? `<table><tr>${heads.map((h) => `<th>${h}</th>`).join('')}</tr>${show.map(row).join('')}</table>` : ''}${show.length < list.length ? `<p><a href="${at({ ...q, year: y ? String(y) : 'none', folder })}">Show all files of this folder</a></p>` : ''}</details>`;
  }).join('')}`).join('');
}

// one file of the Inbox: its state and what can be done with it
function inboxRow(ctx, f) {
  const act = (action, extra, label, ic, quiet = true) => `<form method="post" action="/app/inbox/${action}">${ctx.head}${hidden('file_id', f.file_id)}${hidden('revision', f.revision)}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></form>`;
  const note = (name, label, need, max = 400) => `<input type="text" name="${name}" aria-label="${label}" placeholder="${label}" maxlength="${max}"${need ? ' required' : ''} autocomplete="off">`;
  const state = `<span class="state ${f.state.toLowerCase()}">${STATE[f.state] ?? words(f.state)}</span>`
    + (f.changed && f.state === 'WAITING' ? '<br><small>Changed since the last review</small>' : '') + (f.reason && f.state === 'REJECTED' ? `<br>${data(f.reason)}` : '')
    + (f.recheck_at ? `<br><small>New review requested ${e(when(f.recheck_at))}</small>${f.recheck_note ? ` ${data(f.recheck_note)}` : ''}` : '')
    + (f.processed ? `<br><small>Processed as</small> ${data(f.copy_name ?? '')}` : '');
  let acts = '';
  if (!f.processed) {
    if (f.state !== 'ACCEPTED') acts += act('decide', hidden('decision', 'ACCEPT'), 'Accept', 'yes', false);
    if (f.state !== 'REJECTED') acts += `<details><summary>Reject</summary>${act('decide', hidden('decision', 'REJECT') + note('reason', 'Reason', true), 'Reject the file', 'no')}</details>`;
  }
  if (f.state === 'REJECTED') acts += `<details><summary>Request a new review</summary>${act('recheck', note('note', 'What was corrected', false), 'Request the review', 'refresh')}</details>`;
  return `<tr><td>${driveFile(f.file_id, f.name)}</td><td>${state}</td><td class="acts">${acts}</td></tr>`;
}

// s: intake_status, r: inbox_list, q: what the address asks for
export function inboxPage(s, r, csrf, cid, q) {
  if (!s.ok) return { status: 409, body: `<p>${e(intakeRefusal(s))}</p>` };
  if (!r.ok) return { status: 409, body: `<p>${e(filesRefusal(r))}</p>` };
  const id = e(cid);
  const at = (x) => e(`/app/c/${cid}/inbox${query(x)}`);
  const ctx = { head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}${Object.entries(q).map(([k, v]) => hidden(`q_${k}`, v)).join('')}` };
  const n = r.counts;
  const running = s.request && OPEN.has(s.request.state);
  const form = (action, extra, label, ic, quiet = false) => `<form method="post" action="${action}">${ctx.head}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></form>`;
  const waits = r.files.filter((f) => f.state === 'WAITING').length;
  const top = `<section class="panel"><h2>Files of the Inbox</h2><dl class="tally">${[['WAITING', 'Waiting for review'], ['ACCEPTED', 'Accepted'], ['REJECTED', 'Rejected'], ['TO_COPY', 'Accepted, not processed yet']].map(([k, t]) => `<dt>${t}</dt><dd>${e(n[k] ?? 0)}</dd>`).join('')}</dl><div class="row">`
    + `${s.binding && !running ? form('/app/intake/request', '', n.TO_COPY ? 'Process the accepted files' : 'Read the Inbox again', n.TO_COPY ? 'play' : 'refresh', !n.TO_COPY) : ''}`
    + `${waits > 1 ? form('/app/inbox/decide', hidden('decision', 'ACCEPT') + hidden('all', 'true'), 'Accept every file waiting here', 'yes', true) : ''}`
    + `${folderLink(r.folder_id, 'Open the Inbox in Google Drive')}<a class="button quiet" href="${at(q)}">${icon('refresh')}Refresh</a></div>`
    + '<p>Only accepted files are processed: each is copied to the folder Processed under its standard name and read into the database. The files in the Inbox stay as they are.</p></section>';
  const nav = `${yearsHtml(at, q, r.years)}<p class="row" role="group" aria-label="State">${FILTER.map(([k, t]) => pill(at({ ...q, state: k }), t, (q.state ?? '') === k)).join('')}</p>`
    + `${q.folder ? `<p class="row"><strong class="pill" translate="no">${e(q.folder)}</strong><a href="${at({ ...q, folder: '' })}">Show all folders</a></p>` : ''}`;
  const list = r.files.length ? foldersHtml(r.files, q, at, ['File', 'State', 'Review'], (f) => inboxRow(ctx, f))
    : `<p>${n.WAITING + n.ACCEPTED + n.REJECTED ? 'No file fits this selection.' : 'The Inbox has not been read yet, or it is empty.'}</p>`;
  return { status: 200, body: `${setupHtml(s, csrf, cid)}${top}${nav}${r.total > r.files.length ? `<p class="notice warn">Only the first ${r.files.length} of ${r.total} files are shown. Choose a year or a folder.</p>` : ''}${list}${inboxProgress(s, csrf, cid)}`
    + `<p><a class="button quiet" href="/app/c/${id}/processed">${icon('file')}Go to Processed</a></p>` };
}

const SHARE = { SHARED: 'The client can open this folder in Google Drive, read-only.', ADDING: 'The folder is being shared with the client, read-only.', REMOVED: 'The folder is not shared with the client.' };
const SHARE_FAILED = 'The folder could not be shared with the client yet. The automation agent tries again.';
export function processedPage(r, csrf, cid, q) {
  if (!r.ok) return { status: 409, body: `<p>${e(filesRefusal(r))}</p>` };
  const at = (x) => e(`/app/c/${cid}/processed${query(x)}`);
  const head = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('back', 'processed')}`;
  const top = `<section class="panel"><h2>Files of record</h2><p>Every report and every tax figure is based on these copies. Each has a standard name; the original stays in the Inbox.</p>${SHARE[r.share?.state] ? `<p>${r.share.code && r.share.state === 'ADDING' ? SHARE_FAILED : SHARE[r.share.state]}</p>` : ''}`
    + `<p>${r.to_copy ? `${e(r.to_copy)} accepted ${Number(r.to_copy) === 1 ? 'file waits' : 'files wait'} to be processed.` : 'Every accepted file is processed.'}</p><div class="row">${r.to_copy ? `<form method="post" action="/app/intake/request">${head}<button>${icon('play')}Process the accepted files</button></form>` : ''}`
    + `${folderLink(r.folder_id, 'Open the folder Processed in Google Drive')}<a class="button quiet" href="${at(q)}">${icon('refresh')}Refresh</a></div></section>`;
  const row = (f) => `<tr><td>${driveFile(f.copy_file_id, f.name)}</td><td>${openLink(f.inbox_file_id, 'Open the original')}${f.original_changed ? '<br><small>The original changed after it was processed</small>' : ''}</td>`
    + `<td>${COPY[f.state] ?? e(words(f.state))}</td><td>${e(when(f.at))}</td></tr>`;
  return { status: 200, body: `${top}${yearsHtml(at, q, r.years)}${q.folder ? `<p class="row"><strong class="pill" translate="no">${e(q.folder)}</strong><a href="${at({ ...q, folder: '' })}">Show all folders</a></p>` : ''}`
    + `${r.files.length ? foldersHtml(r.files, q, at, ['File', 'Original', 'State', 'Processed'], row) : '<p>No processed file fits this selection.</p>'}` };
}

// The buttons of the Inbox page. deps: { call(tool, input) } -> { view, text, ok, woke: { tool, r } }
export async function inboxPost(action, form, cid, { call }) {
  const q = Object.fromEntries(['year', 'folder', 'state'].map((k) => [k, get(form, `q_${k}`)]).filter(([, v]) => v));
  const view = query(filesQuery({ searchParams: new URLSearchParams(q) }));
  const no = (r) => ({ view, ok: false, text: `Not done: ${filesRefusal(r)}.` });
  if (action === 'recheck') {
    const r = await call('inbox_recheck', { company_id: cid, file_id: get(form, 'file_id'), ...(get(form, 'note') ? { note: get(form, 'note') } : {}) });
    return r.ok ? { view, ok: true, text: 'The review is requested. The CPA sees the file as waiting for review.', woke: { tool: 'inbox_recheck', r } } : no(r);
  }
  if (action === 'folder') {  // the Inbox folder of the client's own Drive; the agent checks it, then reads it
    const folder = get(form, 'link').match(/^(?:https:\/\/drive\.google\.com\/drive\/(?:u\/[0-9]+\/)?folders\/)?([A-Za-z0-9_-]{10,200})(?:[/?#].*)?$/)?.[1];
    const r = folder ? await call('drive_root_request', { company_id: cid, root: 'INBOX', folder_id: folder }) : { code: 'E-INPUT-FOLDER' };
    if (!r.ok) return no(r);
    const w = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
    return { view, ok: true, text: r.state === 'ALREADY_REGISTERED' ? 'This folder is connected already.' : 'The folder is being checked. It is the Inbox of this company as soon as the automation agent has accepted it.', ...(w.ok ? { woke: { tool: 'intake_request', r: w } } : {}) };
  }
  if (action !== 'decide' || !UUID_RE.test(cid)) return null;
  const decision = get(form, 'decision');
  const all = get(form, 'all') === 'true';
  const r = await call('inbox_decide', { company_id: cid, decision, ...(all ? { all: true, ...(q.year ? { year: q.year } : {}), ...(q.folder ? { folder: q.folder } : {}) } : { files: [{ file_id: get(form, 'file_id'), revision: get(form, 'revision') }] }),
    ...(get(form, 'reason') ? { reason: get(form, 'reason') } : {}) });
  if (!r.ok) return no(r);
  return { view, ok: true, text: decision === 'REJECT' ? 'The file is rejected. The client has a to-do with the reason.' : r.files === 1 ? 'The file is accepted.' : `${r.files} files are accepted.` };
}
