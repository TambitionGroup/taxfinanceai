// Next version, step 7, block 7.4: the accounts of the books (accounts_view.js), the page Reconcile (compare_view.js) and the files of the bank in the formats OFX, QBO and QFX
// on the page Bank lines (bankfile_view.js) (R-267, R-268, R-274; F-507 to F-509; criteria 15.27 to 15.31 as far as a page has a part in them). What each page shows, what each
// button sends, and what is said after a refusal. The rules and the figures of the database have their tests in tests/test_book_accounts.py, tests/test_bank_files.py and
// tests/test_securities.py; the script of the form is tried in a real browser in tests/test_step7_browser.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { accountRefusal, accountsHtml, accountsLabels, accountsLink, accountsLive, accountsPost, accountsQuery, accountsReads, accountsTitle } from '../src/accounts_view.js';
import { compareHtml, compareLabels, compareReads } from '../src/compare_view.js';
import { bankFileLabels, bankFilePost, bankFileRefusal } from '../src/bankfile_view.js';
import { bookkeepingHtml } from '../src/bookkeeping_view.js';
import { entryHtml, entryLive, entryPost, entryQuery } from '../src/entry_view.js';
import { billHtml, billLive, billPost } from '../src/bill_view.js';
import { settleHtml, settleLive, settlePost } from '../src/settle_view.js';
import { matterHtml, matters } from '../src/home_view.js';
import { pointHtml } from '../src/cpa_papers_view.js';
import { registersHtml } from '../src/register_view.js';
import { ACCOUNT_STEPS, BANK_FILE_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { icon } from '../src/look.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { changeAnswer as billChange } from './bill_world.mjs';
import { changeAnswer as settleChange } from './settle_world.mjs';
import { BOOKING, changeAnswer as entryChange, listAnswer as entryList, shownAnswer } from './entry_world.mjs';
import { ACCOUNT, ALL, ASIDE, BROKER, CARD, CHEQUING, DOLLARS, INK, LOAN, MAPLE, OFFICE, REASONS, RENT, REPEATED, SALES, SECURITIES, SOURCE, TAKEN, TOO_MUCH, accountOf, changeAnswer, compareAnswer, comparedOf, fileOf, formAnswer, linesAnswer, listAnswer, recordAnswer, rowOf } from './accounts_world.mjs';

const BASE = `/app/c/${CID}`;
const address = (s, name = 'accounts') => new URL(`https://tfai.test${BASE}/${name}${s}`);
const q = (s) => accountsQuery(address(s));
const reads = (s) => accountsReads(address(s));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/${action}"[^>]*>[^]*?</form>`))?.[0];
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const here = (html) => links(html).filter((l) => l.startsWith(`${BASE}/accounts`)).map((l) => accountsQuery(new URL(l, 'https://tfai.test')));
const entries = (html) => links(html).filter((l) => l.startsWith(`${BASE}/transactions`)).map((l) => entryQuery(new URL(l, 'https://tfai.test')));
// what a browser sends of a form: texts and chosen options
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : at('value') ?? ''));
  }
  return f;
}
const withValues = (form, o) => { for (const [k, v] of Object.entries(o)) form.set(k, v); return form; };
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const knows = (tool, p) => assert.ok(Object.keys(p).every((k) => k in contract(tool).properties), `${tool} ${Object.keys(p)}`);
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const page = (got, query, opts = {}) => accountsHtml(got, 't', CID, query, opts);
const list = (rows, over = {}, query = {}) => page({ accounts: listAnswer(rows, over) }, query).body;
const shown = (kind, over = {}, more = {}) => page({ accounts: listAnswer(), record: recordAnswer(kind, over, more) }, { id: ACCOUNT[kind] }).body;
const recordOf = (html) => html.slice(html.indexOf('<section class="record"'));
const fresh = (form = {}, over = {}, opts = {}) => page({ record: formAnswer(form, over) }, { fresh: true }, opts).body;
const change = (kind, form = {}, over = {}, opts = {}) => page({ record: changeAnswer(kind, form, over) }, { id: ACCOUNT[kind], edit: true }, opts).body;
const again = (r) => page({}, accountsQuery(address(r.view)), { typed: r.typed }).body;
const press = async (html, action, ...answers) => { const k = recorder(...answers); const r = await accountsPost(action, html instanceof FormData ? html : sent(formOf(html, `accounts/${action}`)), CID, k); return { ...r, calls: k.calls }; };
const wrong = (...faults) => ({ ok: false, code: 'E-FIELDS', faults: faults.map(([field, says]) => ({ field, says })) });
const WHY = 'Enter the reason, at least 3 characters.';
const OTHER = '1002 is an asset code. The group is Costs.';

// ------------------------------------------------------------------------------------------------------ the accounts
test('the address names one list, one account or one form, and every link of the pages leads back to it', () => {
  assert.deepEqual([q(''), q('?new=2&id=x&state=constructor&group=toString&parent=y&q=%20')], [{}, {}], 'what is not known is left out');
  const known = ['?new=1', `?new=1&parent=${ACCOUNT.OFFICE}`, `?id=${ACCOUNT.INK}`, `?id=${ACCOUNT.INK}&edit=1`, `?id=${ACCOUNT.INK}&state=all&group=expense&q=8810`, '?state=archived'];
  assert.deepEqual(known.map(q), [{ fresh: true }, { fresh: true, parent: ACCOUNT.OFFICE }, { id: ACCOUNT.INK }, { id: ACCOUNT.INK, edit: true }, { id: ACCOUNT.INK, state: 'all', group: 'expense', q: '8810' }, { state: 'archived' }]);
  for (const s of known) assert.deepEqual(accountsQuery(new URL(accountsLink(`https://tfai.test${BASE}`, q(s)))), q(s), s);
  assert.deepEqual([{ fresh: true }, { id: ACCOUNT.INK, edit: true }, {}, { id: ACCOUNT.INK }].map(accountsTitle), ['Add an account', 'Change the account', 'Accounts', 'Accounts']);
});

test('each page asks the database for what it shows, in the fiscal year of the page and with parameters that the tools know', () => {
  const [accounts, record] = ['accounts', 'record'].map((k) => (p) => [k, 'book_account_list', p, 'FY']);
  assert.deepEqual([reads(''), reads(`?id=${ACCOUNT.INK}&state=all&group=expense&q=ink`)], [[accounts({})], [accounts({ state: 'ALL', group: 'EXPENSE', q: 'ink' }), record({ view: 'RECORD', id: ACCOUNT.INK })]]);
  assert.deepEqual([reads('?new=1'), reads(`?new=1&parent=${ACCOUNT.OFFICE}`), reads(`?id=${ACCOUNT.INK}&edit=1`)], [[record({ view: 'FORM' })], [record({ view: 'FORM', parent: ACCOUNT.OFFICE })], [record({ view: 'FORM', id: ACCOUNT.INK })]], 'a form needs the whole width: no list is read for it');
  assert.deepEqual([compareReads(address('', 'reconcile')), compareReads(address(`?account=${id(70)}`, 'reconcile')), compareReads(address('?account=x', 'reconcile'))], [[['compare', 'book_check', {}, 'FY']], [['compare', 'book_check', { account_id: id(70) }, 'FY']], [['compare', 'book_check', {}, 'FY']]]);
  for (const s of ['?state=all&group=asset&q=a', `?id=${ACCOUNT.INK}`, `?new=1&parent=${ACCOUNT.OFFICE}`]) for (const [, tool, p] of reads(s)) knows(tool, p);
  knows('book_check', { account_id: id(70), fiscal_year: 2026, period_end: '2026-12-31' });
  assert.ok(contract('book_account_list')['x-read-only'] && contract('book_check')['x-read-only'] && !contract('book_account_do')['x-read-only'] && !contract('bank_files_do')['x-read-only']);
});

