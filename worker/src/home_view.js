// The Home page (FSD 1.0 FU-11; OD-078, OD-081, OD-082): for each company what is there, what waits and what is
// missing, on one screen. Pure functions of the tools' answers; no company data is kept.
import { valuesOf, pathText } from './settings_view.js';
import { icon, money, when, words } from './look.js';
import { escapeHtml as e } from './util.js';

export const plural = (n, one, many) => (n === 1 ? one : many);
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// What to do next for one company, in the order it has to be done; every line leads to its page or names who does it
export function nextSteps(at, { st, n, docs, years, intake }) {
  const out = [];
  const step = (view, text) => out.push(`<li>${view ? `<a href="${at}/${view}">${e(text)}</a>` : e(text)}</li>`);
  if (st.pending) step('settings', `Confirm settings version ${st.pending.version_no}`);
  else if (!st.accepted) step('settings', 'Fill in the company settings');
  const missing = st.pending ? [] : st.accepted?.unresolved ?? [];
  if (missing.length) {
    const values = valuesOf(st.accepted.content);
    step('settings', `Complete the settings: ${missing.slice(0, 5).map((x) => pathText(x, values)).join(', ')}`
      + `${missing.length > 5 ? ` and ${missing.length - 5} more` : ''}`);
  }
  if (intake.ok && !intake.binding) step('inbox', 'Connect the automation agent, which registers the Inbox documents');
  if (docs.unread) step('', `Ask your AI assistant to read ${docs.unread} ${plural(docs.unread, 'document', 'documents')} not read yet`);
  if (n.confirm) step('confirm', `Confirm the values of ${n.confirm} ${plural(n.confirm, 'reading', 'readings')} against the document`);
  if (n.exceptions) step('exceptions', `Look at ${n.exceptions} open ${plural(n.exceptions, 'exception', 'exceptions')}`);
  if (n.decisions) step('decisions', `Decide ${n.decisions} ${plural(n.decisions, 'proposal', 'proposals')} of your AI assistant`);
  for (const y of years) {
    const gone = y.rows.reduce((s, r) => s + r.months.filter((m) => m.state === 'MISSING').length, 0);
    if (gone) step('', `Put ${gone} missing ${plural(gone, 'document', 'documents')} of the year to ${y.end} into the Inbox folder`);
  }
  return out.length ? `<ol class="steps">${out.join('')}</ol>` : '<p>Nothing waits for you.</p>';
}

// One fiscal year as a grid: a row for each account or kind of document, a column for each month
export function yearHtml(y) {
  const cols = [];
  for (let [Y, M] = y.start.split('-').map(Number); `${Y}-${String(M).padStart(2, '0')}` <= y.end.slice(0, 7) && cols.length < 24;
    [Y, M] = M === 12 ? [Y + 1, 1] : [Y, M + 1]) cols.push(`${Y}-${String(M).padStart(2, '0')}`);
  const mark = { RECEIVED: ['got', 'received'], MISSING: ['gone', 'missing'], NOT_DUE: ['later', 'not due yet'],
    DUPLICATE: ['gone', 'received twice, to check'], OVERLAP: ['gone', 'overlaps another one, to check'],
    NOT_APPLICABLE: ['', 'not applicable'], CAPABILITY_NOT_DELIVERED: ['', 'not tracked yet'] };
  const rows = y.rows.map((r) => {
    const by = new Map(r.months.map((m) => [m.month, m.state]));
    const got = r.months.filter((m) => m.state === 'RECEIVED').length;
    const all = r.months.filter((m) => !['NOT_APPLICABLE', 'CAPABILITY_NOT_DELIVERED'].includes(m.state)).length;
    return `<tr><td>${e(r.name)}</td>${cols.map((c) => {
      const [cls, text] = mark[by.get(c)] ?? ['', 'not expected'];
      return `<td class="m">${cls ? `<i class="${cls}" role="img" title="${e(`${c} ${text}`)}" aria-label="${e(`${c} ${text}`)}"></i>` : ''}</td>`;
    }).join('')}<td class="num">${all ? `${got} of ${all}` : ''}</td></tr>`;
  }).join('');
  return `<h3>Year ${e(y.start)} to ${e(y.end)}, ${e(words(y.status).toLowerCase())}</h3>${rows
    ? `<table class="year"><tr><th>Documents</th>${cols.map((c) => `<th class="m">${MONTHS[Number(c.slice(5, 7)) - 1]}</th>`).join('')}`
      + `<th class="num">Received</th></tr>${rows}</table><p class="key"><i class="got"></i> received <i class="gone"></i> missing `
      + '<i class="later"></i> not due yet</p>' : '<p>No document is expected yet.</p>'}`;
}

