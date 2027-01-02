// R1a Settings web view (FSD 1.0 FU-11 item 0, FU-4, FU-28; SET-004, SET-005, SET-008, UI-017, NFR-017).
// The forms of screens S02 to S05 and field F-090 (S08) with the SET-008 lists. Every input carries the rule ID of
// its field (data-rule) and is checked on change and on submit in the browser by the same code and rule file as the
// Worker (field_check.js, sent as /app/assets/settings.js); K3 checks every rule again and decides. The view submits
// the whole content as a new settings version from the current one; a material change waits for the user's
// confirmation of the exact version (number and content hash shown with its impact list).
import { FIELD_RULES } from './field_rules.js';
import { makeFieldCheck, message } from './field_check.js';
import { makeSettingsCheck, settingsCheck } from './settings_check.js';
import { SCRIPT_HEAD, icon, unknown, when, words } from './look.js';
import { FILLED, choicesOf, fillButton, foundAccount, numbersHtml, sourcesOf } from './settings_papers_view.js';
import { escapeHtml, UUID_RE } from './util.js';

const R = (id) => FIELD_RULES.rules[id];

// The settings content's sections and their fields, keyed by rule ID (K3 tfai_settings_rule). group: what is opened by one press of
// "Change" (R-051); the bank accounts are the group "accounts"
export const SECTIONS = [
  { key: 'profile', group: 'company', title: 'Company profile', fields: ['F-010', 'F-011', 'F-012', 'F-013', 'F-014', 'F-015',
    'F-016', 'F-017', 'F-018', 'F-019', 'F-020', 'F-021', 'F-022', 'F-023'] },
  { key: 'profile', group: 'records', title: 'Where the records are kept', fields: ['F-024', 'F-025', 'F-026', 'F-027', 'F-028'] },
  { key: 'tax', group: 'tax', title: 'Tax registration', fields: ['F-030', 'F-031', 'F-032', 'F-033', 'F-034', 'F-035', 'F-036',
    'F-037', 'F-038', 'F-039', 'F-040', 'F-041', 'F-042', 'F-043'] },
  { key: 'fiscal', group: 'fiscal', title: 'Fiscal year', fields: ['F-050', 'F-051', 'F-055'] },
  { key: 'ledger', group: 'ledger', title: 'Designated ledger', fields: ['F-090', 'F-096', 'F-097', 'F-098'] },
  { key: 'notes', group: 'note', title: 'Note', fields: ['F-029'] },
];
const GROUPS = [...SECTIONS.map((s) => s.group), 'accounts'];
export const groupOf = (path) => {
  const [key, id] = [path.slice(0, path.indexOf('/')), path.slice(path.lastIndexOf('/') + 1)];
  return key === 'accounts' ? 'accounts' : (SECTIONS.find((s) => s.key === key && s.fields.includes(id)) ?? SECTIONS.find((s) => s.key === key))?.group;
};
export const PERIOD_FIELDS = ['F-052', 'F-053', 'F-054', 'F-056'];
export const ACCOUNT_FIELDS = ['F-060', 'F-061', 'F-062', 'F-063', 'F-064', 'F-065', 'F-066', 'F-067'];
const PROVENANCE = { ENTERED: 'entered', USER_CONFIRMED: 'confirmed by you', CPA_CONFIRMED: 'matches a CPA document',
  SOURCE_VERIFIED: 'matches a source' };

// What the user reads in a list; the stored value stays the rule file's code
const CHOICES = {
  'F-015': { FEDERAL: 'Federal (Canada)' }, 'F-061': { CHEQUING: 'Chequing', SAVINGS: 'Savings', CREDIT_CARD: 'Credit card',
    LINE_OF_CREDIT: 'Line of credit', LOAN: 'Loan', INVESTMENT: 'Investment' },
  'F-054': { REGULAR: 'Regular (a full year)', SHORT: 'Short (for example the first year)', SPECIAL: 'Special (another year end)' },
  'F-056': { OPEN: 'Open: still being worked on', FINALIZED: 'Finished: the return is filed' },
  'F-097': { LEDGER_ENTRY_ID: 'The ledger shows its own entry number', TFAI_REFERENCE_IN_MEMO: 'A TaxFinanceAI reference in the memo' },
};
const PLACES = { AB: 'Alberta', BC: 'British Columbia', MB: 'Manitoba', NB: 'New Brunswick', NL: 'Newfoundland and Labrador',
  NS: 'Nova Scotia', NT: 'Northwest Territories', NU: 'Nunavut', ON: 'Ontario', PE: 'Prince Edward Island', QC: 'Quebec',
  SK: 'Saskatchewan', YT: 'Yukon' };
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December'];
export const settingsLabels = () => [SHORT, HINTS, PLACES, PROVENANCE, CODES, STATE, Object.fromEntries(ELSEWHERE), ...Object.values(CHOICES)].flatMap((x) => Object.values(x));
export const choiceText = (id, v) => CHOICES[id]?.[v] ?? (['F-015', 'F-019'].includes(id) ? PLACES[v] : undefined)
  ?? (/^[A-Z]{3}$/.test(v) ? v : words(v));

