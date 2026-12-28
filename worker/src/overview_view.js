// The overview of a CPA (R-137; design 19.9): every company the person works in, ordered by the next year-end, each with its open points and the next date of
// the CRA. A number leads to the page where the matter is dealt with. K3 gives the facts (work_overview); a user of a CPA has no such page.
import { escapeHtml as e } from './util.js';
import { icon, unknown } from './look.js';
import { days, deadlineName } from './calendar_view.js';
import { usd } from './ai_view.js';
import { YEAR_STAGE } from './cpa_year_view.js';

// what is counted, in the order of the work: [fact, name, page of the company]
const POINTS = [['missing', 'Statements missing', 'banking'], ['inbox', 'Files to accept', 'inbox'], ['exceptions', 'Open exceptions', 'confirm'], ['letters', 'Letters of the CRA to settle', 'cra'],
  ['questions', 'Questions without an answer', 'messages'], ['unread', 'Unread messages', 'messages'], ['answered', 'Answers to look at', 'decisions'], ['asked', 'Asked, waiting for the client', 'confirm']];
export const overviewLabels = () => POINTS.map((x) => x[1]);

export function overviewHtml(r) {
  if (!r?.ok) return { status: 409, body: `<p>${e(unknown(r?.code))}</p>` };
  const list = r.companies;
  if (!list.length) return { status: 200, body: `<p>No company yet.</p><p><a class="button" href="/app/clients">${icon('company')}Companies and clients</a></p>` };
  const at = (c, page) => `/app/c/${e(c.company_id)}/${page}`;
  const open = (c) => POINTS.filter(([k]) => c[k]).map(([k, name, page]) => `<li><a href="${at(c, page)}"><span>${name}</span>: <b>${e(c[k])}</b></a></li>`).join('');
  const year = (c) => (c.open_year ? `<a href="${at(c, 'cpa')}?year=${e(encodeURIComponent(c.open_year.year_name))}"><span translate="no">${e(c.open_year.year_name)}</span></a><br><small>${YEAR_STAGE[c.open_year.stage]}</small>` : '<span class="hint">None</span>');
  const row = (c) => `<tr><td><a href="/app/?company=${e(c.company_id)}"><b translate="no">${e([c.code, c.legal_name].filter(Boolean).join(' '))}</b></a>${c.role === 'CPA' ? '<br><small>You work here as the CPA</small>' : ''}</td>`
    + `<td>${c.next_end ? `<span translate="no">${e(c.next_end)}</span><br><small>${days(Math.round((Date.parse(c.next_end) - Date.parse(r.today)) / 864e5))}</small>` : '<span class="hint">Not entered</span>'}</td><td>${year(c)}</td>`
    + `<td>${open(c) ? `<ul class="points">${open(c)}</ul>` : '<span class="state accepted">Nothing open</span>'}</td>`
    + `<td>${c.cra ? `<a href="${at(c, 'calendar')}">${deadlineName(c.cra)}</a><br><span translate="no">${e(c.cra.due)}</span> <small>${days(c.cra.days)}</small>` : '<span class="hint">None</span>'}</td><td class="num">${c.ai ? usd(c.ai) : ''}</td></tr>`;
  return { status: 200, body: `<p>Every company you work in, the next year-end first. Each number leads to the page where it is dealt with.</p>${list.length > 8 ? '<p><input type="search" data-rows aria-label="Search companies" placeholder="Search companies"></p>' : ''}`
    + `<table class="wide"><tr><th>Company</th><th>Next year-end</th><th>Year to finish</th><th>Open points</th><th>Next date of the CRA</th><th class="num">AI this month</th></tr>${list.map(row).join('')}</table>` };
}
