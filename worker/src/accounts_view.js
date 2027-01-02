// The accounts of the books: the list in its five groups with balance, CRA code and number of entries, one account with its history, and the form for a new or a changed
// one (TFAI-DEC-NEXT-007; R-267; F-507, F-508). Every balance, rule and check is the database's; the page shows and forwards.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, when } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { ACCOUNT_STEPS } from './role_view.js';
import { accountName, bookParts, formTools, kept, link, opened } from './trade_view.js';
import { OFFLINE, sumsHtml } from './paper_view.js';
import { settleRefusal } from './settle_view.js';
import { reasonText } from './bill_codes.js';
import { entryLink } from './entry_view.js';
import { GROUPS, facts, reasonField } from './entry_form.js';

const KEPT = { NEEDED: 'The program needs this account, so it cannot be archived.', BELOW: 'There are accounts below this one. Archive them first.' };
const DONE = { add: 'The account is added.', change: 'The change is saved.', archive: 'The account is archived. Its entries stay as they are.', restore: 'The account is in use again.' };
const CODES = { 'E-NOT-FOUND': 'this account is not there', 'E-ACCOUNT-NAME': 'there is an account with this name already', 'E-ACCOUNT-ARCHIVED': 'the account is archived; take it back into use first', 'E-OUTPUT-YEAR': 'the settings have no such fiscal year' };
const USED = { NEEDED: 'the program needs this account', BELOW: 'there are accounts below this one', BALANCE: 'its balance is not 0.00' };
const FROM = { STANDARD: 'Standard account', LEDGER: 'Taken over from the ledger', PERSON: 'Added by a person' };
export const accountRefusal = (r) => (r?.code === 'E-ACCOUNT-USED' ? USED[r.reason] : null) ?? CODES[r?.code] ?? settleRefusal(r);
export const accountsLabels = () => [KEPT, DONE, CODES, USED, FROM].flatMap((x) => Object.values(x));
const some = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v));

// ------------------------------------------------------------------------------------------------------ the address
export function accountsQuery(url) {
  const v = (k) => url.searchParams.get(k) ?? '';
  const id = (k) => (UUID_RE.test(v(k)) ? v(k).toLowerCase() : '');
  if (v('new') === '1') return some({ fresh: true, parent: id('parent') });
  if (id('id') && v('edit') === '1') return { id: id('id'), edit: true };
  return some({ id: id('id'), state: ['archived', 'all'].includes(v('state')) ? v('state') : '', group: Object.hasOwn(GROUPS, v('group').toUpperCase()) ? v('group').toLowerCase() : '', q: v('q').trim().slice(0, 80) });
}
const address = (q) => { const p = new URLSearchParams(Object.entries({ new: q.fresh && '1', parent: q.fresh && q.parent, id: q.id, edit: q.edit && '1', state: q.state, group: q.group, q: q.q }).filter(([, x]) => x)).toString(); return p ? `?${p}` : ''; };
export const accountsLink = (base, q = {}) => `${base}/accounts${address(q)}`;
// what the page asks the database: the list and, beside it, one account; or the form
export function accountsReads(url) {
  const q = accountsQuery(url);
  if (q.fresh || q.edit) return [['record', 'book_account_list', { view: 'FORM', ...some({ id: q.id, parent: q.parent }) }, 'FY']];
  return [['accounts', 'book_account_list', some({ state: q.state?.toUpperCase(), group: q.group?.toUpperCase(), q: q.q }), 'FY'], ...(q.id ? [['record', 'book_account_list', { view: 'RECORD', id: q.id }, 'FY']] : [])];
}
export const accountsTitle = (q) => (q.fresh ? 'Add an account' : q.edit ? 'Change the account' : 'Accounts');