// The short title of a field on the page, where the name in the rule file is long
const SHORT = {
  'F-013': 'Business number', 'F-014': 'Corporate tax account', 'F-015': 'Incorporated under', 'F-019': 'Province', 'F-023': 'Currency', 'F-024': 'Ledger data', 'F-025': 'Google Drive folder', 'F-026': 'Backups', 'F-027': 'Database and server',
  'F-028': 'CRA permission', 'F-029': 'Note', 'F-030': 'CCPC all year', 'F-031': 'Small business deduction', 'F-032': 'Associated corporations', 'F-033': 'Taxable income last year', 'F-034': 'Business limit', 'F-035': 'Tax instalments',
  'F-038': 'GST/HST since', 'F-039': 'GST/HST period', 'F-040': 'GST/HST instalments', 'F-041': 'Has a payroll account', 'F-043': 'Dividends or interest paid', 'F-050': 'Year-end month', 'F-051': 'Year-end day',
  'F-052': 'First day', 'F-053': 'Last day', 'F-054': 'Kind of period', 'F-055': 'First year to process', 'F-056': 'State', 'F-060': 'Name of the account', 'F-061': 'Kind of account', 'F-064': 'Last 4 digits', 'F-065': 'Opening date', 'F-066': 'Opening balance', 'F-067': 'Statements arrive',
  'F-090': 'Ledger', 'F-096': 'Name of the books', 'F-097': 'How entries are found again', 'F-098': 'Chart of accounts',
};
export const titleOf = (id) => SHORT[id] ?? R(id)?.field ?? id;

// What to enter, with an example where the form is not obvious
const HINTS = {
  'F-010': 'Exactly as on the certificate of incorporation.', 'F-015': 'Federal, or the province of the incorporation.', 'F-016': 'The date on the certificate of incorporation.', 'F-017': 'The street address of the head office.', 'F-018': 'The city of the head office.',
  'F-019': 'The province of the head office. It decides the GST/HST rate.', 'F-021': 'The CRA and the CPA reach the company here.', 'F-023': 'The currency of the books and of the tax return.', 'F-024': 'The country where Wave, or another ledger, keeps its data.', 'F-025': 'The country where Google Drive keeps the files.',
  'F-026': 'The country where the backups are kept.', 'F-027': 'The country where this system runs.', 'F-029': 'For your own use. It changes nothing in the calculations.', 'F-030': 'A Canadian-controlled private corporation during the whole tax year.', 'F-031': 'Claimed for this year or the year before.',
  'F-032': 'Corporations under common control share one business limit.', 'F-033': 'Line 360 of the T2 return of the year before; for associated corporations the total of the group.', 'F-035': 'How often the corporation pays its tax in advance.', 'F-036': 'Yes when the company has a GST/HST account.',
  'F-038': 'The day the registration took effect.', 'F-039': 'The reporting period on the letter of the CRA.', 'F-040': 'Only for an annual filer whose net tax was $3,000 or more.', 'F-041': 'Yes when the company has a payroll account with the CRA.', 'F-043': 'Yes when T5 slips are needed for the calendar year.',
  'F-050': 'The month in which the fiscal year ends.', 'F-051': 'The last day of the fiscal year, for example 31.', 'F-052': 'The first day of this fiscal year.', 'F-053': 'The last day of this fiscal year.', 'F-054': 'Regular, unless the year is the first one or the year end was changed.', 'F-056': 'Finished only after the return is filed. It cannot be opened again.',
  'F-061': 'It cannot be changed after it is accepted.', 'F-062': 'The bank or the card issuer.', 'F-063': 'The currency printed on the statements.', 'F-067': 'How often this account sends a statement.', 'F-090': 'The software that keeps the books, for example Wave.', 'F-097': 'How an entry made in the ledger is found again in its next export.',
  'F-011': 'Only if it differs from the legal name.', 'F-012': 'The company code, for example F012. File names and the choice of the company show it.',
  'F-013': 'The first 9 digits of every CRA account number.', 'F-014': 'For example RC0001. The whole number may be pasted.',
  'F-020': 'For example M5V 2T6.', 'F-022': '10 digits.', 'F-028': 'Only if a location above is outside Canada.',
  'F-034': 'At most 500000.00. Associated corporations share it: ask your CPA for the share.',
  'F-037': 'For example RT0001. The whole number may be pasted.', 'F-042': 'For example RP0001. The whole number may be pasted.',
  'F-055': 'The year in which the first fiscal year you will process begins, for example 2026.',
  'F-060': 'Your own name for the account, for example Chequing CAD.', 'F-064': 'Never the full number.',
  'F-065': 'The first day of the first statement you will import, not the day before it.',
  'F-066': 'The opening balance printed on that statement, for example 1000.00.',
  'F-096': 'The short name of your books in the ledger, for example maple-inc.',
  'F-098': 'Set up with the first ledger report.',
};

