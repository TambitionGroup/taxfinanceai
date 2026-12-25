// The page Working papers (Owner order of 2026-12-25): two buttons, one for the reports of the company, which are not for the tax
// return, and one for the tax forms. Each writes its files for one fiscal year to Google Drive; an earlier version stays.
// Below: the files, the comparison with the CPA's return and the letters of the CRA, and the working papers with their lines.
// K3 decides and calculates; the page only forwards. Nothing is filed.
import { escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { data, get, hidden } from './invoice_view.js';
import { checkHtml, checkRefusal } from './check_view.js';
import { BLOCKED, comparedHtml } from './cpa_view.js';
import { openLink } from './files_view.js';

const PART = {
  REPORTS: { folder: '50-Corp-Reports', title: 'Company reports', button: 'Generate the company reports', says: 'For the management of the company. They are not used for the tax return.', done: 'The company reports are ordered. They appear below as soon as they are written.' },
  TAX: { folder: '40-CPA-Worksheets', title: 'Tax forms', button: 'Generate the tax forms', says: 'The draft of the T2 return with its schedules and working papers, for review by the CPA. Nothing is filed.', done: 'The tax forms are ordered. They appear below as soon as they are written.' },
};
const STATE = { WRITTEN: 'Ready', SUPERSEDED: 'Earlier version', REQUESTED: 'Being written', FAILED: 'Not written' };
export const paperLabels = () => [STATE, ...Object.values(PART).map(({ title, button, says, done }) => ({ title, button, says, done }))].flatMap((x) => Object.values(x));

const FILE = { SHEET: 'Google Sheets', DOC: 'Google Docs', CSV: 'CSV', PDF: 'PDF', XLSX: 'Excel', JSON: 'JSON', TXT: 'Text' };
// named: two fiscal years end in this calendar year, so the name of each file says which one it is of
function filesHtml(out, part, named) {
  const kinds = out.reports.filter((k) => k.folder.startsWith(PART[part].folder));
  const by = Map.groupBy(out.versions.filter((v) => !named || v.name.includes(named)), (v) => v.report);
  const links = (v) => (v.files ?? []).map((f) => openLink(f.file_id, `<span translate="no">${e(FILE[f.format] ?? f.format ?? 'File')}</span>`)).join(' ');
  const rows = kinds.flatMap((k) => { const [now, ...old] = by.get(k.report) ?? []; return now ? [{ k, now, old }] : []; }).map(({ k, now, old }) => `<tr><td>${e(k.title)}</td><td class="num">${e(now.version)}</td><td>${e(when(now.closed_at ?? now.requested_at))}</td><td>${STATE[now.state] ?? e(words(now.state))}</td><td>${links(now)}</td>`
    + `<td>${old.length ? `<details><summary>${old.length}</summary><ul>${old.map((v) => `<li><span>Version ${e(v.version)}, ${e(when(v.closed_at ?? v.requested_at))}</span> ${links(v)}</li>`).join('')}</ul></details>` : ''}</td></tr>`).join('');
  return rows ? `<table class="wide"><tr><th>Report</th><th class="num">Version</th><th>Written</th><th>State</th><th>Files</th><th>Earlier versions</th></tr>${rows}</table>` : '<p>Not generated yet for this year.</p>';
}

// r: { list: workpaper_list, tax: tax_worksheets, out: output_list of the year, check: check_list of the year }
export function papersHtml(r, papers, csrf, cid, { owner }) {
  const { tax, out, check } = r;
  if (!tax.ok) return { status: 409, body: `<p>${e(checkRefusal(tax))}</p>` };
  const id = e(cid);
  if (!(tax.years ?? []).length) return { status: 200, body: `<section class="panel"><p>The settings have no fiscal year yet. <a href="/app/c/${id}/settings">Open the settings</a></p></section>` };
  const fy = Number(tax.fiscal_year);
  const end = String(tax.period_end);
  const twice = tax.years.filter((y) => y.period_end.slice(0, 4) === end.slice(0, 4)).length > 1;
  const nav = `<p class="row" role="group" aria-label="Year">${[...tax.years].reverse().map((y) => (y.period_end === end ? `<strong class="pill">Fiscal year to ${e(end)}</strong>` : `<a class="button quiet" translate="no" href="/app/c/${id}/workpapers?end=${e(y.period_end)}">${e(y.period_end)}</a>`)).join('')}</p>`;
  const part = (k) => `<section class="panel"><h2 id="${k.toLowerCase()}">${PART[k].title}</h2><p>${PART[k].says}</p><form method="post" action="/app/papers/generate">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('part', k)}${hidden('fiscal_year', fy)}${hidden('end', end)}${twice ? hidden('period_end', end) : ''}`
    + `<p><button>${icon('play')}${PART[k].button}</button></p></form>${out?.ok ? filesHtml(out, k, twice ? `to ${end}` : '') : ''}</section>`;
  const stop = out?.blocked ? `<p class="notice warn">${e(BLOCKED[out.blocked] ?? checkRefusal({ code: out.blocked }))}</p>` : '';
  return { status: 200, body: `${nav}${stop}${part('REPORTS')}${part('TAX')}<p class="hint">Both are also copied to the Inbox of the client, into the folder ${data('99-From-CPA')}. That folder is never read as an Inbox.</p>`
    + `${checkHtml('cra', check, csrf, cid, { fy, end, owner })}${comparedHtml({ id, fy }, tax)}<h2 id="papers">Working papers with their lines</h2>${papers}` };
}

export const papersQuery = (url) => {
  const end = url.searchParams.get('end') ?? '';
  const y = url.searchParams.get('year') ?? '';
  return /^2[01][0-9]{2}-[01][0-9]-[0-3][0-9]$/.test(end) ? { fiscal_year: Number(end.slice(0, 4)), period_end: end } : /^2[01][0-9]{2}$/.test(y) ? { fiscal_year: Number(y) } : {};
};

// deps: { call(tool, input) } -> { view, text, ok }
export async function papersPost(form, cid, { call }) {
  const [end, year, part] = ['end', 'fiscal_year', 'part'].map((k) => get(form, k));
  const view = papersQuery({ searchParams: new URLSearchParams({ end }) }).period_end ? `?end=${end}` : '';
  const q = { fiscal_year: Number(year), ...(get(form, 'period_end') ? { period_end: get(form, 'period_end') } : {}) };
  if (!/^2[01][0-9]{2}$/.test(year) || !Object.hasOwn(PART, part)) return { view, ok: false, text: `Not done: ${checkRefusal({ code: 'E-OUTPUT-YEAR' })}.` };
  const r = await call('year_files', { company_id: cid, part, ...q });
  if (!r.ok) return { view, ok: false, text: `Not done: ${checkRefusal(r)}.` };
  if (r.blocked) return { view, ok: false, text: BLOCKED[r.blocked] ?? `Not done: ${checkRefusal({ code: r.blocked })}.` };
  const no = r.reports.filter((x) => x.state === 'REFUSED').length;
  return { view, ok: true, text: `${PART[part].done}${no ? ` ${no} could not be ordered because records are missing.` : ''}` };
}
