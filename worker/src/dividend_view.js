// The page "Dividends" (TFAI-DEC-NEXT-007; R-130, R-183, R-273; F-507, F-514, F-522 to F-527): the amount that is possible today with its three limits and their parts, a plan that the holder of
// the company accepts, the draft of the resolution, the dividends that were declared, and their payment. Every figure comes from the database (dividend_run.sql, dividend_act.sql); the page counts nothing.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { DIVIDEND_STEPS } from './role_view.js';
import { formTools, kept, link } from './trade_view.js';
import { OFFLINE, dateField, pdfHtml, press } from './paper_view.js';
import { settleRefusal } from './settle_view.js';
import { entryLink } from './entry_view.js';
import { facts, reasonField, tick } from './entry_form.js';
import { driveFile } from './files_view.js';
import { reportLink } from './report_view.js';
import { aheadLink } from './pack_view.js';

export const DIVIDEND_TITLE = 'Dividends';
const STAGE = { OFFERED: ['Waits for acceptance', 'waiting'], PROPOSED: ['Proposed', 'waiting'], DECLARED: ['Declared', 'waiting'], PAYABLE: ['Payable', 'waiting'], PAID: ['Paid', 'waiting'], VERIFIED: ['Verified', 'accepted'], WITHDRAWN: ['Withdrawn', 'rejected'] };
const WAY = ['PROPOSED', 'DECLARED', 'PAYABLE', 'PAID', 'VERIFIED'];
const KIND = { NOT_ELIGIBLE: 'Not eligible', ELIGIBLE: 'Eligible' };
const LIMIT = {
  EARNED: ['Earnings that can be given out', 'What the company earned and kept, less the income tax that is not in the books.'],
  SOLVENT: ['Assets less debts and share capital', 'What the assets are worth has to cover the debts and the share capital after the payment.'],
  CASH: ['Cash that is free', 'Bank and cash, less the payments that are known for the months ahead.'],
};
const AHEAD = { BILL: 'Open bills', CARD: 'Credit cards', WAGES: 'Wages', STAFF: 'Owed to employees', REMITTANCE: 'Payroll deductions', HST: 'GST/HST', TAX: 'Income tax', OTHER_TAX: 'Other taxes', LOAN: 'Loan payments', RECURRING: 'Recurring costs', DIVIDEND: 'Dividends declared and not paid' };
const STANDS = {
  OFFERED: 'This plan was prepared, but nobody has accepted it. Nothing stands in the register or in the books.', PROPOSED: 'The plan is accepted. Nothing stands in the register or in the books before the resolution is signed and entered here.',
  DECLARED: 'The resolution is signed. The company owes this amount to its shareholders until it is paid.', PAYABLE: 'The day of payment has come. Pay each person from your own bank.', PAID: 'Every share is paid. At least one payment still has to be looked at.',
  VERIFIED: 'Resolution, bank and register agree on amount, day and person.', WITHDRAWN: 'This plan has no effect any more.',
};
const DONE = { propose: 'The plan is saved. The person who holds the company accepts it or not.', accept: 'The plan is accepted. The draft of the resolution is being made.', declare: 'The dividend is declared. It stands in the register and in the books.', check: 'The payment is marked as checked.', withdraw: 'It is withdrawn.', paper: 'The draft of the resolution is being made again.', same: 'Nothing was changed.' };
const STATE = { OFFERED: 'the plan is not accepted yet', PROPOSED: 'the plan is accepted, but the dividend is not declared yet', DECLARED: 'the dividend is declared already', WITHDRAWN: 'it was withdrawn' };
const CODES = { 'E-STATE-TRANSITION': 'it was changed in the meantime. Look at it again and press once more' };
export const dividendRefusal = (r) => (r?.code === 'E-DIVIDEND-STATE' ? (r.name ? `no bank line is linked to the share of ${r.name} yet` : STATE[r.state]) : r?.code === 'E-DIVIDEND-PAID' ? `${r.name} was paid already. Set the bank line free first` : CODES[r?.code]) ?? settleRefusal(r);
export const dividendLabels = () => [KIND, AHEAD, STANDS, DONE, STATE, CODES].flatMap((o) => Object.values(o)).concat(Object.values(STAGE).map((x) => x[0]), Object.values(LIMIT).flat(), [{ code: 'E-DIVIDEND-STATE', name: 'Synthetic person', state: 'DECLARED' }, { code: 'E-DIVIDEND-PAID', name: 'Synthetic person' }].map(dividendRefusal));