// One input element for a field path; its name is the path, data-rule the rule ID. Hidden inputs carry no user value.
function input(path, id, value, state, fixed) {
  const s = R(id);
  const attrs = `name="v:${escapeHtml(path)}" data-rule="${id}" id="${escapeHtml(path)}" aria-describedby="m:${escapeHtml(path)}"`
    + `${state === 'bad' ? ' aria-invalid="true"' : ''}`;
  const v = value === undefined || value === null ? '' : String(value);
  if (fixed) {  // K3 never changes this value (S05, SET-006), or its group is not open: shown, and submitted unchanged
    const text = s.type === 'enum' ? choiceText(id, v) : s.type === 'bool' && v ? (v === 'true' ? 'Yes' : 'No') : id === 'F-050' ? MONTHS[v - 1] ?? v : v;
    const own = text === v ? ' translate="no"' : '';
    return `<input type="hidden" name="v:${escapeHtml(path)}" data-rule="${id}" id="${escapeHtml(path)}" value="${escapeHtml(v)}">`
      + `<span class="fixed"${own}>${escapeHtml(text)}</span>`;
  }
  const options = (xs, text) => `<option value=""></option>${xs.map((x) => `<option value="${escapeHtml(x)}"`
    + `${v === String(x) ? ' selected' : ''}>${escapeHtml(text(x))}</option>`).join('')}`;
  if (s.type === 'bool') return `<select ${attrs}>${options(['true', 'false'], (x) => (x === 'true' ? 'Yes' : 'No'))}</select>`;
  if (s.type === 'enum') return `<select ${attrs}>${options(s.values, (x) => choiceText(id, x))}</select>`;
  if (id === 'F-050') return `<select ${attrs}>${options(MONTHS.map((_, i) => i + 1), (x) => MONTHS[x - 1])}</select>`;
  const type = s.type === 'date' ? 'date' : 'text';
  const digits = s.type === 'int' || ['F-013', 'F-064', 'F-022'].includes(id);
  const mode = digits ? ' inputmode="numeric"' : s.type === 'amount' ? ' inputmode="decimal"' : '';
  const list = s.values && s.type === 'text' ? ` list="list-${id}"` : '';
  const dl = list ? `<datalist id="list-${id}">${s.values.map((x) => `<option value="${escapeHtml(x)}">`).join('')}</datalist>` : '';
  return `<input type="${type}" ${attrs} value="${escapeHtml(v)}"${mode}${list} autocomplete="off">${dl}`;
}

const LATER = 'Needed';

export function field(path, id, form, prov) {
  const [kind, text] = form.state[path] ?? ['none', ''];
  const p = kind === 'ok' && !form.touched ? PROVENANCE[prov?.[path]?.state] : null;
  const msg = text || (kind === 'ok' ? `Accepted${p ? `, ${p}` : ''}.` : kind === 'later' ? LATER : '');
  const saved = form.saved?.[path];
  return `<div class="field ${kind}" data-field="${escapeHtml(path)}"><label for="${escapeHtml(path)}">${escapeHtml(titleOf(id))}`
    + `</label>${input(path, id, form.values[path], kind, form.fixed.has(path))}`
    + `${form.below?.[path] ?? ''}${HINTS[id] && !form.shut?.has(path) ? `<span class="hint">${escapeHtml(HINTS[id])}</span>` : ''}`
    + `${saved === undefined ? '' : `<span class="hint saved">Saved meanwhile: ${escapeHtml(saved || '(empty)')}</span>`}`
    + `<span class="msg" id="m:${escapeHtml(path)}" data-for="${escapeHtml(path)}" role="status">${escapeHtml(msg)}</span></div>`;
}

// The stored content as form values by path, and the paths K3 never lets change
export function valuesOf(content) {
  const out = {};
  const put = (path, o, ids) => ids.forEach((id) => { if (o?.[id] !== undefined && o[id] !== null) out[`${path}/${id}`] = String(o[id]); });
  for (const s of SECTIONS) put(s.key, content?.[s.key], s.fields);
  (content?.fiscal?.periods ?? []).forEach((p, i) => put(`fiscal/periods/${i}`, p, PERIOD_FIELDS));
  (content?.accounts ?? []).forEach((a) => put(`accounts/${a.account_id}`, a, ACCOUNT_FIELDS));
  return out;
}

export function fixedPaths(values, accepted) {
  const fixed = new Set();
  (accepted?.accounts ?? []).forEach((a) => ['F-061', 'F-063', 'F-064'].forEach((id) => {
    if (a[id] !== undefined) fixed.add(`accounts/${a.account_id}/${id}`);
  }));
  const done = (accepted?.fiscal?.periods ?? []).filter((p) => p['F-056'] === 'FINALIZED')
    .map((p) => PERIOD_FIELDS.map((id) => p[id]).join('|'));
  for (const path of Object.keys(values)) {
    const m = path.match(/^(fiscal\/periods\/[0-9]+)\/F-052$/);
    if (m && done.includes(PERIOD_FIELDS.map((id) => values[`${m[1]}/${id}`]).join('|'))) {
      PERIOD_FIELDS.forEach((id) => fixed.add(`${m[1]}/${id}`));
    }
  }
  return fixed;
}

