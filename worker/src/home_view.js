// The Home page (FSD 1.0 FU-11, FU-80; OD-110): the assistant's page of one company. It says in words what waits for the
// user, settles one matter at a time on the page itself, and answers questions by fixed rules (ask.js). No AI model is
// connected (Owner decision of 2026-12-24): every sentence comes from the tools' answers through the rules below. Pure
// functions; no company data is kept. A matter's forms are the forms of its own page and go to the same steps.
import { fixedPaths, field, impactHtml, keysOf, pathText, valuesOf, withEmpty } from './settings_view.js';
import { settingsCheck } from './settings_check.js';
import { decisionsHtml } from './decision_view.js';
import { confirmRecordHtml } from './review_view.js';
import { basisHtml, days, deadlineName, sumHtml } from './calendar_view.js';
import { openHtml as payrollSteps } from './payroll_view.js';
import { icon, money, when, words } from './look.js';
import { dueHtml } from './notice_view.js';
import { yearName } from './years.js';
import { escapeHtml as e } from './util.js';

export const plural = (n, one, many) => (n === 1 ? one : many);
const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
const own = (text, tag = 'span') => `<${tag} translate="no">${e(text)}</${tag}>`;  // data, never put into another language

// ------------------------------------------------------------------------------------------------------- the matters
// What waits in one company, in the order it has to be done. key: its place in the address; group: its window
export const GROUPS = { company: ['Company', 'company', 'settings'], documents: ['Documents', 'inbox', 'inbox'],
  figures: ['Figures', 'confirm', 'confirm'], decisions: ['Decisions', 'decisions', 'decisions'] };

// the documents that are missing by account or kind: [{ name, months }], in one fiscal year
export const goneOf = (y) => y.rows.map((r) => ({ name: r.name, data: r.data,
  months: r.months.filter((m) => m.state === 'MISSING').map((m) => m.month) })).filter((r) => r.months.length);

const DIVIDEND_STEP = { PAYABLE: 'Pay this share from your own bank', CHECK: 'Look at this payment', OFFERED: 'Accept this plan or not' };

