// The Settings page and the papers of the company (TFAI-NVR-002: R-051, R-052): what registration papers, letters of the CRA and
// statements say about a field (settings_fill), and the numbers of an account by date (account_number_set). Nothing here is stored by
// "Fill from documents": it only writes into the open form, and the person saves.
import { escapeHtml as e } from './util.js';
import { icon, unknown, words } from './look.js';
import { data, field, get, hidden, select, text } from './invoice_view.js';
import { openLink } from './files_view.js';
import { handover } from './home_view.js';
import { choiceText, groupOf, titleOf } from './settings_view.js';

const KIND = { BANK_STATEMENT: 'Bank statement', CARD_STATEMENT: 'Card statement', INVESTMENT_STATEMENT: 'Investment statement' };
const ACCOUNT_KIND = { BANK_STATEMENT: 'CHEQUING', CARD_STATEMENT: 'CREDIT_CARD', INVESTMENT_STATEMENT: 'INVESTMENT' };
const CODES = { 'E-ACCOUNT-NUMBER-USED': 'this number belongs to an account already, or a statement was entered with it', 'E-INPUT-DATE': 'this day is not possible: it must lie after the first day of the last number and not in the future',
  'E-FIELD-RULE': 'enter the last 4 digits only', 'E-INPUT-TEXT': 'write the reason in a few words', 'E-NOT-FOUND': 'this is not there any more; look at the page as it is now', 'E-STATE-TRANSITION': 'this account is not in use',
  'E-CONFIRM-PERSON': 'only a person who may confirm can do this, on this page', 'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company', 'E-COMPANY-ARCHIVED': 'the company is archived (read-only)' };
const GROUP_PAPERS = { company: 'Read the papers in the Inbox folder 27-Corporation of this company and submit what they say, so that the company data can be filled in.',
  tax: 'Read the letters of the CRA and the papers in the Inbox folders 27-Corporation and 29-CRA-Notices of this company and submit what they say, so that the tax accounts can be filled in.',
  fiscal: 'Read the last tax return and the papers in the Inbox folder 27-Corporation of this company and submit what they say, so that the fiscal year can be filled in.' };
export const settingsPapersLabels = () => [KIND, CODES, GROUP_PAPERS].flatMap((x) => Object.values(x));
export const FILLED = Object.keys(GROUP_PAPERS);  // the groups with the button "Fill from documents"

const same = (a, b) => JSON.stringify(Object.entries(a).map(([k, v]) => [k, String(v)]).sort()) === JSON.stringify(Object.entries(b).map(([k, v]) => [k, String(v)]).sort());
const now = (g, values) => g.choices.find((c) => Object.entries(c.values).every(([p, v]) => (values[p] ?? '') === String(v)));
const groupsOf = (fill, key) => (fill?.groups ?? []).filter((g) => groupOf(g.paths[0]) === key);

// The entries of the form with what the papers say. One candidate fills fields that are empty; several, or one that differs from the
// entry, are left for the person, who takes one with `use` (the exact values of a candidate). Pure: { values, filled }
export function filledFrom(fill, key, values, use = null) {
  const out = { ...values };
  let filled = 0;
  const put = (c) => { for (const [p, v] of Object.entries(c.values)) if (out[p] !== String(v)) { out[p] = String(v); filled += 1; } };
  for (const g of groupsOf(fill, key)) {
    if (use) {
      const c = g.choices.find((x) => same(x.values, use));
      if (c) put(c);
    } else if (g.choices.length === 1 && g.paths.every((p) => !(out[p] ?? '') || out[p] === String(g.choices[0].values[p]))) put(g.choices[0]);
  }
  return { values: out, filled };
}

const paper = (x) => `<span>${openLink(x.copy_file_id, e(x.name)) || data(x.name)}${x.date ? `, <span>${e(x.date)}</span>` : ''}</span>`;
const said = (p, v) => { const id = p.slice(p.lastIndexOf('/') + 1); const t = v === true || v === 'true' ? 'Yes' : v === false || v === 'false' ? 'No' : choiceText(id, String(v)); return ['F-015', 'F-019', 'F-039'].includes(id) || typeof v === 'boolean' ? `<span>${e(t)}</span>` : data(v); };