test('the list: five groups, each account with balance, CRA code and number of entries; an account below another one stands under it (15.27)', () => {
  const html = list();
  const t = plain(html);
  has(t, 'Assets CAD 1,187.00', 'Liabilities CAD 450.00', 'Equity CAD 1.00', 'Income CAD 12,500.00', 'Costs CAD 420.00', 'Balances of the fiscal year from 2026-01-01 to 2026-12-31.');
  const rows = html.match(/<li class="d[0-9]">[^]*?<\/li>/g);
  assert.equal(rows.length, ALL.length);
  const row = (name) => rows.find((x) => plain(x).includes(name));
  has(plain(row(CHEQUING)), '1,300.00', 'CRA code 1002', 'Entries 12');
  has(plain(row(OFFICE)), '300.00', 'With the accounts below 420.00', 'CRA code 8810', 'Entries 3');
  assert.ok(row(INK).startsWith('<li class="d1">') && row(OFFICE).startsWith('<li class="d0">') && !html.includes('<b>Synthetic') && !html.includes('ink <b>'), 'a name is never read as a tag');
  assert.ok(html.indexOf(`id=${ACCOUNT.OFFICE}`) < html.indexOf(`id=${ACCOUNT.INK}`));
  // a balance that is not known is no 0.00, and an account without a code is named; “To be clarified” needs none
  has(plain(row(DOLLARS)), 'Not known', 'No CRA code');
  assert.ok(!plain(row(DOLLARS)).includes('0.00') && !plain(row('To be clarified')).includes('No CRA code'));
  has(plain(row('To be clarified')), '-113.00');
  has(t, 'One account has no CRA code. The return needs one for every account with a balance.');
  has(plain(list(undefined, { counts: { ACTIVE: 9, ARCHIVED: 0, NO_CODE: 3 } })), '3 accounts have no CRA code. The return needs one for every account with a balance.');
  // the groups and the archived accounts are choices of the list; what was searched stays
  const nav = html.match(/<p class="parts small">[^]*?<\/p>/)[0];
  has(plain(nav), 'All groups Assets 3 Liabilities 1 Equity 1 Income 1 Costs 3 Archived 1');
  assert.deepEqual(here(nav), [{}, { group: 'asset' }, { group: 'liability' }, { group: 'equity' }, { group: 'income' }, { group: 'expense' }, { state: 'archived' }]);
  const some = list([rowOf('INK', { state: 'ARCHIVED' })], {}, { state: 'archived', q: 'ink' });
  assert.match(some, /state=archived[^"]*" aria-current="true"/);
  assert.match(some, /<input type="hidden" name="state" value="archived">/);
  assert.ok(here(some.match(/<p class="parts small">[^]*?<\/p>/)[0]).every((x) => x.q === 'ink'));
  has(plain(some), 'Archived');
  assert.ok(!list(undefined, { counts: { ACTIVE: 9, ARCHIVED: 0, NO_CODE: 0 } }).includes('state=archived'));
  has(plain(list([], {}, { q: 'zzz' })), 'Nothing in this list fits your choice.');
  has(plain(list([], { groups: [], counts: {} })), 'The accounts stand here as soon as the company keeps its books here or a report of its ledger was read.');
  assert.ok(here(list()).some((x) => x.fresh));
});

test('a year on Wave: its accounts can be read, those without an account here are named, and nothing can be written (15.27)', () => {
  const YEAR = { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31', own: false };
  const html = list(undefined, { own_books: false, year: YEAR, outside: [{ name: 'Synthetic ledger account <b>', balance_minor: 2500 }] });
  has(plain(html), 'The books of this fiscal year are kept in another program. Its accounts are changed there.', 'Accounts of the ledger without an account here', 'Synthetic ledger account <b> 25.00');
  assert.ok(links(html).includes(`${BASE}/ledger`) && /<button disabled><svg[^]*?<\/svg>Add an account<\/button>/.test(html) && !here(html).some((x) => x.fresh));
  const form = formOf(fresh({}, { own_books: false }), 'accounts/add');
  assert.match(form, /<div class="save"><button disabled>/);
  // the first accounts of a new company are those of the ledger
  const first = list([], { own_books: false, year: YEAR, groups: [], counts: {}, outside: [{ name: 'Synthetic ledger account', balance_minor: 0 }] });
  assert.ok(!plain(first).includes('The accounts stand here as soon as') && plain(first).includes('Synthetic ledger account 0.00'));
});

test('one account: its group, code, balance and history, the accounts below it, and why it cannot be archived (15.27)', () => {
  const office = recordOf(shown('OFFICE'));
  has(plain(office), 'Group Costs', 'CRA code 8810', 'Balance CAD 300.00', 'Entries 3', 'Where it comes from Standard account', 'In the ledger outside Synthetic office costs <i>', `Accounts below ${INK} 8810`, 'Synthetic stamps 8810 Archived', 'There are accounts below this one. Archive them first.', 'The program');
  assert.ok(!formOf(office, 'accounts/archive'), 'what would be refused is not offered');
  assert.deepEqual(here(office).filter((x) => x.edit || x.fresh), [{ id: ACCOUNT.OFFICE, edit: true }, { fresh: true, parent: ACCOUNT.OFFICE }]);
  assert.deepEqual(entries(office), [{ account: ACCOUNT.OFFICE }]);
  const ink = recordOf(shown('INK'));
  has(plain(ink), `Below ${OFFICE}`, 'Added by a person', 'The balance is 120.00 CAD. An account can be archived when its balance is 0.00.', 'Name changed.', 'Account added.', 'Synthetic Owner');
  assert.ok(ink.includes('<span>Name changed.</span>') && !formOf(ink, 'accounts/archive'));
  has(plain(shown('INK', { kept: { reason: 'BALANCE' } })), 'The balance is not known yet. An account can be archived when its balance is 0.00.');
  // the account of a bank: kept by the program, no account below it, and the way to its comparison
  const bank = recordOf(shown('CHEQUING'));
  has(plain(bank), 'The program needs this account, so it cannot be archived.', 'Currency CAD');
  assert.ok(links(bank).includes(`${BASE}/reconcile`) && !here(bank).some((x) => x.fresh) && !links(office).includes(`${BASE}/reconcile`));
  has(plain(shown('DOLLARS')), 'Balance Not known', 'No CRA code');
});

test('archive and take back into use: one press each with the version that is shown (15.27)', async () => {
  const free = shown('RENT', { version_no: 4 });
  has(plain(recordOf(free)), 'It can no longer be chosen. Its entries stay as they are, and it can be taken back into use.');
  const done = await press(free, 'archive', { ok: true, outcome: 'RECORDED', action: 'ARCHIVE', account: { id: ACCOUNT.RENT }, followed: [] });
  assert.deepEqual([done.calls, done.ok, done.text, done.view], [[['book_account_do', { company_id: CID, action: 'ARCHIVE', id: ACCOUNT.RENT, version_no: 4 }]], true, 'The account is archived. Its entries stay as they are.', `?id=${ACCOUNT.RENT}`]);
  knows('book_account_do', done.calls[0][1]);
  const gone = shown('RENT', { version_no: 5, state: 'ARCHIVED' });
  has(plain(recordOf(gone)), `${RENT} Archived`, 'The account is archived. It cannot be chosen for new entries.');
  assert.deepEqual([actions(recordOf(gone)), here(recordOf(gone)).filter((x) => x.edit || x.fresh)], [['accounts/restore'], []]);
  assert.deepEqual((await press(gone, 'restore', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.RENT } })).text, 'The account is in use again.');
  for (const [r, says] of [[{ code: 'E-ACCOUNT-USED', reason: 'BALANCE', number: '5.00' }, 'its balance is not 0.00'], [{ code: 'E-ACCOUNT-USED', reason: 'NEEDED' }, 'the program needs this account'], [{ code: 'E-ACCOUNT-USED', reason: 'BELOW' }, 'there are accounts below this one'], [{ code: 'E-STATE-TRANSITION', version_no: 5 }, 'it was changed in the meantime. What you typed is kept; look at it and save again']]) {
    const no = await press(free, 'archive', { ok: false, ...r });
    assert.deepEqual([no.ok, no.text, no.view, no.typed], [false, `Nothing was done: ${says}.`, `?id=${ACCOUNT.RENT}`, undefined]);
  }
  assert.equal((await press(free, 'archive', { ok: false, code: 'E-NOT-FOUND' })).view, '');
});

