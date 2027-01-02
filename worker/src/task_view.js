// WP-07 (FU-6, FU-12, FU-22, FU-23): the page AI tasks of the web application. It shows the work tasks that the AI assistants of the user
// hand to each other, what each one needs from the user, the packages (Skills) they work by, and the instructions they get. K3 decides;
// the page only forwards. The work itself is done in the chat with an AI assistant, never from here.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, notice, when, words } from './look.js';
import { data, get, hidden, invoiceRefusal, select, text } from './invoice_view.js';
import { handover } from './home_view.js';

const STATE = { OPEN: 'Ready to start', RUNNING: 'In work', WAITING_OPERATOR: 'Waits for your answer', TIMED_OUT: 'Stopped: its time ran out', CANCELLED: 'Stopped by you', DONE: 'Finished' };
const EVENT = { CREATED: 'Created', STARTED: 'Started', SWITCHED: 'Taken over by another assistant', CHECKPOINT: 'Interim state', WAITING: 'Question to you', DONE: 'Finished', CANCELLED: 'Stopped', TIMED_OUT: 'Time ran out', RESTARTED: 'Opened again' };
const PART = { done: 'Done', pending: 'Still to do', assumptions: 'Assumptions', unconfirmed: 'Not confirmed', open_issues: 'Open questions', evidence: 'Evidence' };
const KIND = { PROPOSAL: 'Draft entry', EXTRACTION_RECORD: 'Reading of a document', SUPPLIER_DOCUMENT: 'Bill', WORKPAPER: 'Workpaper', WORKPAPER_LINE: 'Line of a workpaper', RECONCILIATION: 'Reconciliation' };
const STEP = { PENDING: 'Announced, not reported yet', DONE: 'Done', FAILED: 'Failed', UNKNOWN: 'Not known whether it happened' };
const SKILL = { STATEMENT_INTAKE_V1: 'Take in bank and card statements', DOCUMENT_INTAKE_V1: 'Take in bills and receipts', RECONCILE_MONTH_V1: 'Reconcile a month', PAYROLL_RUN_V1: 'Work out a payroll', YEAR_END_CPA_V1: 'Prepare the year for the CPA', MAIL_INTAKE_V1: 'Take in invoices from Outlook' };
const VERSION = { DRAFT: 'Draft', ACTIVE: 'In use', RETIRED: 'Replaced' };
const REASON = { TIMED_OUT: 'its time ran out', VERSION: 'it has changed meanwhile; look at it again', CANCELLED: 'it is stopped', DONE: 'it is finished', OPEN: 'it has not started', RUNNING: 'it is in work', RETRIES: 'every further attempt is used up', CALLS: 'its number of calls is used up' };
const CODES = { 'E-TASK-STALE': 'this is not possible with the task as it is now', 'E-TASK-WAITING': 'the task waits for your answer', 'E-BUDGET': 'the limit of the task is reached', 'E-SKILL-TEST': 'the check of this package failed',
  'E-VER-STALE': 'it has changed meanwhile; look at it again', 'E-STATE-TRANSITION': 'this is done already', 'E-OPERATION-STATE': 'how this step ended is recorded already', 'E-INPUT-STATE': 'choose how the step ended', 'E-NOT-FOUND': 'this is not there',
  'E-INPUT-TEXT': 'write it in a few words' };
const FIELD = { answer: 'answer', evidence: 'what you looked at', reason: 'reason', result: 'result' };
export function taskRefusal(r) {
  const c = CODES[r?.code];
  if (!c) return invoiceRefusal(r);
  const more = REASON[r.reason] ?? FIELD[r.field];
  return `${c}${more ? `: ${more}` : ''}`;
}
// every fixed text the page chooses by a code, for the test of the Chinese page
export const taskLabels = () => [STATE, EVENT, PART, KIND, STEP, SKILL, VERSION, REASON, CODES, FIELD, BUDGET, ORDER, WORK, ORDER_STATE].flatMap((x) => Object.values(x)).flat().filter((x) => typeof x === 'string');