// every path the page shows, so that the check knows the empty fields as well
export function withEmpty(values, periods, accounts) {
  const all = {};
  for (const s of SECTIONS) for (const id of s.fields) all[`${s.key}/${id}`] = '';
  for (const k of [...periods, 'new']) for (const id of PERIOD_FIELDS) all[`fiscal/periods/${k}/${id}`] = '';
  for (const k of [...accounts, 'new']) for (const id of ACCOUNT_FIELDS) all[`accounts/${k}/${id}`] = '';
  return { ...all, ...values };
}

export const keysOf = (values, prefix) => [...new Set(Object.keys(values).filter((p) => p.startsWith(prefix))
  .map((p) => p.slice(prefix.length).split('/')[0]))].filter((k) => k !== 'new');

// The name of a field path for a list: "Business number (BN9)", "Chequing CAD: Opening baseline date"
export function pathText(path, values = {}) {
  if (path === 'fiscal/periods') return 'Fiscal periods';
  const parts = String(path).split('/');
  const f = R(parts[parts.length - 1]) ? titleOf(parts[parts.length - 1]) : path;
  if (parts[0] === 'accounts') return `${values[`accounts/${parts[1]}/F-060`] || 'Account'}: ${f}`;
  if (parts[1] === 'periods') return `Period ${Number(parts[2]) + 1}: ${f}`;
  return f;
}

// NFR-017: where any books-and-records location is outside Canada, the arrangement must be recorded (F-028)
export function recordsLocation(content) {
  const p = content?.profile ?? {};
  const items = ['F-024', 'F-025', 'F-026', 'F-027'].map((id) => [titleOf(id), p[id] ?? 'UNRESOLVED']);
  const outside = items.some(([, v]) => v === 'OUTSIDE_CANADA');
  return { items, required: outside && !p['F-028'], arrangement: p['F-028'] ?? null };
}

export function impactHtml(impact, values) {
  if (!impact) return '';
  const li = (title, xs, f) => (xs?.length ? `<h3>${title}</h3><ul>${xs.map((x) => `<li>${f(x)}</li>`).join('')}</ul>` : '');
  return li('Changed fields', impact.changed, (x) => escapeHtml(pathText(x, values)))
    + li('Periods', impact.periods, (x) => escapeHtml(`${x.start} to ${x.end}, ${words(x.kind)}, ${words(x.status)}: ${words(x.effect)}`))
    + li('Proposals', impact.proposals, (x) => escapeHtml(`${words(x.kind)}, ${words(x.status)}: ${words(x.effect)}`))
    + li('Workpapers', impact.workpapers, (x) => escapeHtml(`${x.template_id} ${x.period_start} to ${x.period_end}: ${words(x.effect)}`))
    + li('Checklists and reports', [...(impact.checklists ?? []), ...(impact.reports ?? [])],
      (x) => escapeHtml(`${words(x.checklist ?? x.report)}: ${words(x.effect)}`));
}

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;

