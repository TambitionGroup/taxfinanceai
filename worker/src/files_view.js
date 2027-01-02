// The pages Inbox and Processed (Owner order of 2026-12-25). The Inbox page lists the files of the company's Inbox folder in
// Google Drive by year and folder, the empty folders too. The CPA accepts each one, rejects it or asks for a correction, with a
// note; one button then processes the accepted files. The same choice stands on the pages Invoices and Payroll for their files. The
// Processed page lists the copies that carry the standard names; every report is made from these. A file of the client is
// never changed, moved or deleted. K3 decides; the page only forwards.
import { UUID_RE, escapeHtml as e, fileUrl } from './util.js';
import { icon, poll, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { changedLines, filedHtml, filedYears, reasonAsk, reasonFields, reasonOf, reasonRefusal, reasonSelect, refusedHtml } from './reason_view.js';
import { KIND_TEXT, OPEN, folderLink, inboxProgress, intakeRefusal, setupHtml } from './inbox_view.js';
import { UPLOAD_CSP, lostHtml, storeNotice, uploadHtml } from './upload_view.js';
import { outlookPanel } from './outlook_view.js';
import { greyFields } from './role_view.js';
import { billSays } from './bill_codes.js';

const STATE = { WAITING: 'Waiting for review', ACCEPTED: 'Accepted', REJECTED: 'Rejected', CORRECTION: 'Correction requested', REMOVED: 'Taken out' };
const CLASS = { WAITING: 'waiting', ACCEPTED: 'accepted' };
const FILTER = [['', 'All files'], ['WAITING', 'Waiting for review'], ['ACCEPTED', 'Accepted'], ['CORRECTION', 'Correction requested'], ['REJECTED', 'Rejected'], ['REMOVED', 'Taken out']];
const COPY = { VERIFIED: 'Copied and verified', PENDING: 'Being verified' };
const CODES = {
  'E-INBOX-CHANGED': 'the file changed after this page was opened; look at it again', 'E-INBOX-PROCESSED': 'the file is processed already; its copy is on the page Processed',
  'E-INBOX-FILE-CHANGED': 'a processed file was changed in place; ask for a new file under another name', 'E-INPUT-MISSING': 'write a note in a few words', 'E-INPUT-TEXT': 'write it in at most 400 characters',
  'E-NOT-FOUND': 'the file is no longer in the Inbox', 'E-AUTH-ROLE': 'only the CPA can do this', 'E-STATE-TRANSITION': 'the file is not in a state that allows it', 'E-INPUT-FOLDER': 'this is not the link of a folder in Google Drive',
  'E-YEAR-LOCKED': 'the fiscal year of this file is closed and takes no further file', 'E-REASON-MISSING': 'the return of this year is filed; choose the reason of the change',
  'E-INBOX-DUPLICATE': 'the same content is already there under this name', 'E-INBOX-REMOVED': 'the file was taken out; take it back first', 'E-INBOX-STATE': 'the file was changed in the meantime; look at it again', 'E-INBOX-SAME': 'the file already has this year and this kind',
  'E-INPUT-PRIVATE': 'a social insurance number does not belong here', 'E-INPUT': 'an entry is not right',
  'E-INBOX-USED': 'other entries rest on this file: a confirmed timesheet is corrected on the page Payroll, and lines that a second statement repeats count by this one', 'E-FIGURES-CHANGE': 'figures of a reviewed or filed year change; look at them and confirm', 'E-CONFIRM-PERSON': 'only the CPA or the owner can do this',
};
const NONE_LEFT = 'these files are decided already, or they are no longer in the Inbox';
const NO_PLACE = 'choose the fiscal year or the kind';  // a correction that changes neither
// why a file is not taken in without a look
const FINDING = { DUPLICATE: 'The same content is already there', YEAR: 'The year does not agree', KIND: 'The kind does not agree', COMPANY: 'The document names another company', LEGIBLE: 'The document cannot be read' };
export function filesRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  if (code === 'E-INPUT-MISSING' && r.field === 'kind') return NO_PLACE;
  if (code === 'E-NOT-FOUND' && r.field === 'files') return NONE_LEFT;
  return reasonRefusal(r) ?? (code === 'E-INPUT-TEXT' && r.empty ? CODES['E-INPUT-MISSING'] : undefined) ?? billSays(r) ?? (CODES[code] ? `${CODES[code]}${r.name ? `: ${r.name}` : ''}` : intakeRefusal(r));
}
export const filesLabels = () => [STATE, COPY, MAIL, SHARE, { SHARE_FAILED, NO_PLACE, NONE_LEFT }, CODES, FINDING, KIND_TEXT, Object.fromEntries(FILTER)].flatMap((x) => Object.values(x));

export const driveFile = (id, name) => (fileUrl(id) ? `<a translate="no" href="${e(fileUrl(id))}" target="_blank" rel="noopener noreferrer">${e(name)}</a>` : data(name));
export const openLink = (id, label) => (fileUrl(id) ? `<a href="${e(fileUrl(id))}" target="_blank" rel="noopener noreferrer">${label}</a>` : '');