const says = (x) => `<span>${e(x)}</span>`;
const td = (x) => `<td>${x}</td>`;
const table = (heads, rows) => `<table${heads.length > 4 ? ' class="wide"' : ''}><tr>${heads.map((h) => `<th>${e(h)}</th>`).join('')}</tr>${rows.join('')}</table>`;
const skillName = (key) => (SKILL[key] ? says(SKILL[key]) : data(key));
const go = (ctx, t) => `<a href="/app/c/${ctx.id}/tasks?task=${e(t.task_id)}">Task ${e(t.task_no)}</a>`;

function needsHtml(ctx, list) {
  const rows = [];
  for (const t of list) {
    if (t.state === 'WAITING_OPERATOR') rows.push(`<section class="card"><h3>${go(ctx, t)}: ${data(t.purpose)}</h3><p>${data(t.question)}</p>${ctx.form('answer', `${ctx.of(t)}<div class="fields">${text('answer', 'Your answer', { max: 2000 })}</div>`, 'Answer', 'yes')}</section>`);
    else if (t.unknown_operations > 0) rows.push(`<section class="card"><h3>${go(ctx, t)}: ${data(t.purpose)}</h3><p>It is not known whether a step outside this system happened. Look there, then record it on the page of the task.</p></section>`);
    else if (t.state === 'TIMED_OUT') rows.push(`<section class="card"><h3>${go(ctx, t)}: ${data(t.purpose)}</h3><p>${says(STATE.TIMED_OUT)}</p></section>`);
  }
  return `<section class="panel"><h2>What waits for you</h2>${rows.length ? rows.join('') : '<p>Nothing waits for you.</p>'}</section>`;
}

// R-138: the work of the AI for one fiscal year in its order. A step begins only when the steps it depends on are done; then its words
// stand ready for the assistant. The work happens in the application of the assistant.
const ORDER = { INBOX: ['Check the files of the Inbox', 'Year, kind and company of each file, and whether it can be read.'], STATEMENTS: ['Read the bank and card statements', 'Each statement is read, read a second time and entered.'],
  INVOICES: ['Read and review the invoices', 'Each invoice is read and then looked at a second time. A person decides afterwards.'], TIMESHEETS: ['Read the timesheets', 'The hours of each sheet are read. A person confirms them.'],
  LEDGER: ['Read the reports of the ledger', 'The reports are read and compared with each other.'], PAPERS: ['Read the letters of the CRA and the other papers', 'Notices, returns, statements of a CPA and investment statements are read a second time. What a letter says waits for a confirmation.'], DIFFERENCES: ['Explain the differences', 'Each open problem of the year is looked at with its papers.'],
  PAPER_LIST: ['Decide which CPA papers the year needs', 'The accounts and the facts of the year decide it. The CPA can change the list.'], PAPER_MAKE: ['Make the CPA papers', 'Each paper that waits for nothing is written as PDF and Excel.'],
  REPORT_TEXT: ['Write the comments of the internal reports', 'At most five sentences for each part, from its figures. A person releases them.'] };
