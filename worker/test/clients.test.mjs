// TFAI-DEC-R1C-001: every page of the web application for the two kinds of users, the Owner (who is the CPA) and a client. The
// Worker runs unchanged in Node against an isolated synthetic instance set up by tests/test_r1c_web.py; each user has a web session,
// every page and form goes through tfai_web_call, and K3 decides. Synthetic names, addresses and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { clientsHtml } from '../src/client_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_R1C_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 4 });
after(() => pool.end());
const B = FX.binding ?? {};
const worker = createWorker({ query: () => async (text, params) => (await pool.query(text, params)).rows, fetch: async (u) => { throw new Error(`unexpected outbound request ${String(u)}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret',
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const PAGES = ['settings', 'inbox', 'processed', 'confirm', 'exceptions', 'decisions', 'invoices', 'ledger', 'costs', 'gst', 'calendar', 'registers', 'payroll', 'workpapers', 'cpa', 'banking', 'cra', 'slips', 'reports', 'dividends', 'messages', 'people', 'leave'];
const CLIENT_FORMS = new Set(['/app/language', '/app/look', '/app/signout', '/app/ask', '/app/todo/answer', '/app/inbox/recheck', '/app/costs/area', '/app/messages/add', '/app/leave/begin', '/app/leave/confirm', '/app/people/change', '/app/people/stay']);

const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');
const forms = (t) => [...t.matchAll(/<form\b([^>]*)>(.*?)<\/form>/gs)].map((m) => ({ action: m[1].match(/action="([^"?#]*)/)?.[1], post: /method="post"/.test(m[1]), body: m[2], tag: m[1] }));
function user(token) {
  const cookie = `__Host-tfai_s=${token}`;
  const csrf = createHash('sha256').update(`csrf:${token}`, 'utf8').digest('hex');
  const answer = async (res, status) => {
    const t = await res.text();
    assert.equal(res.status, status, t.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? t.slice(0, 600));
    assert.ok(!t.includes('undefined') && !t.includes('[object') && !t.includes('NaN') && !t.includes('>null<') && !t.includes('"null"'), 'a value that is not there is shown');
    return t;
  };
  const get = async (path, status = 200, lang = 'en') => answer(await worker.fetch(new Request(`${ORIGIN}${path}`, { headers: { cookie: `${cookie}; __Host-tfai_l=${lang}`, 'accept-language': lang } }), env, ctx), status);
  const post = async (path, body, status = 200) => answer(await worker.fetch(new Request(`${ORIGIN}${path}`, { method: 'POST', body: new URLSearchParams({ csrf, company_id: FX.a, ...body }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
  // one form of a page as the browser sends it: the one of `action` that holds `has`, with the values of `put` typed in
  const send = async (text, action, put = {}, has = '', status = 200) => {
    const f = forms(text).find((x) => x.action === action && x.body.includes(has));
    assert.ok(f, `no form ${action} ${has}`);
    const list = [];
    for (const m of f.body.matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>|<textarea name="([^"]*)"/gs)) {
      if (m[4]) list.push([m[4], '']);
      else if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
      else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
    }
    return post(action, { ...Object.fromEntries(list), ...put }, status);
  };
  return { get, post, send, page: (name, status, lang) => get(`/app/c/${FX.a}/${name}`, status, lang) };
}
const cpa = user(FX.owner);
const client = user(FX.client);
const keep = (name, text) => { if (FX.out) writeFileSync(`${FX.out}/${name}.html`, text); };

test('every page opens for both users and in both languages; the menu is the same, and what is for the CPA is grey for the client', async () => {
  for (const [who, u] of [['cpa', cpa], ['client', client]]) {
    const home = await u.get(`/app/?company=${FX.a}`);
    keep(`${who}-home`, home);
    keep(`zh-${who}-home`, await u.get(`/app/?company=${FX.a}`, 200, 'zh'));
    const menu = (t) => [...t.slice(t.indexOf('<nav aria-label="Menu">'), t.indexOf('</header>')).matchAll(/<\/svg>([^<]*)(?:<span class="n">[^<]*<\/span>)?<\/(?:a|span)>/g)].map((m) => m[1]);
    assert.deepEqual(menu(home), ['Home', 'Decisions', 'Confirmation', 'Inbox', 'Import the year', 'Processed', 'Banking', 'Sales and payments', 'Purchases', 'Bookkeeping', 'Payroll', 'Office and vehicle', 'CRA', 'GST/HST', 'Tax slips received', 'CPA area', 'Company reports', 'Ledger and comparison', 'Dividends', 'Settings', 'Registers', 'Calendar', 'People', 'Messages', 'AI tasks', 'Reset, archive or delete', 'Companies and clients', 'Overview', 'AI use', 'Status', 'App and notifications']);
    assert.ok(home.includes('Tambition Technologies') && home.includes('Markham, Ontario, Canada') && home.includes('support@tambition.com'));
    for (const p of [...PAGES.map((x) => `/app/c/${FX.a}/${x}`), `/app/status?company=${FX.a}`, '/app/device']) {
      const t = await u.get(p);
      keep(`${who}-${p.split('/').at(-1).split('?')[0]}`, t);
      keep(`zh-${who}-${p.split('/').at(-1).split('?')[0]}`, await u.get(p, 200, 'zh'));
      assert.ok(!/\bE-[A-Z]{3}/.test(t.replace(/<[^>]*>/g, ' ')), `${p} shows a code`);
    }
  }
});

test('on every page the controls that are not the client\'s are disabled, and the client has the own three', async () => {
  const open = new Set();
  for (const p of [`/app/?company=${FX.a}`, ...PAGES.map((x) => `/app/c/${FX.a}/${x}`)]) {
    for (const f of forms(await client.get(p)).filter((x) => x.post)) {
      if (CLIENT_FORMS.has(f.action)) { open.add(f.action); continue; }
      for (const m of f.body.matchAll(/<(button|select|textarea|input)\b[^>]*>/g)) assert.ok(/\bdisabled\b/.test(m[0]) || /type="hidden"/.test(m[0]), `${p} ${f.action} ${m[0]}`);
    }
  }
  assert.ok(open.has('/app/costs/area'), [...open].join());
  const t = await client.page('inbox');
  assert.ok(t.includes('Grey buttons and fields are for the CPA.') && /<a class="nav off" href="\/app\/c\/[^"]*\/import"/.test(t));
  assert.ok(!(await cpa.page('inbox')).includes('Grey buttons and fields'));
});

test('what is for the CPA is refused to the client by the server as well', async () => {
  // the page says what it is for (R-219); it holds no record, no figure and no form of its own
  for (const p of [`/app/c/${FX.a}/tasks`, `/app/c/${FX.a}/reset`, `/app/c/${FX.a}/import`, '/app/clients', '/app/overview', '/app/ai-use']) {
    const t = await client.get(p, 403);
    assert.ok(t.includes('This page is for the CPA.') && t.includes('class="panel outline" aria-disabled="true"'), p);
    const own = t.slice(t.indexOf('class="panel outline"'));
    assert.ok(!own.slice(0, own.indexOf('</section>')).includes('<form'), p);
    keep(`client-outline-${p.split('/').at(-1)}`, t);
    keep(`zh-client-outline-${p.split('/').at(-1)}`, await client.get(p, 403, 'zh'));
  }
  for (const p of [`/app/c/${FX.a}/tasks`, `/app/c/${FX.a}/reset`, `/app/c/${FX.a}/import`, '/app/clients', '/app/overview', '/app/ai-use']) await cpa.get(p);
  for (const [path, body] of [['/app/papers/generate', { part: 'TAX', fiscal_year: '2026', period_end: '2026-12-31' }], ['/app/check/invoices', { fiscal_year: '2026', period_end: '2026-12-31' }], ['/app/todo/add', { title: 'Synthetic' }], ['/app/clients/save', { code: 'F013' }], ['/app/calendar/update', {}]]) {
    const res = await client.post(path, body, 409).catch((e) => e);
    if (res instanceof Error) await client.post(path, body, 403);
    else assert.match(said(res), /only the CPA|for the CPA/i, path);
  }
});

test('the CPA looks at the Inbox by year and folder, accepts one file and rejects another one with a note', async () => {
  let t = await cpa.page('inbox?year=all');
  for (const x of ['25-Tax-Form', '29-CRA-Report']) assert.ok(new RegExp(`<b(?: class="nb")? translate="no">[^<]*${x}</b><span[^>]*>0 files`).test(t), `the empty folder ${x}`);
  assert.ok(t.includes('5 files wait for your review.'));
  for (const x of ['30-Expense-Invoice', '10-Bank-Statement', '60-CRA', 'Synthetic lease.pdf', 'https://drive.google.com/open?id=']) assert.ok(t.includes(x), x);
  const older = (await cpa.page('inbox?year=2025')).split('Runs and folders')[0];
  assert.ok(older.includes('Synthetic notice.pdf') && !older.includes('Synthetic lease.pdf'));
  const row = (text, name) => text.match(new RegExp(`<tr><td><a [^>]*>${name}</a>.*?</tr>`, 's'))[0];
  // what came by e-mail: where a file is from, and what of an e-mail is missing
  assert.ok(row(t, 'Synthetic receipt.pdf').includes('From an e-mail of ') && !row(t, 'Synthetic lease.pdf').includes('From an e-mail'));
  assert.ok(t.includes(`@Corp/Invoice/${FX.code}`) && t.includes('1 attachment was not saved.') && t.includes('The e-mail could not be read. Save its invoice in the Inbox by hand.') && !t.includes('<td>Synthetic Supplies <'));
  // "every file waiting here" names the files of the page as they were shown; one that came or changed later stays
  const seen = forms(t).find((f) => f.action === '/app/inbox/decide' && f.body.includes('name="all"')).body.match(/name="seen" value="([^"]*)"/)[1].split(',');
  assert.ok(seen.length === 5 && seen.every((x) => /^\S+ \S+$/.test(x)), seen.join());
  assert.match(said(await cpa.send(t, '/app/inbox/decide', { seen: 'notthere 1' }, 'name="all"', 409)), /^Not done: /);
  t = await cpa.send(row(t, 'Synthetic lease.pdf'), '/app/inbox/decide', { decision: 'ACCEPT' }, 'value="ACCEPT"');
  assert.equal(said(t), 'The file is accepted.');
  assert.ok(t.includes('Change the decision'));
  const bank = row(t, 'Synthetic bank June.pdf');
  assert.match(said(await cpa.send(bank, '/app/inbox/decide', { decision: 'REJECT', reason: '' }, 'value="REJECT"', 409)), /^Not done: /);
  t = await cpa.send(bank, '/app/inbox/decide', { decision: 'REJECT', reason: 'Page 2 is missing' }, 'value="REJECT"');
  assert.match(said(t), /rejected/i);
  assert.ok(t.includes('Page 2 is missing') && t.includes('Process the accepted files'));
  keep('cpa-inbox', t);
});

test('the client sees the reason and the to-do, and asks for a new review', async () => {
  const home = await client.get(`/app/?company=${FX.a}`);
  assert.ok(home.includes('Synthetic bank June.pdf'));
  let t = await client.page('exceptions');
  assert.ok(t.includes('Page 2 is missing'));
  keep('client-exceptions', t);
  keep('zh-client-exceptions', await client.page('exceptions', 200, 'zh'));
  keep('zh-cpa-inbox', await cpa.page('inbox?year=2026', 200, 'zh'));
  t = await client.page('inbox?year=2026');
  assert.ok(t.includes('Page 2 is missing'));
  t = await client.send(t, '/app/inbox/recheck', { note: 'The whole statement is there now' });
  assert.match(said(t), /review/i);
  assert.ok((await cpa.page('inbox?year=2026')).includes('The whole statement is there now'));
  keep('client-inbox', t);
});

test('a to-do goes from the CPA to the client and back, and only the CPA closes it', async () => {
  let t = await cpa.send(await cpa.page('exceptions'), '/app/todo/add', { title: 'Send the lease of the office', detail: 'All pages' });
  assert.equal(said(t), 'The client has the to-do.');
  t = await client.page('exceptions');
  assert.match(said(await client.send(t, '/app/todo/answer', { answer: 'DECLINED' }, 'value="DECLINED"', 409)), /^Not done: /);
  const card = t.match(/<section class="card todo"><h3>[^]*?<\/section>/g).find((x) => x.includes('Send the lease of the office'));
  t = await client.send(card, '/app/todo/answer', { answer: 'DONE', note: 'It is in the Inbox' });
  assert.equal(said(t), 'Your answer is recorded. The CPA reviews it.');
  t = await cpa.page('decisions');
  assert.ok(t.includes('Answers of the client') && t.includes('It is in the Inbox'));
  keep('cpa-decisions', t);
  const mine = t.match(/<section class="card todo"><h3>[^]*?<\/section>/g).find((x) => x.includes('Send the lease of the office'));
  t = await cpa.send(mine, '/app/todo/close', {}, 'value="CLOSE"');
  assert.equal(said(t), 'The to-do is closed.');
  // a to-do is postponed to a day; it stays open and says until when
  await cpa.send(await cpa.page('exceptions'), '/app/todo/add', { title: 'Send the form of the year', detail: '' });
  const two = (await client.page('exceptions')).match(/<section class="card todo"><h3>[^]*?<\/section>/g).find((x) => x.includes('Send the form of the year'));
  assert.match(said(await client.send(two, '/app/todo/answer', { later_on: '2020-01-01' }, 'value="LATER"', 409)), /^Not done: choose a day after today/);
  const day = new Date(Date.parse(FX.today) + 7 * 86400000).toISOString().slice(0, 10);
  t = await client.send(two, '/app/todo/answer', { later_on: day, note: 'It comes next week' }, 'value="LATER"');
  assert.equal(said(t), 'The to-do is postponed. You are reminded on that day.');
  assert.ok(t.includes(`until ${day}`) && t.includes('It comes next week'));
  keep('client-exceptions', t);
  keep('zh-client-exceptions', await client.page('exceptions', 200, 'zh'));
});

test('the client enters the two areas of the home, and the share is worked out for the year of the page', async () => {
  let t = await client.send(await client.page('costs?year=2026'), '/app/costs/area', { business_area: '150', total_area: '1,200' });
  assert.equal(said(t), 'The areas are saved. The business share is 12.5%. The CPA confirms them before they are used.');
  assert.ok(t.includes('Waits for the CPA') && !t.includes('<dd>12.5%</dd>') && !t.includes('/app/costs/decide'));
  keep('client-costs', t);
  keep('zh-client-costs', await client.page('costs?year=2026', 200, 'zh'));
  assert.ok((await cpa.get(`/app/?company=${FX.a}&on=areas`)).includes('The office areas of the client wait for you'));
  t = await cpa.page('costs?year=2026');
  keep('cpa-costs', t);
  keep('zh-cpa-costs', await cpa.page('costs?year=2026', 200, 'zh'));
  assert.match(said(await cpa.send(t, '/app/costs/decide', { decision: 'REJECT' }, '', 409)), /^Not done: /);
  t = await cpa.send(t, '/app/costs/decide', { decision: 'CORRECT', total_area: '1,000', note: 'As on the lease' });
  assert.equal(said(t), 'The areas are confirmed. The business share is 15%.');
  assert.ok(t.includes('<dt>Valid from</dt><dd>2026-01-01</dd>') && t.includes('<dd>15%</dd>') && t.includes('As on the lease') && t.includes('Entered by the client'));
});

test('the reports and the tax forms are two buttons; the checks of a year are kept with their day', async () => {
  let t = await cpa.page('workpapers?year=2026');
  const parts = forms(t).filter((f) => f.action === '/app/papers/generate').map((f) => f.body.match(/name="part" value="([A-Z]+)"/)[1]);
  assert.deepEqual(parts, ['REPORTS', 'TAX']);
  t = await cpa.send(t, '/app/papers/generate', {}, 'value="REPORTS"');
  assert.ok(!said(t).startsWith('Not done'), said(t));
  keep('cpa-workpapers', t);
  for (const [name, page] of [['invoices', 'invoices?year=2026'], ['payroll', 'payroll?year=2026'], ['cra', 'workpapers?year=2026']]) {
    t = await cpa.send(await cpa.page(page), `/app/check/${name}`);
    assert.match(said(t), /^Check completed\. Records compared: \d+\. Differences: \d+\.$/, name);
    assert.ok(t.includes('id="check"') && /Checked 20[0-9]{2}-/.test(t), name);
    keep(`cpa-${name}`, t);
    keep(`zh-cpa-${name}`, await cpa.page(page, 200, 'zh'));
    assert.ok((await client.page(page)).includes('Checked 20'), `the client sees the result of ${name}`);
  }
  // the ledger has the reconciliation instead: what is open is named, and until then there is only the interim view
  t = await cpa.page('ledger?year=2026');
  assert.ok(t.includes('id="reconcile"') && t.includes('/ledger?interim=1#reconcile'), 'nothing is open in this company');
  t = await cpa.page('ledger?year=2026&interim=1');
  assert.match(t, /Not complete, [1-9][0-9]* open/);
  keep('cpa-ledger', t);
  keep('zh-cpa-ledger', await cpa.page('ledger?year=2026&interim=1', 200, 'zh'));
  assert.ok((await client.page('ledger?year=2026')).includes('id="reconcile"'));
});

test('the card of a client says while nothing is placed in the Inbox that a former client shares', () => {
  const c = { company_id: FX.a, legal_name: 'CO-A Synthetic', code: 'A1', gmail: 'pat@example.com', state: 'ACTIVE', linked: true, used: 0, limit: null, share: { state: 'SHARED' } };
  const html = (x) => JSON.stringify(clientsHtml({ ok: true, clients: [{ ...c, ...x }] }, 'c'));
  assert.ok(!html({}).includes('notice warn') && html({ inbox_held: true }).includes('also when the folder is the same') && html({ inbox_held: true, state: 'DISABLED' }).includes('While the sign-in is disabled'));
});

test('the client table shows the use of the month and its limit; a wrong entry says what is wrong', async () => {
  let t = await cpa.get(`/app/clients?company=${FX.a}`);
  assert.ok(t.includes(FX.code) && t.includes(FX.mail) && /<td class="num">0\.[27]5 \/ 30<\/td>/.test(t), t.match(/<table class="wide">.*?<\/table>/s)?.[0]);
  keep('cpa-clients', t);
  keep('zh-cpa-clients', await cpa.get('/app/clients', 200, 'zh'));
  assert.match(said(await cpa.send(t, '/app/clients/save', { gmail: 'somebody@example.com' }, FX.mail, 409)), /Gmail|Google/);
  t = await cpa.send(t, '/app/clients/save', { month_limit: '12' }, FX.mail);
  assert.equal(said(t), 'The client is saved.');
  assert.ok(/<td class="num">0\.[27]5 \/ 12<\/td>/.test(t));
});

test('invoices and timesheets are accepted, sent back or rejected on their own pages; only accepted ones are processed', async () => {
  const row = (text, name) => text.match(new RegExp(`<tr><td><a [^>]*>${name}</a>.*?</tr>`, 's'))[0];
  let t = await cpa.page('payroll?year=2026');
  assert.ok(t.includes('Timesheets in the Inbox') && !t.includes('Synthetic receipt.pdf'));
  t = await cpa.send(row(t, 'Synthetic hours June.pdf'), '/app/inbox/decide', { decision: 'ACCEPT' }, 'value="ACCEPT"');
  assert.equal(said(t), 'The file is accepted.');
  assert.ok(t.includes('Timesheets in the Inbox') && t.includes('The Inbox is being processed.'), t.slice(t.indexOf('id="files"'), t.indexOf('id="files"') + 1500));
  keep('cpa-payroll', t);
  t = await cpa.page('invoices?year=2026');
  assert.ok(t.includes('New invoices in the Inbox') && !t.includes('Synthetic hours June.pdf'));
  t = await cpa.send(row(t, 'Synthetic receipt.pdf'), '/app/inbox/decide', { decision: 'CORRECT', reason: 'The date is not readable' }, 'value="CORRECT"');
  assert.equal(said(t), 'The correction is requested. The client has a to-do with your note.');
  assert.ok(t.includes('New invoices in the Inbox') && t.includes('Correction requested'));
  keep('cpa-invoices', t);
  keep('zh-cpa-invoices', await cpa.page('invoices?year=2026', 200, 'zh'));
  keep('zh-cpa-payroll', await cpa.page('payroll?year=2026', 200, 'zh'));
  t = await cpa.page('confirm');
  assert.ok(!t.includes('Accepted and processed'), 'Confirmation lists only what needs an answer');
});

test('a year is locked only after the filed return and the reviewed notice', async () => {
  const t = await cpa.page('workpapers?year=2026');
  assert.ok(t.includes('Lock of the year') && t.includes('Not yet'));
  assert.match(said(await cpa.post('/app/papers/lock', { act: 'LOCK', fiscal_year: '2026', period_end: '2026-12-31' }, 409)), /^Not done: the return of this year is not recorded as filed yet/);
  assert.match(said(await client.post('/app/papers/lock', { act: 'LOCK', fiscal_year: '2026', period_end: '2026-12-31' }, 403).catch(() => client.post('/app/papers/lock', { act: 'LOCK', fiscal_year: '2026', period_end: '2026-12-31' }, 409))), /CPA/);
});

test('the CPA chooses the AI assistant on the Home page; a client has none', async () => {
  const home = await cpa.get(`/app/?company=${FX.a}`);
  assert.ok(home.includes('Your AI assistant') && home.includes('action="/app/ai"'));
  const csrf = createHash('sha256').update(`csrf:${FX.owner}`, 'utf8').digest('hex');
  const res = await worker.fetch(new Request(`${ORIGIN}/app/ai`, { method: 'POST', body: new URLSearchParams({ csrf, ai: 'claude' }).toString(),
    headers: { cookie: `__Host-tfai_s=${FX.owner}`, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx);
  assert.equal(res.status, 303);
  assert.match(res.headers.get('set-cookie'), /^__Host-tfai_a=claude; .*HttpOnly/);
  const mine = await (await worker.fetch(new Request(`${ORIGIN}/app/?company=${FX.a}`, { headers: { cookie: `__Host-tfai_s=${FX.owner}; __Host-tfai_a=claude` } }), env, ctx)).text();
  assert.ok(/aria-pressed="true"[^>]*>.*?Claude/.test(mine));
  const theirs = await (await worker.fetch(new Request(`${ORIGIN}/app/?company=${FX.a}`, { headers: { cookie: `__Host-tfai_s=${FX.client}; __Host-tfai_a=claude` } }), env, ctx)).text();
  assert.ok(!theirs.includes('Your AI assistant') && !theirs.includes('claude.ai') && !theirs.includes('chatgpt.com'));
});

test('the CPA chooses the company at the top left or adds one; a client sees the own company only', async () => {
  const t = await cpa.page('inbox');
  assert.ok(t.includes('Synthetic Second Company') && t.includes('Add a company') && t.includes(`${FX.code} `));
  const mine = await client.page('inbox');
  assert.ok(!mine.includes('Synthetic Second Company') && !mine.includes('Add a company'));
});

test('the activity log of the company names each decision', async () => {
  const t = await cpa.get(`/app/status?company=${FX.a}`);
  assert.ok(t.includes('Activity log') && t.includes('Synthetic lease.pdf') && t.includes('Page 2 is missing'));
  keep('cpa-status', t);
});