// the address of a file page: the folder and the state it shows; the year is the one of the switch at the top (years.js)
const FOLDER = /^[^\u0000-\u001f\\]{1,400}$/;
export function filesQuery(url) {
  const [folder, state] = ['folder', 'state'].map((k) => url.searchParams.get(k) ?? '');
  return { ...(FOLDER.test(folder) ? { folder } : {}), ...(Object.hasOwn(STATE, state) ? { state } : {}) };
}
// the page Processed: the files, or the earlier files whose name lacks the amount, each with its old and its new name (OD-202)
export const processedQuery = (url) => (url.searchParams.get('view') === 'rename' ? { view: 'RENAME' } : filesQuery(url));
const query = (q) => { const s = new URLSearchParams(Object.entries(q).filter(([, v]) => v)).toString(); return s ? `?${s}` : ''; };
const pill = (href, label, on) => (on ? `<strong class="pill">${label}</strong>` : `<a class="button quiet" href="${href}">${label}</a>`);
const count = (n) => `<span>${e(n)} ${Number(n) === 1 ? 'file' : 'files'}</span>`;
const yearOf = (folder) => Number(folder.split('/').find((x) => /^(19|20)[0-9]{2}$/.test(x.trim())) ?? 0);
// the one choice of the CPA on a file, an invoice or a timesheet, with a note: accept, ask for a correction, reject. The note is
// needed for the last two. off: the choices that stand already; filed: the return of the year is filed, so an acceptance names its reason from the list
export function choiceHtml(action, keep, name, [yes, fix, no], note, off = [], filed = false) {
  const free = filed ? ` data-free="reason_code"` : '';
  const button = (v, label, ic, more) => (off.includes(v) ? '' : `<button name="${name}" value="${v}"${more}>${icon(ic)}${label}</button>`);
  return `<form method="post" action="${action}" class="choice">${keep}${filed ? reasonSelect() : ''}<div class="field"><label><span>Note</span><textarea name="${note}" rows="1" maxlength="400" required${filed ? ' data-always data-if="reason_code:OTHER"' : ''}></textarea></label></div><div class="row">`
    + `${button(yes, 'Accept', 'yes', ` formnovalidate data-free="${note}"`)}${button(fix, 'Request a correction', 'edit', ` class="quiet"${free}`)}${button(no, 'Reject', 'no', ` class="quiet"${free}`)}</div></form>`;
}
export const noteOf = (form, name) => get(form, name).replace(/\s+/g, ' ');
// the files of each folder under its year; `row` writes one file. empty: every folder of the Inbox, also those without a file
function foldersHtml(files, q, at, heads, row, { all = false, empty = [], drawn = new Set() } = {}) {
  const none = empty.filter((p) => !files.some((f) => f.folder === p || f.folder.startsWith(`${p}/`)) && !empty.some((x) => x.startsWith(`${p}/`)));
  const years = [...Map.groupBy([...files, ...none.map((folder) => ({ folder, year: yearOf(folder), none: true }))], (f) => f.year ?? 0)].sort((a, b) => b[0] - a[0]);
  let room = 400;  // a page of more rows is slow to open; the folder names lead to the rest
  return years.map(([y, mine]) => `<h2>${y ? `<span translate="no">${e(y)}</span>` : 'Outside the year folders'}</h2>${[...Map.groupBy(mine, (f) => f.folder ?? '')].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([folder, list]) => {
    const name = y && folder.startsWith(`${y}/`) ? folder.slice(5) : folder;
    if (list[0].none) return `<p class="group none"><b translate="no">${e(name)}</b>${count(0)}</p>`;
    const show = list.slice(0, Math.max(room, 0));
    room -= show.length;
    for (const f of show) drawn.add(f);
    const kind = KIND_TEXT[list[0].kind];
    const wait = list.filter((f) => f.state === 'WAITING').length;
    return `<details class="group"${all || q.folder || files.length <= 60 || wait ? ' open' : ''}><summary><b${name ? ' translate="no"' : ''}>${e(name || 'Directly in the Inbox')}</b>${kind ? `<span>${kind}</span>` : ''}${count(list.length)}${wait ? `<span class="wait">${wait} waiting</span>` : ''}</summary>`
      + `${show.length ? `<table><tr>${heads.map((h) => `<th>${h}</th>`).join('')}</tr>${show.map(row).join('')}</table>` : ''}${show.length < list.length ? `<p><a href="${at({ ...q, folder })}">Show all files of this folder</a></p>` : ''}</details>`;
  }).join('')}`).join('');
}

