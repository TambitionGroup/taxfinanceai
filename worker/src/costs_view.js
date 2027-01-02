// WP-17 (FU-51 to FU-54): the page Office and vehicle of the web application. It shows cost_list of one company and fiscal
// year: what waits for an entry, the rented home, the vehicle, the kilometre rates, the mileage reports and the documents of
// these costs. K3 decides and calculates; the page only forwards. Nothing is entered in the ledger here, and questions about
// one document are answered on the page Invoices. A cost that is not among the invoices is entered here, with its original, and
// counts after its review (TFAI-NVR-002: R-084, R-085).
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when, words } from './look.js';
import { LEDGER, MILEAGE, PROBLEM, accounts, chooser, data, entryCard, field, get, hidden, invoiceRefusal, minor, option, select, text } from './invoice_view.js';
import { filedYears, reasonOf, reasonSelect } from './reason_view.js';
import { driveLink } from './review_view.js';
import { yearFields, yearName, yearOf } from './years.js';

export const HOME = { RENT: 'Rent', ELECTRICITY: 'Electricity', GAS: 'Gas or heating', WATER: 'Water', INTERNET: 'Internet', HOME_INSURANCE: 'Home insurance', OTHER_UTILITY: 'Another cost of the home' };
export const CAR = { ALLOWANCE: 'Vehicle allowance', TOLL: 'Tolls', PARKING: 'Parking', VEHICLE_COST: 'Fuel, repair or insurance' };
const NAME = { ...HOME, ...CAR };
const PAYER = [['OWNER', 'The owner, for the company'], ['COMPANY', 'The company']];
const OWNER = [['OWNER', 'The owner: allowance for each kilometre'], ['COMPANY', 'The company: its own costs'], ['NONE', 'No vehicle for the business']];
const YES = [['yes', 'Yes'], ['no', 'No']];
const UNIT = [['SQFT', 'Square feet'], ['SQM', 'Square metres']];
const DISTANCE = [['KM', 'Kilometres'], ['MI', 'Miles']];
const AREA_STATE = { WAITING: 'Waits for the CPA', CONFIRMED: 'Confirmed', REJECTED: 'Rejected' };
const DATES = [['MDY', 'Month first'], ['DMY', 'Day first']];
const MONTH = { READY: 'Calculated', MISSING: 'No mileage report', OPEN_TRIPS: 'Trips to be answered', HELD: 'Waits for an earlier month', NO_RATE: 'No kilometre rate' };
const CODES = {
  'E-INPUT-NUMBER': 'this number is not right', 'E-INPUT-AMOUNT': 'this amount is not right', 'E-INPUT-MISSING': 'this is missing', 'E-INPUT': 'this entry is not right', 'E-INVOICE-ACCOUNT': 'choose the ledger account',
  'E-OFFICE-UNIT': 'all areas have the same unit', 'E-OFFICE-AREA': 'the area of the office cannot be larger than the total area', 'E-MILEAGE': 'the report cannot be read; check the unit, the dates and the period, or download it again', 'E-COST-NOTHING': 'nothing is ready for an entry; answer the open questions first', 'E-NOT-FOUND': 'this document is not there', 'E-INPUT-TEXT': 'write a note of at most 400 characters',
  'E-INPUT-DATE': 'this date is not right', 'E-CONFIRM-PERSON': 'only the CPA or the owner can do this, on this page', 'E-VALUE-CHANGED': 'the cost changed after this page was opened; look at it again', 'E-REASON-MISSING': 'the return of this year is filed; choose the reason of the change',
  IN_INVOICES: 'this document is among the invoices already; it is reviewed there and counts once',
};
const FIELD = { business_area: 'area of the office', total_area: 'total area of the home', effective_from: 'valid from', areas: 'areas of the home', unit: 'unit', stated_percent: 'your own percent', kinds: 'own percent of one kind of cost', payer: 'who pays', landlord: 'landlord', amount: 'rent for a month', day: 'day of the month', includes: 'included in the rent',
  names: 'names on the bills', accounts: 'ledger accounts', reason: 'reason', owner: 'whose vehicle', opening_km: 'business kilometres before the first report', year: 'calendar year', first_cents: 'cents up to 5,000 km', after_cents: 'cents after 5,000 km', source_url: 'official page',
  read_on: 'read on', source_id: 'document', from_date: 'first day', to_date: 'last day', date_format: 'order of day and month', months: 'months', tax_account: 'GST/HST account', other_account: 'account on the other side',
  use: 'kind of cost', date: 'date', total: 'total', tax: 'GST/HST', paid_by: 'who paid', party: 'supplier', note: 'note', item_id: 'cost', from: 'first day' };