test('an account below “Office” takes over its group and code; one that stands on its own needs its group (15.27)', async () => {
  const below = fresh({ parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '8810' });
  const form = formOf(below, 'accounts/add');
  has(plain(form), 'An account below another one takes over its group and its CRA code.', 'Where it stands', 'CRA code 8810', 'Synthetic office expenses', 'Group: Costs');
  assert.ok(!form.includes('name="group"') && form.includes('placeholder="8810"') && /<option value="[^"]*" translate="no" selected>8810 /.test(form));
  const r = await press(withValues(sent(form), { name: INK }), 'add', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.INK }, followed: [] });
  const [[tool, p]] = r.calls;
  knows(tool, p);
  assert.deepEqual([tool, p.action, p.values, /^[0-9a-f-]{36}$/.test(p.new_id), 'id' in p], ['book_account_do', 'ADD', { name: INK, parent: ACCOUNT.OFFICE, code: null, left_out: null }, true, false], 'the group is the one of the account above and is not sent');
  assert.deepEqual([r.ok, r.text, r.view], [true, 'The account is added.', `?id=${ACCOUNT.INK}`]);
  const alone = formOf(fresh(), 'accounts/add');
  has(plain(alone), 'Choose a group Assets Liabilities Equity Income Costs', 'Without a CRA code the balance is in no line of the return.', 'Choose the group or the account above.');
  assert.deepEqual([...alone.matchAll(/data-check="([^"]+)"/g)].map((m) => m[1]), ['NEED:accountname', 'NEED:group', 'GIFI']);
  const own = await press(withValues(sent(alone), { name: 'Synthetic tools', group: 'EXPENSE', code: '9131' }), 'add', { ok: true, outcome: 'RECORDED', account: { id: id(67) } });
  assert.deepEqual(own.calls[0][1].values, { name: 'Synthetic tools', parent: null, group: 'EXPENSE', code: '9131', left_out: null });
  // the same press twice is one account
  assert.equal((await press(sent(alone), 'add', { ok: true, outcome: 'UNCHANGED', account: { id: id(67) } })).text, 'Nothing was changed.');
  // the codes that are offered are those of the group
  const codes = (html) => [...html.match(/<datalist id="codes">[^]*?<\/datalist>/)[0].matchAll(/<option value="([0-9]{4})"/g)].map((m) => m[1]);
  assert.deepEqual([codes(below), codes(fresh({ group: 'ASSET' })), codes(alone)], [['8810', '8910'], ['1002'], ['1002', '2707', '8000', '8810', '8910']]);
});

test('a code of another group is refused at its field, and what was typed stays; another code of a stored account asks for the reason (15.27)', async () => {
  const typed = withValues(sent(formOf(fresh({ parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '8810' }), 'accounts/add')), { name: INK, code: '1002' });
  const r = await press(typed, 'add', wrong(['code', OTHER]), formAnswer({ name: INK, parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '1002' }, { faults: [{ field: 'code', says: OTHER }] }));
  assert.deepEqual([r.ok, r.text, r.view, r.calls[1][1].view], [false, 'Nothing was saved: some fields need a correction; the reason stands beside each.', '?new=1', 'FORM']);
  const seen = formOf(again(r), 'accounts/add');
  assert.ok(seen.includes(`id="m-code">${OTHER}<`));
  const kept = sent(seen);
  assert.deepEqual([kept.get('name'), kept.get('code'), kept.get('parent'), kept.get('new_id')], [INK, '1002', ACCOUNT.OFFICE, typed.get('new_id')], 'also the number of the attempt, so that nothing is added twice');
  // a stored account
  const form = change('INK');
  const f = sent(formOf(form, 'accounts/change'));
  assert.deepEqual([f.get('name'), f.get('parent'), f.get('code'), f.get('version_no'), f.has('reason'), f.has('new_id')], [INK, ACCOUNT.OFFICE, '', '2', false, false], 'the code of the account above stands in grey');
  has(plain(form), `Change the account ${INK}`, 'Save the change');
  const faults = [{ field: 'reason', says: WHY }];
  const ask = await press(withValues(f, { code: '8813' }), 'change', wrong(['reason', WHY]), changeAnswer('INK', { code: '8813' }, { asks: true, faults }));
  const asks = formOf(again(ask), 'accounts/change');
  has(plain(asks), 'Why this code or group', WHY);
  const ok = await press(withValues(sent(asks), { reason: 'Synthetic reason' }), 'change', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.INK }, followed: ['a', 'b'] });
  assert.deepEqual([ok.calls[0][1], ok.text], [{ company_id: CID, action: 'CHANGE', id: ACCOUNT.INK, version_no: 2, values: { name: INK, parent: ACCOUNT.OFFICE, code: '8813', left_out: null }, reason: 'Synthetic reason' }, 'The change is saved. 2 accounts below took over the CRA code.']);
  assert.equal((await press(sent(asks), 'change', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.INK }, followed: ['a'] })).text, 'The change is saved. One account below took over the CRA code.');
  const same = await press(sent(asks), 'change', { ok: false, code: 'E-ACCOUNT-NAME' }, changeAnswer('INK'));
  assert.equal(same.text, 'Nothing was saved: there is an account with this name already.');
});

test('an account that is left out of the return on purpose says so in the list, on its page and in its history; the mark is saved with its reason and can be taken away (F-508)', async () => {
  const OUT = 'Left out of the return';
  const out = { code: undefined, left_out: true };
  const both = plain(list([rowOf('RENT', out), rowOf('OFFICE', { code: undefined })]));
  assert.deepEqual([both.split(OUT).length - 1, both.split('No CRA code').length - 1], [1, 1], 'one is left out on purpose, the other waits for its code');
  const versions = [{ version_no: 2, name: RENT, left_out: true, group: 'EXPENSE', state: 'ACTIVE', reason: 'Synthetic reason', by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' }, { version_no: 1, name: RENT, code: '8910', group: 'EXPENSE', state: 'ACTIVE', at: '2026-07-09T15:00:00Z' }];
  const one = plain(recordOf(shown('RENT', { ...out, versions })));
  has(one, `CRA code ${OUT}`, `${RENT} Costs ${OUT} 2026-07-10`, `${RENT} 8910 Costs 2026-07-09`);
  assert.ok(!one.includes('No CRA code'));
  // the mark is a choice of the form, and the first time it asks for the reason
  const form = formOf(change('RENT'), 'accounts/change');
  has(plain(form), 'In the return In the line of its CRA code Left out on purpose');
  assert.equal(sent(form).get('left_out'), '');
  const typed = withValues(sent(form), { code: '', left_out: 'YES' });
  const ask = await press(typed, 'change', wrong(['reason', WHY]), changeAnswer('RENT', { code: null, left_out: 'YES' }, { asks: true, faults: [{ field: 'reason', says: WHY }] }));
  const asks = formOf(again(ask), 'accounts/change');
  has(plain(asks), WHY, 'It is left out of the return. Its balance stays in the books and in the trial balance.');
  assert.ok(!plain(asks).includes('Without a CRA code the balance is in no line of the return.'));
  assert.deepEqual([sent(asks).get('left_out'), sent(asks).get('code')], ['YES', '']);
  const ok = await press(withValues(sent(asks), { reason: 'Synthetic reason' }), 'change', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.RENT }, followed: [] });
  assert.deepEqual(ok.calls[0][1], { company_id: CID, action: 'CHANGE', id: ACCOUNT.RENT, version_no: 1, values: { name: RENT, parent: null, group: 'EXPENSE', code: null, left_out: 'YES' }, reason: 'Synthetic reason' });
  assert.deepEqual([ok.ok, ok.text], [true, 'The change is saved.']);
  // a code and the mark at the same time: the reason stands beside the mark
  const SAYS = 'An account with a CRA code is not left out. Clear the code or this mark.';
  const no = await press(withValues(sent(form), { left_out: 'YES' }), 'change', wrong(['left_out', SAYS]), changeAnswer('RENT', { left_out: 'YES' }, { faults: [{ field: 'left_out', says: SAYS }] }));
  assert.ok(formOf(again(no), 'accounts/change').includes(`id="m-left_out">${SAYS}<`));
  // an account that is left out keeps its mark in the form, and it can be taken away
  const kept = formOf(page({ record: formAnswer({ name: RENT, group: 'EXPENSE', left_out: 'YES' }, { account: accountOf('RENT', out) }) }, { id: ACCOUNT.RENT, edit: true }).body, 'accounts/change');
  assert.equal(sent(kept).get('left_out'), 'YES');
  const taken = await press(withValues(sent(kept), { left_out: '', code: '8910' }), 'change', { ok: true, outcome: 'RECORDED', account: { id: ACCOUNT.RENT }, followed: [] });
  assert.deepEqual(taken.calls[0][1].values, { name: RENT, parent: null, group: 'EXPENSE', code: '8910', left_out: null });
});