// what speaks against a new file, each with what the document says instead
const findingHtml = (x) => `<li><strong>${FINDING[x.code] ?? words(x.code)}</strong>${x.code === 'DUPLICATE' ? `: ${data(x.name)}${KIND_TEXT[x.kind] ? `, <span>${KIND_TEXT[x.kind]}</span>` : ''}${x.at ? `, <span>${e(when(x.at))}</span>` : ''}`
  : x.code === 'YEAR' ? `. <span>The document belongs to the fiscal year ${e(x.proposed)}.</span>` : x.code === 'KIND' ? `. <span>Proposed kind:</span> <span>${KIND_TEXT[x.proposed] ?? ''}</span>` : ''}${x.note ? `<br>${data(x.note)}` : ''}</li>`;
// the year and the kind of a file, until its year is closed (R-066); a file that was read needs a reason, and it can be taken out and taken back
function changeHtml(ctx, f, keep) {
  if (f.locked) return `<button class="quiet" disabled>${icon('lock')}The fiscal year is closed</button>`;
  const found = Object.fromEntries((f.findings ?? []).map((x) => [x.code, x.proposed]));
  const option = (v, t, on) => `<option value="${e(v)}"${on ? ' selected' : ''}>${t}</option>`;
  const why = f.processed || f.processed_before ? reasonFields() : '';  // an earlier state of the file was read: the database asks for a reason too
  const button = (v, label, ic, quiet) => `<button name="action" value="${v}"${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button>`;
  if (f.state === 'REMOVED') return `<form method="post" action="/app/inbox/change" class="choice">${keep}${why ? `<div class="fields">${why}</div>` : ''}<div class="row">${button('TAKE_BACK', 'Take back', 'refresh')}</div></form>`;
  const year = Number(found.YEAR ?? f.year ?? 0);
  const years = [...new Set([...ctx.years, year].filter(Boolean))].sort((a, b) => b - a);
  const kind = found.KIND ?? f.kind;
  return `<details${found.YEAR || found.KIND ? ' open' : ''}><summary>Correct or take out</summary><form method="post" action="/app/inbox/change" class="choice">${keep}`
    + `<div class="fields"><div class="field"><label><span>Fiscal year</span><select name="to_year">${f.year ? '' : option('', 'Not known', !year)}${years.map((x) => option(x, e(x), x === year)).join('')}</select></label></div>`
    + `<div class="field"><label><span>Kind</span><select name="to_kind">${f.kind ? '' : option('', 'Not known', !kind)}${Object.entries(KIND_TEXT).map(([k, t]) => option(k, t, k === kind)).join('')}</select></label></div>${why}</div>`
    + `<div class="row">${button('CHANGE', 'Save the correction', 'yes')}${button('TAKE_OUT', 'Take out', 'no', true)}</div></form></details>`;
}
// one file of the Inbox: its state and what can be done with it
function inboxRow(ctx, f) {
  const keep = `${ctx.head}${hidden('file_id', f.file_id)}${hidden('revision', f.revision)}`;
  const state = `<span class="state ${CLASS[f.state] ?? 'rejected'}">${STATE[f.state] ?? words(f.state)}</span>`
    + (f.changed && f.state === 'WAITING' ? '<br><small>Changed since the last review</small>' : '') + (f.reason && f.state !== 'WAITING' ? `<br>${data(f.reason)}` : '')
    + (f.recheck_at ? `<br><small>New review requested ${e(when(f.recheck_at))}</small>${f.recheck_note ? ` ${data(f.recheck_note)}` : ''}` : '')
    + (f.away ? '<br><span class="state rejected">Original not available</span>' : '') + (f.by ? `<br><small>Uploaded on ${e(when(f.sent_at))} by</small> ${data(f.by)}` : '')
    + (f.mail ? `<br><small>From an e-mail of ${e(when(f.mail.at))}</small> ${data(f.mail.sender)}` : '')
    + (f.processed ? `<br><small>Processed as</small> ${data(f.copy_name ?? '')}` : '')
    + (f.drive_folder !== undefined && !/^pf_/.test(f.file_id) ? `<br><small>Corrected by a person; in Google Drive it lies in</small> ${data(f.drive_folder || 'Inbox')}` : '') + (f.findings?.length ? `<ul class="findings">${f.findings.map(findingHtml).join('')}</ul>` : '');
  const choice = f.processed || f.state === 'REMOVED' ? '' : choiceHtml('/app/inbox/decide', keep, 'decision', ['ACCEPT', 'CORRECT', 'REJECT'], 'reason', { ACCEPTED: ['ACCEPT'], REJECTED: ['REJECT'], CORRECTION: ['CORRECT'] }[f.state], ctx.filed?.has(Number(f.year)));
  const acts = (choice && f.state !== 'WAITING' ? `<details><summary>Change the decision</summary>${choice}</details>` : choice)
    + (f.state === 'REJECTED' || f.state === 'CORRECTION' ? `<details><summary>Request a new review</summary><form method="post" action="/app/inbox/recheck">${keep}<div class="field"><label><span>What was corrected</span><input type="text" name="note" maxlength="400" autocomplete="off"></label></div><div class="row"><button class="quiet">${icon('refresh')}Request the review</button></div></form></details>` : '')
    + changeHtml(ctx, f, keep);
  return `<tr><td>${driveFile(f.file_id, f.name)}</td><td>${state}</td><td class="acts">${acts}</td></tr>`;
}