// ------------------------------------------------------------------------------------------------------ the address
const KEYS = ['id', 'part', 'months', 'value'];
export function dividendQuery(url) {
  const v = (k) => (url.searchParams.get(k) ?? '').trim();
  if (UUID_RE.test(v('id'))) return { id: v('id') };
  if (v('part') === 'declared') return { part: 'declared' };
  return Object.fromEntries(['months', 'value'].map((k) => [k, v(k).slice(0, 24)]).filter(([, x]) => x));
}
const address = (q) => { const p = new URLSearchParams(KEYS.filter((k) => q[k]).map((k) => [k, q[k]])); return p.size ? `?${p}` : ''; };
// what the page asks the database. A number of months that is none goes there as 0: the answer says what is wrong with it
export function dividendReads(url) {
  const q = dividendQuery(url);
  return [['dividends', 'dividend_get', { ...(q.id ? { id: q.id } : {}), ...(q.months ? { months: /^[0-9]{1,3}$/.test(q.months) ? Number(q.months) : 0 } : {}), ...(q.value ? { value: q.value } : {}) }]];
}

// ------------------------------------------------------------------------------------------------------ parts of the page
const cad = (n) => `CAD ${minor(n, 'CAD')}`;
const fig = (n) => `<span translate="no">${e(cad(n))}</span>`;
const chip = (stage) => { const [says, cls] = STAGE[stage] ?? STAGE.OFFERED; return `<span class="state ${cls}">${says}</span>`; };
const faultText = (t, name) => (t.fault.has(name) ? `<p class="msg" id="m-${name}">${e(t.fault.get(name))}</p>` : '');
const tabs = (ctx) => `<nav class="parts" aria-label="Parts of this page">${[['', 'Plan'], ['declared', 'Dividends declared']].map(([part, says]) => `<a href="${e(ctx.at({ part }))}"${(ctx.q.part ?? '') === part && !ctx.q.id ? ' aria-current="page"' : ''}>${says}</a>`).join('')}</nav>`;
const form = (ctx, step, body, more = '') => `<form method="post" action="/app/dividends/${step}"${more}>${ctx.head}${body}</form>`;
const checked = ' data-form autocomplete="off" novalidate';
const numberOf = (x) => `<span>Dividend</span> <span translate="no">${e(x.no)}</span>`;