const WORK = { CHECK: 'to check', READ: 'to read', COMPARE: 'to read a second time', STOPPED: 'stopped by a check, a person brings a corrected file', ENTER: 'to enter', REVIEW: 'to review', EXPLAIN: 'to explain', RECONCILE: 'to reconcile', EXPLAIN_DIFFERENCE: 'differences to explain', PAPER_LIST: 'to decide', PAPER_MAKE: 'to make', COMMENT: 'to write' };
const ORDER_STATE = { OPEN: 'Can be done now', WAITS: 'Waits', DONE: 'Done' };
const SAY = {
  INBOX: (c, y) => `Check the waiting files of ${c} in the TaxFinanceAI Inbox for the fiscal year ${y}: year, kind, company and whether each can be read.`,
  STATEMENTS: (c, y) => `Read the bank and card statements of ${c} for the fiscal year ${y} in TaxFinanceAI, read each a second time and enter those that pass.`,
  INVOICES: (c, y) => `Read the invoices of ${c} for the fiscal year ${y} in TaxFinanceAI and then review each one that is read.`,
  TIMESHEETS: (c, y) => `Read the timesheets of ${c} for the fiscal year ${y} in TaxFinanceAI and submit the hours of each person.`,
  LEDGER: (c, y) => `Read the ledger reports of ${c} for the fiscal year ${y} in TaxFinanceAI.`,
  PAPERS: (c, y) => `Read the letters of the CRA and the other papers of ${c} for the fiscal year ${y} in TaxFinanceAI, submit what they say, and read each notice of assessment, tax return, statement of a CPA and investment statement a second time.`,
  DIFFERENCES: (c, y) => `Reconcile the fiscal year ${y} of ${c} in TaxFinanceAI, then go through its differences and open problems and explain each with its papers.`,
  PAPER_LIST: (c, y) => `Read the list of the CPA papers of ${c} for the fiscal year ${y} in TaxFinanceAI and propose which papers and schedules this year needs, each with its reason.`,
  PAPER_MAKE: (c, y) => `Make the CPA papers of ${c} for the fiscal year ${y} in TaxFinanceAI that are needed and wait for nothing.`,
  REPORT_TEXT: (c, y) => `Write the comments of the internal reports of ${c} for the fiscal year ${y} in TaxFinanceAI, one part after the other, and the part YEAR last.`,
};
function stepsHtml(st, company, cid) {
  if (!st?.ok) return '';
  const one = (s) => {
    const [title, about] = ORDER[s.code] ?? [words(s.code), ''];
    const work = Object.entries(s.work ?? {}).map(([k, n]) => `<span>${e(WORK[k] ?? words(k))}</span>: ${e(n)}`).join(', ');
    return `<li class="card" value="${e(s.step)}"><h3>${says(title)}</h3><p>${says(about)}</p><p><strong>${says(ORDER_STATE[s.state])}</strong>${work ? `. ${work}` : ''}</p>`
      + (s.state === 'WAITS' ? `<p><span>First</span>: ${(s.waits_for ?? []).map((n) => says(ORDER[st.steps.find((x) => x.step === n)?.code]?.[0] ?? String(n))).join(', ')}</p>` : '')
      + (s.items?.length ? `<details><summary>Papers (${s.open})</summary><ul>${s.items.map((x) => `<li>${s.code === 'DIFFERENCES' && x.what === 'EXPLAIN' ? says(words(x.name)) : data(x.name)}</li>`).join('')}</ul></details>` : '')
      + (s.state === 'OPEN' && SAY[s.code] ? handover(SAY[s.code](company, st.fiscal_year), false, `step-${s.step}`) : '') + '</li>';
  };
  const left = st.steps.filter((s) => s.state !== 'DONE').length;
  return `<h2 id="order">Work for the fiscal year ${e(st.fiscal_year)}</h2><p>${left ? 'The steps stand in the order of the work. Give the words of a step to your AI assistant; it reads and proposes, and a person confirms.' : 'Every step of this year is done.'}</p>${cid ? `<p><a class="button quiet" href="/app/c/${e(cid)}/import">${icon('play')}Import the year</a></p>` : ''}<ol class="steps">${st.steps.map(one).join('')}</ol>`
    + '<script type="module" src="/app/assets/home.js"></script>';
}

function listHtml(ctx, list) {
  const row = (t) => `<tr>${td(go(ctx, t))}${td(data(t.purpose))}${td(skillName(t.skill?.key))}${td(says(STATE[t.state] ?? words(t.state)))}${td(t.host_label ? data(t.host_label) : '')}</tr>`;
  const heads = ['Task', 'What it is about', 'Kind of work', 'State', 'Assistant'];
  const over = (t) => t.state === 'DONE' || t.state === 'CANCELLED';
  const now = list.filter((t) => !over(t));
  const old = list.filter(over);
  return `<h2 id="list">Tasks</h2>${now.length ? table(heads, now.map(row)) : '<p>No task is open. Ask your AI assistant to begin one, for example to reconcile a month.</p>'}`
    + (old.length ? `<details><summary>Finished and stopped (${old.length})</summary>${table(heads, old.map(row))}</details>` : '');
}