// ------------------------------------------------------------------------------------------------------ the list
const cad = (n) => minor(n, 'CAD');
const sumOf = (n) => (n === undefined || n === null ? '<span class="sum"><span>Not known</span></span>' : `<span class="sum" translate="no">${cad(n)}</span>`);
const named = (ctx, x) => `<span translate="no">${e(accountName(x, ctx.lang))}</span>`;
const noCode = (x) => !x.code && !x.left_out && x.special !== 'CLARIFY';
const OUT = '<span class="state">Left out of the return</span>';  // on purpose, with a reason
function rowOf(ctx, x) {
  const how = [x.state === 'ARCHIVED' ? '<span class="state">Archived</span>' : '', noCode(x) ? '<span class="state waiting">No CRA code</span>' : x.left_out ? OUT : '', x.whole_minor === undefined ? '' : `<small><span>With the accounts below</span> <span translate="no">${cad(x.whole_minor)}</span></small>`].filter(Boolean).join(' ');
  return `<li class="d${Math.min(Number(x.depth) || 0, 4)}"><a href="${e(ctx.at({ ...ctx.q, id: x.id }))}"${ctx.q.id === x.id ? ' aria-current="true"' : ''}><b translate="no">${e(accountName(x, ctx.lang))}</b>${sumOf(x.balance_minor)}`
    + `<small class="what"><span class="day">${x.code ? `<span class="lab">CRA code</span> ${e(x.code)}` : ''}</span><span class="end"><span class="lab">Entries</span> ${e(x.entries ?? 0)}</span></small><span class="how">${how}</span></a></li>`;
}
// the books of the year are kept in another program: its accounts are shown, and nothing is written here
const outsideHtml = (ctx) => `<p class="notice"><span>The books of this fiscal year are kept in another program. Its accounts are changed there.</span> <a href="${ctx.base}/ledger">Ledger and comparison</a></p>`;
const heads = `<p class="heads" aria-hidden="true">${['Account', 'CRA code', 'Entries', 'State', 'Balance, CAD'].map((h) => `<span>${h}</span>`).join('')}</p>`;
function listHtml(ctx, r) {
  const { q } = ctx;
  const n = r.counts ?? {};
  const free = r.may && r.own_books;
  const here = r.year?.own !== false;
  const add = `<div class="row">${free ? link(ctx.at({ fresh: true }), 'Add an account', 'edit', false) : `<button disabled>${icon('edit')}Add an account</button>`}</div>`;
  const find = `<form method="get" action="${ctx.base}/accounts" role="search" class="filter-of">${q.state ? hidden('state', q.state) : ''}${q.group ? hidden('group', q.group) : ''}<div class="look-for"><input type="search" name="q" aria-label="Search this list" placeholder="Name or CRA code" maxlength="80" value="${e(q.q ?? '')}"><button class="quiet">${icon('search')}Search</button></div></form>`;
  const tab = (x, label, count) => `<a href="${e(ctx.at({ q: q.q, ...x }))}"${(x.group ?? '') === (q.group ?? '') && (x.state ?? '') === (q.state ?? '') ? ' aria-current="true"' : ''}>${label}${count === undefined ? '' : ` <small>${count}</small>`}</a>`;
  const tabs = `<p class="parts small">${tab({}, 'All groups')}${(r.groups ?? []).map((g) => tab({ group: g.group.toLowerCase() }, GROUPS[g.group], Number(g.count))).join('')}${Number(n.ARCHIVED) || q.state ? tab({ state: 'archived' }, 'Archived', Number(n.ARCHIVED ?? 0)) : ''}</p>`;
  const year = r.year ? `<p class="hint">Balances of the fiscal year from ${e(r.year.from)} to ${e(r.year.to)}.</p>` : '';
  const codes = Number(n.NO_CODE) ? `<p class="notice warn">${Number(n.NO_CODE) === 1 ? 'One account has no CRA code. The return needs one for every account with a balance.' : `${Number(n.NO_CODE)} accounts have no CRA code. The return needs one for every account with a balance.`}</p>` : '';
  const total = new Map((r.groups ?? []).map((g) => [g.group, g.balance_minor]));
  const groups = Object.keys(GROUPS).map((g) => [g, r.accounts.filter((x) => x.group === g)]).filter(([, xs]) => xs.length);
  const list = groups.map(([g, xs]) => `<section class="week"><h3><span>${GROUPS[g]}</span> ${total.get(g) === undefined ? '' : `<small translate="no">CAD ${cad(total.get(g))}</small>`}</h3><ul class="records">${xs.map((x) => rowOf(ctx, x)).join('')}</ul></section>`).join('');
  const ledger = r.outside?.length ? `<section class="part"><h3>Accounts of the ledger without an account here</h3><table><tr><th>Account</th><th class="num">Balance, CAD</th></tr>${r.outside.map((x) => `<tr><td>${data(x.name)}</td><td class="num" translate="no">${cad(x.balance_minor)}</td></tr>`).join('')}</table></section>` : '';
  const none = q.q || q.group || q.state ? '<p>Nothing in this list fits your choice.</p>' : ledger ? '' : '<p class="lead">The accounts stand here as soon as the company keeps its books here or a report of its ledger was read.</p>';
  return `<section class="list" id="list">${add}${here ? '' : outsideHtml(ctx)}${r.accounts.length || q.q || q.group || q.state ? find + tabs + year + codes : ''}${list ? `<div class="papers accounts${q.id ? '' : ' wide'}">${heads}${list}</div>` : none}${ledger}</section>`;
}

