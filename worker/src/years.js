// The one year switch (TFAI-NVR-002: R-033, R-034, R-035, R-162): "All" or one fiscal year, in the head of every page that shows a
// company. A fiscal year is named by the year in which it starts; the second one that starts in the same calendar year has "-2".
// The name is a label; every call and form carries the year's number and its last day, which only one year of a company has. The
// choice stays in this browser, by company. Pure functions; no company data is kept.
import { UUID_RE, escapeHtml as e } from './util.js';

export const YEAR_NAME = /^(?:all|2[01][0-9]{2}(?:-[2-9])?)$/;
export const yearOfUrl = (url) => (YEAR_NAME.test(url.searchParams.get('year') ?? '') ? url.searchParams.get('year') : undefined);

// the choices of this browser, "<company>:<year>" joined with "~", the last one first
const MOST = 8;
export function keptYears(value) {
  const out = {};
  for (const x of String(value ?? '').split('~').slice(0, MOST)) {
    const [cid, name] = x.split(':');
    if (UUID_RE.test(cid) && YEAR_NAME.test(name ?? '')) out[cid] = name;
  }
  return out;
}
export const keepYear = (kept, cid, name) => [[cid, name], ...Object.entries(kept).filter(([k]) => k !== cid)].slice(0, MOST).map(([k, v]) => `${k}:${v}`).join('~');

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const day = (iso, lang) => {
  const [y, m, d] = iso.split('-').map(Number);
  return lang !== 'en' ? `${y}年${m}月${d}日` : `${d} ${MONTHS[m - 1]} ${y}`;
};
// a fiscal year as every page names it: 2025 (10 June 2025 to 31 May 2026)
export const yearLabel = (y, lang = 'en') => (lang !== 'en' ? `${y.name}（${day(y.start, lang)}至${day(y.end, lang)}）` : `${y.name} (${day(y.start, lang)} to ${day(y.end, lang)})`);
// the name alone, for a line of a page
export const yearName = (y) => `<span>Fiscal year</span> <span translate="no">${e(y?.name ?? y)}</span>`;
// what a call says about one year, the fields of a form that say it, and what such a form gave
export const yearIn = (y) => (y ? { fiscal_year: y.year, period_end: y.end } : {});
export const yearFields = (y) => Object.entries(yearIn(y)).map(([k, v]) => `<input type="hidden" name="${k}" value="${e(v)}">`).join('');
export function yearOf(form) {
  const [no, end] = ['fiscal_year', 'period_end'].map((k) => String(form.get(k) ?? '').trim());
  return /^2[01][0-9]{2}$/.test(no) && /^2[01][0-9]{2}-[01][0-9]-[0-3][0-9]$/.test(end) ? { fiscal_year: Number(no), period_end: end } : {};
}
// the year that starts in this calendar year; two of them are told apart by the last day
export const findYear = (years, no, end) => (years ?? []).find((y) => (end ? y.end === end : y.year === Number(no)));

// The address of the same page with another year: what belongs to one year alone (a check, a form, a search) is left out
const STAYS = ['company', 'side', 'state', 'folder', 'type'];
const REPORT = ['part', 'of', 'report', 'basis', 'compare', 'rows', 'span'];  // a report keeps its question; days that were typed belong to one year
const LIST_OF = [[/\/confirm\/[^/]+$/, '/confirm'], [/\/payroll\/[^/]+$/, '/payroll'], [/\/(?:wp|trace)\/[^/]+$/, '/cpa']];  // the page of one record leads to its list
export function yearHref(here, name) {
  const [at, query = ''] = String(here).split('#')[0].split('?');
  const given = new URLSearchParams(query);
  let path = at;
  for (const [re, to] of LIST_OF) path = path.replace(re, to);
  const p = /^\/app\/p\/([0-9a-f-]{36})\//.exec(path);
  const stays = path.endsWith('/reports') ? REPORT.filter((k) => k !== 'span' || !/^(DAYS|PAY:)/.test(given.get(k) ?? '')) : STAYS;
  const q = new URLSearchParams(stays.filter((k) => given.get(k)).map((k) => [k, given.get(k)]));
  if (p) q.set('company', p[1]);
  q.set('year', name);
  return `${p ? '/app/' : path}?${q}`;
}

// The switch and one line about what waits in the other years. y: { years, year, all } of the page; every: its list holds all
// years; one: "All" is chosen, but the page can show only one year at a time
export function yearsHtml({ years = [], year, all = false, every = false, one = false } = {}, here, lang) {
  if (!years.length) return '';
  const list = [...years].filter((x) => x.status !== 'WITHDRAWN').sort((a, b) => b.start.localeCompare(a.start));
  const item = (name, text, on, n) => `<li><a href="${e(yearHref(here, name))}"${on ? ' aria-current="true"' : ''}>${text}${n ? ` <span class="n">${e(n)}</span>` : ''}</a></li>`;
  const others = all ? [] : list.filter((x) => x.end !== year?.end && x.waiting);
  return `<div class="yearbar"><details class="years"><summary aria-label="Fiscal year"><span>Fiscal year</span> ${all || !year ? '<b>All</b>' : `<b translate="no">${e(yearLabel(year, lang))}</b>`}</summary><ul>`
    + `${item('all', '<span>All</span>', all, 0)}${list.map((x) => item(x.name, `<span translate="no">${e(yearLabel(x, lang))}</span>`, !all && x.end === year?.end, x.waiting)).join('')}</ul></details>`
    + `${others.length ? `<p class="others"><span>Open in other years:</span> ${others.map((x) => `<a href="${e(yearHref(here, x.name))}" translate="no">${e(x.name)} (${e(x.waiting)})</a>`).join(' ')}</p>` : ''}`
    + `${every ? '<p class="hint">The list on this page holds all years.</p>' : ''}${one && year ? `<p class="hint"><span>The figures and buttons on this page are for one fiscal year:</span> <span translate="no">${e(yearLabel(year, lang))}</span></p>` : ''}</div>`;
}