// the invoices that arrive by e-mail: the label to put on them in Gmail, the folder in Outlook, the last look, and what is missing in the Inbox
const MAIL = {
  'E-MAIL-LABEL': 'This label does not exist in the mailbox yet. The CPA creates it in Gmail and puts it on the invoices of this company.',
  'E-MAIL-ACCOUNT': 'The mailbox was not read: the automation agent runs in another Google account than the one the CPA signs in with.',
  'E-MAIL-ACCESS': 'The mailbox was not read: the automation agent has no permission for Gmail yet. The CPA gives it in Google Apps Script.',
  'E-MAIL-FOLDER': 'The invoices could not be saved: the account of the CPA cannot add files to the Inbox folder. Give it the right to edit.',
  'E-MAIL-BOX': 'The mailbox could not be read. The automation agent tries again each time the Inbox is read.',
};
function mailHtml(m) {
  if (!m?.label) return '';
  const lost = (x) => (x.begun ? 'The AI assistant began with this e-mail and did not finish. The next look at Outlook takes it, or start it there once more.' : x.asked ? 'This e-mail carries the labels of two companies. Leave only the label of the company it belongs to; it is read again with the next look.' : x.saved ? `${Number(x.skipped) === 1 ? '1 attachment was not saved.' : `${e(x.skipped)} attachments were not saved.`} The type or the size is not accepted.` : 'The e-mail could not be read. Save its invoice in the Inbox by hand.');
  return `<section class="panel" id="mail"><h2>Invoices from e-mail</h2><p>The attachments of these e-mails are saved in the Inbox as expense invoices; an invoice that stands in the text of the e-mail is saved as a PDF. The mailbox is only read, never changed.</p>${m.outlook?.folder ? '<h3 translate="no">Gmail</h3>' : ''}<dl class="tally"><dt>Label in Gmail</dt><dd translate="no">${e(m.label)}</dd><dt>Last read</dt><dd>${m.looked_at ? e(when(m.looked_at)) : 'Not read yet'}</dd><dt>E-mails saved</dt><dd>${e(m.saved)}</dd></dl>`
    + `${m.code ? `<p${m.code === 'E-MAIL-LABEL' ? '' : ' class="notice warn"'}>${MAIL[m.code] ?? MAIL['E-MAIL-BOX']}</p>` : ''}${outlookPanel(m)}`
    + `${m.open.length ? `<h3>Not completely saved</h3><table><tr><th>From</th><th>Subject</th><th>Received</th><th>What is missing</th></tr>${m.open.map((x) => `<tr><td>${data(x.sender ?? '')}${x.box === 'OUTLOOK' ? '<br><small translate="no">Outlook</small>' : ''}</td><td>${data(x.subject ?? '')}</td><td>${e(when(x.received_at ?? x.found_at))}</td><td>${lost(x)}</td></tr>`).join('')}</table>` : ''}</section>`;
}

// s: intake_status, r: inbox_list, q: what the address asks for; y, all: the year of the switch; years: all fiscal years
// what the system itself put into the Inbox (pay slips, empty timesheets): never read, never copied (TFAI-NVR-002: R-174, R-067)
const systemHtml = (list) => (list?.length ? `<h2 id="system">Files made by the system</h2><p>The pay slips lie here for the year of the payday. They are not read again and not copied to Processed.</p><table><tr><th>File</th><th>Folder</th><th>State</th></tr>${
  list.map((f) => `<tr><td>${driveFile(f.file_id, f.name)}</td><td translate="no">${e(f.folder)}</td><td>${f.again ? 'This file is already there; this copy does not count' : `<span>Made by the system</span>${f.replaced ? '; <strong>replaced by a newer version</strong>' : ''}`}</td></tr>`).join('')}</table>` : '');