test('the form answers while a person types: the group, the code that follows and what is wrong; the press “check” does the same without a script', async () => {
  const form = withValues(sent(formOf(fresh(), 'accounts/add')), { name: '', parent: ACCOUNT.OFFICE, group: '', code: '12' });
  const early = formAnswer({ parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '12' }, { faults: [{ field: 'name', says: 'Enter the name of the account.' }, { field: 'code', says: 'A CRA code has four digits.' }] });
  const k = recorder(early);
  const live = await accountsLive(form, CID, 't', k);
  assert.deepEqual(k.calls, [['book_account_list', { company_id: CID, view: 'FORM', values: { name: null, parent: ACCOUNT.OFFICE, code: '12', left_out: null } }]]);
  assert.ok(live.ok && live.html.includes('id="m-code"') && !live.html.includes('id="m-name"'), 'a field that nobody filled yet is not called wrong');
  assert.ok(!live.html.includes('name="group"') && !live.html.includes('<html'));
  assert.deepEqual(await accountsLive(form, CID, 't', recorder({ ok: false, code: 'E-NOT-FOUND' })), { ok: false, html: '' });
  const pressed = await press(form, 'check', early);
  assert.deepEqual([pressed.ok, pressed.text, pressed.view], [false, 'Some fields need a correction; the reason stands beside each.', '?new=1']);
  assert.ok(again(pressed).includes('id="m-name">Enter the name of the account.<'));
  const good = await press(form, 'check', formAnswer({ parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '8810' }));
  assert.deepEqual([good.ok, good.text, good.calls.map((c) => c[0])], [true, 'The entries are right. Nothing is saved yet.', ['book_account_list']]);
  for (const step of ['constructor', 'save', '']) assert.equal(await accountsPost(step, form, CID, never), null, step);
});

test('a form that is counted anew keeps the version that was opened: a change by somebody else is not overwritten unseen', async () => {
  const late = { ok: false, code: 'E-STATE-TRANSITION', version_no: 9 };
  const CASES = {
    account: [change('INK'), 'accounts/change', () => changeAnswer('INK', {}, { account: accountOf('INK', { version_no: 9 }) }), (f, k) => accountsLive(f, CID, 't', k), (f, k) => accountsPost('change', f, CID, k), (r) => again(r)],
    entry: [entryHtml({ record: entryChange('OUT') }, 't', CID, { id: BOOKING.OUT, edit: true }).body, 'entries/out/change', () => entryChange('OUT', { version_no: 9 }), (f, k) => entryLive('out', f, CID, 't', k), (f, k) => entryPost('out', 'change', f, CID, k), (r) => entryHtml({}, 't', CID, entryQuery(address(r.view, 'transactions')), { typed: r.typed }).body],
    bill: [billHtml({ record: billChange('HAND') }, 't', CID, { id: billChange('HAND').id, edit: true }).body, 'bills/hand/change', () => billChange('HAND', { version_no: 9 }), (f, k) => billLive('hand', f, CID, 't', k), (f, k) => billPost('hand', 'change', f, CID, k), (r) => billHtml({}, 't', CID, { id: billChange('HAND').id, edit: true }, { typed: r.typed }).body],
    payment: [settleHtml({ record: settleChange('PAYMENT') }, 't', CID, { id: settleChange('PAYMENT').id, edit: true }).body, 'payments/payment/change', () => settleChange('PAYMENT', {}, { version_no: 9 }), (f, k) => settleLive('payment', f, CID, 't', k), (f, k) => settlePost('payment', 'change', f, CID, k), (r) => settleHtml({}, 't', CID, { id: settleChange('PAYMENT').id, edit: true }, { typed: r.typed }).body],
  };
  for (const [name, [html, action, newer, live, save, next]] of Object.entries(CASES)) {
    const form = () => sent(html.match(new RegExp(`<form method="post" action="/app/${action}"[^>]*>[^]*?</form>`))[0]);
    const opened = form().get('version_no');
    assert.ok(/^[1-8]$/.test(opened), `${name}: ${opened}`);
    const counted = await live(form(), recorder(newer()));
    assert.equal(sent(counted.html).get('version_no'), opened, `${name}: the version that was opened`);
    const refused = await save(form(), recorder(late, newer()));
    assert.ok(!refused.ok, name);
    assert.equal(sent(next(refused).match(new RegExp(`<form method="post" action="/app/${action}"[^>]*>[^]*?</form>`))[0]).get('version_no'), '9', `${name}: after the message a second press saves`);
  }
});