function taskHtml(ctx, t) {
  const c = t.checkpoint ?? {};
  const b = t.budget ?? {};
  const parts = Object.keys(PART).filter((k) => (c[k] ?? []).length);
  const over = t.state === 'DONE';
  const steps = t.operations ?? [];
  const step = (o) => `<tr>${td(data(o.what))}${td(says(STEP[o.state] ?? words(o.state)))}${td([o.result, o.evidence].filter(Boolean).map(data).join('<br>'))}</tr>`;
  const settle = (o) => `<section class="card"><h3>${data(o.what)}</h3>${ctx.form('step', `${ctx.of(t)}${hidden('key', o.key)}<div class="fields">${select('state', 'How did it end?', '<option value="">Choose</option><option value="DONE">It happened</option><option value="FAILED">It did not happen</option>')}${text('evidence', 'What you looked at', { max: 1000 })}</div>`, 'Record it', 'save')}</section>`;
  const open = steps.filter((o) => o.state === 'UNKNOWN' || (o.state === 'PENDING' && t.state !== 'RUNNING'));
  return `<p><a href="/app/c/${ctx.id}/tasks">All tasks</a></p><section class="panel"><h2>Task ${e(t.task_no)}: ${data(t.purpose)}</h2><p><strong>${says(STATE[t.state] ?? words(t.state))}</strong></p>`
    + `<p>${skillName(t.skill?.key)}${t.host_label ? `, <span>assistant</span> ${data(t.host_label)}` : ''}${t.period ? `, <span>period</span> ${data(t.period.label)}` : ''}</p>`
    + (t.state === 'WAITING_OPERATOR' ? `<p>${data(t.question)}</p>${ctx.form('answer', `${ctx.of(t)}<div class="fields">${text('answer', 'Your answer', { max: 2000 })}</div>`, 'Answer', 'yes')}` : '')
    + (t.outcome ? `<p>${data(t.outcome)}</p>` : '') + (t.pin_changed && !over ? notice('A document, a rule or the package of this task has changed since it began, so nothing more can be recorded in it. Ask your AI assistant to go on with the new ones.', 'warn') : '')
    + (t.state === 'OPEN' ? `<p>Tell your AI assistant: go on with task ${e(t.task_no)}.</p>` : '')
    + `<div class="row">${['RUNNING', 'CANCELLED', 'TIMED_OUT'].includes(t.state) ? ctx.form('restart', ctx.of(t), 'Open it again', 'refresh', true) : ''}</div>`
    + (['OPEN', 'RUNNING', 'WAITING_OPERATOR'].includes(t.state) ? `<details><summary>Stop this task</summary>${ctx.form('stop', `${ctx.of(t)}<div class="fields">${text('reason', 'Reason', { max: 500, optional: true })}</div>`, 'Stop it', 'no', true)}</details>` : '')
    + '</section>'
    + (open.length ? `<h2 id="steps">Did these steps happen?</h2><p>Look at the other system first. What depends on a step waits until this is known.</p>${open.map(settle).join('')}` : '')
    + (parts.length ? `<h2 id="state">How far it is</h2>${parts.map((k) => `<h3>${says(PART[k])}</h3><ul>${c[k].map((x) => `<li>${data(x)}</li>`).join('')}</ul>`).join('')}` : '')
    + ((c.answers ?? []).length ? `<h3>Your answers</h3>${table(['Question', 'Answer'], c.answers.map((x) => `<tr>${td(data(x.question))}${td(data(x.answer))}</tr>`))}` : '')
    + ((t.sources ?? []).length ? `<details><summary>Documents (${t.sources.length})</summary>${table(['Document', 'State'], t.sources.map((s) => `<tr>${td(data(s.file))}${td(says(s.current ? 'As at the start' : 'Changed since'))}</tr>`))}</details>` : '')
    + ((t.records ?? []).length ? `<details><summary>Records it made (${t.records.length})</summary>${table(['Record', 'State', ''], t.records.map((r) => `<tr>${td(says(KIND[r.object_type] ?? words(r.object_type)))}${td(says(words(r.state)))}${td(r.needs_check ? says('The assistant has to check it again') : '')}</tr>`))}</details>` : '')
    + (steps.length ? `<details><summary>Steps outside this system (${steps.length})</summary>${table(['Step', 'State', 'Result'], steps.map(step))}</details>` : '')
    + `<details><summary>History</summary>${table(['When', 'What', 'Assistant'], (t.history ?? []).map((h) => `<tr>${td(e(when(h.at)))}${td(says(EVENT[h.event] ?? words(h.event)))}${td(h.host_label ? data(h.host_label) : '')}</tr>`))}</details>`
    + `<details><summary>Limits</summary><p><span>Writing calls</span>: ${e(b.calls_used)} / ${e(b.calls_max)}. <span>Further attempts</span>: ${e(b.retries_used)} / ${e(b.retries_max)}.</p></details>`;
}