// the three limits with their parts: a part of the books opens its figure in the balance sheet of that day, a payment that lies ahead its lines further down, the tax the internal report that counts it
// ahead: the page that holds the lines of those payments ('' is this one), or null for figures of an earlier day
function limitsHtml(ctx, l, ahead = null) {
  const lowest = Math.min(...l.tests.map((x) => Number(x.minor)));
  const to = (p) => (p.line !== undefined ? reportLink(ctx.base, { report: 'BALANCE_SHEET', span: 'DAYS', to: l.day, ...(p.line ? { line: p.line, col: 'v' } : {}) }) : p.kind && ahead !== null ? `${ahead}#ahead-${p.kind.toLowerCase()}` : p.says === 'Income tax that is not in the books' ? aheadLink(ctx.base, 'TAX') : '');
  const row = (p) => `<dt>${to(p) ? `<a href="${e(to(p))}">${e(p.says)}</a>` : e(p.says)}</dt><dd translate="no">${e(minor(p.minor, 'CAD'))}</dd>`;
  return `<div class="cards limits">${l.tests.map((x) => `<section class="card"><h3>${LIMIT[x.key][0]}</h3><p class="hint">${LIMIT[x.key][1]}</p><dl class="sums">${x.parts.map(row).join('')}<dt class="total">Possible by this limit</dt><dd class="total" translate="no">${e(minor(x.minor, 'CAD'))}</dd></dl>${Number(x.minor) <= 0 ? '<p><span class="state rejected">Stops a dividend</span></p>' : Number(x.minor) === lowest ? '<p><span class="state waiting">The lowest counts</span></p>' : ''}</section>`).join('')}</div>`;
}
const notesHtml = (l) => (l.notes?.length ? `<section class="part"><h3>What these figures do not know</h3><ul class="log">${l.notes.map((x) => `<li><span>${e(x)}</span></li>`).join('')}</ul></section>` : '');
// the payments of the months ahead, in the groups of the limit "Cash that is free"
function aheadHtml(ctx, l) {
  const groups = (l.tests.find((x) => x.key === 'CASH')?.parts ?? []).filter((p) => p.kind);
  const source = (x) => (x.entry_no ? entryLink(ctx.base, { id: String(x.entry_no) }) : aheadLink(ctx.base, x.kind, x.ref));
  const name = (x) => [x.party, x.kind === 'BILL' ? x.ref : ''].filter(Boolean).join(' · ');
  const row = (x) => `<tr><td>${e(x.day)}</td><td>${name(x) ? data(name(x)) : ''}</td><td>${x.late ? '<span class="state rejected">Overdue</span>' : x.est ? '<span>Estimate</span>' : '<span>Known</span>'}</td><td class="num" translate="no"><a href="${e(source(x))}">${e(minor(x.minor, 'CAD'))}</a></td></tr>`;
  const group = (p) => `<tr class="rh" id="ahead-${p.kind.toLowerCase()}"><td colspan="3"><span>${AHEAD[p.kind] ?? e(p.says)}</span></td><td class="num" translate="no">${e(minor(-Number(p.minor), 'CAD'))}</td></tr>${l.items.filter((x) => x.kind === p.kind && x.side === 'OUT').map(row).join('')}`;
  return `<section class="part" id="ahead"><h2>Payments up to <span translate="no">${e(l.to)}</span></h2><p class="hint">What is overdue counts as well. Money that customers still owe is not counted, because it has not arrived.</p>${groups.length ? `<table class="report"><tr><th>Day</th><th>Name</th><th>State</th><th class="num">Amount</th></tr>${groups.map(group).join('')}</table>` : '<p>No payment is known for these months.</p>'}</section>`;
}
// the count of today: the amount, or the limits that stop a dividend
function possibleHtml(l) {
  const stops = l.tests.filter((x) => l.failed.includes(x.key));
  return `<p class="lead-figure"><span>The amount that is possible today</span> <b translate="no">${e(cad(l.possible))}</b></p>`
    + (stops.length ? `<div class="notice bad"><p><b>No dividend is possible today.</b></p>${stops.map((x) => `<p><span>${LIMIT[x.key][0]}:</span> ${fig(x.minor)}</p>`).join('')}</div>` : '');
}
const askHtml = (ctx, r) => {
  const t = formTools({ faults: r.faults ?? [] }, { months: ctx.q.months ?? r.form.months, value: ctx.q.value ?? r.form.value }, 'q-');
  return `<section class="record report-ask"><form method="get" action="${ctx.base}/dividends" class="fields" data-form="ask" novalidate>${countFields(t)}<div class="field go"><button class="quiet">${icon('refresh')}Count again</button></div></form></section>`;
};
const countFields = (t) => t.line('months', 'Months ahead whose payments stay covered', 2, { check: 'MONTHS', mode: 'numeric', hint: '1 to 12' }) + t.line('value', 'Lower value of the assets', 24, { check: 'AMOUNT', mode: 'decimal', hint: 'Only when they could not be sold for the value in the books. Empty means the value in the books.' });

