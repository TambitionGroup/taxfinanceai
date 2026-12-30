// The page of the exchange rates (TFAI-NVR-002, OD-160; R-187 to R-192): fx_rate_list of one company and fiscal year. Every rate stands with
// its day, its source and the time it was retrieved. The owner or the CPA can enter an own rate for one currency and one day. K3 decides which
// rate counts and calculates; the page only shows it.
import { escapeHtml as e } from './util.js';
import { icon, unknown, when, words } from './look.js';
import { data, get, hidden, select, text, field } from './invoice_view.js';

export const RATE_SOURCE = { OWN: 'Own rate', BANK: 'Bank of Canada', TYPED: 'Entered earlier', STATEMENT: 'Statement' };
export const RATE_STATE = { FETCHING: 'The exchange rate is being fetched', MISSING: 'The exchange rate is missing' };
const MARK = { provisional: 'Provisional', old: 'Old rate', cross: 'Derived' };
const KIND = { LINE: 'Statement line', EXPENSE: 'Invoice from a supplier', INCOME: 'Invoice to a customer' };
const CAUSE = { PUBLISHED: 'Rates of the Bank of Canada', OWN_RATE: 'Own rate', VERSION: 'Rates entered earlier no longer count' };
const FAILED = { REFUSED: 'The service refused the request', NETWORK: 'The service was not reached', TIMEOUT: 'The service did not answer in time', TOO_LARGE: 'The answer was not usable', NOT_READABLE: 'The answer was not usable', OTHER_CURRENCY: 'The answer was not usable',
  OTHER_DAYS: 'The answer was not usable', DAY_TWICE: 'The answer was not usable', NOT_A_RATE: 'The answer was not usable', VALUE_JUMPS: 'The answer was not usable', NOT_COMPLETE: 'The answer was not usable', NO_ANSWER: 'The service did not answer in time', NO_SERIES: 'The Bank of Canada publishes no such rate' };
const FIELD = { currency: 'currency', day: 'day', rate: 'exchange rate', reason: 'reason', source: 'source' };
const CODES = { 'E-INPUT': 'this entry is not right', 'E-INPUT-DATE': 'this day is not right', 'E-INPUT-TEXT': 'write at least three characters', 'E-NOT-FOUND': 'there is no own rate for this day', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no change',
  'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)' };
export const ratesLabels = () => [RATE_SOURCE, RATE_STATE, MARK, KIND, CAUSE, FAILED, FIELD, CODES].flatMap((x) => Object.values(x));
export const ratesRefusal = (r) => `${CODES[r?.code] ?? unknown(String(r?.code ?? 'E-UNAVAILABLE'))}${FIELD[r?.field] ? `: ${FIELD[r.field]}` : ''}`;

// a rate with its marks, its source, the day of the rate and the time of retrieval, wherever an amount is shown
export function rateText(r) {
  if (!r?.rate) return `<span>${e(RATE_STATE[r?.state] ?? RATE_STATE.MISSING)}</span>`;
  const marks = Object.keys(MARK).filter((k) => r[k]).map((k) => `<strong>${e(MARK[k])}</strong>`);
  return [`<span translate="no">${e(r.rate)}</span>`, `<span>${e(RATE_SOURCE[r.from] ?? words(r.from ?? ''))}</span>`, r.rate_date ? `<span>${e(r.rate_date)}</span>` : '', r.retrieved_at ? `<span>retrieved ${e(when(r.retrieved_at))}</span>` : '', ...marks].filter(Boolean).join(', ');
}
const amount = (v) => (v === null || v === undefined ? '<span>open</span>' : `<span translate="no">${e(String(v).replace(/\B(?=(\d{3})+(?!\d))(?<!\.\d*)/g, ','))}</span>`);