const BUDGET = { calls: 'Most writing calls', minutes: 'Most minutes', retries: 'Most further attempts' };
const gone = (now, then) => (then ?? []).filter((x) => !(now ?? []).includes(x));
function skillsHtml(ctx, skills, templates, deltas) {
  const host = skills.filter((s) => s.spec?.kind === 'HOST');
  const packs = templates.filter((t) => t.enabled && t.spec?.kind === 'HOST');
  const active = (key) => host.find((s) => s.skill_key === key && s.status === 'ACTIVE');
  const missing = packs.filter((t) => active(t.key)?.spec.version !== t.spec.version);
  const drafts = host.filter((s) => s.status === 'DRAFT' && deltas[s.skill_version_id]);
  const row = (t) => { const a = active(t.key); return `<tr>${td(skillName(t.key))}${td(a ? `<span>In use: version ${e(a.version_no)}</span>` : says('Not in use yet'))}${td(`<details><summary>What the assistant is told</summary><p translate="no">${e((a ?? t).spec.instructions)}</p></details>`)}</tr>`; };
  const draft = (s) => {
    const a = active(s.skill_key)?.spec;
    const part = (label, x) => (x.length ? `<li><span>${label}</span>: ${data(x.join(', '))}</li>` : '');
    const limits = (b) => Object.entries(BUDGET).filter(([k]) => b[k] !== undefined).map(([k, label]) => `<li><span>${label}</span>: ${e(b[k])}</li>`).join('');
    return `<section class="card"><h3>${skillName(s.skill_key)}, <span>version ${e(s.version_no)}</span></h3><p>An AI assistant wrote this version. It is used only after you put it into use.</p><ul>`
      + `${part('Tools added', gone(a?.tools, s.spec.tools))}${part('Tools taken away', gone(s.spec.tools, a?.tools))}${limits(s.spec.budget ?? {})}</ul>`
      + `<details${a?.instructions === s.spec.instructions ? '' : ' open'}><summary>What the assistant is told</summary><p translate="no">${e(s.spec.instructions)}</p></details>`
      + `${ctx.form('skill', `${hidden('skill_version_id', s.skill_version_id)}${hidden('delta_sha256', deltas[s.skill_version_id])}`, 'Check it and put it into use', 'yes', true)}</section>`;
  };
  return `<h2 id="packages">How the assistants work</h2>${table(['Kind of work', 'State', ''], packs.map(row))}`
    + (missing.length ? `<p>${missing.length} packages of this release are not in use. An AI assistant can begin a task only with a package in use.</p>${ctx.form('packages', '', 'Check them and put them into use', 'yes')}` : '')
    + drafts.map(draft).join('');
}

function linesHtml(st) {
  const lines = st.lines ?? [];
  return `<h2 id="instructions">Your instructions</h2><p>Every AI assistant gets these lines. They come from the requirements you gave; tell an assistant to add or end one. They give no permission.</p><p><span>Version ${e(st.version)}</span></p>`
    + (lines.length ? table(['Number', 'What you want', 'For'], lines.map((l) => `<tr>${td(e(l.requirement_no))}${td(data(l.text))}${td(says(l.scope === 'ALL_COMPANIES' ? 'All companies' : 'This company'))}</tr>`)) : '<p>No line is active.</p>');
}

// The page. st: the answers of task_list or task_get, skill_list, skill_template_list, skill_delta of each draft, instructions_get
export function tasksHtml(st, csrf, cid, company = '') {
  const bad = Object.entries(st).find(([k, r]) => k !== 'steps' && r && r.ok === false)?.[1];  // a company without a fiscal year has no steps
  if (bad) return { status: bad.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(taskRefusal(bad))}</p>` };
  const ctx = { id: e(cid), of: (t) => `${hidden('task_id', t.task_id)}${hidden('task_version', t.task_version)}`,
    form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/tasks/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>` };
  if (st.task) return { status: 200, body: taskHtml(ctx, st.task) };
  const list = st.list.work_tasks ?? [];
  return { status: 200, body: `<p>Your AI assistants work in tasks. One assistant can hand a task to another; this page shows how far it is and what you have to say.</p>${needsHtml(ctx, list)}${stepsHtml(st.steps, company, cid)}${listHtml(ctx, list)}${skillsHtml(ctx, st.skills.skills ?? [], st.templates.templates ?? [], st.deltas ?? {})}${linesHtml(st.lines)}` };
}