// ------------------------------------------------------------------------------------------------------ a plan
// the persons and the number of their shares. One person without a number gets the whole amount, so there is nothing to ask
function sharesHtml(t, people) {
  const row = (p, i) => {
    const name = `shares_${i + 1}_number`;
    return `<li class="share${t.fault.has(name) ? ' bad' : ''}"><label for="t-${name}"><b translate="no">${e(p.name)}</b></label><span class="open">${hidden(`shares_${i + 1}_item`, p.item)}</span><input type="text" ${t.attrs(name, { check: people.length > 1 ? 'NEED:shares SHARES' : 'SHARES', mode: 'decimal' })} maxlength="20" autocomplete="off" value="${e(t.was(name))}">${t.fault.has(name) ? `<span class="msg" id="m-${name}">${e(t.fault.get(name))}</span>` : ''}</li>`;
  };
  const one = people.length === 1 && !people[0].number && !t.fault.has('shares_1_number');
  return `<section class="part" id="shares"><h3>Shareholders and their shares</h3>${!people.length ? '<p>No shareholder stands in the registers.</p>' : one ? `<p>${data(people[0].name)} <span>gets the whole amount.</span></p>` : `<p class="hint">The amount is divided by the number of shares. Enter 0 for a person who gets nothing.</p><ul class="shares">${people.map(row).join('')}</ul>`}${faultText(t, 'shares')}</section>`;
}
// x: the record that is changed, or nothing; stored: what stands in the form; open: months and lower value can be changed in the form itself
function planHtml(ctx, r, l, stored, { record = null } = {}) {
  const mine = ctx.typed?.form === 'plan' ? ctx.typed : null;
  const people = r.people ?? [];
  const t = formTools(mine, { ...stored, ...Object.fromEntries(people.map((p, i) => [`shares_${i + 1}_number`, p.number ?? ''])) });
  const grip = Math.max(0, Number(r.grip ?? 0));
  const eligible = grip > 0 || t.was('designation') === 'ELIGIBLE';
  const shown = new Set(['amount', 'class', 'designation', 'pay_day', 'sure', 'shares', ...people.map((_, i) => `shares_${i + 1}_number`), ...(record ? ['months', 'value'] : [])]);
  const others = [...t.fault].filter(([k]) => !shown.has(k)).map(([, says]) => `<p class="notice warn"><span>${e(says)}</span></p>`).join('');
  // the lower value as it was asked for, in the form of every other amount; what is no amount stays as it was typed
  const typedValue = t.was('value').replace(/[ ,]/g, '');
  const value = /^[0-9]{1,12}(\.[0-9]{1,2})?$/.test(typedValue) ? minor(Math.round(Number(typedValue) * 100), 'CAD') : t.was('value') || (l ? minor(l.assets, 'CAD') : '');
  const ids = record ? hidden('id', record.id) + hidden('version_no', record.version_no) : hidden('new_id', mine?.values?.new_id?.[0] || crypto.randomUUID()) + hidden('months', stored.months ?? '') + hidden('value', stored.value ?? '');
  return form(ctx, ctx.holder ? 'accept' : 'propose', `${OFFLINE}${others}${ids}<section class="part"><div class="fields">${t.line('amount', 'Amount of the dividend in CAD', 24, { check: 'AMOUNT:above', mode: 'decimal', hint: l ? `At most ${e(cad(l.possible))}` : '' })}`
    + `${dateField(t, 'pay_day', 'Day of payment', { check: 'NEED:payday' })}${t.line('class', 'Class of shares', 60)}${t.choose('designation', 'Kind of dividend', [['NOT_ELIGIBLE', KIND.NOT_ELIGIBLE], ...(eligible ? [['ELIGIBLE', KIND.ELIGIBLE]] : [])], { hint: grip > 0 ? `Eligible is possible up to ${e(cad(grip))}, the balance of the general rate income pool (GRIP).` : 'Eligible is possible when the CPA has entered a balance of the general rate income pool (GRIP).' })}${record ? countFields(t) : ''}</div></section>`
    + `${sharesHtml(t, people)}<section class="part${t.fault.has('sure') ? ' bad' : ''}">${tick('sure', t.was('sure') === 'YES' && !!mine, record ? 'The assets could be sold for at least the value that is entered here, or for the value in the books when nothing is entered.' : `The assets could be sold for at least CAD ${e(value)}.`)}${faultText(t, 'sure')}</section>`
    + `<div class="save"><button>${icon(ctx.holder ? 'yes' : 'save')}${ctx.holder ? 'Accept the plan' : 'Save the plan'}</button></div><p class="hint">${ctx.holder ? 'The draft of the resolution is made from it. Nothing is booked and nothing is paid.' : 'The person who holds the company accepts it or not.'}</p>`, checked);
}
const rowOf = (ctx, x) => `<li><a href="${e(ctx.at({ id: x.id }))}"><b>${numberOf(x)}</b><span class="sum" translate="no">${e(cad(x.minor))}</span><small><span>${e(x.declared_on ?? x.pay_day)}</span> ${chip(x.stage)}</small></a></li>`;
const listHtml = (ctx, title, rows) => (rows.length ? `<section class="part"><h2>${title}</h2><ul class="records">${rows.map((x) => rowOf(ctx, x)).join('')}</ul></section>` : '');
function startHtml(ctx, r) {
  const open = r.plans.filter((x) => ['OFFERED', 'PROPOSED'].includes(x.stage));
  const gone = r.plans.filter((x) => x.stage === 'WITHDRAWN');
  const lists = listHtml(ctx, 'Plans that wait', open);
  const old = gone.length ? `<details class="part"><summary><h3>Withdrawn</h3></summary><ul class="records">${gone.map((x) => rowOf(ctx, x)).join('')}</ul></details>` : '';
  const lead = '<p class="lead">How much the company can give to its shareholders today, counted from its books. The system never pays.</p>';
  if (r.stop) return `${lead}<p class="notice"><span>${e(r.stop)}</span>${/not kept here/.test(r.stop) ? ` <a href="${ctx.base}/change">Change to own books</a>` : /no fiscal year/.test(r.stop) ? ` <a href="${ctx.base}/settings">Open the settings</a>` : ''}</p>${lists}${old}`;
  const l = r.limits;
  const plan = Number(l.possible) > 0 ? `<section class="record"><h2>New plan</h2>${planHtml(ctx, r, l, r.form)}</section>` : '';
  const none = r.people.length ? '' : `<p class="notice warn"><span>No shareholder stands in the registers.</span> <a href="${ctx.base}/registers">Open the registers</a></p>`;
  return `${lead}${possibleHtml(l)}${lists}${askHtml(ctx, r)}${limitsHtml(ctx, l, '')}${notesHtml(l)}${none}${plan}${aheadHtml(ctx, l)}${old}`
    + `<section class="part"><h3>What is not counted</h3><p class="hint">The second and the third limit follow section 38(3) of the Business Corporations Act (Ontario). Ask the CPA or a lawyer when the company was formed under another law.</p><p class="hint">The personal income tax of the shareholders is not counted. A capital dividend needs an election at the CRA first; the CPA does that.</p></section>`;
}