// The Settings page of one company. `entry` is a refused submission: the same page with every entry kept, each
// message at its field (OD-078): { values, errors: { path: text }, base, notice }
// code: the company code entered with the company, before it has settings; it is the short name
// at: { client, url }: what a client sees is locked; ?change=<group> opens a group, ?new=<last 4 digits> begins an account that a
// statement named, ?version=<n> shows an earlier version, to read
export async function settingsPage(call, cid, csrf, entry = null, code = '', at = {}) {
  const st = await call('settings_get', { company_id: cid });
  if (!st.ok) return { status: 404, body: `<p>${escapeHtml(unknown(st.code))}</p>` };
  const asked = (k) => at.url?.searchParams.get(k) ?? '';
  const old = asked('version').match(/^[1-9][0-9]{0,8}$/)?.[0];
  if (old) return versionPage(call, cid, Number(old));
  const papers = await call('settings_fill', { company_id: cid });
  const fill = papers.ok ? papers : null;
  const cur = st.pending ?? st.accepted;
  const content = cur?.content ?? {};
  const prov = st.accepted?.provenance ?? {};
  const stored = valuesOf(content);
  const known = (st.accepted?.content?.accounts ?? []).map((a) => a.account_id);
  const found = foundAccount(fill, asked('new'));
  const source = entry?.values ?? { ...(cur || !code ? stored : { ...stored, 'profile/F-012': code }), ...found };
  const periods = keysOf(source, 'fiscal/periods/').sort((a, b) => a - b);
  const accounts = keysOf(source, 'accounts/');
  const checked = settingsCheck(withEmpty(source, periods, accounts), { known });
  for (const [p, text] of Object.entries(entry?.errors ?? {})) checked.state[p] = ['bad', text];
  const form = { values: source, state: checked.state, touched: !!entry, fixed: fixedPaths(source, st.accepted?.content) };
  if (entry?.stale) {  // the saved value beside an entry that differs from it
    form.saved = {};
    for (const p of Object.keys(checked.state)) {
      if ((stored[p] ?? '') !== (source[p] ?? '')) form.saved[p] = stored[p] ?? '';
    }
  }
  // the groups that are open: every one before the first settings, else the one the person asked for and those that need a correction
  const wanted = entry ? entry.open ?? GROUPS : cur ? asked('change').split(',') : GROUPS;
  const open = new Set(at.client ? [] : GROUPS.filter((g) => wanted.includes(g)));
  if (open.size) for (const [p, x] of Object.entries(form.state)) if (x[0] === 'bad' || form.saved?.[p] !== undefined) open.add(groupOf(p));
  form.shut = new Set(Object.keys(form.state).filter((p) => !open.has(groupOf(p))));
  form.fixed = new Set([...form.fixed, ...form.shut]);
  form.below = sourcesOf(fill, source);
  const bad = open.size ? Object.values(form.state).filter((x) => x[0] === 'bad').length : 0;
  let body = '';
  const loc = recordsLocation(st.accepted?.content);
  if (loc.required) body += '<p class="notice warn">CRA records arrangement required: a books-and-records location is outside Canada. Enter it in the field CRA permission.</p>';
  if (st.pending && !entry) {
    const p = st.pending;
    const v = valuesOf(p.content);
    body += `<section class="panel"><h2>Waiting for your confirmation: version ${escapeHtml(p.version_no)}</h2>`
      + '<p>Nothing below applies before you confirm.</p>'
      + `<form method="post" action="/app/settings/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
      + `${hidden('version_no', p.version_no)}${hidden('content_sha256', p.content_sha256)}`
      + '<button>Confirm this version</button></form>'
      + `<div class="lists">${impactHtml(p.impact, v)}</div>`
      + (p.unresolved?.length ? `<h3>Still missing</h3><p>You can confirm now and add them later.</p><ul>${p.unresolved
        .map((x) => `<li>${escapeHtml(pathText(x, v))}</li>`).join('')}</ul>` : '')
      + `<details><summary>Technical details</summary><p>Content SHA-256 <code>${escapeHtml(p.content_sha256)}</code></p></details></section>`;
  }
  if (!st.pending && !entry && st.accepted?.unresolved?.length) {
    const n = st.accepted.unresolved.length;
    body += `<section class="panel"><h2>${n === 1 ? '1 field is' : `${n} fields are`} still missing</h2><ul>${st.accepted.unresolved
      .map((x) => `<li>${at.client ? escapeHtml(pathText(x, stored)) : `<a href="/app/c/${escapeHtml(cid)}/settings?change=${groupOf(x)}#${escapeHtml(x)}">${escapeHtml(pathText(x, stored))}</a>`}</li>`).join('')}</ul></section>`;
  }
  const group = (paths) => `<div class="fields">${paths.map(([p, id]) => field(p, id, form, prov)).join('')}</div>`;
  // the heading of a group with its buttons; a button of the form keeps every entry (settings_papers_view.js, fillPost)
  const head = (group, title) => `<div class="grouphead"><h2 id="group-${group}">${escapeHtml(title)}</h2>${at.client ? '<button type="button" class="quiet" disabled>Change</button>'
    : `${FILLED.includes(group) && fill ? fillButton(group) : ''}${open.size ? '' : `<a class="button quiet" href="/app/c/${escapeHtml(cid)}/settings?change=${group}#group-${group}">${icon('edit')}Change</a>`}`}</div>${entry?.fill === group ? `<div class="panel" id="fill">${choicesOf(fill, group, source)
      || '<p>Every field that the papers name is filled as they say.</p>'}</div>` : ''}`;
  body += `<p class="lead">${open.size ? 'Each field is checked while you type. Nothing you entered is lost when a field is refused.' : 'A saved group is locked. Press Change to open it; every saving makes a new version.'}</p>`
    + `<form method="post" action="/app/settings/submit" id="settings" novalidate data-known="${escapeHtml(known.join(' '))}">`
    + `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('base_version_no', st.current_version_no ?? 0)}`
    + `${hidden('open', [...open].join(','))}${open.size ? '<button hidden tabindex="-1" aria-hidden="true">Save as a new version</button>' : ''}`  // the Enter key saves
    + `<p class="notice bad" id="settings-count" role="alert"${bad ? '' : ' hidden'}>${escapeHtml(countText(bad))}</p>`;
  const isBad = (prefix) => Object.entries(form.state).some(([p, x]) => p.startsWith(prefix) && x[0] === 'bad');
  for (const sec of SECTIONS) {
    body += `${head(sec.group, sec.title)}${group(sec.fields.map((id) => [`${sec.key}/${id}`, id]))}`;
    if (sec.key === 'fiscal') {
      const ends = (k) => source[`fiscal/periods/${k}/F-053`];
      periods.forEach((k) => {
        body += `<h3>Period${ends(k) ? ` ending ${escapeHtml(ends(k))}` : ''}</h3>`
          + group(PERIOD_FIELDS.map((id) => [`fiscal/periods/${k}/${id}`, id]));
      });
      const add = !periods.length || PERIOD_FIELDS.some((id) => source[`fiscal/periods/new/${id}`]) || isBad('fiscal/periods/new/');
      if (open.has('fiscal')) body += `<details${add ? ' open' : ''}><summary>Add a period</summary>`
        + `${group(PERIOD_FIELDS.map((id) => [`fiscal/periods/new/${id}`, id]))}</details>`;
    }
    if (sec.key === 'ledger') {
      body += `${head('accounts', 'Bank and card accounts')}` + '<p>A new account is read from its first statement and proposed here; '
        + 'it is confirmed with the settings.</p>';
      for (const k of accounts) {
        body += (source[`accounts/${k}/F-060`] ? `<h3 translate="no">${escapeHtml(source[`accounts/${k}/F-060`])}</h3>` : '<h3>Account</h3>')
          + group(ACCOUNT_FIELDS.map((id) => [`accounts/${k}/${id}`, id]));
      }
      const add = ACCOUNT_FIELDS.some((id) => source[`accounts/new/${id}`]);
      if (open.has('accounts')) body += `<details${add ? ' open' : ''}><summary>Add an account yourself</summary>`
        + `${group(ACCOUNT_FIELDS.map((id) => [`accounts/new/${id}`, id]))}</details>`;
    }
  }
  body += open.size ? `<div class="save"><button>Save as a new version</button> <a class="button quiet" href="/app/c/${escapeHtml(cid)}/settings">Cancel</a></div></form>` : '</form>';
  body += numbersHtml(fill, st.accepted?.content?.accounts ?? [], csrf, cid, at.client);
  body += `<h2>Settings on other pages</h2><ul>${ELSEWHERE.map(([page, t]) => `<li><a href="/app/c/${escapeHtml(cid)}/${page}">${t}</a></li>`).join('')}</ul>`;
  body += await choicesHtml(call, cid, csrf, content);
  body += versionsHtml(st, cid);
  body += `<script type="module" src="/app/assets/settings.js"></script>${entry?.fill ? '<script type="module" src="/app/assets/home.js"></script>' : ''}`;
  return { status: entry && !entry.fill ? 409 : 200, body };
}

const ELSEWHERE = [['registers', 'Owners, shareholders and directors'], ['payroll', 'Employees and payroll'], ['costs', 'Office at home and vehicles'], ['review', 'Invoice numbers'], ['cpa', 'Papers for the CPA']];
const STATE = { ACCEPTED: 'In force', PENDING_CONFIRMATION: 'Waits for your confirmation', SUPERSEDED: 'Replaced' };

// every version, to read; the present one is the page itself
function versionsHtml(st, cid) {
  const list = st.history ?? [];
  return list.length ? `<details id="versions"><summary>Versions of the settings (${list.length})</summary><table><tr><th>Version</th><th>Saved</th><th>State</th></tr>${list.map((v) => `<tr><td><a href="/app/c/${escapeHtml(cid)}/settings?version=${escapeHtml(v.version_no)}">${escapeHtml(v.version_no)}</a></td>`
    + `<td>${escapeHtml(when(v.created_at))}</td><td><span>${escapeHtml(STATE[v.state] ?? words(v.state))}</span></td></tr>`).join('')}</table></details>` : '';
}

async function versionPage(call, cid, no) {
  const r = await call('settings_get', { company_id: cid, version_no: no });
  const back = `<p><a class="button quiet" href="/app/c/${escapeHtml(cid)}/settings">${icon('back')}Back to the settings</a></p>`;
  if (!r.ok || !r.version) return { status: 404, body: `<p>This version does not exist.</p>${back}` };
  const values = valuesOf(r.version.content);
  const form = { values, state: {}, touched: true, fixed: new Set(Object.keys(values)), shut: new Set(Object.keys(values)) };
  const part = (title, paths) => (paths.length ? `<h2${title.own ? ' translate="no"' : ''}>${escapeHtml(title.text)}</h2><div class="fields">${paths.map((p) => field(p, p.slice(p.lastIndexOf('/') + 1), form)).join('')}</div>` : '');
  const all = Object.keys(values);
  return { status: 200, body: `<p class="lead"><span>Version ${escapeHtml(no)}</span>, <span>${escapeHtml(when(r.version.created_at))}</span></p><p>This version is shown to read; it cannot be changed.</p>${back}`
    + SECTIONS.map((s) => part({ text: s.title }, all.filter((p) => !p.startsWith('accounts/') && !p.startsWith('fiscal/periods/') && groupOf(p) === s.group))).join('')
    + keysOf(values, 'fiscal/periods/').map((k) => part({ text: `Period ${Number(k) + 1}` }, all.filter((p) => p.startsWith(`fiscal/periods/${k}/`)))).join('')
    + keysOf(values, 'accounts/').map((k) => part({ text: values[`accounts/${k}/F-060`] || 'Account', own: true }, all.filter((p) => p.startsWith(`accounts/${k}/`)))).join('') };
}

const countText = (n) => (n === 1 ? '1 field needs a correction before you can save.' : `${n} fields need a correction before you can save.`);

// One submission: every field checked, then the tool. The answer is the saved version or the entry for the same page.
export async function submitSettings(call, cid, form) {
  const values = {};
  for (const [name, raw] of form.entries()) if (name.startsWith('v:')) values[name.slice(2)] = String(raw);
  const st = await call('settings_get', { company_id: cid });
  if (!st.ok) return { missing: st.code };
  const opened = form.has('open') ? { open: String(form.get('open')).split(',') } : {};
  const known = (st.accepted?.content?.accounts ?? []).map((a) => a.account_id);
  const periods = keysOf(values, 'fiscal/periods/');
  const accounts = keysOf(values, 'accounts/');
  const c = settingsCheck(withEmpty(values, periods, accounts), { known });
  const kept = Object.fromEntries(Object.keys(values).map((p) => [p, c.clean[p] ?? values[p]]));
  if (c.bad.length) return { entry: { ...opened, values: kept, notice: null } };
  const { content, order, fresh } = contentFromValues(c.clean, (st.pending ?? st.accepted)?.content);
  // an empty field that is needed is saved as missing, by its name: nothing is left out silently (UL-036)
  const unresolved = c.later.filter((p) => fresh || !p.startsWith('accounts/new/'))
    .map((p) => p.replace('accounts/new/', `accounts/${fresh}/`));
  const r = await call('settings_submit', { company_id: cid, base_version_no: Number(form.get('base_version_no')), content, unresolved });
  if (r.ok) return { settings: r.settings };
  if (r.code === 'E-SETTINGS-STALE') {
    return { entry: { ...opened, values: kept, stale: true, notice: 'The settings were changed after you opened this page. Your entries '
      + 'are kept; where a saved value differs it is shown under the field. Check them and save again.' } };
  }
  const errors = {};
  let path = r.field ?? '';
  path = path.replace(`accounts/${fresh}/`, 'accounts/new/').replace(/^fiscal\/periods\/([0-9]+)\//, (_, i) => `fiscal/periods/${order[i] ?? i}/`);
  if (path in c.state) errors[path] = refusalText({ ...r, field: null });
  return { entry: { ...opened, values: kept, errors, notice: Object.keys(errors).length ? null
    : `The settings were not saved: ${refusalText(r)}` } };
}

// SET-008: Skill activation (the delta hash shown is what the activation binds) and report choices
async function choicesHtml(call, cid, csrf, content) {
  let out = '';
  const sk = await call('skill_list', { company_id: cid });
  const active = new Set(content.skills ?? []);
  for (const v of (sk.ok ? sk.skills : []).filter((x) => x.spec?.kind !== 'HOST')) {  // the packages of the AI assistants are on the page AI tasks
    out += `<p>${escapeHtml(v.skill_key)} version ${escapeHtml(v.version_no)}: ${escapeHtml(words(v.status))}`
      + `${active.has(v.skill_version_id) ? ' (activated for this company)' : ''}</p>`;
    if (v.status === 'DRAFT') {
      const d = await call('skill_delta', { company_id: cid, skill_version_id: v.skill_version_id });
      if (d.ok) {
        out += `<form method="post" action="/app/settings/skill">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
          + `${hidden('skill_version_id', v.skill_version_id)}${hidden('delta_sha256', d.delta_sha256)}`
          + `<button class="quiet">Activate this version</button><details><summary>Technical details</summary><p>Change SHA-256 `
          + `<code>${escapeHtml(d.delta_sha256)}</code></p></details></form>`;
      }
    }
  }
  if (out) out = `<h2>Skill activation</h2>${out}`;
  const tl = await call('workpaper_template_list', { company_id: cid });
  const chosen = new Set(content.reports ?? []);
  const reports = (tl.ok ? tl.templates : []).map((t) => `<form method="post" action="/app/settings/report">${hidden('csrf', csrf)}`
    + `${hidden('company_id', cid)}${hidden('template_id', t.template_id)}${hidden('template_sha256', t.sha256)}`
    + `<p>${escapeHtml(words(t.template_id))}, version ${escapeHtml(t.version)}${chosen.has(t.template_id) ? ' (chosen)'
      : t.enabled ? ' <button class="quiet">Choose this report</button>' : ' (not available)'}</p></form>`).join('');
  return out + (reports ? `<h2>Reports</h2>${reports}` : '');
}