export function costRefusal(r) {
  const c = r?.rule === 'IN_INVOICES' ? CODES.IN_INVOICES : CODES[r?.code];
  if (c && r.rule === 'IN_INVOICES') return c;
  return c ? `${c}${FIELD[r.field] ? `: ${FIELD[r.field]}` : ''}${r.row ? ` (line ${r.row})` : ''}` : invoiceRefusal(r);
}
// every fixed text of the page, for the test of the Chinese page
export const costLabels = () => [NAME, MONTH, AREA_STATE, ITEM_STATE, CODES, FIELD, ...[PAYER, OWNER, YES, UNIT, DISTANCE, DATES].map(Object.fromEntries)].flatMap((x) => Object.values(x));

const pick = (list, v) => list.map(([k, t]) => `<option value="${k}"${k === v ? ' selected' : ''}>${e(t)}</option>`).join('');
const date = (name, label, value = '', hint = '', optional = false) => field(label, (id) => `<input type="date" id="${id}" name="${name}" value="${e(value)}"${optional ? '' : ' required'}>`, hint, optional);
const cell = (name, label, value, more = '') => `<input type="text" name="${e(name)}" aria-label="${e(label)}" value="${e(value ?? '')}"${more}>`;
const NUMBER = ' inputmode="decimal" maxlength="9"';
const table = (heads, rows) => `<table><tr>${heads.map((h) => (h.startsWith('#') ? `<th class="num">${e(h.slice(1))}</th>` : `<th>${e(h)}</th>`)).join('')}</tr>${rows.join('')}</table>`;
const account = (ctx, use, now) => `<select name="account:${use}" aria-label="Ledger account"><option value="">Not chosen</option>${accounts(ctx, ['COST', 'ASSET']).replace(/<option /g, '<option translate="no" ').replace(`value="${e(now ?? '')}"`, (m) => (now ? `${m} selected` : m))}</select>`;
const reason = () => text('reason', 'Reason');

// ------------------------------------------------------------------------------------------------------ what to do now
function nowHtml(ctx, st) {
  const { id } = ctx;
  const waiting = st.waiting ?? [];
  const free = waiting.filter((w) => Number(w.documents) > Number(w.held));
  const months = [...new Set(free.map((w) => w.month))];
  const need = [...new Set(free.map((w) => w.use))];
  const form = months.length ? ctx.form('entry', `<div class="fields">${select('month', 'Month', `<option value="">All months</option>${months.map((m) => option([m, m]).replace('<option ', '<option translate="no" ')).join('')}`)}`
    + need.map((u) => chooser(ctx, `account:${u}`, NAME[u] ?? words(u), ['COST', 'ASSET'], 'The account set below is used when you choose none')).join('')
    + `${chooser(ctx, 'tax_account', 'GST/HST account', ['TAX'])}${chooser(ctx, 'other_account', 'Account of the owner', ['SHAREHOLDER'])}</div>`, 'Draft the entries') : '';
  return `<section class="panel"><h2>What to do now</h2><p>${st.checked_at ? `<span>Last check: ${e(when(st.checked_at))}.</span>` : 'The costs of this year were not checked yet.'} <a href="/app/c/${id}/invoices?side=EXPENSE#problems">Open questions are answered on the page Invoices</a></p>`
    + `${ctx.form('check', '', 'Check the costs of this year', 'play', Boolean(st.checked_at))}</section>`
    + `<h2 id="entries">Costs the owner paid for the company</h2>${waiting.length ? `<p>These are not in the ledger yet. One entry holds a whole month.</p>${table(['Month', 'Cost', '#Documents', '#Company part', 'State'],
      waiting.map((w) => `<tr><td translate="no">${e(w.month)}</td><td>${e(NAME[w.use] ?? words(w.use))}</td><td class="num">${e(w.documents)}</td><td class="num">${minor(w.amount)}</td><td>${Number(w.held) ? 'An open question first' : 'Ready'}</td></tr>`))}${form}` : '<p>Nothing waits for an entry.</p>'}`
    + ((st.instructions ?? []).length ? `<h3>Enter these in the ledger</h3>${st.instructions.map((c) => entryCard(ctx, c, String(c.instructions.entry_date).slice(0, 7))).join('')}` : '');
}