// the source under each field whose entry a paper says: path -> html
export function sourcesOf(fill, values) {
  const out = {};
  for (const g of fill?.groups ?? []) {
    const c = now(g, values);
    if (c) for (const p of Object.keys(c.values)) out[p] = `<span class="hint from"><span>Source</span>: ${paper(c.papers[0])}</span>`;
  }
  return out;
}

// what the person still has to choose in this group, after "Fill from documents"
export function choicesOf(fill, key, values) {
  const groups = groupsOf(fill, key);
  const open = groups.filter((g) => g.choices.length > 1 || !now(g, values));
  const rows = open.flatMap((g) => g.choices.map((c, i) => `<tr><td>${i ? '' : g.paths.map((p) => `<span>${e(titleOf(p.slice(p.lastIndexOf('/') + 1)))}</span>`).join(', ')}</td>`
    + `<td>${g.paths.filter((p) => c.values[p] !== undefined).map((p) => said(p, c.values[p])).join(', ')}</td><td>${c.papers.slice(0, 3).map(paper).join('<br>')}</td>`
    + `<td>${c === now(g, values) ? '<strong>Chosen</strong>' : `<button class="quiet" name="use" value="${e(JSON.stringify({ [key]: c.values }))}" formaction="/app/settings/fill">Use this</button>`}</td></tr>`)).join('');
  if (rows) return `<p>The papers differ from each other or from your entry. Please choose; nothing is stored before you save.</p><table><tr><th>Field</th><th>What the paper says</th><th>Paper</th><th></th></tr>${rows}</table>`;
  if (groups.length) return '';
  return `<p>No paper that was read says anything about this group.</p>${fill?.unread ? `<p><span>Papers in the Inbox folder 27-Corporation that are not read yet</span>: ${e(fill.unread)}</p>` : ''}${handover(GROUP_PAPERS[key], false, `fill-${key}`)}`;
}
export const fillButton = (key) => `<button class="quiet" name="fill" value="${key}" formaction="/app/settings/fill">${icon('file')}Fill from documents</button>`;

// a new account as its first statement shows it, for the row "Add an account yourself"
export function foundAccount(fill, last4) {
  const a = (fill?.accounts ?? []).find((x) => x.last4 === last4);
  if (!a) return {};
  const v = { 'F-061': ACCOUNT_KIND[a.kind], 'F-063': a.currency, 'F-064': a.last4, 'F-065': a.first_day };
  return Object.fromEntries(Object.entries(v).filter(([, x]) => x).map(([k, x]) => [`accounts/new/${k}`, x]));
}