// ------------------------------------------------------------------------------------------------------ what was declared
function declaredHtml(ctx, r) {
  const list = r.plans.filter((x) => ['DECLARED', 'PAYABLE', 'PAID', 'VERIFIED'].includes(x.stage));
  const others = r.others.length ? `<section class="part"><h2>From the registers</h2><p class="hint">Dividends that were entered by hand or taken over. They have no plan here.</p><table class="report"><tr><th>Name</th><th>Declared</th><th>Paid</th><th class="num">Amount</th></tr>${r.others.map((x) => `<tr><td>${data(x.name ?? '')}</td><td>${e(x.declared_on ?? '')}</td><td>${e(x.paid_on ?? '')}</td><td class="num" translate="no">${e(minor(x.minor, 'CAD'))}</td></tr>`).join('')}</table><p class="row">${link(`${ctx.base}/registers`, 'Open the registers', 'registers')}</p></section>` : '';
  return `<p class="lead">A dividend stands here from the day on which its signed resolution was entered.</p>${list.length ? `<ul class="records">${list.map((x) => rowOf(ctx, x)).join('')}</ul>` : `<p>No dividend was declared from a plan yet.</p><p class="row">${link(ctx.at({}), 'Open the plan', 'link')}</p>`}${others}`;
}

// ------------------------------------------------------------------------------------------------------ one dividend
function wayHtml(stage) {
  const at = WAY.indexOf(stage);
  return `<ol class="way" aria-label="States of a dividend">${WAY.map((k, i) => `<li${i <= at ? ' class="done"' : ''}${i === at ? ' aria-current="step"' : ''}><span class="at"><b aria-hidden="true">${i <= at ? icon('yes') : i + 1}</b><span>${STAGE[k][0]}</span><span class="vh">${i <= at ? 'Done' : 'Open'}</span></span></li>`).join('')}</ol>`;
}
// the limits counted again with the figures of today: a warning when they are below what is still to be paid
function nowHtml(ctx, x) {
  const l = x.now;
  if (!l) return '';
  const plan = x.stage === 'OFFERED' || x.stage === 'PROPOSED';
  const open = plan ? x.minor : x.open;
  const says = l.enough ? '<p class="notice ok"><span>Counted again today: the amount is still possible.</span></p>'
    : `<div class="notice bad"><p><b>Counted again today, this dividend is too high.</b></p><p><span>Possible today:</span> ${fig(l.possible)}</p><p><span>To be paid:</span> ${fig(open)}</p><p>${plan ? 'Change the amount, or do not take the plan.' : 'The company has to be able to pay its debts on the day of payment as well. Decide with the CPA whether to wait.'}</p></div>`;
  return `<section id="now">${says}<details class="part"${l.enough ? '' : ' open'}><summary><h3>The limits of today</h3></summary>${limitsHtml(ctx, l, ctx.at({ months: x.content.months, value: x.content.value }))}${notesHtml(l)}</details></section>`;
}
function personsHtml(ctx, x) {
  const paid = ['DECLARED', 'PAYABLE', 'PAID', 'VERIFIED'].includes(x.stage);
  const why = (s) => [s.names === false ? 'The bank line does not name this person.' : '', s.in_time === false ? 'The day of the bank line is far from the day of payment.' : ''].filter(Boolean).map((w) => `<span>${w}</span>`).join(' ');
  const state = (s) => {
    const entry = s.paid_entry_no ? ` <a href="${e(entryLink(ctx.base, { id: String(s.paid_entry_no) }))}">Open the transaction</a>` : '';
    if (!s.line) return s.paid_on ? `<p class="hint"><span>Entered as paid on ${e(s.paid_on)}. No bank line proves it yet.</span>${entry}</p>` : '<p class="hint">Not paid yet</p>';
    const line = `<p class="hint"><span>${e(s.paid_on ?? '')}</span> ${data(s.bank_says ?? '')}${entry}</p>`;
    if (s.checked) return `${line}<p class="hint"><span>Checked</span> ${s.checked.by ? data(s.checked.by) : ''} ${e(when(s.checked.at))}</p>`;
    return s.agrees ? line : `${line}<div class="notice warn"><p>${why(s)}</p>${form(ctx, 'check', `${hidden('id', x.id)}${hidden('version_no', x.version_no)}${hidden('n', s.n)}${press('It is this payment', 'yes')}`)}</div>`;
  };
  const mark = (s) => (!paid ? '' : s.agrees ? '<span class="state accepted">Verified</span>' : s.line ? '<span class="state waiting">Paid</span>' : '<span class="state waiting">Open</span>');
  const changed = (s) => (s.register === 'CHANGED' ? `<p class="notice warn"><span>The entry in the register was changed by hand. It differs from this dividend.</span> <a href="${ctx.base}/registers">Open the registers</a></p>` : '');
  return `<section class="part" id="persons"><h3>Shareholders</h3><ul class="wait-lines">${(x.shares ?? []).map((s) => `<li class="wait-line"><div class="line-top"><b translate="no">${e(s.name)}</b><span class="sum" translate="no">${e(cad(s.minor))}</span></div><div class="line-top">${s.number ? `<small><span>Shares:</span> <span translate="no">${e(s.number)}</span></small>` : '<small>The whole amount</small>'}${mark(s)}</div>${paid ? state(s) : ''}${changed(s)}</li>`).join('')}</ul>`
    + `${['DECLARED', 'PAYABLE'].includes(x.stage) ? `<p>The system never pays. Pay from your own bank. When the line of the statement is confirmed, this dividend is offered for it.</p><p class="row">${link(entryLink(ctx.base, { state: 'clarify' }), 'Transactions to be clarified', 'banking')}</p>` : ''}</section>`;
}
function declareHtml(ctx, r, x) {
  const mine = ctx.typed?.form === 'declare' ? ctx.typed : null;
  const t = formTools(mine, { pay_day: x.pay_day }, 'd-');
  const files = r.documents ?? [];
  const anyway = t.fault.has('anyway') || t.was('anyway') === 'YES' ? `<div class="field wide${t.fault.has('anyway') ? ' bad' : ''}">${t.fault.has('anyway') ? `<span class="msg" id="m-d-anyway">${e(t.fault.get('anyway'))}</span>` : ''}${tick('anyway', t.was('anyway') === 'YES', 'Enter the resolution as it was signed.')}</div>` : '';
  const why = t.fault.has('reason') || mine?.values?.reason ? t.wrap('reason', 'Reason', `<input type="text" ${t.attrs('reason', { check: 'NEED:why' })} maxlength="400" autocomplete="off" value="${e(t.was('reason'))}">`, { wide: true }) : '';
  const shown = new Set(['declared', 'pay_day', 'source', 'anyway', 'reason']);
  const others = [...t.fault].filter(([k]) => !shown.has(k)).map(([, says]) => `<p class="notice warn"><span>${e(says)}</span></p>`).join('');
  return `<section class="part" id="declare"><h3>Enter the signed resolution</h3><p>The directors sign the resolution. Put the signed file into the Inbox; then enter its day here. Only this writes the register and the books.</p><p class="row">${link(`${ctx.base}/inbox`, 'Inbox', 'inbox')}</p>`
    + form(ctx, 'declare', `${OFFLINE}${others}${hidden('id', x.id)}${hidden('version_no', x.version_no)}<div class="fields">${dateField(t, 'declared', 'Day of the signed resolution', { check: 'NEED:declared' })}${dateField(t, 'pay_day', 'Day of payment', { check: 'NEED:payday' })}`
      + `${t.choose('source', 'File with the signed resolution', [['', 'Choose a file'], ...files.map((f) => [f.source_id, `${f.name} (${f.day})`, true])], { check: 'NEED:signed', hint: files.length ? 'A file that is already in the system' : 'No file is here yet.', wide: true })}${anyway}${why}</div><div class="save"><button>${icon('yes')}Declare the dividend</button></div>`, checked) + '</section>';
}
function withdrawHtml(ctx, x) {
  if (x.stage === 'WITHDRAWN' || (x.shares ?? []).some((s) => s.line || s.paid_on)) return '';
  const offered = x.stage === 'OFFERED';
  const mine = ctx.typed?.form === 'withdraw' ? ctx.typed : null;
  const t = formTools(mine, {}, 'w-');
  const says = ['OFFERED', 'PROPOSED'].includes(x.stage) ? 'The plan stays readable, but it has no effect any more.' : 'The entry in the books is taken back and the register follows. Do this only when the resolution was entered by mistake.';
  return `<details class="part" id="withdraw"${mine ? ' open' : ''}><summary><h3>${offered ? 'Do not take this plan' : 'Withdraw'}</h3></summary><p>${says}</p>${form(ctx, 'withdraw', `${hidden('id', x.id)}${hidden('version_no', x.version_no)}${offered ? '' : `<div class="fields">${reasonField(t, mine ? t.was('reason') : '')}</div>`}<div class="row">${press(offered ? 'Do not take this plan' : 'Withdraw', 'no')}</div>`, checked)}</details>`;
}
function paperHtml(ctx, r, x) {
  if (x.stage === 'OFFERED') return '';
  const again = x.stage === 'PROPOSED' ? form(ctx, 'paper', `${hidden('id', x.id)}${press('Make the PDF again', 'refresh')}`) : '';
  const pdf = x.paper || x.stage === 'PROPOSED' ? pdfHtml({ output: x.paper, desk: x.paper?.state === 'WRITTEN' ? undefined : r.desk }, ctx.at({ id: x.id }), { again, follow: 'The draft follows as soon as this is settled.', wait: 'The draft of the resolution is being made.' }) : '';
  const signed = x.source ? `<p><span>Signed resolution:</span> ${driveFile(r.originals?.[x.source.source_id]?.file_id, r.originals?.[x.source.source_id]?.name ?? x.source.name)}</p>` : '';
  return pdf || signed ? `<section class="part" id="paper"><h3>Resolution</h3>${signed}${pdf ? `<div class="row">${pdf}</div><p class="hint">The draft has no effect before it is signed. Have the CPA or a lawyer check it.</p>` : ''}</section>` : '';
}
function recordHtml(ctx, r) {
  const x = r.record;
  const c = x.content;
  const plan = x.stage === 'OFFERED' || x.stage === 'PROPOSED';
  const stored = { amount: minor(x.minor, 'CAD'), pay_day: x.pay_day, class: c.class, designation: c.designation, months: c.months, value: c.value ?? '' };
  const change = plan && (ctx.holder || x.stage === 'OFFERED') ? (x.stage === 'OFFERED' ? `<section class="part" id="plan"><h3>${ctx.holder ? 'Accept this plan' : 'Change this plan'}</h3>${planHtml(ctx, r, x.now, stored, { record: x })}</section>` : `<details class="part" id="plan"${ctx.typed?.form === 'plan' ? ' open' : ''}><summary><h3>Change the plan</h3></summary>${planHtml(ctx, r, x.now, stored, { record: x })}</details>`) : '';
  const list = (x.history ?? []).map((h) => `<li><span>${when(h.at)}</span> ${h.by ? data(h.by) : ''} ${chip(h.state)} ${fig(h.minor)}${h.declared_on ? ` <span>${e(h.declared_on)}</span>` : ''}${h.reason ? `<br><span>Reason:</span> ${data(h.reason)}` : ''}</li>`).join('');
  return `<p class="back">${link(ctx.at(plan || x.stage === 'WITHDRAWN' ? {} : { part: 'declared' }), 'Back to the list', 'back')}</p><section class="record"><h2>${numberOf(x)} ${chip(x.stage)}</h2><p>${STANDS[x.stage]}</p>${x.stage === 'WITHDRAWN' ? '' : wayHtml(x.stage)}`
    + facts([['Amount', fig(x.minor)], ['Still to be paid', Number(x.open) ? fig(x.open) : ''], ['Class of shares', data(c.class)], ['Kind of dividend', `<span>${KIND[c.designation] ?? ''}</span>`], ['Day of the resolution', e(x.declared_on ?? '')], ['Day of payment', e(x.pay_day)], ['Entry in the books', x.entry_no ? `<a translate="no" href="${e(entryLink(ctx.base, { id: String(x.entry_no) }))}">${e(x.entry_no)}</a>` : '']], 'facts-of')
    + `${nowHtml(ctx, x)}${personsHtml(ctx, x)}${paperHtml(ctx, r, x)}${x.stage === 'PROPOSED' ? declareHtml(ctx, r, x) : ''}${change}${withdrawHtml(ctx, x)}`
    + `${x.limits ? `<details class="part"><summary><h3>The limits when the plan was counted</h3></summary><p class="hint"><span>Counted on ${e(x.limits.day)}</span></p>${limitsHtml(ctx, x.limits)}${notesHtml(x.limits)}</details>` : ''}<details class="part"><summary><h3>What happened</h3></summary><ul class="log">${list}</ul></details></section>`;
}