// ------------------------------------------------------------------------------------------------------ the rented home
// The areas of the fiscal year (Owner, 2026-12-25): the client enters them, the CPA confirms, corrects or rejects them with a note.
// The share is calculated; the confirmed figures are kept as a record in the folder Processed.
function areaHtml(ctx, st, { part, whole, unit }) {
  const list = ctx.areas;
  const figures = (a) => `<div class="fields">${text('business_area', 'Area of the office', { max: 9, value: a.business_area })}${text('total_area', 'Total area of the home', { max: 9, value: a.total_area })}${select('unit', 'Unit', pick(UNIT, a.unit))}`
    + `${text('note', 'Note', { optional: true, max: 400, hint: a.area_id ? 'Required when you reject them' : '' })}</div>`;
  const shown = (a) => `${e(a.business_area)} / ${e(a.total_area)} <span>${Object.fromEntries(UNIT)[a.unit]}</span>`;
  const rows = list.map((a) => `<tr><td translate="no">${e(ctx.years.find((x) => x.start === a.from)?.name ?? a.fiscal_year)}</td><td class="num">${shown(a)}${a.entered ? `<br><small>Entered by the client: ${shown(a.entered)}</small>` : ''}</td><td class="num">${e(Number(a.share))}%</td><td><span class="state ${{ CONFIRMED: 'accepted', WAITING: 'waiting' }[a.state] ?? 'rejected'}">${AREA_STATE[a.state] ?? ''}</span></td>`
    + `<td>${[a.note, a.cpa_note].filter(Boolean).map((n) => data(n)).join('<br>')}</td></tr>`);
  const wait = list.find((a) => a.state === 'WAITING');
  const last = list.find((a) => a.from === ctx.y?.start) ?? { business_area: part || '', total_area: whole || '', unit };
  const buttons = `<div class="row"><button name="decision" value="CONFIRM">${icon('yes')}Confirm</button><button class="quiet" name="decision" value="CORRECT">${icon('edit')}Save my correction</button><button class="quiet" name="decision" value="REJECT">${icon('no')}Reject</button></div>`;
  const review = wait && !ctx.client ? `<section class="card"><h3>Review the areas the client entered</h3><p><span>Business share</span>: ${e(Number(wait.share))}%</p>${ctx.form('decide', `${hidden('area_id', wait.area_id)}${figures(wait)}`, buttons)}</section>` : '';
  return `${rows.length ? table(['Fiscal year', '#Office / home', '#Business share', 'State', 'Note'], rows) : ''}${review}${!ctx.y || (review && wait.from === ctx.y.start) ? '' : `<h3>Areas of the fiscal year</h3><p><strong>${yearName(ctx.y)}</strong></p><p>Enter the two areas; the business share is calculated from them.${ctx.client ? ' The CPA confirms them before they are used.' : ''}</p>`
    + ctx.form('area', figures({ ...last, area_id: undefined }), 'Save the areas')}`;
}

function officeHtml(ctx, st) {
  const [now, ...before] = st.office ?? [];
  const s = now ?? { areas: [], kinds: {}, accounts: {}, names: [] };
  const rent = s.rent ?? {};
  const sum = (list) => Number(list.reduce((n, a) => n + Number(a.size || 0), 0).toFixed(2));
  const whole = sum(s.areas ?? []);
  const part = Number((s.areas ?? []).reduce((n, a) => n + (Number(a.size || 0) * (a.use === 'BUSINESS' ? 100 : a.use === 'SHARED' ? Number(a.percent || 0) : 0)) / 100, 0).toFixed(2));
  const area = areaHtml(ctx, st, { part, whole, unit: s.unit ?? 'SQFT' });  // the only figures a client enters (Owner order of 2026-12-25)
  const said = now ? `<dl><dt>Valid from</dt><dd>${e(now.effective_from)}</dd><dt>Business share</dt><dd>${e(now.share)}%</dd>`
    + `${rent.amount_minor ? `<dt>Rent for a month</dt><dd>${minor(rent.amount_minor)}</dd>` : ''}</dl>${before.length ? `<p>Earlier: ${before.map((x) => `<span>${e(x.effective_from)}: ${e(x.share)}%</span>`).join(', ')}</p>` : ''}` : '<p>No confirmed areas yet.</p>';
  const body = `${(s.areas ?? []).map((a) => `${hidden('area_name', a.name)}${hidden('area_size', a.size)}${hidden('area_use', a.use)}${hidden('area_percent', a.percent)}`).join('')}${hidden('unit', s.unit ?? 'SQFT')}${hidden('stated_percent', s.stated ?? '')}`
    + `<h3>Rent</h3><div class="fields">${text('landlord', 'Landlord', { optional: true, max: 120, value: rent.landlord ?? '', hint: 'Leave the rent empty when each month has its own invoice' })}${text('amount', 'Rent for a month', { optional: true, max: 12, value: rent.amount_minor ? minor(rent.amount_minor).replaceAll(',', '') : '' })}`
    + `${text('day', 'Day of the month', { optional: true, max: 2, value: rent.day ?? '' })}${select('rent_payer', 'Who pays the rent', pick(PAYER, rent.payer ?? s.payer ?? 'OWNER'))}</div>${hidden('source_id', rent.source_id ?? '')}`
    + `<h3>Kinds of cost</h3>${table(['Cost', 'Own percent', 'Included in the rent', 'Ledger account'], Object.entries(HOME).map(([k, t]) => `<tr><td>${e(t)}</td><td>${cell(`kind:${k}`, 'Own percent', s.kinds?.[k], NUMBER)}</td>`
      + `<td>${k === 'RENT' ? '' : `<select name="in:${k}" aria-label="Included in the rent">${pick(YES, (rent.includes ?? []).includes(k) ? 'yes' : 'no')}</select>`}</td><td>${account(ctx, k, s.accounts?.[k])}</td></tr>`))}`
    + `<div class="fields">${select('payer', 'Who pays the bills', pick(PAYER, s.payer ?? 'OWNER'))}${text('names', 'Names on the bills', { optional: true, max: 1000, value: (s.names ?? []).join('; '), hint: 'Your own name when the bills are in it, with ; between names' })}`
    + `${date('effective_from', 'Valid from', s.effective_from ?? st.from, 'A change of the rent gets a new date; the earlier days keep their amount')}${reason()}</div>`;
  return `<h2 id="home">The rented home</h2>${said}${area}<details><summary>Rent, bills and ledger accounts</summary>${ctx.form('office', body, 'Save the home')}</details>`;
}