// The checked values as a settings content; the current content gives the SET-008 lists (kept by their own tools).
// The "add" rows: a new account gets a fresh id; an add row left empty adds nothing. K3 sorts the periods by start
// date, and names them by that order in a refusal: `order` gives the form's row of each.
export function contentFromValues(values, current) {
  const content = {};
  const fresh = crypto.randomUUID();
  const periods = {};
  const accounts = {};
  for (const [name, value] of Object.entries(values)) {
    const parts = name.split('/');
    if (parts[0] === 'accounts') {
      if (parts[1] === 'new') parts[1] = fresh;
      else if (!UUID_RE.test(parts[1] ?? '')) continue;
    }
    const id = parts[parts.length - 1];
    const s = R(id);
    if (!s || value === '') continue;
    const typed = s.type === 'bool' ? value === 'true' : s.type === 'int' && /^[0-9]{1,9}$/.test(value) ? Number(value) : value;
    if (parts[0] === 'fiscal' && parts[1] === 'periods') (periods[parts[2]] ??= {})[id] = typed;
    else if (parts[0] === 'accounts') (accounts[parts[1]] ??= { account_id: parts[1] })[id] = typed;
    else if (SECTIONS.some((x) => x.key === parts[0])) (content[parts[0]] ??= {})[id] = typed;
  }
  const start = (k) => `${periods[k]['F-052'] ?? '9999'} ${periods[k]['F-053'] ?? '9999'}`;
  const order = Object.keys(periods).sort((x, y) => (start(x) < start(y) ? -1 : 1));
  if (order.length) (content.fiscal ??= {}).periods = order.map((k) => periods[k]);
  if (Object.keys(accounts).length) content.accounts = Object.values(accounts);
  if (current?.skills?.length) content.skills = current.skills;
  if (current?.reports?.length) content.reports = current.reports;
  return { content, order, fresh: fresh in accounts ? fresh : null };
}