// ------------------------------------------------------------------------------------------------------ one account
const formOf = (ctx, action, body, more = '') => `<form method="post" action="/app/accounts/${action}"${more}>${hidden('csrf', ctx.csrf)}${hidden('company_id', ctx.cid)}${body}</form>`;
function shownHtml(ctx, r) {
  const x = r.account;
  const live = x.state === 'ACTIVE';
  const free = r.may && r.own_books;
  const button = (q, label, ic) => (free ? link(ctx.at(q), label, ic) : `<button class="quiet" disabled>${icon(ic)}${label}</button>`);
  const rows = facts([['Group', `<span>${GROUPS[x.group] ?? ''}</span>`], ['CRA code', x.code ? data(x.code) : x.left_out ? OUT : '<span class="state waiting">No CRA code</span>'], ['Below', x.parent ? `<a href="${e(ctx.at({ ...ctx.q, id: x.parent.id }))}">${named(ctx, x.parent)}</a>` : ''], ['Currency', x.currency ? data(x.currency) : ''],
    ['Balance', x.balance_minor === undefined ? '<span>Not known</span>' : data(`CAD ${cad(x.balance_minor)}`)], ['Entries', data(String(x.entries ?? 0))], ['Where it comes from', FROM[x.origin] ? `<span>${FROM[x.origin]}</span>` : ''], ['In the ledger outside', (x.outside ?? []).map(data).join('<br>')]], 'facts-of');
  const go = [live ? button({ id: x.id, edit: true }, 'Change', 'edit') : '', live && !['BANK', 'CARD', 'CLARIFY', 'RETAINED'].includes(x.special) ? button({ fresh: true, parent: x.id }, 'Add an account below', 'yes') : '', link(entryLink(ctx.base, { account: x.id }), 'Show its transactions', 'link'), x.bank ? link(`${ctx.base}/reconcile`, 'Reconcile', 'confirm') : ''].filter(Boolean).join('');
  const below = (x.below ?? []).map((u) => `<li><a href="${e(ctx.at({ ...ctx.q, id: u.id }))}"><b translate="no">${e(accountName(u, ctx.lang))}</b><span class="sum" translate="no">${e(u.code ?? '')}</span>${u.state === 'ARCHIVED' ? '<small><span>Archived</span></small>' : ''}</a></li>`).join('');
  const key = hidden('id', x.id) + hidden('version_no', x.version_no);
  const why = x.kept ? `<p>${KEPT[x.kept.reason] ?? (x.kept.number ? `The balance is ${e(x.kept.number)} CAD. An account can be archived when its balance is 0.00.` : 'The balance is not known yet. An account can be archived when its balance is 0.00.')}</p>` : '<p>It can no longer be chosen. Its entries stay as they are, and it can be taken back into use.</p>';
  const act = live ? `<details class="part"><summary><h3>Archive</h3></summary>${why}${x.kept ? '' : formOf(ctx, 'archive', `${key}<div class="row"><button class="quiet"${free ? '' : ' disabled'}>${icon('no')}Archive the account</button></div>`)}</details>`
    : `<section class="notice"><p>The account is archived. It cannot be chosen for new entries.</p>${formOf(ctx, 'restore', `${key}<div class="row"><button class="quiet"${free ? '' : ' disabled'}>${icon('reset')}Take it back into use</button></div>`)}</section>`;
  const log = (x.versions ?? []).map((v) => `<li><b translate="no">${e(v.name ?? '')}</b> <span translate="no">${e(v.code ?? '')}</span> <span>${GROUPS[v.group] ?? ''}</span>${v.left_out ? ` ${OUT}` : ''}${v.state === 'ARCHIVED' ? ' <span class="state">Archived</span>' : ''} <small>${e(when(v.at))} ${v.by ? data(v.by) : '<span>The program</span>'}</small>${v.reason ? `<br>${reasonText(v.reason)}` : ''}</li>`).join('');
  return `<section class="record" id="record"><p class="back">${link(ctx.at({ ...ctx.q, id: '' }), 'Back to the list', 'back')}</p><h2>${named(ctx, x)}${live ? '' : ' <span class="state">Archived</span>'}</h2>${rows}<div class="row acts">${go}</div>${below ? `<section class="related"><h3>Accounts below</h3><ul class="records">${below}</ul></section>` : ''}${act}<details class="part"><summary>What happened</summary><ul class="log">${log}</ul></details></section>`;
}