// ------------------------------------------------------------------------------------------------------ the vehicle
function vehicleHtml(ctx, st) {
  const now = st.vehicle?.[0];
  const s = now ?? {};
  const [a, b] = [st.from, st.to].map((d) => Number(String(d).slice(0, 4)));
  const years = a === b ? [a] : [a, b];
  const open = Object.assign({}, ...[...(st.vehicle ?? [])].reverse().map((v) => v.opening_km ?? {}));
  const body = `<div class="fields">${select('owner', 'Whose vehicle', pick(OWNER, s.owner ?? 'OWNER'))}${text('description', 'Vehicle', { optional: true, max: 120, value: s.description ?? '' })}${select('payer', 'Who pays tolls and parking', pick(PAYER, s.payer ?? 'OWNER'))}`
    + `${select('ontario_90', 'At least 90% of the kilometres in Ontario', pick(YES, s.ontario_90 === false ? 'no' : 'yes'), 'The allowance then holds 13% HST, else 5% GST')}`
    + years.map((y) => text(`km:${y}`, `Business kilometres of ${y} before the first report`, { optional: true, max: 10, value: open[y] ?? '', hint: 'Only when the vehicle was used before the first report of the year' })).join('')
    + `${text('names', 'Names on the bills', { optional: true, max: 1000, value: (s.names ?? []).join('; '), hint: 'Your own name when the bills are in it, with ; between names' })}${date('effective_from', 'Valid from', s.effective_from ?? st.from)}${reason()}</div>`
    + `${Object.entries(open).filter(([y]) => !years.includes(Number(y))).map(([y, v]) => hidden(`km:${y}`, v)).join('')}${table(['Cost', 'Ledger account'], Object.entries(CAR).map(([k, t]) => `<tr><td>${e(t)}</td><td>${account(ctx, k, s.accounts?.[k])}</td></tr>`))}`;
  const rates = st.rates ?? [];
  const missing = years.filter((y) => !rates.some((r) => Number(r.year) === y));
  return `<h2 id="vehicle">The vehicle</h2>${now ? `<dl><dt>Whose vehicle</dt><dd>${e(Object.fromEntries(OWNER)[now.owner])}</dd>${now.description ? `<dt>Vehicle</dt><dd translate="no">${e(now.description)}</dd>` : ''}<dt>Valid from</dt><dd>${e(now.effective_from)}</dd></dl>` : '<p>Nothing is said about the vehicle yet.</p>'}`
    + `<details${now ? '' : ' open'}><summary>${now ? 'Change it' : 'Set it'}</summary>${ctx.form('vehicle', body, 'Save the vehicle')}</details>`
    + `<h3 id="rates">Kilometre rates</h3>${rates.length ? table(['Calendar year', '#Up to 5,000 km', '#After 5,000 km', 'Official source', 'Read on'], rates.map((r) => `<tr><td>${e(r.year)}</td><td class="num">$${e((Number(r.first) / 100).toFixed(4).replace(/00$/, ''))}</td><td class="num">$${e((Number(r.after) / 100).toFixed(4).replace(/00$/, ''))}</td>`
      + `<td>${String(r.source).startsWith('https://') ? `<a href="${e(r.source)}" rel="noreferrer">Government of Canada</a>` : ''}</td><td>${e(r.read_on)}</td></tr>`)) : ''}`
    + missing.map((y) => `<p>The rate of ${y} is missing. Take it from the official page.</p>${ctx.form('rate', `${hidden('year', y)}<div class="fields">${text('first_cents', 'Cents up to 5,000 km', { max: 6 })}${text('after_cents', 'Cents after 5,000 km', { max: 6 })}`
      + `${text('source_url', 'Address of the official page', { max: 400, hint: 'A page of canada.ca or of the laws of Canada' })}${date('read_on', 'Read on')}${reason()}</div>`, 'Save the rate')}`).join('');
}