export function ratesHtml(st, csrf, cid) {
  if (!st?.ok) return { status: 409, body: `<p>${e(ratesRefusal(st))}</p>` };
  const id = e(cid);
  const form = (body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/rates/set">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p></form>`;
  const s = st.service ?? {};
  const service = `<section class="panel"><p>The daily rates of the Bank of Canada come in by themselves on the evening of each business day. The order is: an own rate, the amount on the statement, the rate of the Bank of Canada.</p>`
    + `<dl><dt>Last rates received</dt><dd>${s.recorded_at ? e(when(s.recorded_at)) : 'None yet'}</dd>${s.reason ? `<dt>Last request</dt><dd>${e(FAILED[s.reason] ?? words(s.reason))}</dd>` : ''}</dl>${(s.silent ?? []).map((x) => `<p class="notice warn"><span>The Bank of Canada gives no usable rates for ${e(x.currency)}. Enter an own rate for the days you need.</span> <span>${e(FAILED[x.reason] ?? words(x.reason))}</span>${x.since ? `, <span>since ${e(when(x.since))}</span>` : ''}</p>`).join('')}<p><a href="/app/c/${id}/invoices">Invoices</a></p></section>`;
  const used = (st.used ?? []).map((u) => `<tr><td>${e(u.day)}</td><td translate="no">${e(u.currency)}</td><td class="num">${e(u.items)}</td><td>${rateText(u.rate)}${u.rate?.reason ? `<br><small>${data(u.rate.reason)}</small>` : ''}</td></tr>`).join('');
  const own = (st.own ?? []).map((o) => `<tr><td>${e(o.day)}</td><td translate="no">${e(o.currency)}</td><td>${o.rate ? `<span translate="no">${e(o.rate)}</span>` : '<span>Withdrawn</span>'}</td><td>${data(o.reason)}${o.source ? `<br><small>${data(o.source)}</small>` : ''}</td><td>${data(o.set_by ?? '')}<br><small>${e(when(o.set_at))}</small></td></tr>`).join('');
  const live = (st.own ?? []).filter((o) => o.latest && o.rate);
  const options = (list) => list.map((x) => `<option translate="no" value="${e(x)}">${e(x)}</option>`).join('');
  const changes = (st.changes ?? []).map((c) => `<tr><td>${e(c.day)}</td><td>${e(KIND[c.kind] ?? words(c.kind))}<br><small>${data(c.text ?? '')}</small></td><td class="num">${amount(c.amount)} <span translate="no">${e(c.currency)}</span></td><td class="num">${amount(c.old)}<br><small translate="no">${e(c.old_rate ?? '')}</small></td>`
    + `<td class="num">${amount(c.new)}<br><small translate="no">${e(c.new_rate ?? '')}</small></td><td>${e(CAUSE[c.cause] ?? words(c.cause))}<br><small>${e(when(c.changed_at))}</small></td></tr>`).join('');
  const typed = (st.typed ?? []).map((t) => `<tr><td>${e(t.rate_date)}</td><td translate="no">${e(t.currency)}</td><td translate="no">${e(t.rate)}</td><td translate="no">${e(t.source ?? '')}</td></tr>`).join('');
  return { status: 200, body: service
    + `<h2 id="used">Rates used in this fiscal year</h2>${used ? `<table><tr><th>Day of the amount</th><th>Currency</th><th class="num">Amounts</th><th>Exchange rate</th></tr>${used}</table>` : '<p>No amount in a foreign currency.</p>'}`
    + `<h2 id="own">Own rates</h2><p>An own rate counts for one currency and one day in this company only. The amount it replaces stays visible beside it.</p>${own ? `<table><tr><th>Day</th><th>Currency</th><th>Rate</th><th>Reason and source</th><th>Entered by</th></tr>${own}</table>` : '<p>None.</p>'}`
    + `<details><summary>Enter an own rate</summary>${form(`<div class="fields">${select('currency', 'Currency', options(st.currencies ?? []))}${field('Day', (x) => `<input type="date" id="${x}" name="day" required>`)}${text('rate', `Exchange rate`, { max: 17, pattern: '[0-9]{1,6}(\\.[0-9]{1,10})?', hint: 'The value of one unit of the foreign currency in the currency of the company' })}`
      + `${text('source', 'Source', { max: 200, hint: 'For example the contract or the bank advice' })}${text('reason', 'Reason')}</div>`, 'Save the own rate')}</details>`
    + `${live.length ? `<details><summary>Withdraw an own rate</summary>${form(`${hidden('withdraw', 'yes')}<div class="fields">${select('own', 'Own rate', live.map((o) => `<option translate="no" value="${e(`${o.currency}|${o.day}`)}">${e(`${o.day} ${o.currency} ${o.rate}`)}</option>`).join(''))}${text('reason', 'Reason')}</div>`, 'Withdraw it', 'no', true)}</details>` : ''}`
    + `<h2 id="changes">Amounts that changed</h2>${changes ? `<table><tr><th>Day</th><th>What</th><th class="num">Amount</th><th class="num">Before</th><th class="num">Now</th><th>Cause</th></tr>${changes}</table>` : '<p>None.</p>'}`
    + `${typed ? `<details><summary>Rates entered earlier</summary><p>These rates stay readable. They count only in fiscal years that were closed before the rates of the Bank of Canada came in.</p><table><tr><th>Day</th><th>Currency</th><th>Rate</th><th>Source</th></tr>${typed}</table></details>` : ''}` };
}

export async function ratesPost(action, f, cid, { call }) {
  if (action !== 'set') return null;
  const off = get(f, 'withdraw') === 'yes';
  const [currency, day] = off ? get(f, 'own').split('|') : [get(f, 'currency'), get(f, 'day')];
  const r = await call('fx_rate_set', { company_id: cid, currency: currency ?? '', day: day ?? '', reason: get(f, 'reason'), ...(off ? { withdraw: true } : { rate: get(f, 'rate'), source: get(f, 'source') }) });
  if (!r.ok) return { view: '#own', ok: false, text: `Not done: ${ratesRefusal(r)}.` };
  return { view: '#own', ok: true, text: r.outcome === 'UNCHANGED' ? 'This own rate is there already.' : off ? 'The own rate is withdrawn. The amounts of this day are calculated again.' : 'The own rate is saved. The amounts of this day are calculated again.' };
}