// ------------------------------------------------------------------------------------------------------ the form
const FIELDS = ['name', 'parent', 'group', 'code', 'left_out'];
const first = (typed, k) => String(typed?.[k]?.[0] ?? '').trim();
export const accountValues = (typed) => Object.fromEntries(FIELDS.filter((k) => k !== 'group' || !first(typed, 'parent')).map((k) => [k, first(typed, k) || null]));
// what stands in the form: what was typed, else what is stored. The code of the account above is not typed again: it stands in the empty field in grey
function flat(ctx, r) {
  const typed = ctx.typed?.keep;
  if (typed) return Object.fromEntries(FIELDS.map((k) => [k, k === 'group' && !typed.group ? r.form?.group ?? '' : first(typed, k)]));
  const o = r.account;
  return { name: o?.name ?? '', parent: r.form?.parent ?? '', group: r.form?.group ?? '', code: o && o.code !== o.parent?.code ? o.code ?? '' : '', left_out: o?.left_out ? 'YES' : '' };
}
function formHtml(ctx, r, { live = false } = {}) {
  const o = r.account;
  const values = flat(ctx, r);
  const pressed = ctx.typed?.pressed && !live;
  const reason = first(ctx.typed?.keep, 'reason');
  const list = (r.faults ?? []).filter((f) => pressed || (f.field === 'reason' ? reason : values[f.field]));
  const t = formTools({ faults: list }, values);
  const above = (r.parents ?? []).find((a) => a.id === values.parent);
  const group = above?.group ?? values.group;
  const option = (a) => `<option value="${e(a.id)}" translate="no"${a.id === values.parent ? ' selected' : ''}>${e([a.code, accountName(a, ctx.lang)].filter(Boolean).join(' '))}</option>`;
  const parents = t.wrap('parent', 'Below the account', `<select ${t.attrs('parent')}><option value="">None, it stands on its own</option>${Object.keys(GROUPS).map((g) => { const xs = r.parents.filter((a) => a.group === g); return xs.length ? `<optgroup label="${GROUPS[g]}">${xs.map(option).join('')}</optgroup>` : ''; }).join('')}</select>`, { hint: 'An account below another one takes over its group and its CRA code.' });
  const groups = above ? '' : t.choose('group', 'Group', [['', 'Choose a group'], ...Object.entries(GROUPS)], { check: 'NEED:group' });
  const codes = (r.codes ?? []).filter((x) => !group || x.group === group);
  const code = t.wrap('code', 'CRA code', `<input type="text" ${t.attrs('code', { check: 'GIFI', mode: 'numeric' })} maxlength="4" autocomplete="off" list="codes"${above?.code ? ` placeholder="${e(above.code)}"` : ''} value="${e(values.code)}">`, { hint: 'Four digits of the list of the CRA (GIFI). It says in which line of the return the balance stands.' });
  const left = t.choose('left_out', 'In the return', [['', 'In the line of its CRA code'], ['YES', 'Left out on purpose']], { hint: 'An account that belongs in no line of the return is left out on purpose. It then stands in a list of its own in the report Tax lines.' });
  const known = (c) => (r.codes ?? []).find((x) => x.code === c);
  const now = r.form?.code;
  const beside = `<aside class="beside"><section class="panel"><h3>Where it stands</h3><dl class="sums">${sumsHtml([['CRA code', now ?? '']])}</dl>${known(now) ? `<p>${named(ctx, known(now))}</p>` : now ? '' : values.left_out === 'YES' ? '<p class="hint">It is left out of the return. Its balance stays in the books and in the trial balance.</p>' : '<p class="hint">Without a CRA code the balance is in no line of the return.</p>'}<p class="hint">${group ? `<span>Group:</span> <span>${GROUPS[group] ?? ''}</span>` : 'Choose the group or the account above.'}</p></section></aside>`;
  const why = r.asks || t.fault.has('reason') ? `<section class="part" id="why"><h3>Why this code or group</h3><div class="fields">${reasonField(t, reason)}</div></section>` : '';
  const shut = r.may && r.own_books ? '' : ' disabled';
  const key = o ? hidden('id', o.id) + hidden('version_no', first(ctx.typed?.keep, 'version_no') || o.version_no) : hidden('new_id', first(ctx.typed?.keep, 'new_id') || crypto.randomUUID());
  return formOf(ctx, o ? 'change' : 'add', `<button class="vh" tabindex="-1" aria-hidden="true"${shut}>Save</button>${key}<div class="settle" id="settle"><div class="write" id="settle-write">${OFFLINE}<div class="fields" id="head">${t.line('name', 'Name', 80, { check: 'NEED:accountname', wide: true })}${parents}${groups}${code}${left}</div>${why}`
    + `<datalist id="codes">${codes.map((x) => `<option value="${e(x.code)}" translate="no">${e(accountName(x, ctx.lang))}</option>`).join('')}</datalist></div>${beside}</div><div class="save"><button${shut}>${icon('save')}${o ? 'Save the change' : 'Add the account'}</button>${link(ctx.at(o ? { id: o.id } : {}), 'Close', 'no')}</div>`, ' data-form data-settle autocomplete="off" novalidate');
}
const editHtml = (ctx, r) => `<section class="record"><h2>${r.account ? `<span>Change the account</span> ${named(ctx, r.account)}` : 'Add an account'}</h2>${r.own_books ? '' : outsideHtml(ctx)}${formHtml(ctx, r)}</section>`;