// ------------------------------------------------------------------------------------------------------ the reconciliation
const compared = (rows, over) => compareHtml(compareAnswer(rows, over), CID).body;
const cards = (html) => Object.fromEntries([...html.matchAll(/<section class="card account" id="a-([^"]+)">[^]*?<\/section>/g)].map((m) => [m[1], m[0]]));
test('reconcile: the balance of the statement, that of the books, what no statement shows yet, and the difference (15.28)', () => {
  const html = compared([comparedOf('CHEQUING')]);
  const card = cards(html)[id(70)];
  has(plain(card), `${CHEQUING} Agrees`, 'Bank account Synthetic Bank **** 4321 CAD', 'Balance of the books on 2026-07-31 1,250.00', 'Entries that no statement shows yet, taken off 50.00', 'The statement should show 1,300.00', 'Balance of the statement 1,300.00', 'Amount of the difference 0.00', 'One entry that no statement shows yet', `2026-07-30 ${MAPLE} · Synthetic cheque 7 -50.00`);
  has(plain(html), 'Every balance agrees with its statement.', 'The fiscal year can be marked as reviewed when every difference is 0.00.', 'Fiscal year from 2026-01-01 to 2026-12-31.');
  assert.deepEqual(entries(card), [{ id: '41' }, { account: ACCOUNT.CHEQUING }]);
  assert.ok(links(card).includes(`${BASE}/bookkeeping?statement=${id(100)}`) && here(card).some((x) => x.id === ACCOUNT.CHEQUING));
  // one entry of 10.00 too much: the difference is shown, and what can explain it stands open beside it
  const wrongOne = compared([comparedOf('CHEQUING', TOO_MUCH), comparedOf('DOLLARS')]);
  const bad = cards(wrongOne)[id(70)];
  has(plain(bad), `${CHEQUING} Difference`, 'Amount of the difference 10.00', '2 entries to look at', 'The books hold another amount than the statement 110.00 100.00', 'Synthetic journal <b> Entered by hand, without a line of the statement 25.00');
  assert.match(bad, /<details class="part" open><summary>2 entries to look at/);
  has(plain(wrongOne), 'The balance of one account differs from its statement.');
  assert.ok(!plain(wrongOne).includes('Every balance agrees'));
  has(plain(compared([comparedOf('CHEQUING', TOO_MUCH), comparedOf('CARD', { ...TOO_MUCH, odd: [] })])), 'The balances of 2 accounts differ from their statements.');
  assert.ok(!/<form|<button/.test(wrongOne), 'nothing on this page can write an entry that hides a difference');
  const start = compared([comparedOf('CHEQUING', { ...TOO_MUCH, opening: { day: '2026-01-01', statement_minor: 10000, books_minor: 9000, difference_minor: -1000 } })]);
  has(plain(start), 'The difference was there at the beginning: on 2026-01-01 the statement opens with 100.00 and the books with 90.00. Look at the opening balance of this account.');
});

test('reconcile: an entry older than 60 days is named, and a list longer than 200 says so (15.28)', () => {
  const old = { entry_no: 12, day: '2026-03-02', kind: 'PAYMENT', says: 'Synthetic cheque 3', amount_minor: -2500, days: 151, old: true };
  const one = compared([comparedOf('CHEQUING', { open: [old], old_count: 1 })]);
  assert.match(one, /<details class="part" open><summary>One entry that no statement shows yet/);
  has(plain(one), 'One of them is older than 60 days. Look whether the money moved at all.', 'Synthetic cheque 3 151 days -25.00');
  const many = compared([comparedOf('CHEQUING', { open: [old, { ...old, entry_no: 13 }], open_count: 240, old_count: 2 })]);
  has(plain(many), '240 entries that no statement shows yet', '2 of them are older than 60 days. Look whether the money moved at all.', 'The first 2 are shown.');
});

test('reconcile: lines that wait, an account without a statement, an opening balance that is missing, and a statement that does not count', () => {
  const html = compared();
  const of = cards(html);
  const card = plain(of[id(71)]);
  has(card, `${CARD} Lines wait`, 'Credit card **** 5511 CAD', 'Lines of the statement that are not booked yet, added 50.00', 'Amount of the difference 0.00', '2 lines of the statement that are not booked yet', 'One line waits for the confirmation.', 'One confirmed line is not booked yet, for example because an exchange rate is missing or more units were sold than are held.', 'SYNTHETIC SHOP <7> Waits 30.00', 'SYNTHETIC HOTEL Confirmed 20.00');
  assert.ok(links(of[id(71)]).includes(`${BASE}/bookkeeping?statement=${id(101)}&line=${id(91)}`));
  has(plain(of[id(72)]), 'Balance of the books on 2026-07-31 200.00', 'The opening balance is the one of the first statement of this account.');
  has(plain(of[id(73)]), `${LOAN} No statement`, 'Loan CAD', 'No statement of this fiscal year is here yet.', 'Balance of the books on 2026-07-10 5,000.00');
  has(plain(of[id(74)]), `${BROKER} Opening balance open`, 'Investment account **** 8801 CAD', 'Balance of the statement on 2026-07-31 900.00', 'The opening balance of this account is not known, because the closing balances of the year before are missing.');
  for (const k of [id(73), id(74)]) assert.ok(!plain(of[k]).includes('Amount of the difference'), 'without both balances there is no difference to show');
  has(plain(html), '3 accounts cannot be compared to the end yet.');
  has(plain(compared([comparedOf('LOAN')])), 'One account cannot be compared to the end yet.');
  const rest = plain(compared([comparedOf('CARD', { stopped: 1, waits_count: 5, confirmed_count: 2 }), comparedOf('CHEQUING', { stopped: 2 })], { clarify: 1 }));
  has(rest, 'One statement of this account is not in order and does not count.', '2 statements of this account are not in order and do not count.', '3 lines wait for the confirmation.', '2 confirmed lines are not booked yet, for example', 'One bank line of this year stands under "To be clarified".', 'Say what they are for');
  const clarify = compared(undefined, { clarify: 4 });
  has(plain(clarify), '4 bank lines of this year stand under "To be clarified".');
  assert.ok(links(clarify).includes(`${BASE}/transactions?state=clarify`));
  has(plain(compared([])), 'The company has no bank account in its books yet.');
});

test('the securities: units, average cost and cost beside the units of the statement; each state has its word (15.31)', () => {
  const html = compared(undefined, { securities: SECURITIES });
  const rows = html.slice(html.indexOf('id="securities"')).match(/<tr><td>[^]*?<\/tr>/g).map(plain);
  assert.deepEqual(rows.map((t) => t.trim()), ['Synthetic Growth Fund <b> CAD 100 11.00 1,100.00 100 Agrees', 'Synthetic Steel CAD 40 11.00 1,100.00 35 Units differ', 'Synthetic Copper CAD 0 0.00 More sold than held 2026-07-06', 'Synthetic Tin CAD 0 0.01 Cost without units', 'Synthetic Abroad Inc USD 100 12.00 1,200.00 1,644.00 CAD Not on a statement']);
  has(plain(html), 'The cost of a sale is the average cost on its day.');
  assert.ok(links(html).includes(`${BASE}/registers#investment`) && !compared().includes('id="securities"'));
  // a company on Wave: no comparison of the books here, but its securities are counted too
  const wave = compared([], { own_books: false, year: { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31', own: false }, securities: SECURITIES.slice(0, 1) });
  has(plain(wave), 'The books of this fiscal year are kept in another program. They are compared on the page Ledger and comparison.', 'Synthetic Growth Fund <b>');
  assert.ok(links(wave).includes(`${BASE}/ledger#reconcile`) && !plain(wave).includes('has no bank account'));
  const no = compareHtml({ ok: false, code: 'E-OUTPUT-YEAR' }, CID);
  assert.equal(no.status, 409);
  has(plain(no.body), 'Nothing can be shown: the settings have no fiscal year yet.', 'Open the settings');
});

// ------------------------------------------------------------------------------------------------------ the files of the bank
const Y = { name: '2026', year: 2026, start: '2026-01-01', end: '2026-12-31' };
const QUERY = { line: '', statement: '', account: '', month: '', all: false, question: false };
const bank = (files, opts = {}, over = {}) => bookkeepingHtml(linesAnswer(files, over), 't', CID, QUERY, { y: Y, ...opts }).body;
const filePart = (html) => html.slice(html.indexOf('<section id="files">'), html.indexOf('</section><script type="module" src="/app/assets/form.js">'));
const settle = async (html, action, ...answers) => { const k = recorder(...answers); const r = await bankFilePost(action, html instanceof FormData ? html : sent(formOf(html, `bankfiles/${action}`)), CID, k); return { ...r, calls: k.calls }; };
test('a file that does not fit says why with its figures, and only the steps that can help stand beside it (15.30)', () => {
  const ASIDE_ONLY = ['bankfiles/aside'];
  const AGAIN = ['bankfiles/again', 'bankfiles/aside'];
  const CHOOSE = ['bankfiles/account', 'bankfiles/aside'];
  const EXPECT = {
    ACCOUNT_NONE: [CHOOSE, 'No account of the company has the number that stands in the file. Choose the account to which the file belongs.', '**** 4321', `${CHEQUING} **** 4321 CAD`], ACCOUNT_SEVERAL: [CHOOSE, 'Several accounts fit this file. Choose the right one.'],
    CARD_BALANCE: [['bankfiles/aside', 'bankfiles/credit', 'bankfiles/owed'], 'The file does not say on which side the balance of the card stands.', 'Balance of the file 450.00', 'Is this amount owed to the bank, or does the bank owe it to the company?'],
    FORMAT: [ASIDE_ONLY, 'The content is not a statement in the format OFX, QBO or QFX.'], INVESTMENT: [ASIDE_ONLY, 'The file is of an investment account. Upload the statement of this account as PDF.'], SEVERAL_ACCOUNTS: [ASIDE_ONLY, 'The file holds several accounts. Download one file for each account.'],
    TOO_MANY: [ASIDE_ONLY, 'The file holds more than 5,000 lines. Download a shorter period.'], NO_CURRENCY: [ASIDE_ONLY, 'The file names no currency.'], NO_BALANCE: [ASIDE_ONLY, 'The file has no closing balance, so its lines cannot be checked.'], LINE: [ASIDE_ONLY, 'A line of the file cannot be read.', 'Line 3'], EMPTY: [AGAIN, 'The file holds no line.'],
    CURRENCY: [CHOOSE, 'The file is in USD, the account in CAD.', `${DOLLARS} **** 7777 USD`], INSIDE: [AGAIN, 'already covers these days and does not show these lines.', '2026-07-06 SYNTHETIC SHOP <7> -30.00', '12 lines in total.'], AROUND: [AGAIN, 'Download the days before it and the days after it as two files.', 'Statement from 2026-07-01 to 2026-07-15'],
    SAME_DAY: [AGAIN, 'The file has new lines of one day only', 'Day 2026-07-31'], YEAR_CLOSED: [AGAIN, 'The fiscal year of these days is closed.', 'Day 2026-07-01'], BALANCE_DAY: [AGAIN, 'The closing balance of the file is not the one of its last line.', 'Day 2026-08-02'],
    BALANCE: [AGAIN, 'The closing balance does not follow from the lines of the file.', 'Opening balance of the settings 1,000.00 New lines of the file 250.00 Calculated closing balance 1,250.00 Closing balance of the file 1,300.00 Amount of the difference 50.00'],
    NEXT_BALANCE: [AGAIN, 'The statement that follows does not begin with the closing balance of this file.', 'Closing balance of the file 1,300.00 Opening balance on 2026-08-01 1,200.00 Amount of the difference 100.00'], REFUSED: [AGAIN, 'The file could not be taken over.', 'E-SYNTHETIC'],
  };
  assert.deepEqual(Object.keys(EXPECT).sort(), [...REASONS].sort(), 'every reason of the database has its case');
  for (const [reason, [steps, ...says]] of Object.entries(EXPECT)) {
    const html = filePart(bank([fileOf(reason)]));
    assert.deepEqual(actions(html), steps, reason);
    has(plain(html), 'Files of the bank that need an answer', 'None of their lines is stored.', 'synthetic <july>.qbo', ...says);
    assert.ok(!/undefined|NaN/.test(html), reason);
    if (steps.length < 3) assert.ok(!html.includes('The company owes it'));
  }
  for (const [from, says] of [['STATEMENT', 'Closing balance of the statement before it'], ['FILE', 'Opening balance']]) has(plain(bank([fileOf('BALANCE', { figures: { ...fileOf('BALANCE').figures, opening_from: from } })])), `${says} 1,000.00`);
  const nobody = filePart(bank([fileOf('ACCOUNT_NONE', { accounts: [] })]));
  has(plain(nobody), 'The company has no account of this kind in this currency. Add it in the settings; then read the file again.');
  assert.deepEqual([actions(nobody), links(nobody).includes(`${BASE}/settings`)], [AGAIN, true]);
});

test('each step of a file sends the version that is shown, and its answer says what happened (15.29, 15.30)', async () => {
  const base = { company_id: CID, source_id: SOURCE, version_no: 1 };
  const none = bank([fileOf('ACCOUNT_NONE')]);
  const taken = await settle(withValues(sent(formOf(none, 'bankfiles/account')), { account: id(70) }), 'account', { ok: true, outcome: 'TAKEN' });
  assert.deepEqual([taken.calls, taken.ok, taken.text], [[['bank_files_do', { ...base, action: 'ACCOUNT', account_id: id(70) }]], true, 'The file is taken over. Its lines wait for the confirmation.']);
  knows('bank_files_do', { ...taken.calls[0][1], reason: '' });
  const unchosen = await settle(none, 'account', wrong(['account', 'Choose an account of the list.']));
  assert.deepEqual([unchosen.calls[0][1], unchosen.ok], [{ ...base, action: 'ACCOUNT' }, false]);
  const seen = filePart(bank([fileOf('ACCOUNT_NONE')], { typed: unchosen.typed }));
  assert.ok(seen.includes('Choose an account of the list.') && seen.includes('aria-invalid="true"'));
  const other = await settle(withValues(sent(formOf(none, 'bankfiles/account')), { account: id(75) }), 'account', wrong(['account', 'The file is in USD, the account in CAD.']));
  assert.match(bank([fileOf('ACCOUNT_NONE')], { typed: other.typed }), new RegExp(`<option value="${id(75)}" translate="no" selected>`), 'the choice stays');
  const card = bank([fileOf('CARD_BALANCE', { version_no: 2 })]);
  for (const [step, action] of [['owed', 'OWED'], ['credit', 'CREDIT']]) assert.deepEqual((await settle(card, step, { ok: true, outcome: 'TAKEN' })).calls[0][1], { ...base, version_no: 2, action });
  const stopped = bank([fileOf('BALANCE')]);
  const still = await settle(stopped, 'again', { ok: true, outcome: 'STOPPED' });
  assert.deepEqual([still.calls[0][1], still.ok, still.text], [{ ...base, action: 'AGAIN' }, false, 'The file is not taken over. The reason stands beside it.']);
  const aside = await settle(withValues(sent(formOf(stopped, 'bankfiles/aside')), { reason: 'Synthetic double' }), 'aside', { ok: true, outcome: 'SET_ASIDE' });
  assert.deepEqual([aside.calls[0][1], aside.text], [{ ...base, action: 'ASIDE', reason: 'Synthetic double' }, 'The file is set aside. None of its lines counts.']);
  const unsaid = await settle(withValues(sent(formOf(stopped, 'bankfiles/aside')), { reason: 'x' }), 'aside', wrong(['reason', WHY]));
  const open = filePart(bank([fileOf('BALANCE')], { typed: unsaid.typed }));
  assert.ok(/<details class="part" open><summary>Set the file aside/.test(open) && open.includes(WHY) && open.includes('name="reason"') && open.includes('value="x"'));
  // what was typed for one file does not appear at another one
  assert.ok(!bank([fileOf('BALANCE', { source_id: id(214) })], { typed: unsaid.typed }).includes(WHY));
  assert.equal((await settle(stopped, 'again', { ok: true, outcome: 'REPEATED' })).text, 'Every line of the file is here already. Nothing was added.');
  assert.equal((await settle(stopped, 'again', { ok: false, code: 'E-STATE-TRANSITION', version_no: 4 })).text, 'Nothing was done: it was changed in the meantime. What you typed is kept; look at it and save again.');
  assert.equal((await settle(stopped, 'again', { ok: false, code: 'E-NOT-FOUND' })).text, 'Nothing was done: this file is not there.');
  assert.equal(await bankFilePost('constructor', new FormData(), CID, never), null);
  assert.deepEqual(await bankFilePost('again', new FormData(), CID, never), { ok: false, text: 'Nothing was done: this file is not there.' });
});

test('the files that were read: how many lines are new, how many were here already; one that was set aside can be read again (15.29)', async () => {
  const html = bank([TAKEN, REPEATED, ASIDE]);
  const items = html.match(/<details class="part" id="files-taken">[^]*?<\/details>/)[0].match(/<li>[^]*?<\/li>/g);
  assert.equal(items.length, 3);
  has(plain(html), '3 files of the bank were read');
  has(plain(items[0]), 'synthetic <july>.qbo', `${CHEQUING} CAD 2026-07-01 to 2026-07-31 20 lines`, '15 new lines. 5 lines were here already.', 'Open the statement');
  assert.ok(links(items[0]).includes(`${BASE}/bookkeeping?statement=${id(100)}`));
  has(plain(items[1]), 'Every line was here already.');
  has(plain(items[2]), 'Set aside Synthetic note <b>', 'Read the file again');
  assert.deepEqual((await settle(items[2], 'again', { ok: true, outcome: 'TAKEN' })).calls[0][1], { company_id: CID, action: 'AGAIN', source_id: id(213), version_no: 3 });
  has(plain(bank([{ ...TAKEN, count: 1, figures: { new: 1, repeated: 1 } }])), 'One file of the bank was read', '1 line', '1 new line. 1 line was here already.');
  assert.ok(!bank([]).includes('files-taken') && !bank([TAKEN]).includes('id="files"') && !bank(undefined).includes('id="files'));
  // the name leads to the original when the page knows it
  const known = bank([TAKEN], {}, { originals: { [TAKEN.source_id]: { file_id: 'synthetic_file_0001', name: 'synthetic.qbo' } } });
  assert.match(known, /<a translate="no" href="[^"]*synthetic_file_0001[^"]*"[^>]*>synthetic\.qbo<\/a>/);
});

// ------------------------------------------------------------------------------------------------------ the rest
test('who may not change: everything can be read, every press is grey, and the server refuses the same (15.33)', () => {
  for (const x of ACCOUNT_STEPS) assert.equal(clientMay(`/app/accounts/${x}`), false, x);
  for (const x of BANK_FILE_STEPS) assert.equal(clientMay(`/app/bankfiles/${x}`), false, x);
  const pages = [fresh(), change('INK'), shown('RENT'), shown('RENT', { state: 'ARCHIVED' }), ...REASONS.map((x) => bank([fileOf(x)])), bank([ASIDE])];
  for (const html of pages) for (const grey of [forClient(html), forRights(html, { reader: true })]) for (const [form] of grey.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag] of form.matchAll(/<(?:input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  const not = { may: false };
  assert.match(list(undefined, not), /<button disabled><svg[^]*?<\/svg>Add an account<\/button>/);
  for (const html of [fresh({}, not), change('INK', {}, not)]) assert.match(html, /<div class="save"><button disabled>/);
  for (const html of [recordOf(shown('RENT', {}, not)), recordOf(shown('RENT', { state: 'ARCHIVED' }, not))]) {
    assert.ok(!here(html).some((x) => x.edit || x.fresh));
    for (const [tag] of html.matchAll(/<button\b[^>]*>/g)) assert.ok(/ disabled/.test(tag), tag);
  }
});

test('what cannot be shown says why, and what the program refuses has its words', () => {
  for (const [got, query, says] of [[{ accounts: { ok: false, code: 'E-COMPANY-FROZEN' } }, {}, 'a reset, archive or deletion request holds the company'], [{ accounts: listAnswer(), record: { ok: false, code: 'E-NOT-FOUND' } }, { id: id(99) }, 'this account is not there'], [{ record: { ok: false, code: 'E-NOT-FOUND' } }, { id: id(99), edit: true }, 'this account is not there'], [{ accounts: { ok: false, code: 'E-OUTPUT-YEAR' } }, {}, 'the settings have no such fiscal year']]) {
    const r = page(got, query);
    assert.equal(r.status, 409);
    has(plain(r.body), `Nothing can be shown: ${says}.`, 'Back to the list');
  }
  assert.equal(accountRefusal({ code: 'E-ACCOUNT-ARCHIVED' }), 'the account is archived; take it back into use first');
  assert.equal(bankFileRefusal({ code: 'E-AUTH-ROLE' }), 'only the owner or the CPA does this');
});

test('the other pages lead here: Home, the tabs, the points of the review, the register of investments, and the entry of a security', () => {
  const base = { st: { accepted: { unresolved: [] } }, n: {}, docs: {}, years: [], intake: {} };
  assert.deepEqual([1, 2].map((files) => matters({ ...base, files }).map((m) => [m.key, m.title])), [[['files', '1 file of the bank needs an answer']], [['files', '2 files of the bank need an answer']]]);
  assert.deepEqual([matters({ ...base, files: 0 }), matters({ ...base, files: 2, client: true })], [[], []]);
  const card = matterHtml(matters({ ...base, files: 2 })[0], base, {}, { company_id: CID, legal_name: 'Synthetic Company' }, 't');
  has(plain(card.body), 'None of their lines is stored. The reason stands beside each file, with the figures that do not fit and what can be done.');
  assert.ok(links(card.body).includes(`${BASE}/bookkeeping#files`));
  // the tabs of the area
  const tabs = (html) => html.match(/<nav class="parts"[^]*?<\/nav>/)[0];
  for (const [html, on] of [[list(), 'Accounts'], [compared(), 'Reconcile'], [bank([]), 'Bank lines'], [entryHtml({ entries: entryList() }, 't', CID, {}).body, 'Transactions']]) {
    assert.deepEqual(links(tabs(html)), ['transactions', 'bookkeeping', 'accounts', 'reconcile', 'change'].map((x) => `${BASE}/${x}`));
    assert.match(tabs(html), new RegExp(` aria-current="page">${on}</a>`));
  }
  // what keeps the year from being reviewed leads to its place, with its figures
  const ctx = { at: BASE };
  const points = [[{ code: 'BOOKS_DIFFERENCE', account_id: id(70), name: CHEQUING, amount_minor: 1000, currency: 'CAD', day: '2026-07-31' }, `reconcile#a-${id(70)}`, 'The balance of an account differs from its statement', '2026-07-31', CHEQUING, '10.00'], [{ code: 'BOOKS_OPENING_OPEN', account_id: id(74), name: BROKER }, `reconcile#a-${id(74)}`, 'The opening balance of an account is not known', BROKER],
    [{ code: 'LINES_NOT_BOOKED', account_id: id(71), name: CARD, count: 2, from: '2026-07-06', to: '2026-07-07' }, `reconcile#a-${id(71)}`, 'Confirmed bank lines are not booked yet', '2026-07-06 to 2026-07-07', CARD, '(2)'], [{ code: 'LINES_CLARIFY', count: 3, from: '2026-07-01', to: '2026-07-09' }, 'transactions?state=clarify', 'Bank lines stand under "To be clarified"', '(3)'], [{ code: 'BILLS_WAIT', count: 1 }, 'bills?view=waits', 'Accepted invoices are not booked yet'],
    [{ code: 'SECURITY_SHORT', name: 'Synthetic Copper', day: '2026-07-06', units: '120', held: '100' }, 'reconcile#securities', 'More units of a security were sold than are held', 'Synthetic Copper', '120 / 100'], [{ code: 'HOLDING_DIFFERS', name: 'Synthetic Steel', day: '2026-07-31', units: '35', held: '40' }, 'reconcile#securities', 'The units of a security differ from its statement', '35 / 40'],
    [{ code: 'SECURITY_LEFT', name: 'Synthetic Tin', day: '2026-07-06', amount_minor: 1, currency: 'USD' }, 'reconcile#securities', 'A security without units still has a cost', '0.01 USD']];
  for (const [x, to, ...says] of points) { const html = pointHtml(ctx, x); assert.deepEqual(links(html), [`${BASE}/${to}`], x.code); has(plain(html), ...says); assert.deepEqual(untranslated(html), [], x.code); }
  // the register of investments: what is counted from the bank lines is not changed by hand
  const item = (over) => ({ item_id: id(300), kind: 'INVESTMENT', name: 'Synthetic Growth Fund', values: { type: 'FUND', bought: '2026-07-01', cost: 110000, currency: 'CAD' }, ...over });
  const register = (entries, query = {}) => registersHtml({ ok: true, entries, problems: [], fields: { INVESTMENT: [] } }, 't', CID, query).body;
  const counted = register([item({ counted: true, item_id: '-1' }), item({ absorbed: true })]);
  const table = counted.slice(counted.indexOf('id="investment"'), counted.indexOf('id="slip"'));
  has(plain(table), 'Counted from the bank lines Securities', 'Counted with the bank lines Change');
  assert.deepEqual(links(table).filter((x) => x.includes('item=') || x.includes('reconcile')), [`${BASE}/reconcile#securities`, `${BASE}/registers?item=${id(300)}#form`]);
  const closed = register([item({ counted: true })], { item: id(300) });
  has(plain(closed), 'This entry is counted from the confirmed lines of the investment accounts. Correct the line of the statement to change it.');
  assert.ok(!closed.includes('<form'));
  // the entry of a purchase or a sale of a security
  const entry = (trade) => entryHtml({ entries: entryList(), record: shownAnswer('MOVE', { trade }) }, 't', CID, { id: '35' }).body;
  has(plain(entry({ action: 'BUY', security: 'Synthetic Growth Fund <b>', units: '100' })), 'Purchase of securities Synthetic Growth Fund <b> 100 units The program books it from the confirmed line of the investment account.');
  const sale = entry({ action: 'SELL', security: 'Synthetic Steel', units: '12.5' });
  has(plain(sale), 'Sale of securities Synthetic Steel 12.5 units');
  assert.ok(links(sale).includes(`${BASE}/reconcile#securities`));
  for (const html of [counted, closed, sale, card.body]) assert.deepEqual(untranslated(html), []);
});

test('every text of the pages, the answers and the messages of the database has its Chinese text, and every drawing exists', () => {
  const reasons = ['Account added.', 'Name changed.', 'Account changed.', 'Account archived.', 'Account in use again.'];
  const versions = reasons.map((reason, i) => ({ version_no: 5 - i, name: INK, code: '8810', group: ['ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'][i], state: i ? 'ACTIVE' : 'ARCHIVED', reason, at: '2026-07-10T15:00:00Z', ...(i ? { by: 'Synthetic Owner' } : {}) }));
  const outside = { own_books: false, year: { fiscal_year: 2026, from: '2026-01-01', to: '2026-12-31', own: false }, outside: [{ name: 'Synthetic ledger account', balance_minor: 1 }] };
  const many = { open_count: 240, old_count: 2, waits_count: 240, confirmed_count: 9, stopped: 2, opening: { day: '2026-01-01', statement_minor: 1, books_minor: 2, difference_minor: 1 } };
  const pages = [list(), list(undefined, { counts: { ACTIVE: 9, ARCHIVED: 2, NO_CODE: 3 } }), list([rowOf('INK', { state: 'ARCHIVED' })], {}, { state: 'archived', q: 'x' }), list([], {}, { group: 'asset' }), list([], { groups: [], counts: {} }), list(undefined, outside), list(undefined, { may: false }),
    ...ALL.map((k) => shown(k)), ...['STANDARD', 'LEDGER', 'PERSON'].map((origin) => shown('RENT', { origin, versions })), shown('RENT', { state: 'ARCHIVED' }), shown('INK', { kept: { reason: 'BALANCE' } }),
    fresh(), fresh({}, outside), fresh({ parent: ACCOUNT.OFFICE, group: 'EXPENSE', code: '8810' }), fresh({ group: 'ASSET', code: '1999' }), shown('RENT', { code: undefined, left_out: true }), page({ record: formAnswer({ name: RENT, group: 'EXPENSE', left_out: 'YES' }, { account: accountOf('RENT', { code: undefined, left_out: true }) }) }, { id: ACCOUNT.RENT, edit: true }).body, change('OFFICE', {}, { asks: true }), change('INK', {}, { asks: true }, { typed: { keep: { name: [''], code: ['1'] }, pressed: true, answer: changeAnswer('INK', {}, { asks: true, faults: [{ field: 'name', says: 'Enter the name of the account.' }, { field: 'code', says: 'A CRA code has four digits.' }, { field: 'reason', says: WHY }] }) } }),
    compared(undefined, { securities: SECURITIES, clarify: 1 }), compared([comparedOf('CHEQUING', { ...TOO_MUCH, ...many, waits: comparedOf('CARD').waits }), comparedOf('CARD', { ...TOO_MUCH, waits_count: 2, confirmed_count: 1, odd: TOO_MUCH.odd.slice(0, 1) })], { clarify: 3 }), compared([comparedOf('CHEQUING', { ...TOO_MUCH, old_count: 1, stopped: 1 })]), compared([comparedOf('LOAN')]), compared([]), compared([comparedOf('CHEQUING')]), compared([], outside), compareHtml({ ok: false, code: 'E-OUTPUT-YEAR' }, CID).body];
  const fileParts = [...REASONS.map((x) => fileOf(x)), fileOf('ACCOUNT_NONE', { accounts: [] }), ...['STATEMENT', 'FILE'].map((from) => fileOf('BALANCE', { figures: { ...fileOf('BALANCE').figures, opening_from: from } }))].map((f) => bank([f]));
  for (const html of [...pages, ...fileParts, bank([TAKEN, REPEATED, ASIDE]), bank([{ ...TAKEN, count: 1, figures: { new: 1, repeated: 1 } }])]) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(html), 'a button without its drawing');
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  const chinese = (t) => { const z = say(t) ?? textIn(t, 'zh'); assert.ok(/[\u4e00-\u9fff]/.test(z) && !/[a-z]{4}/.test(z.replace(/GST|HST|"[^"]*"/g, '')), `${t}: ${z}`); };
  for (const t of new Set([...accountsLabels(), ...compareLabels(), ...bankFileLabels()])) chinese(t);
  // the sentences of the database (banking/sql/books_run.sql, bankfile_run.sql), each beside its field, and the answers
  for (const t of ['Enter the name of the account.', 'There is an account with this name already.', 'Choose an account of the same group.', 'Choose the group of the account.', 'The program uses this account. Its group stays.', 'The account has entries. Its group stays.', 'There are accounts below this one. Its group stays.', 'A CRA code has four digits.', 'The code 2599 is a total of the CRA. Choose the code of one account.', 'The list of the CRA has no account with the code 0001.',
    OTHER, '2707 is a liability code. The group is Assets.', '3500 is an equity code. The group is Income.', '8000 is an income code. The group is Liabilities.', '8810 is a cost code. The group is Equity.', 'An account with a CRA code is not left out. Clear the code or this mark.', WHY, 'Choose an account of the list.', 'The file is in USD, the account in CAD.', 'The file is of a credit card. Choose a credit card.', 'The file is of a bank account. Choose a bank account.',
    'Nothing was saved: there is an account with this name already.', 'Nothing was done: its balance is not 0.00.', 'Nothing was changed.', 'The change is saved. One account below took over the CRA code.', 'The change is saved. 2 accounts below took over the CRA code.', 'The account is added.', 'The entries are right. Nothing is saved yet.', 'Nothing was done: this file is not there.', 'The file is not taken over. The reason stands beside it.',
    '1 file of the bank needs an answer', '1 file of the bank needs an answer.', '2 files of the bank need an answer', '2 files of the bank need an answer.']) chinese(t);
  assert.deepEqual(['edit', 'yes', 'no', 'reset', 'save', 'refresh', 'back', 'link', 'search', 'confirm', 'registers', 'settings', 'cpa'].filter((n) => !icon(n)), []);
  assert.ok(list().includes(SALES));
});