export function inboxPage(s, r, csrf, cid, q, { client = false, y, all = true, years = [], store = '', own = true } = {}) {
  if (!s.ok) return { status: 409, body: `<p>${e(intakeRefusal(s))}</p>` };
  if (!r.ok) return { status: 409, body: `<p>${e(filesRefusal(r))}</p>` };
  const id = e(cid);
  const at = (x) => e(`/app/c/${cid}/inbox${query(x)}`);
  const filed = filedYears(years);
  const ctx = { client, filed, years: [...(r.years ?? []), ...years.map((x) => Number(x.year))], head: `${hidden('csrf', csrf)}${hidden('company_id', cid)}${Object.entries({ ...q, ...(y && !all ? { year: y.year } : {}) }).map(([k, v]) => hidden(`q_${k}`, v)).join('')}` };
  const n = r.counts;
  const running = s.request && OPEN.has(s.request.state);
  const form = (action, extra, label, ic, quiet = false) => `<form method="post" action="${action}">${ctx.head}${extra}<button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></form>`;
  const empty = q.state ? [] : (r.folders ?? []).filter((p) => !q.folder || p === q.folder || p.startsWith(`${q.folder}/`));
  const drawn = new Set();  // the files that stand on the page; a press for many takes these and no others
  const folders = r.files.length || empty.length ? foldersHtml(r.files, q, at, ['File', 'State', 'Review'], (f) => inboxRow(ctx, f), { empty, drawn }) : '';
  const waiting = r.files.filter((f) => f.state === 'WAITING' && drawn.has(f));
  const waits = waiting.length;
  const more = Number(n.WAITING ?? 0) - waits;
  const news = n.WAITING ? `<p class="notice warn">${n.WAITING === 1 ? '1 file waits for your review.' : `${e(n.WAITING)} files wait for your review.`}</p>` : '';
  const top = `${ctx.client ? '' : news}<section class="panel"><h2>Files of the Inbox</h2><dl class="tally">${[['WAITING', 'Waiting for review'], ['ACCEPTED', 'Accepted'], ['CORRECTION', 'Correction requested'], ['REJECTED', 'Rejected'], ['REMOVED', 'Taken out'], ['TO_COPY', 'Accepted, not processed yet']].map(([k, t]) => `<dt>${t}</dt><dd>${e(n[k] ?? 0)}</dd>`).join('')}</dl><div class="row">`
    + `${s.binding && !running ? form('/app/intake/request', '', n.TO_COPY ? 'Process the accepted files' : 'Read the Inbox again', n.TO_COPY ? 'play' : 'refresh', !n.TO_COPY) : ''}`
    + `${waits > 1 ? form('/app/inbox/decide', hidden('decision', 'ACCEPT') + hidden('all', 'true') + hidden('seen', waiting.map((f) => `${f.file_id} ${f.revision}`).join(',')) + (waiting.some((f) => filed.has(Number(f.year))) ? reasonAsk() : ''), 'Accept every file waiting here', 'yes', true) : ''}`
    + `${client ? '' : `<a class="button quiet" href="/app/c/${id}/import">${icon('play')}Import the year</a>`}${own || client ? folderLink(r.folder_id, 'Open the Inbox in Google Drive') : ''}<a class="button quiet" href="${at(q)}">${icon('refresh')}Refresh</a></div>`
    + `${running ? poll(`/app/c/${cid}/inbox${query(q)}`) : ''}` + '<p>Only accepted files are processed: each is copied to the folder Processed under its standard name and read into the database. The files in the Inbox stay as they are. New files are looked for each time you open this page.</p></section>';
  const kinds = Object.entries(KIND_TEXT).map(([k, t]) => [k, t, waiting.filter((f) => f.kind === k)]).filter(([, , l]) => l.length);
  const process = kinds.length && s.binding && !running ? `<section class="panel"><h2>Process one kind</h2><p>The files of this kind that wait here are accepted and processed. A file that something speaks against stays and is named.</p><table><tr><th>Kind</th><th class="num">Waiting</th><th></th></tr>${
    kinds.map(([k, t, l]) => `<tr><td>${t}</td><td class="num">${l.length}</td><td class="acts">${form('/app/inbox/process', hidden('kind', k) + hidden('seen', l.map((f) => `${f.file_id} ${f.revision}`).join(',')) + (l.some((f) => filed.has(Number(f.year))) ? reasonAsk() : ''), 'Process this kind', 'play', true)}</td></tr>`).join('')}</table></section>` : '';
  const nav = `${more > 0 && !client ? `<p><span>${more === 1 ? '1 more file waits that is not shown here.' : `${e(more)} more files wait that are not shown here.`}</span> <a href="${at({ year: 'all', state: 'WAITING' })}">Show every waiting file</a></p>` : ''}<p class="row" role="group" aria-label="State">${FILTER.map(([k, t]) => pill(at({ ...q, state: k }), t, (q.state ?? '') === k)).join('')}</p>`
    + `${q.folder ? `<p class="row"><strong class="pill" translate="no">${e(q.folder)}</strong><a href="${at({ ...q, folder: '' })}">Show all folders</a></p>` : ''}`;
  const list = folders || `<p>${n.WAITING + n.ACCEPTED + n.REJECTED + n.CORRECTION + (n.REMOVED ?? 0) ? 'No file fits this selection.' : 'The Inbox has not been read yet, or it is empty.'}</p>`;
  // step 6: where the files lie in the platform's Drive they come in here; nobody sets up folders or a mailbox, and no address of a folder exists
  const first = store === 'READY' ? uploadHtml(csrf, cid, { years, y: all ? undefined : y }) : store ? (store === 'ENDED' ? '' : storeNotice(store)) : client ? '' : setupHtml(s, csrf, cid);
  return { status: 200, ...(store === 'READY' ? { headers: { 'content-security-policy': UPLOAD_CSP } } : {}), body: `${first}${lostHtml(r.uploads)}${top}${process}${store ? '' : mailHtml(r.mail)}${nav}${r.total > r.files.length ? `<p class="notice warn">Only the first ${r.files.length} of ${r.total} files are shown. Choose a year or a folder.</p>` : ''}${list}${systemHtml(r.system)}${inboxProgress(s, csrf, cid, !!store)}`
    + `<p><a class="button quiet" href="/app/c/${id}/processed">${icon('file')}Go to Processed</a></p>` };
}