const CODES = {
  'E-SETTINGS-CREDENTIAL': 'this looks like a password or a key; never enter one here',
  'E-ACCOUNT-IMMUTABLE': 'the kind, currency and last 4 digits of an accepted account never change',
  'E-ACCOUNT-NUMBER-USED': 'these last 4 digits are a later number of an account you have already',
  'E-ACCOUNT-REMOVED': 'an accepted account cannot be removed',
  'E-PERIOD-FINALIZED': 'a finished period cannot change',
  'E-LEDGER-PENDING': 'a proposal waits for posting; finish it before the ledger changes',
  'E-SETTINGS-STALE': 'the settings changed meanwhile; open them again',
  'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company',
};

// A refusal in words: the rule's own message and the field (FU-27 item 3)
export function refusalText(r) {
  if (r.rule === 'F-012' || r.rule === 'F-013') return `${message(r.rule)} It must also be unique among your companies.`;
  if (r.rule) return `${message(r.rule)}${r.field ? ` (${pathText(r.field)})` : ''}`;
  return CODES[r.code] ?? `${unknown(r.code)}${r.field ? `: ${pathText(r.field)}` : ''}`;
}

// The browser part: the same check code and rule file over the whole form, after every change of any field
function bindSettingsForm(FC, makeCheck) {
  const form = document.getElementById('settings');
  if (!form) return;
  const checkAll = makeCheck(FC);
  const known = (form.dataset.known || '').split(' ').filter(Boolean);
  const inputs = [...form.querySelectorAll('[data-rule]')];
  const counter = document.getElementById('settings-count');
  const show = () => {
    const values = {};
    for (const el of inputs) values[el.id] = el.value;
    const r = checkAll(values, { known });
    for (const el of inputs) {
      const box = form.querySelector(`[data-field="${CSS.escape(el.id)}"]`);
      const [kind, text] = r.state[el.id] || ['none', ''];
      if (!box) continue;
      box.className = `field ${kind}`;
      const msg = box.querySelector('.msg');
      const say = text || (kind === 'ok' ? 'Accepted.' : kind === 'later' ? 'Needed' : '');
      if (msg && msg.textContent !== say) msg.textContent = say;
      if (kind === 'bad') el.setAttribute('aria-invalid', 'true');
      else el.removeAttribute('aria-invalid');
    }
    const n = r.bad.length;
    counter.hidden = n === 0;
    counter.textContent = n === 1 ? '1 field needs a correction before you can save.'
      : `${n} fields need a correction before you can save.`;
    return r;
  };
  form.addEventListener('input', show);
  form.addEventListener('change', (e) => {
    const r = show();
    const el = e.target;
    // the tidy form of an accepted entry: capitals, spaces, the program part of a whole CRA account number
    if (el.dataset.rule && r.state[el.id]?.[0] === 'ok' && r.clean[el.id] !== el.value) el.value = r.clean[el.id];
  });
  const first = (paths) => {
    const el = inputs.find((x) => paths.includes(x.id) && x.type !== 'hidden');
    if (!el) return;
    for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
    el.focus();
    el.scrollIntoView({ block: 'center' });
  };
  form.addEventListener('submit', (e) => {
    if (e.submitter?.hasAttribute('formaction')) return;  // it stores nothing
    const r = show();
    if (!r.bad.some((p) => inputs.find((x) => x.id === p)?.type !== 'hidden')) return;  // the page that follows opens the group
    e.preventDefault();
    first(r.bad);
  });
  const refused = inputs.filter((el) => el.getAttribute('aria-invalid') === 'true').map((el) => el.id);
  if (refused.length) first(refused);
}

export function settingsScript() {
  return `${SCRIPT_HEAD}const FC = (${makeFieldCheck.toString()})(${JSON.stringify(FIELD_RULES)});\n`
    + `(${bindSettingsForm.toString()})(FC, ${makeSettingsCheck.toString()});\n`;
}
