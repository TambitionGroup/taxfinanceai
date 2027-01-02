// The CPA area, one page (next version, design section 5): the papers of the year, its review and its return (cpa_papers_view.js,
// cpa_year_view.js, cpa_view.js) are put together here. The working papers part (Owner order of 2026-12-25): two buttons, one for the reports of the company, which are not for the tax
// return, and one for the tax forms. Each writes its files for one fiscal year to Google Drive; an earlier version stays.
// Below: the files, the comparison with the CPA's return and the letters of the CRA, and the working papers with their lines.
// Under the letters of the CRA stands the lock of the year. K3 decides and calculates; the page only forwards. Nothing is filed.
import { escapeHtml as e } from './util.js';
import { icon, poll, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { checkHtml, checkRefusal } from './check_view.js';
import { codesHtml, entriesHtml, setHtml, setRefusal } from './cpa_papers_view.js';
import { BLOCKED, cpaHtml } from './cpa_view.js';
import { comparedHtml, findingsHtml, noticeHtml, reviewHtml, YEAR_STAGE } from './cpa_year_view.js';
import { openLink } from './files_view.js';
import { lettersToHtml } from './letter_view.js';
import { reportsHtml } from './area_view.js';
import { text } from './invoice_view.js';
import { yearFields, yearName, yearOf } from './years.js';

const PART = {
  REPORTS: { folder: '50-Corp-Reports', title: 'Company reports', button: 'Generate the company reports', says: 'For the management of the company. They are not used for the tax return.', done: 'The company reports are ordered. They appear below as soon as they are written.' },
  TAX: { folder: '40-CPA-Worksheets', title: 'Tax forms', button: 'Generate the tax forms', says: 'The draft of the T2 return with its schedules and working papers, for review by the CPA. Nothing is filed.', done: 'The tax forms are ordered. They appear below as soon as they are written.' },
};
const STATE = { WRITTEN: 'Written', SUPERSEDED: 'Earlier version', REQUESTED: 'Being written', FAILED: 'Not written' };
const LOCK_CODES = { 'E-LOCK-NOT-FILED': 'the return of this year is not recorded as filed yet', 'E-LOCK-NO-NOTICE': 'the notice of assessment of the CRA is not recorded yet', 'E-LOCK-NOT-REVIEWED': 'the notice of the CRA is not reviewed yet; press "Read the letters and compare" first',
  'E-LOCK-OPEN': 'this year is not locked', 'E-LOCK-OTHER': 'only the person who locked this year, or the owner of the company, unlocks it', 'E-YEAR-LOCKED': 'this year is locked already', 'E-INPUT-TEXT': 'write the reason in a few words', 'E-INPUT-MISSING': 'write the reason in a few words' };
const lockRefusal = (r) => LOCK_CODES[r?.code] ?? checkRefusal(r);
const LOCKED = { LOCK: 'Locked', UNLOCK: 'Unlocked' };
export const paperLabels = () => [STATE, LOCK_CODES, LOCKED, ...Object.values(PART).map(({ title, button, says, done }) => ({ title, button, says, done }))].flatMap((x) => Object.values(x));

const FILE = { SHEET: 'Google Sheets', DOC: 'Google Docs', CSV: 'CSV', PDF: 'PDF', XLSX: 'Excel', JSON: 'JSON', TXT: 'Text' };
function filesHtml(out, part) {
  const kinds = out.reports.filter((k) => k.folder.startsWith(PART[part].folder));
  const by = Map.groupBy(out.versions, (v) => v.report);
  const links = (v) => (v.files ?? []).map((f) => openLink(f.file_id, `<span translate="no">${e(FILE[f.format] ?? f.format ?? 'File')}</span>`)).join(' ');
  const rows = kinds.flatMap((k) => { const [now, ...old] = by.get(k.report) ?? []; return now ? [{ k, now, old }] : []; }).map(({ k, now, old }) => `<tr><td>${e(k.title)}</td><td class="num">${e(now.version)}</td><td>${e(when(now.closed_at ?? now.requested_at))}</td><td>${STATE[now.state] ?? e(words(now.state))}</td><td>${links(now)}</td>`
    + `<td>${old.length ? `<details><summary>${old.length}</summary><ul>${old.map((v) => `<li><span>Version ${e(v.version)}, ${e(when(v.closed_at ?? v.requested_at))}</span> ${links(v)}</li>`).join('')}</ul></details>` : ''}</td></tr>`).join('');
  return rows ? `<table class="wide"><tr><th>Report</th><th class="num">Version</th><th>Written</th><th>State</th><th>File</th><th>Earlier versions</th></tr>${rows}</table>` : '<p>Not generated yet for this year.</p>';
}

// The lock of the year (Owner, 2026-12-25): only after the return is filed and the notice of the CRA is back and reviewed; an unlock
// needs its reason. y: one year of year_lock_list; of: the same year of the page
export function lockHtml(y, ctx, of) {
  if (!y) return '';
  const step = (label, x, when_) => `<dt>${label}</dt><dd>${x ? `<span class="state accepted">Yes</span> ${when_}` : '<span class="state waiting">Not yet</span>'}</dd>`;
  const day = (x) => (x?.day ? `<span translate="no">${e(x.day)}</span>` : x ? e(when(x.recorded_at)) : '');
  const open = Number(y.review?.open ?? 0);
  const left = Number(y.review?.not_compared ?? 0);
  const form = (act, label, ic, need, hint) => `<form method="post" action="/app/papers/lock">${ctx}${hidden('act', act)}<div class="fields">${text('note', act === 'LOCK' ? 'Note' : 'Reason', { max: 400, optional: !need, hint })}</div><p><button${act === 'LOCK' ? '' : ' class="quiet"'}${act === 'LOCK' && !y.ready ? ' disabled' : ''}>${icon(ic)}${label}</button></p></form>`;
  const past = y.history.length ? `<details><summary>History of the lock (${y.history.length})</summary><ul>${y.history.map((h) => `<li><span>${LOCKED[h.act]}</span> ${e(when(h.at))}${h.note ? `: ${data(h.note)}` : ''}</li>`).join('')}</ul></details>` : '';
  return `<section class="panel"><h2 id="lock">Lock of the year</h2><p><strong>${yearName(of)}</strong></p><p>A locked year takes no new or changed record. It is locked after the return is filed and the notice of the CRA is back and reviewed.</p>`
    + `<dl>${step('Return filed', y.filed, day(y.filed))}${step('Notice of the CRA received', y.notice, day(y.notice))}${step('Notice reviewed', y.review, y.review ? `${e(when(y.review.run_at))}, <span>Differences: ${e(open)}.</span> <span>Not compared: ${e(left)}.</span>` : '')}</dl>`
    + (y.locked ? `<p class="notice ok">This fiscal year is locked.</p><details><summary>Unlock the year</summary>${form('UNLOCK', 'Unlock the year', 'edit', true, 'The reason is kept in the Daily Log')}</details>` : form('LOCK', 'Lock the year', 'lock', open + left > 0, open ? 'The review shows differences: write why the year can be locked' : left ? 'Some lines were not compared: write why the year can be locked' : ''))
    + `${past}</section>`;
}

// the parts of the page, in their order, as links at its top
const JUMP = [['set', 'Papers for the CPA'], ['uncovered', 'Accounts without a paper'], ['schedules', 'Schedules of the T2'], ['codes', 'CRA codes of the accounts'], ['mail', 'Letters to the client'], ['entries', 'Adjusting entries of the CPA'], ['review', 'Review of the year'], ['package', 'Package for the CPA'], ['figures', 'Figures of the T2 draft'],
  ['compared', 'Compare with the filed return'], ['earlier', 'Papers of an earlier year'], ['notice', 'Adjust after a CRA notice'], ['lock', 'Lock of the year']];
// R-219, R-220: what the user of a CPA sees of the CPA's work: the papers by name, and the versions that the CPA released. No figure of a draft is here,
// and none is in the answer of the server
function heldHtml(set, out, csrf, cid, y) {
  const papers = (set?.papers ?? []).map((p) => `<li>${e(p.title)}</li>`).join('');
  const forms = (set?.schedules ?? []).map((s) => `<li>${/^[0-9]/.test(s.code ?? '') ? `<span translate="no">${e(s.code)}</span> ` : ''}${e(s.title)}</li>`).join('');
  return `<p><strong>${yearName(y)}</strong> <span class="state">${YEAR_STAGE[set?.stage] ?? ''}</span></p><p class="notice">Your CPA prepares the papers of this year here. You see their names now, and their content as soon as the CPA releases it. Everything is a draft and nothing is filed from here.</p>`
    + `<h2 id="released">Released by your CPA</h2>${reportsHtml(out, { csrf, cid, client: true, y }, true).body}`
    + `<section class="panel outline"><h2 id="set">Papers for the CPA</h2>${papers ? `<ul>${papers}</ul>` : '<p>The list of papers is not made yet.</p>'}</section>${forms ? `<section class="panel outline"><h2 id="schedules">Schedules of the T2</h2><ul>${forms}</ul></section>` : ''}`;
}

// r: { tax: tax_worksheets, out: output_list of the year, check: check_list of the year, lock: year_lock_list of the year, set: paper_list, compare: tax_compare, review: year_review };
// y: the fiscal year of the page; typed, refusal: what a refused form of this page held, and its answer
export function papersHtml(r, papers, csrf, cid, { owner, y, typed, refusal, earlier = '' }) {
  const { tax, out, check, lock, set, compare, review, letters } = r;
  if (set?.held || tax?.held) return { status: 200, body: `${heldHtml(set, out, csrf, cid, y)}${earlier}` };
  const cpa = cpaHtml(tax, csrf, cid, y);
  if (cpa.body !== undefined) return cpa;  // refused, or no fiscal year yet
  const ctx = `${hidden('csrf', csrf)}${hidden('company_id', cid)}${yearFields(y)}`;
  const stage = set?.ok ? set.stage : review?.stage;
  const at = { at: `/app/c/${e(cid)}`, cid, head: ctx, y, client: !owner, open: stage === 'OPEN', closed: stage === 'CLOSED', typed, refusal };
  const refused = (x) => (x && !x.ok ? `<section class="panel"><p>${e(setRefusal(x))}</p></section>` : '');
  const kept = new Set([...(set?.ok ? set.papers : []).map((p) => p.code), 'FREE_PAPER']);  // these stand in the list of papers above
  const reports = out?.ok ? { ...out, reports: out.reports.filter((k) => !kept.has(k.report)) } : null;
  const part = (k) => `<section class="panel"><h2 id="${k.toLowerCase()}">${PART[k].title}</h2><p>${PART[k].says}</p><form method="post" action="/app/papers/generate">${ctx}${hidden('part', k)}`
    + `<p><button>${icon('play')}${PART[k].button}</button></p></form>${reports ? filesHtml(reports, k) : ''}</section>`;
  const stop = out?.blocked && !set?.ok ? `<p class="notice warn">${e(BLOCKED[out.blocked] ?? checkRefusal({ code: out.blocked }))}</p>` : '';
  const writes = (out?.ok && out.versions.some((v) => v.state === 'REQUESTED')) || (set?.ok && set.papers.some((p) => p.output?.state === 'REQUESTED'));
  const wait = writes ? poll(`/app/c/${cid}/cpa`) : '';
  const filed = !!review?.filed || ['FILED', 'CLOSED'].includes(stage);
  const sources = [...new Set((compare?.notice?.lines ?? []).map((x) => x.source_id).filter(Boolean))];
  const parts = {
    set: set?.ok ? setHtml(at, set) : refused(set), codes: set?.ok ? codesHtml(at, set) : '', entries: set?.ok ? entriesHtml(at, set, { filed: stage === 'FILED', sources }) : '', review: review?.ok ? reviewHtml(at, review) : refused(review),
    compared: compare?.ok ? comparedHtml(at, compare) : refused(compare), notice: compare?.ok ? noticeHtml(at, compare.notice) : '', findings: compare?.ok && filed ? findingsHtml(at, compare.findings) : '',
  };
  const lockPart = lockHtml(lock?.ok ? lock.years.find((x) => x.period_end === y.end) : null, ctx, y);
  const body = `${cpa.missing}${parts.set}${owner ? lettersToHtml(letters) : ''}${parts.codes}${parts.entries}${parts.review}${cpa.pack}${stop}${part('REPORTS')}${part('TAX')}<p class="hint">Both are also copied to the Inbox of the client, into the folder ${data('99-From-CPA')}. That folder is never read as an Inbox.</p>`
    + `${cpa.figures}${parts.compared}${earlier}${parts.notice}${parts.findings}${checkHtml('cra', check, csrf, cid, { y, owner })}${lockPart}<h2 id="papers">Working papers with their lines</h2>${papers}`;
  const jump = `<nav class="row" aria-label="Parts of this page">${JUMP.filter(([id]) => body.includes(`id="${id}"`)).map(([id, says]) => `<a href="#${id}">${says}</a>`).join(' ')}</nav>`;
  return { status: 200, body: `${wait}<p><strong>${yearName(y)}</strong> <span class="state">${YEAR_STAGE[stage] ?? cpa.state}</span></p><p><strong>Draft for the CPA. Nothing is filed.</strong></p>${jump}${body}` };
}

// deps: { call(tool, input) } -> { view, text, ok }
export async function papersPost(form, cid, { call }) {
  const part = get(form, 'part');
  const view = '';
  const q = yearOf(form);
  if (!q.period_end || !Object.hasOwn(PART, part)) return { view, ok: false, text: `Not done: ${checkRefusal({ code: 'E-OUTPUT-YEAR' })}.` };
  const r = await call('year_files', { company_id: cid, part, ...q });
  if (!r.ok) return { view, ok: false, text: `Not done: ${checkRefusal(r)}.` };
  if (r.blocked) return { view, ok: false, text: BLOCKED[r.blocked] ?? `Not done: ${checkRefusal({ code: r.blocked })}.` };
  const no = r.reports.filter((x) => x.state === 'REFUSED').length;
  return { view, ok: true, text: `${PART[part].done}${no ? ` ${no} could not be ordered because records are missing.` : ''}` };
}

// the lock of the year
export async function lockPost(form, cid, { call }) {
  const [act, note] = ['act', 'note'].map((k) => get(form, k));
  const q = yearOf(form);
  if (!q.period_end) return { view: '', ok: false, text: `Not done: ${checkRefusal({ code: 'E-OUTPUT-YEAR' })}.` };
  const r = await call('year_lock_set', { company_id: cid, act, ...q, ...(note ? { note } : {}) });
  const view = '#lock';
  return r.ok ? { view, ok: true, text: r.locked ? 'The fiscal year is locked.' : 'The fiscal year is unlocked. The reason is in the Daily Log.' } : { view, ok: false, text: `Not done: ${lockRefusal(r)}.` };
}