const SHARE = { SHARED: 'The client can open this folder in Google Drive, read-only.', ADDING: 'The folder is being shared with the client, read-only.', REMOVING: 'The access of the client to this folder is being withdrawn.', REMOVED: 'The folder is not shared with the client.' };
const SHARE_FAILED = 'The folder could not be shared with the client yet. The automation agent tries again.';
export function processedPage(r, csrf, cid, q, { y, all = true, own = true } = {}) {
  if (!r.ok) return { status: 409, body: `<p>${e(filesRefusal(r))}</p>` };
  const at = (x) => e(`/app/c/${cid}/processed${query(x)}`);
  if (r.view === 'RENAME') return { status: 200, body: renameHtml(r, csrf, cid, at) };
  const head = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('back', 'processed')}`;
  const top = `<section class="panel"><h2>Files of record</h2><p>Every report and every tax figure is based on these copies. Each has a standard name; the original stays in the Inbox.</p>${SHARE[r.share?.state] ? `<p>${r.share.code && r.share.state === 'ADDING' ? SHARE_FAILED : SHARE[r.share.state]}</p>` : ''}`
    + `<p>${r.to_copy ? `${e(r.to_copy)} accepted ${Number(r.to_copy) === 1 ? 'file waits' : 'files wait'} to be processed.` : 'Every accepted file is processed.'}</p><div class="row">${r.to_copy ? `<form method="post" action="/app/intake/request">${head}<button>${icon('play')}Process the accepted files</button></form>` : ''}`
    + `${own ? folderLink(r.folder_id, 'Open the folder Processed in Google Drive') : ''}${r.to_rename ? `<a class="button quiet" href="${at({ view: 'rename' })}">${icon('edit')}Rename earlier files</a>` : ''}<a class="button quiet" href="${at(q)}">${icon('refresh')}Refresh</a></div></section>`;
  return { status: 200, body: `${top}${y && !all ? `<p><a href="${at({ year: 'all' })}">Show the files of all years</a></p>` : ''}${q.folder ? `<p class="row"><strong class="pill" translate="no">${e(q.folder)}</strong><a href="${at({ ...q, folder: '' })}">Show all folders</a></p>` : ''}${recordsHtml(r, q, at)}` };
}
// the files of record under their year and folder: the copies of the accepted files and what the system wrote there itself
// the earlier invoices: old name and new name first, then one press; a file that holds several invoices keeps its name
function renameHtml(r, csrf, cid, at) {
  const names = r.files.map((f) => `<tr><td>${driveFile(f.copy_file_id, f.name)}</td><td translate="no">${e(f.new_name)}</td></tr>`).join('');
  const form = `<form method="post" action="/app/processed/rename">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('sources', r.files.map((f) => f.source_id).join(','))}<div class="save"><button>${icon('edit')}Rename these files</button></div></form>`;
  return `<p class="row"><a class="button quiet" href="${at({})}">${icon('back')}Back to the list</a></p><h2>Rename earlier files</h2><p>An invoice gets its number and its amount as file name. The content of the file and its record stay as they are.</p>`
    + (names ? `<table><tr><th>Name now</th><th>New name</th></tr>${names}</table>${r.can_rename ? form : greyFields(form)}` : '<p>Every invoice has its number and its amount in its name.</p>')
    + (r.kept.length ? `<h3>These files keep their names</h3><p>Each holds several invoices.</p><table><tr><th>File</th><th>Numbers</th></tr>${r.kept.map((f) => `<tr><td>${driveFile(f.copy_file_id, f.name)}</td><td translate="no">${e(f.numbers.join(', '))}</td></tr>`).join('')}</table>` : '');
}
// the press: the names go to K3 in calls of at most 200 files
export async function renamePost(form, cid, { call }) {
  const ids = get(form, 'sources').split(',').filter((x) => UUID_RE.test(x));
  const at = `/app/c/${cid}/processed`;
  if (!ids.length) return { view: at, ok: false, text: 'Not done: no file waits for a new name.' };
  let files = 0;
  for (let i = 0; i < ids.length; i += 200) {
    const r = await call('copy_rename', { company_id: cid, source_ids: ids.slice(i, i + 200) });
    if (!r.ok) return { view: `${at}?view=rename`, ok: false, text: `Not done: ${filesRefusal(r)}.` };
    files += Number(r.files ?? 0);
  }
  return { view: at, ok: true, text: files === 1 ? '1 file gets its new name.' : `${files} files get their new names.` };
}

function recordsHtml(r, q, at) {
  const row = (f) => `<tr><td>${f.number ? `<strong translate="no">${e(f.number)}</strong><br>` : ''}${driveFile(f.copy_file_id, f.name)}</td><td>${f.made ? 'Made by TaxFinanceAI' : openLink(f.inbox_file_id, 'Open the original')}${f.original_changed ? '<br><small>The original changed after it was processed</small>' : ''}</td>`
    + `<td>${f.accepted_at ? e(when(f.accepted_at)) : ''}${f.note ? `<br>${data(f.note)}` : ''}</td><td>${f.made ? COPY.VERIFIED : COPY[f.state] ?? e(words(f.state))}<br><small>${e(when(f.at))}</small></td></tr>`;
  const files = [...r.files, ...(r.made ?? []).map((f) => ({ ...f, made: true }))];
  return files.length ? foldersHtml(files, q, at, ['File', 'Original', 'Accepted', 'Processed'], row) : '<p>No processed file fits this selection.</p>';
}
// The files of one kind on the page of that kind (Owner, 2026-12-25): the invoices or the timesheets in the Inbox, by year, with the
// same choice as on the Inbox page. s: intake_status, r: inbox_list of that kind; done: also those that are processed already
export function kindFilesHtml(s, r, csrf, cid, { back, title, says, none, done = false, keep = {}, years = [] }) {
  if (!r?.ok) return '';
  const head = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('back', back)}${Object.entries(keep).map(([k, v]) => hidden(`k_${k}`, v)).join('')}`;
  const files = r.files.filter((f) => done || !f.processed);
  const copy = files.filter((f) => f.state === 'ACCEPTED' && !f.processed).length;
  const running = s.request && OPEN.has(s.request.state);
  const at = (q) => e(`/app/c/${cid}/inbox${query(q)}`);
  return `<h2 id="files">${title}</h2><p>${says}</p>${copy && s.binding && !running ? `<form method="post" action="/app/intake/request">${head}<p><button>${icon('play')}Process the accepted files</button></p></form>` : ''}`
    + `${running ? '<p>The Inbox is being processed. The files appear here within a few minutes.</p>' : ''}${files.length ? foldersHtml(files, {}, at, ['File', 'State', 'Review'], (f) => inboxRow({ head, filed: filedYears(years), years: [...(r.years ?? []), ...years.map((x) => Number(x.year))] }, f)) : `<p>${none}</p>`}`;
}