const finding = (f) => { const { code, ...more } = f; const n = Object.values(more).filter((v) => typeof v !== 'object').join(' '); return `<span>${e(MILEAGE[code] ?? words(code))}</span>${n ? ` ${data(n)}` : ''}`; };
function mileageHtml(ctx, st) {
  const reports = st.reports ?? [];
  const open = reports.filter((r) => r.state !== 'READY');
  const months = (st.months ?? []).filter((m) => m.state !== 'NOT_ENDED');
  return `<h2 id="mileage">Mileage reports</h2><p>Download the report of your mileage app as CSV, one for each part of a calendar year, and put it into the Inbox folder of the expense invoices.</p>`
    + `${reports.length ? table(['Report', 'First day', 'Last day', '#Trips', 'State'], reports.map((r) => `<tr><td translate="no">${e(r.name)}</td><td>${e(r.from ?? '')}</td><td>${e(r.to ?? '')}</td><td class="num">${e(r.trips)}</td><td>${r.state === 'READY' ? 'Read' : 'Not read'}${(r.findings ?? []).length ? `: ${r.findings.map(finding).join(', ')}` : ''}</td></tr>`)) : '<p>No report yet.</p>'}`
    + `${open.length ? `<h3>Help to read a report</h3>${ctx.form('mileage', `<div class="fields">${select('source_id', 'Report', open.map((r) => option([r.source_id, r.name]).replace('<option ', '<option translate="no" ')).join(''))}${select('unit', 'Distances in', `<option value="">As the report says</option>${pick(DISTANCE)}`)}`
      + `${select('date_format', 'Dates', `<option value="">As the report says</option>${pick(DATES)}`)}${date('from_date', 'First day', '', '', true)}${date('to_date', 'Last day', '', '', true)}${reason()}</div>`, 'Read it again', 'play')}` : ''}`
    + `${[...Map.groupBy(months, (m) => String(m.month).slice(0, 4))].map(([y, months]) => `<h3>Allowance of the calendar year ${e(y)}</h3>${table(['Month', '#Business km', '#Private km', '#Business km before it in the year', '#Allowance', 'State'], months.map((m) => `<tr><td translate="no">${e(m.month)}</td><td class="num">${e(m.km)}</td><td class="num">${e(m.private_km)}</td><td class="num">${e(m.before ?? '')}</td><td class="num">${minor(m.amount)}</td><td>${e(MONTH[m.state] ?? words(m.state))}</td></tr>`))}<p><span>Business kilometres: ${e(Number(months.reduce((n, m) => n + Number(m.km || 0), 0).toFixed(1)))}</span>, <span>allowance: ${minor(months.reduce((n, m) => n + Number(m.amount || 0), 0))}</span></p>`).join('')}`;
}