// client: the user is a client, who sees the to-dos given to them, the deadlines and the documents that are missing
export function matters({ st, n, docs, years, intake, proposals = [], deadlines = [], payroll = [], invoices = [], notices = [], letters = 0, unread = 0, sales = {}, bills = 0, clarify = 0, files = 0, dividends = [], client = false, store = '' }) {
  const out = [];
  const add = (key, group, title) => out.push({ key, group, title });
  const cur = st.pending ?? st.accepted;
  if (client && n.todo) add('todos', 'documents', `${n.todo} ${plural(n.todo, 'to-do waits', 'to-dos wait')} for you`);
  if (unread) add('messages', 'decisions', `${unread} ${plural(unread, 'message is', 'messages are')} new`);
  if (st.ok !== false) {
    if (!cur) add('start', 'company', 'This company has no settings yet');
    const missing = cur?.unresolved?.length ?? 0;
    // once a version is accepted, a field left empty blocks nothing: it is asked for last, after the work that waits
    if (missing) add('fields', 'company', `${missing} ${plural(missing, 'field', 'fields')} of the settings ${plural(missing, 'is', 'are')} empty`);
    if (st.pending) add('settings', 'company', `Settings version ${st.pending.version_no} waits for your confirmation`);
  }
  if (intake.ok && !intake.binding && !store) add('agent', 'company', 'The automation agent is not connected yet');
  // a deadline that is late or due within a week comes before the documents, a later one after them
  const late = deadlines.filter((x) => x.days < 0).length;
  const due = () => deadlines.length && add('due', 'company', late ? `${late} ${plural(late, 'deadline is', 'deadlines are')} late` : `${deadlines.length} ${plural(deadlines.length, 'deadline is', 'deadlines are')} in the next 30 days`);
  const urgent = deadlines.some((x) => x.days <= 7);
  if (urgent) due();
  // R-135: what a notice of the CRA asks for, with its letter; and the letters nobody has confirmed yet
  const asks = () => notices.length && add('notices', 'company', `${notices.length} ${plural(notices.length, 'notice of the CRA is', 'notices of the CRA are')} not settled`);
  const pressing = notices.some((x) => x.days !== null && x.days !== undefined && x.days <= 7);
  if (pressing) asks();
  if (letters && !client) add('letters', 'documents', `${letters} ${plural(letters, 'letter of the CRA waits', 'letters of the CRA wait')} for your confirmation`);
  if (n.inbox) add('inbox', 'documents', `${n.inbox} ${plural(n.inbox, 'file waits', 'files wait')} for review in the Inbox`);
  if (docs.unread) add('unread', 'documents', `${docs.unread} ${plural(docs.unread, 'document is', 'documents are')} not read yet`);
  if (n.confirm) add('readings', 'figures', `${n.confirm} ${plural(n.confirm, 'reading waits', 'readings wait')} for your confirmation`);
  if (n.lines && !client) add('lines', 'figures', `${n.lines} ${plural(n.lines, 'line of the bank and card statements waits', 'lines of the bank and card statements wait')} for the confirmation`);
  if (n.exceptions) add('problems', 'figures', `${n.exceptions} ${plural(n.exceptions, 'problem is', 'problems are')} open`);
  if (n.areas && !client) add('areas', 'decisions', 'The office areas of the client wait for you');
  if (n.answered && !client) add('answers', 'decisions', `${n.answered} ${plural(n.answered, 'answer', 'answers')} of the client ${plural(n.answered, 'waits', 'wait')} for you`);
  if (n.decisions) add('decisions', 'decisions', `${n.decisions} ${plural(n.decisions, 'decision waits', 'decisions wait')} for ${client ? 'your CPA' : 'you'}`);
  if (proposals.length) add('proposals', 'decisions', `${proposals.length} ${plural(proposals.length, 'proposal waits', 'proposals wait')} for ${client ? 'the approval of your CPA' : 'your approval'}`);
  if (payroll.length) add('payroll', 'figures', `${payroll.length} ${plural(payroll.length, 'step of the payroll waits', 'steps of the payroll wait')} for you`);
  // R-255, R-256: what a recurring invoice prepared waits until a person issued it, and a reminder until it is written or the invoice is paid
  if (sales.drafts) add('saledrafts', 'figures', `${sales.drafts} ${plural(sales.drafts, 'draft of a recurring invoice waits', 'drafts of recurring invoices wait')} to be issued`);
  if (sales.reminders) add('reminders', 'figures', `${sales.reminders} ${plural(sales.reminders, 'reminder to a customer is', 'reminders to customers are')} due`);
  // R-262: an accepted invoice that is not in the books yet, because something is still needed
  if (bills && !client) add('bills', 'figures', `${bills} accepted ${plural(bills, 'invoice is', 'invoices are')} not booked yet`);
  // R-263, R-265: a confirmed bank line of the books that are kept here stands under "To be clarified" until somebody says what it was for
  if (clarify && !client) add('clarify', 'figures', `${clarify} ${plural(clarify, 'bank line waits', 'bank lines wait')} for the purpose`);
  // R-268: a file of the bank that did not fit as it stands; nothing of it is stored until a person answered
  if (files && !client) add('files', 'figures', `${files} ${plural(files, 'file of the bank needs', 'files of the bank need')} an answer`);
  // R-273: a share of a dividend whose day of payment has come, a payment that differs from the resolution, and a plan that nobody accepted yet
  if (dividends.length && !client) add('dividends', 'decisions', `${dividends.length} ${plural(dividends.length, 'step of a dividend waits', 'steps of dividends wait')} for you`);
  const open = invoices.reduce((s, x) => s + x.problems, 0);
  if (open) add('invoices', 'figures', `${open} ${plural(open, 'question about invoices is', 'questions about invoices are')} open`);
  if (!urgent) due();
  if (!pressing) asks();
  const gone = years.reduce((s, y) => s + goneOf(y).reduce((k, r) => k + r.months.length, 0), 0);
  if (gone) add('missing', 'documents', `${gone} ${plural(gone, 'document has', 'documents have')} not arrived`);
  // what the CPA has to do stays in the list, so that the four windows show it, but it is not the client's matter
  if (client) return out.map((m) => ({ ...m, mine: ['todos', 'messages', 'due', 'missing', 'saledrafts'].includes(m.key) }));
  return st.accepted ? [...out.filter((m) => m.key !== 'fields'), ...out.filter((m) => m.key === 'fields')] : out;
}

const homeAt = (cid, key) => `/app/?company=${e(cid)}${key ? `&amp;on=${e(key)}` : ''}`;