const tile = (href, ic, big, text, todo) => `<a class="tile${todo ? ' todo' : ''}" href="${href}">${icon(ic)}<span><b>${e(big)}</b>`
  + `${e(text)}</span></a>`;

// d: { company, st (settings_get), n, docs { received, unread, latest }, years, accounts, intake (intake_status) }
export function figuresHtml(at, { st, n, docs }) {
  const missing = (st.pending ?? st.accepted)?.unresolved?.length ?? 0;
  const s = !st.ok ? ['–', 'settings'] : st.pending ? ['Confirm', `settings version ${st.pending.version_no}`]
    : !st.accepted ? ['Start', 'settings are empty'] : [missing || 'Complete', missing ? `settings ${plural(missing, 'field', 'fields')} missing`
      : `settings, version ${st.accepted.version_no}`];
  return `<div class="tiles">${tile(`${at}/settings`, 'settings', ...s, st.ok && (!!st.pending || !st.accepted || missing > 0))
    + tile(`${at}/inbox`, 'inbox', docs.received, `${plural(docs.received, 'document', 'documents')}, ${docs.unread} not read`, docs.unread > 0)
    + tile(`${at}/confirm`, 'confirm', n.confirm, `${plural(n.confirm, 'reading', 'readings')} to confirm`, n.confirm > 0)
    + tile(`${at}/exceptions`, 'worklist', n.exceptions, `open ${plural(n.exceptions, 'exception', 'exceptions')}`, n.exceptions > 0)
    + tile(`${at}/decisions`, 'decisions', n.decisions, `${plural(n.decisions, 'decision', 'decisions')} for you`, n.decisions > 0)
    + tile(`${at}/workpapers`, 'workpapers', n.workpapers ?? 'Open', 'workpapers', false)}</div>`;
}

export function companyHtml(at, d) {
  const { docs, years, accounts, proposals = [] } = d;
  const latest = docs.latest.map((x) => `<tr><td>${e(x.name)}</td><td>${e(words(x.kind))}</td><td>${e(words(x.state))}</td>`
    + `<td class="num">${e(when(x.received_at).slice(0, 10))}</td></tr>`).join('');
  const accts = accounts.map((a) => `<tr><td>${e(a.name)}</td><td>${e(a.last_statement ?? 'No statement')}</td><td class="num">${a.last_statement
    ? e(money(a.closing_minor, a.currency)) : ''}</td></tr>`).join('');
  return `<div class="home"><section class="panel"><h2>${icon('worklist')} What to do next</h2>${nextSteps(at, d)}${proposals.length
    ? `<h3>Waits for your approval</h3><ul>${proposals.map((p) => `<li><a href="${e(p.href)}">${e(p.text)}</a></li>`).join('')}</ul>` : ''}</section>`
    + `<section class="panel wide"><h2>${icon('status')} What has arrived</h2>${years.map(yearHtml).join('') || '<p>No fiscal year is set yet.</p>'}</section>`
    + `<section class="panel"><h2>${icon('company')} Bank and card accounts</h2>${accts ? `<table><tr><th>Account</th><th>Last statement</th>`
      + `<th class="num">Closing balance</th></tr>${accts}</table>` : '<p>No account yet. Your AI assistant registers them from the statements.</p>'}</section>`
    + `<section class="panel wide"><h2>${icon('inbox')} Latest documents</h2>${latest ? `<table><tr><th>Document</th><th>Kind</th><th>State</th><th class="num">Received</th></tr>`
      + `${latest}</table>` : '<p>No document yet.</p>'}</section></div>`;
}