// ------------------------------------------------------------------------------------------------------ costs entered by themselves
const ITEM_STATE = { ENTERED: 'Waits for your review', ACCEPTED: 'Accepted', REJECTED: 'Rejected' };
const ITEM_CLASS = { ENTERED: 'waiting', ACCEPTED: 'accepted' };
const USES = Object.entries(NAME).filter(([k]) => k !== 'RENT' && k !== 'ALLOWANCE');
const PAID = [['COMPANY', 'The company'], ['OWNER', 'A person, for the company']];
const plain = (n) => (n === null || n === undefined ? '' : minor(n).replaceAll(',', ''));
// R-043: the original opens on this page, and Back leads to the list again
const paper = (ctx, st, id) => (driveLink(st.originals?.[id]?.file_id) ? `<a href="/app/c/${ctx.id}/costs?original=${e(id)}#original">Original</a>` : '');
function originalHtml(ctx, st) {
  const x = st.originals?.[ctx.original];
  const view = driveLink(x?.file_id, 'preview');
  if (!view) return '';
  return `<section class="panel" id="original"><h2>The original</h2><p>${data(x.name ?? '')}</p><p class="row"><a class="button quiet" href="/app/c/${ctx.id}/costs#items">${icon('back')}Back</a> <a href="${e(driveLink(x.file_id))}" target="_blank" rel="noopener noreferrer">Open the original in Google Drive</a></p>`
    + `<iframe src="${e(view)}" title="The original" width="640" height="820" sandbox="allow-scripts allow-same-origin allow-popups" referrerpolicy="no-referrer"></iframe></section>`;
}
function itemForm(ctx, st, x) {
  const files = [...(x?.source_id && st.originals?.[x.source_id] ? [[x.source_id, st.originals[x.source_id].name]] : []), ...(st.receipts ?? []).map((f) => [f.source_id, f.name])];
  return ctx.form('item', `${x ? hidden('item_id', x.item_id) : ''}<div class="fields">${select('use', 'Cost', pick(USES, x?.use))}${text('party', 'Supplier', { max: 160, value: x?.party ?? '' })}${date('date', 'Date of the document', x?.date ?? '')}`
    + `${date('from_date', 'First day it covers', x?.from_date ?? '')}${date('to_date', 'Last day it covers', x?.to_date ?? '')}${text('total', 'Total, tax included', { max: 12, value: plain(x?.total), hint: 'For example 339.00' })}${text('tax', 'GST/HST in it', { max: 12, value: x ? plain(x.tax) : '', hint: 'As printed; 0 if none is shown' })}`
    + `${select('payer', 'Who paid', pick(PAID, x?.payer ?? 'COMPANY'))}${text('paid_by', 'Name of the person who paid', { optional: true, max: 120, value: x?.paid_by ?? '', hint: 'Needed when a person paid; the company then owes this person the amount' })}`
    + `${select('source_id', 'Document', `<option value="">No document</option>${files.map((f) => `<option translate="no" value="${e(f[0])}"${f[0] === x?.source_id ? ' selected' : ''}>${e(f[1])}</option>`).join('')}`)}${text('note', 'Note', { optional: true, max: 400, value: x?.note ?? '' })}`
    + `${x ? `${text('reason', 'Reason', { optional: true, max: 400, hint: 'Needed to change a cost that was reviewed, and for “Another reason”' })}` : ''}${x ? reasonSelect('', false) : ''}</div>`, x ? 'Save the correction' : 'Enter the cost');
}
function itemsHtml(ctx, st) {
  const items = st.items ?? [];
  const totals = st.totals ?? [];
  const who = (x) => (x.payer === 'OWNER' ? data(x.paid_by) : 'The company');
  const card = (x) => `<section class="card"><h3><span>${e(NAME[x.use] ?? words(x.use))}</span>: ${data(x.party)}, ${minor(x.total)}</h3><p><span class="state waiting">${ITEM_STATE.ENTERED}</span> ${paper(ctx, st, x.source_id)}</p><dl><dt>Date</dt><dd>${e(x.date)}</dd><dt>Days it covers</dt><dd>${e(x.from_date)} to ${e(x.to_date)}</dd>`
    + `<dt>Total, tax included</dt><dd>${minor(x.total)}</dd><dt>GST/HST in it</dt><dd>${minor(x.tax)}</dd><dt>Paid by</dt><dd>${who(x)}</dd>${x.share === null || x.share === undefined ? '' : `<dt>Business share</dt><dd>${e(Number(x.share))}%</dd>`}${x.note ? `<dt>Note</dt><dd>${data(x.note)}</dd>` : ''}<dt>Entered by</dt><dd>${x.origin === 'AI' ? 'The AI assistant' : 'A person'}</dd></dl>`
    + `${(x.findings ?? []).length ? `<ul>${x.findings.map((f) => `<li>${e(PROBLEM[f.code ?? f] ?? words(String(f.code ?? f)))}</li>`).join('')}</ul>` : ''}${(x.double ?? []).length ? `<p class="notice warn">A cost of the same document, or of the same amount and nearly the same day, is there already. Accept this one only with a reason.</p><ul>${x.double.map((d) => `<li>${data(d.party)}, ${e(d.issue)}</li>`).join('')}</ul>` : ''}`
    + `${ctx.form('review', `${hidden('item_id', x.item_id)}${hidden('version_no', x.version_no)}<div class="fields">${text('reason', 'Reason', { optional: true, max: 400, hint: (x.double ?? []).length ? 'Needed' : ctx.filed ? 'Needed when you reject it, and for “Another reason”' : 'Needed when you reject it' })}${ctx.filed ? reasonSelect('', false) : ''}</div>`,
      `<div class="row"><button name="decision" value="ACCEPT">${icon('yes')}Accept the cost</button><button class="quiet" name="decision" value="REJECT">${icon('no')}Reject</button></div>`)}<details><summary>Correct it</summary>${itemForm(ctx, st, x)}</details></section>`;
  const wait = items.filter((x) => x.state === 'ENTERED');
  const done = items.filter((x) => x.state !== 'ENTERED');
  const add = (k) => totals.reduce((n, t) => n + Number(t[k]), 0);
  return `<h2 id="items">Totals of the costs</h2><p>Only the reviewed costs reach the working papers.</p>${totals.length ? table(['Cost', '#Entered, not reviewed', '#Amount', '#Reviewed', '#Amount'], [...totals.map((t) => `<tr><td>${e(NAME[t.use] ?? words(t.use))}</td><td class="num">${e(t.entered)}</td><td class="num">${minor(t.entered_total)}</td><td class="num">${e(t.reviewed)}</td><td class="num">${minor(t.reviewed_total)}</td></tr>`),
    `<tr><td><strong>Total</strong></td><td class="num">${add('entered')}</td><td class="num"><strong>${minor(add('entered_total'))}</strong></td><td class="num">${add('reviewed')}</td><td class="num"><strong>${minor(add('reviewed_total'))}</strong></td></tr>`]) : '<p>None.</p>'}`
    + `<h2>Costs that are not among the invoices</h2><p>A receipt or a bill that a person or the company paid. Every one is reviewed before it counts.</p>${wait.map(card).join('')}`
    + `${done.length ? table(['Date', 'Cost', 'Supplier', '#Total', 'Paid by', 'State', ''], done.map((x) => `<tr><td>${e(x.date)}</td><td>${e(NAME[x.use] ?? words(x.use))}</td><td>${data(x.party)} ${paper(ctx, st, x.source_id)}</td><td class="num">${minor(x.total)}</td><td>${who(x)}</td><td><span class="state ${ITEM_CLASS[x.state] ?? 'rejected'}">${ITEM_STATE[x.state] ?? e(words(x.state))}</span>${x.reason ? `<br>${data(x.reason)}` : ''}</td>`
      + `<td><details><summary>Correct it</summary>${itemForm(ctx, st, x)}</details></td></tr>`)) : wait.length ? '' : '<p>None.</p>'}<details><summary>Enter a cost</summary>${itemForm(ctx, st)}</details>`;
}