// ------------------------------------------------------------------------------------------------------ hero, windows
const hourOf = (now) => Number(new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Toronto', hour: '2-digit', hourCycle: 'h23' }).format(now));
export function greeting(now = new Date(), look = '3') {
  if (look === '1') return 'Amen.';
  if (look === '2') return 'Dear Sir or Madam,';
  const h = hourOf(now);
  return h < 5 || h >= 18 ? 'Good evening.' : h < 12 ? 'Good morning.' : 'Good afternoon.';
}

// R-038: where the items of a matter are. A matter that is answered on the Home page itself stays there.
const PLACE = { start: 'settings', fields: 'settings', settings: 'settings', agent: 'inbox', due: 'calendar', inbox: 'inbox?state=WAITING&amp;year=all', unread: 'inbox',
  readings: 'confirm', lines: 'bookkeeping', problems: 'confirm', areas: 'costs#home', answers: 'decisions', decisions: 'decisions', payroll: 'payroll', invoices: 'invoices', todos: 'confirm#todos', messages: 'messages', letters: 'cra', notices: 'cra', saledrafts: 'sales?kind=invoices&amp;state=draft', reminders: 'sales?kind=invoices&amp;state=remind', bills: 'bills?view=waits', clarify: 'transactions?state=clarify', files: 'bookkeeping#files', dividends: 'dividends' };
const placeOf = (cid, key) => (PLACE[key] ? `/app/c/${e(cid)}/${PLACE[key]}` : homeAt(cid, key));

// the page of one window: exactly the matters that its number counts, each with the way to its items
export function groupHtml(cid, list, group) {
  return `<ul>${list.filter((m) => m.group === group && m.mine !== false).map((m) => `<li><a href="${placeOf(cid, m.key)}">${e(m.title)}</a></li>`).join('')}</ul>`
    + `<p><a class="button quiet" href="${homeAt(cid)}">${icon('back')}Home</a></p>`;
}

// The four windows: each is dark while something waits in it and lights up when nothing does
export function windowsHtml(cid, list, current) {
  return `<div class="wins">${Object.entries(GROUPS).map(([g, [name, ic, view]]) => {
    const mine = list.filter((m) => m.group === g);
    const own1 = mine.filter((m) => m.mine !== false);
    const on = current?.group === g;
    return `<a class="win${mine.length ? '' : ' lit'}" href="${own1.length === 1 ? placeOf(cid, own1[0].key) : own1.length ? `${homeAt(cid)}&amp;window=${g}` : `/app/c/${e(cid)}/${view}`}"${on ? ' aria-current="true"' : ''}>`
      + `<span class="glass">${icon(mine.length ? ic : 'yes')}</span><span class="name"><b>${name}</b><span>${own1.length
        ? `${own1.length} ${plural(own1.length, 'waits', 'wait')}` : mine.length ? 'With the CPA' : 'All done'}</span></span></a>`;
  }).join('')}</div>`;
}

// how far a fiscal year is
const STAGE_OF = (y) => (y.closed ? 'The fiscal year is closed.' : y.filed ? 'The return of the fiscal year is filed.' : y.status === 'FINALIZED' ? 'The fiscal year is finalized.' : 'The fiscal year is open.');

export function heroHtml(c, d, list, current, now, look) {
  const n = list.filter((m) => m.mine !== false).length;
  return { title: `<span>${greeting(now, look)} </span><span>${n ? `${n} ${plural(n, 'thing waits', 'things wait')} for you.` : 'Nothing waits for you.'}</span>`,
    html: `<p class="sub">${own(c.legal_name, 'b')} ${!d.year ? '<span>No fiscal year is set yet.</span> ' : d.all ? '' : `<span>${STAGE_OF(d.year)}</span> `}`
      + `<span>${d.night_backup ? `Last backup ${e(when(d.night_backup.completed_at))}.` : 'No backup yet.'}</span></p>${windowsHtml(c.company_id, list, current)}` };
}

// ------------------------------------------------------------------------------------------- the assistant's sentences
export const turn = (say, body = '', id = '') => `<section class="turn"${id ? ` id="${id}"` : ''}><span class="mark" aria-hidden="true"></span><div class="said">`
  + `<h2 class="say">${say}</h2>${body}</div></section>`;

// Work that an AI host does: the words to give it, ready to copy, and the way to Claude and ChatGPT. The text is never
// put into the address of the other site: the user pastes it there.
// The AI host of the CPA (Owner, 2026-12-25): chosen on the Home page, kept in this browser; every text for the AI then leads to it.
// The hosts are signed in with the CPA's own Google account. A client has none.
export const AI = { claude: 'Claude', chatgpt: 'ChatGPT' };
const AI_SITE = { claude: 'https://claude.ai/new', chatgpt: 'https://chatgpt.com/' };  // R-040: the site alone, no company data in the address
export const aiHtml = (ai, csrf) => `<section class="ai"><h2>Your AI assistant</h2><p>${ai ? `<span>In use</span>: <a href="${AI_SITE[ai]}" target="_blank" rel="noopener noreferrer" translate="no"><strong>${AI[ai]}</strong></a>` : 'Choose the AI assistant that works with your records.'}</p><form method="post" action="/app/ai" class="row">${hidden('csrf', csrf)}`
  + `${Object.entries(AI).map(([k, n]) => `<button name="ai" value="${k}" translate="no" aria-pressed="${k === ai}"${k === ai ? '' : ' class="quiet"'}>${k === ai ? icon('yes') : ''}${n}</button>`).join('')}</form><p class="hint">It works in its own application, connected to TaxFinanceAI with your Google account.</p></section>`;
export const onlyAi = (html, ai) => (Object.hasOwn(AI, ai ?? '') ? html.replace(/<a class="button quiet" data-ai="([a-z]+)"[^>]*>[^<]*<\/a>/g, (a, k) => (k === ai ? a : '')) : html);

export function handover(text, data = false, id = 'hand') {
  return `<div class="hand"><blockquote id="${id}"${data ? ' translate="no"' : ''}>${e(text)}</blockquote><div class="row">`
    + `<button type="button" class="quiet" data-copy="${id}" hidden>${icon('copy')}<span>Copy</span></button>`
    + '<a class="button quiet" data-ai="claude" href="https://claude.ai/new" target="_blank" rel="noopener noreferrer" translate="no">Claude</a>'
    + '<a class="button quiet" data-ai="chatgpt" href="https://chatgpt.com/" target="_blank" rel="noopener noreferrer" translate="no">ChatGPT</a></div></div>';
}

const link = (href, text, ic) => `<a class="button quiet" href="${href}">${icon(ic)}${text}</a>`;

// Which fields the assistant asks for next: at most five, a fiscal period as one group, and the first intake year only
// once there is a period it can name
export function nextFields(st) {
  const cur = st.pending ?? st.accepted;
  const missing = [...(cur ? cur.unresolved ?? [] : settingsCheck(withEmpty({}, [], []), { known: [] }).later)];
  const period = missing.indexOf('fiscal/periods');
  if (period >= 0) {
    missing.splice(period, 1);
    const year = missing.indexOf('fiscal/F-055');
    missing.splice(year >= 0 ? year : period, 0, 'fiscal/periods');
  }
  const pick = [];
  for (const p of missing) {
    if (p === 'fiscal/periods') return pick.length ? pick : ['F-052', 'F-053', 'F-054', 'F-056'].map((id) => `fiscal/periods/new/${id}`);
    pick.push(p);
    if (pick.length === 5) break;
  }
  return pick;
}

// A few empty fields of the settings. The stored values go along unseen, so that the step saves the whole content as the
// Settings page does (FU-4); a refused entry comes back on that page with every value and message.
function fieldsHtml(st, cid, csrf) {
  const cur = st.pending ?? st.accepted;
  const values = valuesOf(cur?.content);
  const known = (st.accepted?.content?.accounts ?? []).map((a) => a.account_id);
  const pick = nextFields(st);
  const checked = settingsCheck(withEmpty(values, keysOf(values, 'fiscal/periods/'), keysOf(values, 'accounts/')), { known });
  const form = { values, state: checked.state, touched: true, fixed: fixedPaths(values, st.accepted?.content) };
  const idOf = (p) => p.slice(p.lastIndexOf('/') + 1);
  const account = (p) => (p.startsWith('accounts/') ? own(values[`accounts/${p.split('/')[1]}/F-060`] ?? '', 'h3') : '');
  let last = '';
  const boxes = pick.map((p) => {
    const head = account(p);
    const out = `${head && head !== last ? head : ''}${field(p, idOf(p), form)}`;
    last = head;
    return out;
  }).join('');
  return `<form method="post" action="/app/settings/submit" id="settings" class="need" novalidate data-known="${e(known.join(' '))}">${hidden('csrf', csrf)}`
    + `${hidden('company_id', cid)}${hidden('base_version_no', st.current_version_no ?? 0)}`
    + `<p class="notice bad" id="settings-count" role="alert" hidden></p><div class="fields">${boxes}</div>`
    + Object.entries(values).filter(([p]) => !pick.includes(p)).map(([p, v]) => `<input type="hidden" name="v:${e(p)}" data-rule="${idOf(p)}" id="${e(p)}" value="${e(v)}">`).join('')
    + `<div class="row"><button>${icon('save')}Save and go on</button>${link(`/app/c/${e(cid)}/settings`, 'Open all settings', 'settings')}</div></form>`
    + '<script type="module" src="/app/assets/settings.js"></script>';
}

const goneList = (y) => `<ul class="gone">${goneOf(y).map((r) => `<li><b${r.data ? ' translate="no"' : ''}>${e(r.name)}</b> <span translate="no">${r.months.map(e).join(', ')}</span></li>`).join('')}</ul>`;
export const missingHtml = (years) => years.filter((y) => goneOf(y).length).map((y) => `<h3>${yearName(y)}</h3>${goneList(y)}`).join('');

export const problemRows = (list) => `<ul class="gone">${list.slice(0, 6).map((x) => `<li><b${['HIGH', 'CRITICAL'].includes(x.risk) ? ' class="rose"' : ''}>${e(words(x.code))}</b> `
  + `${x.subject_label ? own(x.subject_label) : `<span>${e(words(x.subject_type))}</span>`}</li>`).join('')}</ul>`;

// One matter: what the assistant says, the document or the form it needs, and the way to leave it for now.
// x: what the page read for this matter { record, decision, proposal, exceptions, proposalBody }
export function matterHtml(m, d, x, c, csrf) {
  const cid = c.company_id;
  const at = `/app/c/${e(cid)}`;
  const { st, n, docs, years, intake } = d;
  const post = (action, extra, label, ic) => `<form method="post" action="${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${extra}<button>${icon(ic)}${label}</button></form>`;
  const free = intake.ok && intake.binding && !['REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL'].includes(intake.request?.state);
  const say = { say: `${e(m.title)}.`, body: '' };
  if (m.key === 'todos') {
    say.body = `<p>Say of each one whether it is done. The CPA then confirms it.</p>${x.todos ?? ''}<div class="row">${link(`${at}/confirm#todos`, 'Open the page Confirmation', 'confirm')}</div>`;
  } else if (m.key === 'messages') {
    say.body = `<div class="row">${link(`${at}/messages`, 'Open the page Messages', 'send')}</div>`;
  } else if (m.key === 'areas') {
    say.body = `<p>Confirm the areas, correct them or reject them. The business share follows from them.</p><div class="row">${link(`${at}/costs#home`, 'Open the page Office and vehicle', 'costs')}</div>`;
  } else if (m.key === 'answers') {
    say.body = `<p>A to-do is closed when you confirm the answer.</p><div class="row">${link(`${at}/decisions`, 'Open the page Decisions', 'decisions')}</div>`;
  } else if (m.key === 'inbox') {
    say.body = `<p>Accept each file, reject it or request a correction. Only accepted files are processed.</p><div class="row">${link(`${at}/inbox?state=WAITING&amp;year=all`, 'Open the Inbox page', 'inbox')}</div>`;
  } else if (m.key === 'start') {
    say.body = `<p>I need them before I can work for this company. I ask for a few at a time; you can stop at any point and nothing is lost.</p>${fieldsHtml(st, cid, csrf)}`;
  } else if (m.key === 'fields') {
    say.body = `<p>These come next. Leave a field empty if you do not know it yet.</p>${fieldsHtml(st, cid, csrf)}`;
  } else if (m.key === 'settings') {
    const p = st.pending;
    say.body = `<p>Nothing of it applies before you confirm.</p><div class="lists">${impactHtml(p.impact, valuesOf(p.content))}</div><div class="row">`
      + `${post('/app/settings/confirm', hidden('version_no', p.version_no) + hidden('content_sha256', p.content_sha256), 'Confirm this version', 'yes')}`
      + `${link(`${at}/settings`, 'Open all settings', 'settings')}</div>`;
  } else if (m.key === 'agent') {
    say.body = '<p>It brings the documents of your Google Drive folder TaxFinanceAI in. One press connects it, finds the folders of this company and makes the missing ones.</p>'
      + `<div class="row">${post('/app/intake/setup', '', 'Set up this company', 'company')}${link(`${at}/inbox`, 'Open the Inbox page', 'inbox')}</div>`;
  } else if (m.key === 'unread') {
    say.body = `<p>${docs.unread === 1 ? 'It is' : 'They are'} safely registered. Your AI assistant reads ${docs.unread === 1 ? 'it' : 'them'}; then I show you each reading beside the document. Give it these words:</p>`
      + `${handover(`Read the documents of ${c.legal_name} in TaxFinanceAI that are not read yet.`)}<div class="row">${link(`${at}/inbox`, 'Open the Inbox page', 'inbox')}</div>`;
  } else if (m.key === 'readings') {
    say.body = x.record ? confirmRecordHtml(x.record, csrf, cid).body : '';
  } else if (m.key === 'lines') {
    say.body = `<p>The system read and checked the statements. Look through the lines and confirm them once; before that they count nowhere.</p><div class="row">${link(`${at}/bookkeeping`, 'Open the page Bookkeeping', 'workpapers')}</div>`;
  } else if (m.key === 'problems') {
    say.body = `<p>What depends on ${n.exceptions === 1 ? 'it' : 'them'} waits until ${n.exceptions === 1 ? 'it is' : 'they are'} settled.</p>${problemRows(x.exceptions?.exceptions ?? [])}`
      + `<p>Your AI assistant explains and settles ${n.exceptions === 1 ? 'it' : 'them'} with you:</p>${handover(`Go through the open exceptions of ${c.legal_name} in TaxFinanceAI with me, one by one.`)}`
      + `<div class="row">${link(`${at}/confirm`, 'Open the page Confirmation', 'confirm')}</div>`;
  } else if (m.key === 'decisions') {
    say.body = x.decision?.decisions?.length ? decisionsHtml({ ...x.decision, decisions: x.decision.decisions.slice(0, 1) }, cid, csrf, x.years).body : '';
  } else if (m.key === 'proposals') {
    say.body = x.proposalBody ?? '';
  } else if (m.key === 'due') {
    say.body = `<ul class="gone">${d.deadlines.slice(0, 8).map((x) => `<li>${deadlineName(x)}${sumHtml(x)}, <span>due ${e(x.due)}</span>, ${days(x.days)}${basisHtml(x)}</li>`).join('')}</ul>`
      + `<p>The returns are filed by you or the CPA, never by this system.</p><div class="row">${link(`${at}/calendar`, 'Open the Calendar', 'calendar')}</div>`;
  } else if (m.key === 'notices') {
    say.body = `${dueHtml(d.notices, days)}<p>The company settles it itself or through the CPA. Mark the notice as settled afterwards.</p><div class="row">${link('#notices', 'Go to the notices', 'file')}</div>`;
  } else if (m.key === 'letters') {
    say.body = `<p>Compare what was read with the letter. After your confirmation the notice stands under its year, and what it asks for is listed here.</p>${handover(`Read the letters of the CRA of ${c.legal_name} in TaxFinanceAI that are not read yet.`)}<div class="row">${link('#notices', 'Go to the notices', 'file')}</div>`;
  } else if (m.key === 'payroll') {
    say.body = `${payrollSteps({ at: `${at}/payroll` }, d.payroll)}<div class="row">${link(`${at}/payroll`, 'Open the page Payroll', 'payroll')}</div>`;
  } else if (m.key === 'invoices') {
    say.body = `<p>The last check found them. Each has one answer, on the pages Sales and payments and Purchases.</p><ul class="gone">${d.invoices.map((x) => `<li><a href="${at}/invoices?side=${e(x.side)}&amp;year=${e(x.year_name)}#problems">`
      + `${x.side === 'INCOME' ? 'Invoices to customers' : 'Invoices from suppliers'}</a>, ${yearName(x.year_name)}: <span>${e(x.problems)}</span></li>`).join('')}</ul>`;
  } else if (m.key === 'saledrafts') {
    say.body = `<p>Look at each one, change what is different this time and issue it. Nothing is issued by itself.</p><div class="row">${link(`${at}/sales?kind=invoices&amp;state=draft`, 'Open the drafts', 'sales')}</div>`;
  } else if (m.key === 'reminders') {
    say.body = `<p>These invoices are not paid. The page has the text of the mail ready; a reminder that is noted as written leaves this list until the next one is due.</p><div class="row">${link(`${at}/sales?kind=invoices&amp;state=remind`, 'Open these invoices', 'sales')}</div>`;
  } else if (m.key === 'bills') {
    say.body = `<p>Something is still needed before they stand in the books: an exchange rate, the first day of use, or whether it is the same purchase as a bill that was entered by hand. The reason stands beside each.</p><div class="row">${link(`${at}/bills?view=waits`, 'Open these invoices', 'purchases')}</div>`;
  } else if (m.key === 'clarify') {
    say.body = `<p>These lines are confirmed and stand under "To be clarified" in the books. Say what each one was for; many lines can be given their purpose at once.</p><div class="row">${link(`${at}/transactions?state=clarify`, 'Open these bank lines', 'workpapers')}</div>`;
  } else if (m.key === 'files') {
    say.body = `<p>None of their lines is stored. The reason stands beside each file, with the figures that do not fit and what can be done.</p><div class="row">${link(`${at}/bookkeeping#files`, 'Open these files', 'workpapers')}</div>`;
  } else if (m.key === 'dividends') {
    say.body = `<ul class="gone">${d.dividends.map((x) => `<li><a href="${at}/dividends?id=${e(x.id)}">${DIVIDEND_STEP[x.what]}</a> ${own([x.name, money(x.minor, 'CAD'), x.day].filter(Boolean).join(' · '))}</li>`).join('')}</ul><p>The system never pays. It only notes what the bank statement shows.</p>`;
  } else if (m.key === 'missing') {
    say.body = `${missingHtml(years)}<p>Put them into the Inbox folder of this company in Google Drive. ${free && !d.client ? 'Then press the button to read the Inbox again.' : ''}</p><div class="row">`
      + `${free && !d.client ? post('/app/intake/request', '', 'Read the Inbox again', 'refresh') : ''}${link(`${at}/inbox`, 'Open the Inbox page', 'inbox')}${d.client ? '' : link(`${at}/import`, 'Import the year', 'play')}</div>`;
  }
  return say;
}

// ----------------------------------------------------------------------------------------------- the facts at the side
// One fiscal year as a grid: a row for each account or kind of document, a column for each month
export function yearHtml(y) {
  const cols = [];
  for (let [Y, M] = y.start.split('-').map(Number); `${Y}-${String(M).padStart(2, '0')}` <= y.end.slice(0, 7) && cols.length < 24;
    [Y, M] = M === 12 ? [Y + 1, 1] : [Y, M + 1]) cols.push(`${Y}-${String(M).padStart(2, '0')}`);
  const mark = { RECEIVED: ['got', 'received'], MISSING: ['gone', 'missing'], NOT_DUE: ['later', 'not due yet'],
    DUPLICATE: ['twice', 'received twice, to check'], OVERLAP: ['twice', 'overlaps another one, to check'],
    NOT_APPLICABLE: ['', 'not applicable'], CAPABILITY_NOT_DELIVERED: ['', 'not tracked yet'] };
  const rows = y.rows.map((r) => {
    const by = new Map(r.months.map((m) => [m.month, m.state]));
    const got = r.months.filter((m) => m.state === 'RECEIVED').length;
    const all = r.months.filter((m) => !['NOT_APPLICABLE', 'CAPABILITY_NOT_DELIVERED'].includes(m.state)).length;
    return `<tr><td>${r.data ? own(r.name) : e(r.name)}${all ? ` <small>${got} of ${all}</small>` : ''}</td>${cols.map((c) => {
      const [cls, text] = mark[by.get(c)] ?? ['', 'not expected'];
      return `<td class="m">${cls ? `<i class="${cls}" role="img" title="${e(`${c} ${text}`)}" aria-label="${e(`${c} ${text}`)}"></i>` : ''}</td>`;
    }).join('')}</tr>`;
  }).join('');
  return `<h3>${yearName(y)}</h3>${rows
    ? `<table class="year"><tr><th>Month</th>${cols.map((c) => `<th class="m">${Number(c.slice(5, 7))}</th>`).join('')}</tr>${rows}</table>`
      + '<p class="key"><i class="got"></i> received <i class="gone"></i> missing <i class="later"></i> not due yet</p>' : '<p>No document is expected yet.</p>'}`;
}

export const accountsHtml = (accounts) => `<ul class="accs">${accounts.map((a) => `<li>${own(a.name, 'b')}<b class="num">${a.last_statement
  ? e(money(a.closing_minor, a.currency)) : ''}</b><small>${a.last_statement ? `at ${e(a.last_statement)}` : 'No statement'}</small></li>`).join('')}</ul>`;

export const documentsHtml = (docs) => `<table><tr><th>Document</th><th>Kind</th><th>State</th><th class="num">Received</th></tr>${docs.latest.map((x) => `<tr><td>${own(x.name)}</td>`
  + `<td>${e(words(x.kind))}</td><td>${e(words(x.state))}</td><td class="num">${e(when(x.received_at).slice(0, 10))}</td></tr>`).join('')}</table>`;

export function factsHtml(at, { docs, years, accounts }) {
  return `<section><h2>${icon('company')}Accounts</h2>${accounts.length ? accountsHtml(accounts)
    : '<p>No account yet. Accounts are registered from the statements.</p>'}</section>`
    + `<section><h2>${icon('status')}What has arrived</h2>${years.map(yearHtml).join('') || '<p>No fiscal year is set yet.</p>'}</section>`
    + `<section><h2>${icon('file')}Latest documents</h2>${docs.latest.length ? `<p class="lead">${docs.received} ${plural(docs.received, 'document', 'documents')}, ${docs.unread} not read</p>`
      + `<ul class="accs">${docs.latest.slice(0, 5).map((x) => `<li>${own(x.name, 'b')}<span class="num">${e(when(x.received_at).slice(0, 10))}</span><small>${e(words(x.state))}</small></li>`).join('')}</ul>`
      : '<p>No document yet.</p>'}<p><a href="${at}/inbox">Open the Inbox page</a></p></section>`;
}

// --------------------------------------------------------------------------------------------------------- the page
// q: { chips [[key, text]], asked, answer } from ask.js
export function homeHtml({ c, d, list, current, x, csrf, q, foot, ai }) {
  const cid = c.company_id;
  let work;
  if (current) {
    const m = matterHtml(current, d, x, c, csrf);
    const mine = list.filter((m) => m.mine !== false);
    const next = mine[(mine.indexOf(current) + 1) % mine.length];
    // a step taken here comes back here, to the next matter
    work = turn(m.say, m.body.replace(/<form method="post"[^>]*>/g, (f) => `${f}${hidden('from', current.key)}`)
      + (next !== current ? `<p class="next"><a href="${homeAt(cid, next.key)}">${icon('later')}Leave it for now</a> <span>Next:</span> <span>${e(next.title)}</span></p>` : ''));
  } else {
    work = turn('Nothing waits for you.', '<p>Everything that arrived is read, confirmed and decided. Ask me anything about it below.</p>');
  }
  const said = q.asked === undefined ? '' : `<div id="answer">${q.asked ? `<p class="me"${q.free ? ' translate="no"' : ''}>${e(q.asked)}</p>` : ''}${q.answer}</div>`;
  // two forms, so that Enter in the box always sends the question and never the first prepared one
  const form = (cls) => `<form method="post" action="/app/ask#answer" class="${cls}">${hidden('csrf', csrf)}${hidden('company_id', cid)}`;
  const ask = `<div class="ask">${form('chips')}${q.chips.map(([k, t]) => `<button class="chip" name="ask" value="${k}">${e(t)}</button>`).join('')}</form>`
    + `${form('bar')}<input type="text" name="q" maxlength="300" autocomplete="off" aria-label="Your question" placeholder="Ask about the books of this company">`
    + `<button name="ask" value="free" class="send" aria-label="Send">${icon('send')}</button></form>`
    + '<small>Answered by fixed rules from your records; no AI model reads this page.</small></div>';
  return `<div class="desk${current?.key === 'readings' ? ' full' : ''}"><div class="flow">${x.notices ?? ''}${work}${x.areas ?? ''}${said}${ask}</div><aside class="facts">${d.client ? '' : aiHtml(ai, csrf)}${factsHtml(`/app/c/${e(cid)}`, d)}${foot}</aside></div>`
    + '<script type="module" src="/app/assets/home.js"></script>';
}

// The browser part: the copy button, and the assistant's window that breathes while a step runs. The page works without it.
function bindHome() {
  for (const b of document.querySelectorAll('button[data-copy]')) {
    b.hidden = false;
    b.addEventListener('click', async () => {
      const el = document.getElementById(b.dataset.copy);
      try {
        await navigator.clipboard.writeText(el.textContent);
        b.classList.add('ok');
      } catch {
        getSelection().selectAllChildren(el);
      }
    });
  }
}
export function homeScript() {
  return `const __name = (f) => f;\n(${bindHome.toString()})();\n`;
}
