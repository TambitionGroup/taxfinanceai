// OD-115, the small part: six areas on the Home page, each with its state, its button and the way to its page. Everything
// here is of ONE fiscal year, the one named on top (Owner, 2026-12-24: every one-click generation works by fiscal year); only
// the slips T4, T4A and T5 follow the calendar year, as the CRA requires. The figures are the sums of what the area's own page
// shows for that year. A button is the form of that page and goes to the same step, which shows its result there. Pure
// functions: K3 decides and calculates.
import { CAR, HOME } from './costs_view.js';
import { BLOCKED, STAGE, STATE } from './cpa_view.js';
import { REPORT } from './register_view.js';
import { handover, plural } from './home_view.js';
import { icon, money, when, words } from './look.js';
import { escapeHtml as e } from './util.js';

const says = (t) => `<p>${e(t)}</p>`;
const NOT_NOW = says('This cannot be shown now.');
const count = (n, one, many) => (n ? says(`${n} ${plural(n, one, many)}.`) : '');
const facts = (rows) => (rows.length ? `<dl>${rows.map(([k, v]) => `<dt>${e(k)}</dt><dd translate="no">${e(v)}</dd>`).join('')}</dl>` : '');
// the words for an AI host, folded away: the page itself connects no AI model (OD-110); a client reaches none
const helperOf = (client) => (id, text) => (client ? '' : `<details><summary>Let your AI assistant do it</summary>${handover(text, false, id)}</details>`);

// The documents of one group of costs: the company part, as the column of the page Office and vehicle adds up to
function costState(costs, group) {
  const docs = (costs.documents ?? []).filter((x) => Object.hasOwn(group, x.use));
  const part = (x) => (x.value == null || x.share == null ? null : Math.round((Number(x.value) * Number(x.share)) / 100));
  const known = docs.map(part).filter((v) => v !== null);
  const waits = (costs.waiting ?? []).filter((w) => Object.hasOwn(group, w.use)).reduce((s, w) => s + Number(w.documents), 0);
  return { rows: known.length ? [['Company part', money(known.reduce((s, v) => s + v, 0), 'CAD')]] : [],
    text: (!costs.checked_at ? says('The costs of this year were not checked yet.') : !docs.length ? says('No document of these costs in this year.') : '')
      + count(docs.length - known.length, 'document has an open question', 'documents have an open question')
      + count(waits, 'document waits for an entry in the ledger', 'documents wait for an entry in the ledger') };
}