function documentsHtml(ctx, st) {
  const docs = st.documents ?? [];
  const part = (d) => (d.value === null || d.value === undefined || d.share === null || d.share === undefined ? null : Math.round((Number(d.value) * Number(d.share)) / 100));
  return `<h2 id="documents">Documents of the year</h2>${docs.length ? table(['Date', 'Cost', 'Supplier', 'Number', '#Total', '#Business share', '#Company part', '#GST/HST the document supports', 'Ledger'],
    docs.map((d) => `<tr><td>${e(d.issue)}</td><td>${e(NAME[d.use] ?? words(d.use))}</td><td>${d.record_id ? `<a href="/app/c/${ctx.id}/confirm/${e(d.record_id)}" translate="no">${e(d.party)}</a>` : d.kind === 'ALLOWANCE' ? '' : data(d.party)} ${paper(ctx, st, d.source_id)}</td><td translate="no">${e(d.number ?? '')}</td><td class="num">${minor(d.value)}</td>`
      + `<td class="num">${d.share === null || d.share === undefined ? '' : `${e(Number(d.share))}%`}</td><td class="num">${minor(part(d))}</td><td class="num">${minor(d.itc)}</td><td>${e(LEDGER[d.ledger] ?? words(d.ledger))}</td></tr>`)) : '<p>None.</p>'}`
    + '<p>The working papers of rent, utilities and vehicle are written to the company folder in Google Drive with each check.</p>';
}

// areas: office_area_list; client: the page of a client; y: the fiscal year of the page, one of years
export function costsHtml(st, csrf, cid, { areas = [], client = false, y, years = [], original = '' } = {}) {
  if (!st.ok) return { status: 409, body: `<p>${e(costRefusal(st))}</p>` };
  const ctx = { id: e(cid), y, years, areas, client, original: UUID_RE.test(original) ? original : '', filed: y ? filedYears(years).has(Number(y.year)) : false, accounts: st.accounts ?? [],
    form: (action, body, label, ic = 'save', quiet = false) => `<form method="post" action="/app/costs/${action}">${hidden('csrf', csrf)}${hidden('company_id', cid)}${yearFields(y)}${body}${label.startsWith('<') ? label : `<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${e(label)}</button></p>`}</form>` };
  return { status: 200, body: [originalHtml, nowHtml, itemsHtml, officeHtml, vehicleHtml, mileageHtml, documentsHtml].map((f) => f(ctx, st)).join(''), frame: Boolean(ctx.original && st.originals?.[ctx.original]) };
}