const BACK = ['invoices', 'payroll'];
// the address of the page a form of kindFilesHtml stands on
const keptView = (form) => query(filesQuery({ searchParams: new URLSearchParams(Object.fromEntries(['year', 'folder', 'state'].map((k) => [k, get(form, `q_${k}`)]).filter(([, v]) => v))) }));
// the Inbox comes back with the year, the folder and the state that were chosen
export const backView = (form, page = '') => (page === 'inbox' ? keptView(form) : query({ side: /^(EXPENSE|INCOME)$/.test(get(form, 'k_side')) ? get(form, 'k_side') : '' }) + (BACK.includes(get(form, 'back')) ? '#files' : ''));
const seenOf = (form) => get(form, 'seen').split(',').map((x) => x.split(' ')).map(([file_id, revision]) => ({ file_id, revision }));
// the files that a batch left, each with what speaks against it
export const waitingHtml = (list) => (list?.length ? `<section class="panel"><h2>These files wait for you</h2><table><tr><th>File</th><th>Reason</th></tr>${list.map((f) => `<tr><td>${driveFile(f.file_id, f.name)}</td><td><ul class="findings">${f.findings.map(findingHtml).join('')}</ul></td></tr>`).join('')}</table></section>` : '');
// a change that moves figures of a reviewed or filed year: the lines first, then the same form with the confirmation
const figuresHtml = (r, form, w) => `<section class="panel"><h2>These figures change</h2><p>The year was reviewed or its return is filed. With this change the lines read as follows:</p>${changedLines(r.items ?? [], get(form, 'company_id'))}<form method="post" action="/app/inbox/change">${['csrf', 'company_id', 'back', 'q_year', 'q_folder', 'q_state', 'k_side'].filter((k) => get(form, k)).map((k) => hidden(k, get(form, k))).join('')}`
  + `${Object.entries({ file_id: w.file_id, revision: w.revision, action: w.action, to_year: w.year ?? '', to_kind: w.kind ?? '', reason: w.reason ?? '', reason_code: w.reason_code ?? '', confirm: 'yes' }).map(([k, v]) => hidden(k, v)).join('')}<button>${icon('yes')}Change it with these figures</button></form></section>`;