// The numbers of the accounts with their days. accounts: those of the accepted settings
export function numbersHtml(fill, accounts, csrf, cid, client = false) {
  const has = accounts.filter((a) => fill?.numbers?.[a.account_id]?.length);
  if (!has.length) return '';
  const form = (body, label, ic, quiet = false) => `<form method="post" action="/app/settings/number">${hidden('csrf', csrf)}${hidden('company_id', cid)}${body}<p><button${quiet ? ' class="quiet"' : ''}>${icon(ic)}${label}</button></p></form>`;
  const day = (label, value = '') => field(label, (id) => `<input type="date" id="${id}" name="first_day" value="${e(value ?? '')}" required>`);
  const rows = has.flatMap((a) => fill.numbers[a.account_id].map((n, i, all) => `<tr><td>${i ? '' : data(a['F-060'] ?? '')}</td><td translate="no">${e(n.last4)}</td><td>${n.from ? `<span>${e(n.from)}</span>` : 'From the beginning'}</td><td>${n.to ? `<span>${e(n.to)}</span>` : 'Today'}</td>`
    + `<td>${n.number_id && i === all.length - 1 && !client ? `<details><summary>Take it back</summary>${form(`${hidden('action', 'TAKE_BACK')}${hidden('account_id', a.account_id)}${hidden('number_id', n.number_id)}<div class="fields">${text('reason', 'Reason')}</div>`, 'Take this number back', 'no', true)}</details>` : ''}</td></tr>`)).join('');
  const options = (list) => list.map((a) => `<option translate="no" value="${e(a.account_id)}">${e(`${a['F-060'] ?? ''} ${a['F-063'] ?? ''}`)}</option>`).join('');
  const found = (client ? [] : fill.accounts ?? []).map((f) => {
    const fit = has.filter((a) => a['F-063'] === f.currency);
    return `<section class="card"><h3><span>${e(KIND[f.kind] ?? words(f.kind))}</span> <span translate="no">${e(f.last4)} ${e(f.currency ?? '')}</span></h3><p>${f.papers.slice(0, 3).map(paper).join('<br>')}</p>`
      + (fit.length ? form(`${hidden('action', 'ADD')}${hidden('last4', f.last4)}<div class="fields">${select('account_id', 'Account', options(fit))}${day('First day of the new number', f.first_day)}</div>`, 'It is a new number of this account', 'yes') : '')
      + `<p><a class="button quiet" href="/app/c/${e(cid)}/settings?change=accounts&amp;new=${e(f.last4)}#accounts/new/F-060">${icon('edit')}It is another account: add it</a></p></section>`;
  }).join('');
  return `<h2 id="numbers">Numbers of the accounts</h2><p>A renewed card gets a new number and stays the same account. The statements of both numbers belong to it.</p><table><tr><th>Account</th><th>Last 4 digits</th><th>First day</th><th>Last day</th><th></th></tr>${rows}</table>`
    + (client ? '' : `<details><summary>An account has a new number</summary>${form(`${hidden('action', 'ADD')}<div class="fields">${select('account_id', 'Account', options(has))}${text('last4', 'Last 4 digits', { max: 4, pattern: '[0-9]{4}', hint: 'Never the full number.' })}${day('First day of the new number')}${text('note', 'Note', { optional: true })}</div>`, 'Save the new number', 'save')}</details>`)
    + (found ? `<h2 id="found">Statements of accounts that are not in the settings</h2>${found}` : '');
}

export async function numberPost(f, cid, { call }) {
  const act = get(f, 'action') === 'TAKE_BACK' ? 'TAKE_BACK' : 'ADD';
  const keys = act === 'ADD' ? ['account_id', 'last4', 'first_day', 'note'] : ['account_id', 'number_id', 'reason'];
  const r = await call('account_number_set', { company_id: cid, action: act, ...Object.fromEntries(keys.map((k) => [k, get(f, k)]).filter(([, v]) => v)) });
  if (!r.ok) return { view: '#numbers', ok: false, text: `Not done: ${CODES[r.code] ?? unknown(String(r.code ?? 'E-UNAVAILABLE'))}.` };
  return { view: '#numbers', ok: true, text: act === 'TAKE_BACK' ? 'The number is taken back.' : r.accepted ? `The new number is saved. Statements that waited for it and are accepted now: ${r.accepted}.` : 'The new number is saved. Its statements belong to this account.' };
}

// "Fill from documents" and "Use this": the page again with every entry kept and the fields filled. entry as of a refused submission
export async function fillPost(f, cid, { call }) {
  const values = {};
  for (const [name, raw] of f.entries()) if (name.startsWith('v:')) values[name.slice(2)] = String(raw);
  let use = null;
  let key = get(f, 'fill');
  try {
    const u = JSON.parse(get(f, 'use') || 'null');
    if (u && typeof u === 'object') [[key, use]] = Object.entries(u);
  } catch { use = null; }
  if (!FILLED.includes(key) || (use !== null && typeof use !== 'object')) return null;
  const fill = await call('settings_fill', { company_id: cid });
  if (!fill.ok) return { text: `Not done: ${CODES[fill.code] ?? unknown(String(fill.code ?? 'E-UNAVAILABLE'))}.`, ok: false };
  const r = filledFrom(fill, key, values, use);
  const open = [...new Set([...get(f, 'open').split(',').filter(Boolean), key])];
  return { ok: true, entry: { values: r.values, open, fill: key }, text: r.filled ? `Fields filled from your documents: ${r.filled}. Nothing is stored before you save.` : 'No empty field could be filled. Look at what the papers say below.' };
}