// got: the answers of accountsReads; typed: { answer, keep, pressed } of the form
export function accountsHtml({ accounts, record }, csrf, cid, q, { lang = 'en', typed = null } = {}) {
  const base = `/app/c/${e(cid)}`;
  const ctx = { csrf, cid, q, lang, typed, base, at: (x) => accountsLink(base, x) };
  const parts = bookParts(cid, 'accounts');
  const shown = typed?.answer ?? record;
  const no = (x) => ({ status: 409, body: `${parts}<p class="notice warn"><span>Nothing can be shown:</span> <span>${e(accountRefusal(x))}.</span></p><p class="row">${link(ctx.at({}), 'Back to the list', 'back')}</p>` });
  if (q.fresh || q.edit) return shown?.ok ? { status: 200, body: `${parts}${editHtml(ctx, shown)}<script type="module" src="/app/assets/form.js"></script>` } : no(shown);
  if (!accounts?.ok) return no(accounts);
  if (q.id && !record?.ok) return no(record);
  return { status: 200, body: `${parts}${record ? `<div class="split">${listHtml(ctx, accounts)}${shownHtml(ctx, record)}</div>` : listHtml(ctx, accounts)}` };
}

// ------------------------------------------------------------------------------------------------------ actions
const idOf = (form, k) => (UUID_RE.test(get(form, k)) ? get(form, k).toLowerCase() : '');
const askFor = (form, typed) => ({ view: 'FORM', ...some({ id: idOf(form, 'id') }), values: accountValues(typed), ...some({ reason: first(typed, 'reason') }) });
// The answer to what is typed: the same form with its group, its code and what is wrong. Nothing is stored
export async function accountsLive(form, cid, csrf, { call, lang = 'en' }) {
  const keep = opened(form);
  const r = await call('book_account_list', { company_id: cid, ...askFor(form, keep) });
  if (!r.ok) return { ok: false, html: '' };  // the form stays as it is; the press gives the reason
  const base = `/app/c/${e(cid)}`;
  return { ok: true, html: formHtml({ csrf, cid, q: {}, lang, base, typed: { keep }, at: (x) => accountsLink(base, x) }, r, { live: true }) };
}
// deps.call: one tool of K3. The answer names the page that follows, with what was typed when a field needs a correction
export async function accountsPost(action, form, cid, { call }) {
  if (!ACCOUNT_STEPS.includes(action)) return null;
  const id = idOf(form, 'id');
  const typed = kept(form);
  const again = address(id ? { id, edit: true } : { fresh: true });
  const read = () => call('book_account_list', { company_id: cid, ...askFor(form, typed) });
  if (action === 'check') {
    const answer = await read();
    if (!answer.ok) return { ok: false, text: `Nothing was done: ${accountRefusal(answer)}.`, view: address({}) };
    return { ok: !answer.faults?.length, text: answer.faults?.length ? 'Some fields need a correction; the reason stands beside each.' : 'The entries are right. Nothing is saved yet.', view: again, typed: { answer, keep: opened(form), pressed: true } };
  }
  const version = /^[0-9]{1,9}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {};
  const save = action === 'add' || action === 'change';
  const r = await call('book_account_do', { company_id: cid, action: action.toUpperCase(), ...(action === 'add' ? some({ new_id: idOf(form, 'new_id') }) : { id, ...version }), ...(save ? { values: accountValues(typed), ...some({ reason: get(form, 'reason') }) } : {}) });
  if (r.ok) {
    const more = r.followed?.length ? ` ${r.followed.length === 1 ? 'One account below took over the CRA code.' : `${r.followed.length} accounts below took over the CRA code.`}` : '';
    return { ok: true, text: r.outcome === 'UNCHANGED' ? 'Nothing was changed.' : DONE[action] + more, view: address({ id: r.account.id }) };
  }
  const text = `${save ? 'Nothing was saved' : 'Nothing was done'}: ${accountRefusal(r)}.`;
  if (!save || r.code === 'E-NOT-FOUND') return { ok: false, text, view: address(r.code === 'E-NOT-FOUND' ? {} : { id }) };
  const answer = await read();
  return answer.ok ? { ok: false, text, view: again, typed: { answer, keep: opened(form, r), pressed: true } } : { ok: false, text, view: address(id ? { id } : {}) };
}