// what the page asks for, as part of its one request: one task, or the list
export function tasksReads(url) {
  const id = url.searchParams.get('task');
  if (id !== null) return UUID_RE.test(id) ? [['task', 'task_get', { task_id: id }]] : [];
  return [['list', 'task_list'], ['skills', 'skill_list'], ['templates', 'skill_template_list'], ['lines', 'instructions_get'], ['steps', 'ai_steps', {}, 'FY']];
}
export async function tasksRead(url, cid, call) {
  const id = url.searchParams.get('task');
  if (id !== null) return { task: UUID_RE.test(id) ? await call('task_get', { company_id: cid, task_id: id }) : { ok: false, code: 'E-NOT-FOUND' } };
  const [list, skills, templates, lines] = await Promise.all([call('task_list', { company_id: cid }), call('skill_list', { company_id: cid }), call('skill_template_list', { company_id: cid }), call('instructions_get', { company_id: cid })]);
  const deltas = {};
  for (const s of (skills.skills ?? []).filter((x) => x.status === 'DRAFT' && x.spec?.kind === 'HOST').slice(-20)) {
    const d = await call('skill_delta', { company_id: cid, skill_version_id: s.skill_version_id });
    if (d.ok) deltas[s.skill_version_id] = d.delta_sha256;
  }
  return { list, skills, templates, lines, deltas };
}

// ------------------------------------------------------------------------------------------------------ actions
const task = (f) => ({ task_id: get(f, 'task_id'), task_version: Number(get(f, 'task_version')) });
const some = (f, k) => (get(f, k) ? { [k]: get(f, k) } : {});
const ACTIONS = {
  answer: (f) => ({ tool: 'task_restart', input: { ...task(f), answer: get(f, 'answer') }, say: (r) => `Your answer is recorded. Tell your AI assistant: go on with task ${r.task_no}.` }),
  restart: (f) => ({ tool: 'task_restart', input: task(f), say: (r) => `The task is open again. Tell your AI assistant: go on with task ${r.task_no}.` }),
  stop: (f) => ({ tool: 'task_cancel', input: { ...task(f), ...some(f, 'reason') }, say: () => 'The task is stopped. What it made stays, and nothing more is written for it.' }),
  step: (f) => ({ tool: 'task_operation', input: { task_id: get(f, 'task_id'), key: get(f, 'key'), state: get(f, 'state') || 'NONE', evidence: get(f, 'evidence') }, say: () => 'It is recorded how the step ended.' }),
  packages: () => ({ tool: 'skill_release_activate', input: {}, say: () => 'The packages of this release are checked and in use.' }),
};

// One form of the page. deps: { call(tool, input) } -> { view, text, ok }
export async function tasksPost(action, form, cid, { call }) {
  const id = get(form, 'task_id');
  const view = UUID_RE.test(id) ? `?task=${id}` : '';
  if (action === 'skill') {  // the test of exactly this version, then the change the user saw
    const skill = { company_id: cid, skill_version_id: get(form, 'skill_version_id') };
    const t = await call('skill_test', skill);
    const r = t.ok && t.passed ? await call('skill_activate', { ...skill, delta_sha256: get(form, 'delta_sha256') }) : t.ok ? { code: 'E-SKILL-TEST' } : t;
    return { view, ok: r.ok === true, text: r.ok ? 'The package is checked and in use.' : `Not done: ${taskRefusal(r)}.` };
  }
  if (!Object.hasOwn(ACTIONS, action)) return null;
  const a = ACTIONS[action](form);
  const r = await call(a.tool, { company_id: cid, ...a.input });
  return { view, ok: r.ok === true, text: r.ok ? a.say(r) : `Not done: ${taskRefusal(r)}.` };
}