// ------------------------------------------------------------------------------------------------------ the page
// r: the answer of dividend_get; q: the address; area: { csrf, lang, typed } of the page; typed: what stood in the form that was refused
export function dividendHtml(r, cid, q, area) {
  const base = `/app/c/${e(cid)}`;
  const ctx = { ...area, q, base, at: (x) => `${base}/dividends${address(x)}`, head: hidden('csrf', area.csrf) + hidden('company_id', cid), holder: !!r?.holder };
  const end = '<script type="module" src="/app/assets/form.js"></script>';
  if (!r?.ok) return { status: 409, body: `${tabs(ctx)}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(dividendRefusal(r))}.</span></p><p class="row">${link(ctx.at({}), 'Back to the list', 'back')}</p>` };
  if (r.held) return { status: 200, body: `${tabs(ctx)}<p class="notice">The CPA plans the dividends of this company.</p>` };
  return { status: 200, body: `${tabs(ctx)}${q.id ? recordHtml(ctx, r) : q.part === 'declared' ? declaredHtml(ctx, r) : startHtml(ctx, r)}${end}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const whole = (form, k) => { const v = get(form, k); return /^[0-9]{1,7}$/.test(v) ? Number(v) : undefined; };
// the values of a plan as they were typed; the database says what is wrong with them
function planValues(form) {
  const shares = [];
  for (let n = 1; n <= 99 && form.has(`shares_${n}_item`); n += 1) shares.push({ item: get(form, `shares_${n}_item`), number: get(form, `shares_${n}_number`) });
  return { ...Object.fromEntries(['amount', 'class', 'designation', 'pay_day', 'months', 'value'].filter((k) => form.has(k)).map((k) => [k, get(form, k)])), ...(get(form, 'sure') ? { sure: 'YES' } : {}), ...(shares.length ? { shares } : {}) };
}
export async function dividendPost(step, form, cid, { call }) {
  if (!DIVIDEND_STEPS.includes(step)) return null;
  const id = get(form, 'id');
  const plan = step === 'propose' || step === 'accept';
  const reason = get(form, 'reason');
  const some = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined && v !== ''));
  const values = plan ? planValues(form) : step === 'declare' ? some({ declared: get(form, 'declared'), pay_day: get(form, 'pay_day'), source: get(form, 'source'), anyway: get(form, 'anyway') }) : null;
  const r = await call('dividend_do', { company_id: cid, action: step.toUpperCase(), ...some({ id, new_id: id ? '' : get(form, 'new_id'), version_no: step === 'paper' ? undefined : whole(form, 'version_no'), n: step === 'check' ? whole(form, 'n') : undefined, reason }), ...(values ? { values } : {}) });
  const here = address(id ? { id } : { months: get(form, 'months'), value: get(form, 'value') });
  if (r.ok) return { ok: true, text: r.outcome === 'UNCHANGED' ? DONE.same : DONE[step], view: address({ id: r.record?.id ?? id }) };
  const typed = { form: plan ? 'plan' : step, values: kept(form), faults: r.faults ?? [] };
  return { ok: false, text: r.code === 'E-FIELDS' ? 'Nothing was saved. Look at the marked fields.' : `Nothing was done: ${dividendRefusal(r)}.`, view: r.code === 'E-NOT-FOUND' ? '' : here, ...(step === 'check' || step === 'paper' ? {} : { typed }) };
}