// ------------------------------------------------------------------------------------------------------ actions
const list = (s) => s.split(';').map((x) => x.trim()).filter(Boolean);
const chosen = (f, prefix, uses) => Object.fromEntries(uses.map((k) => [k, get(f, `${prefix}:${k}`)]).filter(([, v]) => v));
const given = (f, keys) => Object.fromEntries(keys.map((k) => [k, get(f, k)]).filter(([, v]) => v));
const areaOf = (f) => ({ business_area: get(f, 'business_area').replaceAll(',', ''), total_area: get(f, 'total_area').replaceAll(',', ''), unit: get(f, 'unit'), ...given(f, ['note']) });
const ACTIONS = {
  check: () => ({ tool: 'invoice_reconcile', year: true, input: { side: 'EXPENSE' }, say: (r) => `Checked: ${r.sides[0].counts.documents} invoices, ${r.sides[0].counts.problems} open problems.` }),
  area: (f) => ({ tool: 'office_area_set', input: { ...areaOf(f), ...yearOf(f) }, say: (r) => `The areas are saved. The business share is ${Number(r.share)}%.${r.state === 'WAITING' ? ' The CPA confirms them before they are used.' : ''}` }),
  decide: (f) => ({ tool: 'office_area_decide', input: { area_id: Number(get(f, 'area_id')), decision: get(f, 'decision'), ...(get(f, 'decision') === 'CORRECT' ? areaOf(f) : given(f, ['note'])) },
    say: (r) => (r.state === 'REJECTED' ? 'The areas are rejected. The client has a to-do with your note.' : `The areas are confirmed. The business share is ${Number(r.share)}%.`) }),
  office: (f) => {
    const [names, sizes, uses, percents] = ['area_name', 'area_size', 'area_use', 'area_percent'].map((k) => f.getAll(k).map((v) => String(v).trim()));
    const areas = names.slice(0, 30).map((name, i) => ({ name, size: sizes[i] ?? '', use: uses[i] ?? '', ...(uses[i] === 'SHARED' ? { percent: percents[i] ?? '' } : {}) })).filter((a) => a.name || a.size);
    const amount = get(f, 'amount').replaceAll(',', '');
    const rent = amount || get(f, 'landlord') ? { rent: { landlord: get(f, 'landlord'), amount, ...given(f, ['day', 'source_id']), payer: get(f, 'rent_payer'), includes: Object.keys(HOME).filter((k) => get(f, `in:${k}`) === 'yes') } } : {};
    return { tool: 'office_set', input: { effective_from: get(f, 'effective_from'), payer: get(f, 'payer'), ...(areas.length ? { unit: get(f, 'unit'), areas } : {}), ...given(f, ['stated_percent']), kinds: chosen(f, 'kind', Object.keys(HOME)), ...rent,
      names: list(get(f, 'names')), accounts: chosen(f, 'account', Object.keys(HOME)), reason: get(f, 'reason') }, say: (r) => `The home is saved: ${r.share}% is business. Check the costs again.` };
  },
  vehicle: (f) => ({ tool: 'vehicle_set', input: { effective_from: get(f, 'effective_from'), owner: get(f, 'owner'), ...given(f, ['description']), payer: get(f, 'payer'), ontario_90: get(f, 'ontario_90') === 'yes',
    opening_km: Object.fromEntries([...f.keys()].filter((k) => /^km:20[0-9]{2}$/.test(k)).map((k) => [k.slice(3), get(f, k).replaceAll(',', '')]).filter(([, v]) => v)), names: list(get(f, 'names')), accounts: chosen(f, 'account', Object.keys(CAR)), reason: get(f, 'reason') },
  say: () => 'The vehicle is saved. Check the costs again.' }),
  rate: (f) => ({ tool: 'vehicle_rate_set', input: { year: Number(get(f, 'year')), ...given(f, ['first_cents', 'after_cents', 'source_url', 'read_on']), reason: get(f, 'reason') }, say: () => 'The rate is saved. Check the costs again.' }),
  mileage: (f) => ({ tool: 'mileage_record', input: { ...given(f, ['source_id', 'unit', 'date_format', 'from_date', 'to_date']), reason: get(f, 'reason') }, say: (r) => `The report is read: ${r.trips} trips. Check the costs again.` }),
  item: (f) => ({ tool: 'cost_item_enter', input: { ...given(f, ['item_id', 'use', 'party', 'date', 'from_date', 'to_date', 'payer', 'source_id', 'note', 'reason']), ...(get(f, 'payer') === 'OWNER' ? given(f, ['paid_by']) : {}), total: get(f, 'total').replaceAll(',', ''), tax: get(f, 'tax').replaceAll(',', ''), ...reasonOf(f) },
    say: (r) => (r.state === 'UNCHANGED' ? 'Nothing changed.' : 'The cost is entered. It counts after its review.') }),
  review: (f) => ({ tool: 'cost_item_review', input: { item_id: get(f, 'item_id'), version_no: Number(get(f, 'version_no')), decision: get(f, 'decision'), ...given(f, ['reason']), ...reasonOf(f) },
    say: (r) => (r.state === 'REJECTED' ? 'The cost is rejected. It does not count.' : 'The cost is accepted and counts in the reports.') }),
  entry: (f) => ({ tool: 'cost_entry', year: true, input: { ...(get(f, 'month') ? { months: [get(f, 'month')] } : {}), accounts: chosen(f, 'account', Object.keys(NAME)), ...given(f, ['tax_account', 'other_account']) },
    say: (r) => `${r.entries.length} entries are drafted. Enter them in the ledger; they are listed below.` }),
};

// One form of the page. deps: { call(tool, input) } -> { view, text, ok }
export async function costsPost(action, form, cid, { call }) {
  const view = '';
  const a = Object.hasOwn(ACTIONS, action) ? ACTIONS[action](form) : null;
  if (!a) return null;
  if (a.input.source_id !== undefined && !UUID_RE.test(a.input.source_id)) return { view, ok: false, text: `Not done: ${costRefusal({ code: 'E-INPUT', field: 'source_id' })}.` };
  const r = await call(a.tool, { company_id: cid, ...(a.year ? yearOf(form) : {}), ...a.input });
  return r.ok ? { view, ok: true, text: a.say(r) } : { view, ok: false, text: `Not done: ${costRefusal(r)}.` };
}