// The buttons of the Inbox page. deps: { call(tool, input) } -> { page, view, text, ok, woke: { tool, r } }
export async function inboxPost(action, form, cid, { call }) {
  const q = Object.fromEntries(['year', 'folder', 'state'].map((k) => [k, get(form, `q_${k}`)]).filter(([, v]) => v));
  const page = BACK.includes(get(form, 'back')) ? get(form, 'back') : 'inbox';  // the page the form stands on
  const view = backView(form, page);
  const no = (r) => ({ view, page, ok: false, text: `Not done: ${filesRefusal({ ...r, empty: r.field && !get(form, r.field) })}.`, more: refusedHtml(r, cid), why: r });
  if (action === 'recheck') {
    const r = await call('inbox_recheck', { company_id: cid, file_id: get(form, 'file_id'), ...(get(form, 'note') ? { note: get(form, 'note') } : {}) });
    return r.ok ? { view, page, ok: true, text: 'The review is requested. The CPA sees the file as waiting for review.', woke: { tool: 'inbox_recheck', r } } : no(r);
  }
  if (action === 'folder') {  // the Inbox folder of the client's own Drive; the agent checks it, then reads it
    const folder = get(form, 'link').match(/^(?:https:\/\/drive\.google\.com\/drive\/(?:u\/[0-9]+\/)?folders\/)?([A-Za-z0-9_-]{10,200})(?:[/?#].*)?$/)?.[1];
    const r = folder ? await call('drive_root_request', { company_id: cid, root: 'INBOX', folder_id: folder }) : { code: 'E-INPUT-FOLDER' };
    if (!r.ok) return no(r);
    const w = await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' });
    return { view, ok: true, text: r.state === 'ALREADY_REGISTERED' ? 'This folder is connected already.' : 'The folder is being checked. It is the Inbox of this company as soon as the automation agent has accepted it.', ...(w.ok ? { woke: { tool: 'intake_request', r: w } } : {}) };
  }
  if (action === 'change' && UUID_RE.test(cid)) {
    const num = get(form, 'to_year');
    const act = get(form, 'action');
    const what = { file_id: get(form, 'file_id'), revision: get(form, 'revision'), action: act, ...(act === 'CHANGE' && /^[0-9]{4}$/.test(num) ? { year: Number(num) } : {}), ...(act === 'CHANGE' && Object.hasOwn(KIND_TEXT, get(form, 'to_kind')) ? { kind: get(form, 'to_kind') } : {}),
      ...reasonOf(form) };
    const r = await call('inbox_change', { company_id: cid, ...what, ...(get(form, 'confirm') === 'yes' ? { confirm: true } : {}) });
    if (r.code === 'E-FIGURES-CHANGE') return { ...no(r), more: figuresHtml(r, form, what) };
    if (!r.ok) return no(r);
    const says = [r.action === 'TAKE_OUT' ? 'The file is taken out. The original stays in Google Drive; what was read from it no longer counts.' : r.action === 'TAKE_BACK' ? 'The file is taken back.' : 'The file is corrected. Its copy follows.',
      r.numbers?.length ? `<span>These invoice numbers are void:</span> <strong translate="no">${e(r.numbers.join(', '))}</strong>` : '', r.out_of_date ? (r.out_of_date === 1 ? '1 report of the year is out of date and is written again.' : `${e(r.out_of_date)} reports of the year are out of date and are written again.`) : ''];
    return { view, page, ok: true, text: says[0], more: says.slice(1).filter(Boolean).map((x) => `<p>${x}</p>`).join('') };
  }
  if (action === 'process' && UUID_RE.test(cid) && Object.hasOwn(KIND_TEXT, get(form, 'kind'))) {
    const r = await call('inbox_decide', { company_id: cid, decision: 'ACCEPT', all: true, kind: get(form, 'kind'), ...(q.year ? { year: q.year } : {}), ...(q.folder ? { folder: q.folder } : {}), files: seenOf(form), ...reasonOf(form) });
    if (!r.ok) return no(r);
    const w = r.files ? await call('intake_request', { company_id: cid, entry: 'PROCESS_INBOX' }) : {};
    return { view, page, ok: true, more: waitingHtml(r.waiting) + filedHtml(r.filed, cid), text: !r.files ? 'No file was accepted.' : r.files === 1 ? '1 file is accepted and being processed.' : `${r.files} files are accepted and being processed.`, ...(w.ok ? { woke: { tool: 'intake_request', r: w } } : {}) };
  }
  if (action !== 'decide' || !UUID_RE.test(cid)) return null;
  const decision = get(form, 'decision');
  const all = get(form, 'all') === 'true';
  const r = await call('inbox_decide', { company_id: cid, decision, ...(all ? { all: true, ...(q.year ? { year: q.year } : {}), ...(q.folder ? { folder: q.folder } : {}), files: seenOf(form) } : { files: [{ file_id: get(form, 'file_id'), revision: get(form, 'revision') }] }),
    ...reasonOf(form) });
  if (!r.ok) return no(r);
  return { view, page, ok: true, more: waitingHtml(r.waiting) + filedHtml(r.filed, cid), text: !r.files ? 'No file was accepted.' : decision === 'REJECT' ? 'The file is rejected. The client has a to-do with your note.' : decision === 'CORRECT' ? 'The correction is requested. The client has a to-do with your note.' : r.files === 1 ? 'The file is accepted.' : `${r.files} files are accepted.` };
}