export function areasHtml({ c, d, year, costs, tax, outputs, pay, csrf }) {
  const cid = c.company_id;
  const at = `/app/c/${e(cid)}`;
  const helper = helperOf(d.client);
  const open = '<section class="areas" id="areas"><h2>The work of one fiscal year</h2>';
  if (!year) return `${open}<p>The settings have no fiscal year yet. <a href="${at}/settings">Look at the settings</a></p></section>`;
  const fy = Number(year.end.slice(0, 4));
  const form = (action, fields, label, ic = 'play') => `<form method="post" action="/app/${action}">${Object.entries({ csrf, company_id: cid, ...fields })
    .map(([k, v]) => `<input type="hidden" name="${k}" value="${e(v)}">`).join('')}<button class="quiet">${icon(ic)}${e(label)}</button></form>`;
  const link = (to, label) => `<a class="button quiet" href="${at}/${to}">${icon('link')}${e(label)}</a>`;
  const card = (name, ic, title, body, steps) => `<article class="card" id="area-${name}"><h3>${icon(ic)}${title}</h3>${body}<div class="row">${steps.join('')}</div></article>`;
  const nav = `<p class="row">${[...d.years].sort((a, b) => a.end.localeCompare(b.end)).map((y) => (y.end === year.end ? `<strong>Fiscal year to ${e(y.end)}</strong>`
    : `<a class="button quiet" translate="no" href="/app/?company=${e(cid)}&amp;end=${e(y.end)}#areas">${e(y.end)}</a>`)).join('')}</p>`;
  const span = `the fiscal year ${year.start} to ${year.end}`;
  const check = form('costs/check', { fiscal_year: fy }, 'Check the costs of this year');

  let office = NOT_NOW;
  let vehicle = NOT_NOW;
  if (costs?.ok) {
    const home = costState(costs, HOME);
    office = (costs.office ?? []).length ? '' : says('The rented home is not set yet.');
    office += facts(home.rows) + home.text;
    const car = costState(costs, CAR);
    const months = (costs.months ?? []).filter((m) => m.state !== 'NOT_ENDED');
    const km = months.reduce((s, m) => s + Number(m.km ?? 0), 0);
    const now = costs.vehicle?.[0];
    if (!now) vehicle = says('Nothing is said about the vehicle yet.') + facts(car.rows) + car.text;
    else if (now.owner === 'NONE') vehicle = says('No vehicle for the business.') + facts(car.rows);
    else {
      vehicle = facts([...(km ? [['Business kilometres', `${Number(km.toFixed(1))} km`]] : []), ...car.rows])
        + count(months.filter((m) => m.state !== 'READY').length, 'month is not calculated yet', 'months are not calculated yet') + car.text;
    }
  }

  const asked = (d.invoices ?? []).filter((x) => Number(x.fiscal_year) === fy).reduce((s, x) => s + x.problems, 0);
  const reconcile = (count(asked, 'question about invoices is open', 'questions about invoices are open') || says('No open question about invoices is known.'))
    + says('The statements are compared with the ledger report. E-mail is not part of it.')
    + helper('hand-reconcile', `Reconcile the bank and card statements of ${c.legal_name} in TaxFinanceAI with the ledger reports for ${span}, then go through the differences with me.`);

  const steps = (d.payroll ?? []).length;
  const paid = (pay?.employees ?? []).length > 0 || steps > 0;
  const payroll = !pay?.ok ? NOT_NOW : !paid ? says('No employee yet.')
    : (steps ? says(`${steps} ${plural(steps, 'step of the payroll waits', 'steps of the payroll wait')} for you.`) : says('No step of the payroll waits.'))
      + helper('hand-payroll', `Go through the open payroll steps of ${c.legal_name} in TaxFinanceAI with me, one by one.`);

  const last = (tax?.packages ?? []).find((k) => k.type === 'PACKAGE');
  const running = (tax?.packages ?? []).some((k) => !['DONE', 'FAILED'].includes(k.stage));
  const points = [...(tax?.missing ?? []), ...(tax?.unsupported ?? []), ...(tax?.questions ?? [])].length;
  const cpa = !tax?.ok ? NOT_NOW : says(STATE[tax.state] ?? words(tax.state)) + count(points, 'open point', 'open points')
    + (last ? `<p>CPA package: <span>${e(STAGE[last.stage] ?? words(last.stage))}</span>. <span>Ordered ${e(when(last.requested_at))}</span></p>` : says('No CPA package yet.'));

  // the newest version of each corporate report of the year; an older version of it says nothing about today
  const mine = new Map();
  for (const v of outputs?.versions ?? []) if (REPORT.some(([k]) => k === v.report) && !(mine.get(v.report)?.version >= v.version)) mine.set(v.report, v);
  const by = (state) => [...mine.values()].filter((v) => v.state === state);
  const written = by('WRITTEN');
  const day = written.map((v) => v.closed_at).filter(Boolean).sort().at(-1);
  const reports = !outputs?.ok ? NOT_NOW : (mine.size ? '' : says('No report of this fiscal year yet.'))
    + (written.length ? `<p>${written.length} ${plural(written.length, 'report is', 'reports are')} written.${day ? ` <span>Last one: ${e(when(day))}.</span>` : ''}</p>` : '')
    + count(by('REQUESTED').length, 'report is being written', 'reports are being written') + count(by('FAILED').length, 'report failed', 'reports failed')
    + helper('hand-reports', `Prepare all corporate reports of ${c.legal_name} in TaxFinanceAI for ${span} and tell me what is missing.`);

  const blocked = tax?.blocked ?? outputs?.blocked;
  return `${open}${nav}<p>Every button here works for this fiscal year. You can press it again after a change.</p>${blocked ? says(BLOCKED[blocked] ?? words(blocked)) : ''}<div class="cards">${[
    card('office', 'company', 'Office rental expense', office, [check, link(`costs?year=${fy}#home`, 'Open the page Office and vehicle')]),
    card('vehicle', 'costs', 'Vehicle expense', vehicle, [check, link(`costs?year=${fy}#vehicle`, 'Open the page Office and vehicle')]),
    card('reconcile', 'worklist', 'Reconciliation', reconcile, [form('check/invoices', { fiscal_year: fy, period_end: year.end }, 'Check the invoices'), link(`invoices?side=EXPENSE&amp;year=${fy}#problems`, 'Open the page Invoices')]),
    card('payroll', 'payroll', 'Payroll', `${payroll}${says('T4, T4A and T5 slips follow the calendar year, as the CRA requires.')}`, [...(pay?.ok && paid ? [form('payroll/report', { report: 'PAYROLL_REGISTER', year: fy, period_end: year.end }, 'Prepare the payroll register')] : []),
      link(`payroll?year=${fy}`, 'Open the page Payroll')]),
    card('cpa', 'cpa', 'CPA worksheets', cpa, [...(running ? [] : [form('cpa/package', { period_end: year.end }, 'Prepare the CPA package')]), link(`cpa?end=${e(year.end)}`, 'Open the page CPA')]),
    card('reports', 'registers', 'Corporate reports', reports, [form('papers/generate', { fiscal_year: fy, part: 'REPORTS', end: year.end }, 'Generate the company reports'), link(`workpapers?end=${e(year.end)}`, 'Open the page Working papers')]),
  ].join('')}</div></section>`;
}
