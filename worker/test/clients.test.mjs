// TFAI-DEC-R1C-001: every page of the web application for the two kinds of users, the Owner (who is the CPA) and a client. The
// Worker runs unchanged in Node against an isolated synthetic instance set up by tests/test_r1c_web.py; each user has a web session,
// every page and form goes through tfai_web_call, and K3 decides. Synthetic names, addresses and amounts only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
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
const PAGES = ['settings', 'inbox', 'processed', 'confirm', 'exceptions', 'decisions', 'invoices', 'ledger', 'costs', 'gst', 'calendar', 'registers', 'payroll', 'workpapers', 'cpa'];
const CLIENT_FORMS = new Set(['/app/language', '/app/look', '/app/signout', '/app/ask', '/app/todo/answer', '/app/inbox/recheck', '/app/costs/area']);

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
    for (const m of f.body.matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
      if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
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
    assert.deepEqual(menu(home), ['Home', 'Settings', 'Inbox', 'Processed', 'Confirmation', 'Worklist', 'Decisions', 'Invoices', 'Ledger Reports', 'Office and vehicle', 'GST/HST', 'Calendar', 'Registers', 'CPA', 'Payroll', 'Working papers', 'AI tasks', 'Reset, archive or delete', 'Clients', 'Status', 'App and notifications']);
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
  assert.ok(t.includes('Grey buttons and fields are for the CPA.') && t.includes('<span class="nav off" aria-disabled="true">'));
  assert.ok(!(await cpa.page('inbox')).includes('Grey buttons and fields'));
});

test('what is for the CPA is refused to the client by the server as well', async () => {
  for (const p of [`/app/c/${FX.a}/tasks`, `/app/c/${FX.a}/reset`, '/app/clients']) assert.ok((await client.get(p, 403)).includes('This page is for the CPA.'), p);
  for (const p of [`/app/c/${FX.a}/tasks`, `/app/c/${FX.a}/reset`, '/app/clients']) await cpa.get(p);
  for (const [path, body] of [['/app/papers/generate', { part: 'TAX', fiscal_year: '2026' }], ['/app/check/invoices', { fiscal_year: '2026' }], ['/app/todo/add', { title: 'Synthetic' }], ['/app/clients/save', { code: 'F013' }], ['/app/calendar/update', {}]]) {
    const res = await client.post(path, body, 409).catch((e) => e);
    if (res instanceof Error) await client.post(path, body, 403);
    else assert.match(said(res), /only the CPA|for the CPA/i, path);
  }
});

test('the CPA looks at the Inbox by year and folder, accepts one file and rejects another one with a reason', async () => {
  let t = await cpa.page('inbox');
  for (const x of ['30-Expense-Invoice', '10-Bank-Statement', '60-CRA', 'Synthetic lease.pdf', 'https://drive.google.com/open?id=']) assert.ok(t.includes(x), x);
  const older = (await cpa.page('inbox?year=2025')).split('Runs and folders')[0];
  assert.ok(older.includes('Synthetic notice.pdf') && !older.includes('Synthetic lease.pdf'));
  const row = (text, name) => text.match(new RegExp(`<tr><td><a [^>]*>${name}</a>.*?</tr>`, 's'))[0];
  t = await cpa.send(row(t, 'Synthetic lease.pdf'), '/app/inbox/decide', {}, 'value="ACCEPT"');
  assert.match(said(t), /accepted/i);
  const bank = row(t, 'Synthetic bank June.pdf');
  assert.match(said(await cpa.send(bank, '/app/inbox/decide', { reason: '' }, 'value="REJECT"', 409)), /^Not done: /);
  t = await cpa.send(bank, '/app/inbox/decide', { reason: 'Page 2 is missing' }, 'value="REJECT"');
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
  keep('zh-cpa-inbox', await cpa.page('inbox', 200, 'zh'));
  t = await client.page('inbox');
  assert.ok(t.includes('Page 2 is missing'));
  t = await client.send(t, '/app/inbox/recheck', { note: 'The whole statement is there now' });
  assert.match(said(t), /review/i);
  assert.ok((await cpa.page('inbox')).includes('The whole statement is there now'));
  keep('client-inbox', t);
});

test('a to-do goes from the CPA to the client and back, and only the CPA closes it', async () => {
  let t = await cpa.send(await cpa.page('exceptions'), '/app/todo/add', { title: 'Send the lease of the office', detail: 'All pages' });
  assert.equal(said(t), 'The client has the to-do.');
  t = await client.page('exceptions');
  assert.match(said(await client.send(t, '/app/todo/answer', { answer: 'NOT_DONE' }, 'Not done', 409)), /^Not done: /);
  const card = t.match(/<section class="card todo"><h3>[^]*?<\/section>/g).find((x) => x.includes('Send the lease of the office'));
  t = await client.send(card, '/app/todo/answer', { answer: 'DONE', note: 'It is in the Inbox' });
  assert.equal(said(t), 'Your answer is recorded. The CPA reviews it.');
  t = await cpa.page('decisions');
  assert.ok(t.includes('Answers of the client') && t.includes('It is in the Inbox'));
  keep('cpa-decisions', t);
  const mine = t.match(/<section class="card todo"><h3>[^]*?<\/section>/g).find((x) => x.includes('Send the lease of the office'));
  t = await cpa.send(mine, '/app/todo/close', {}, 'value="CLOSE"');
  assert.equal(said(t), 'The to-do is closed.');
});

test('the client enters the two areas of the home, and the share is worked out for the year of the page', async () => {
  const t = await client.send(await client.page('costs?year=2026'), '/app/costs/area', { business_area: '150', total_area: '1,200' });
  assert.equal(said(t), 'The areas are saved. The business share is 12.5%.');
  assert.ok(t.includes('<dt>Valid from</dt><dd>2026-01-01</dd>') && t.includes('<dd>12.5%</dd>'));
  keep('client-costs', t);
});

test('the reports and the tax forms are two buttons; the checks of a year are kept with their day', async () => {
  let t = await cpa.page('workpapers?end=2026-12-31');
  const parts = forms(t).filter((f) => f.action === '/app/papers/generate').map((f) => f.body.match(/name="part" value="([A-Z]+)"/)[1]);
  assert.deepEqual(parts, ['REPORTS', 'TAX']);
  t = await cpa.send(t, '/app/papers/generate', {}, 'value="REPORTS"');
  assert.ok(!said(t).startsWith('Not done'), said(t));
  keep('cpa-workpapers', t);
  for (const [name, page] of [['invoices', 'invoices?year=2026'], ['ledger', 'ledger?year=2026'], ['payroll', 'payroll?year=2026'], ['cra', 'workpapers?end=2026-12-31']]) {
    t = await cpa.send(await cpa.page(page), `/app/check/${name}`);
    assert.match(said(t), /^Check completed\. Records compared: \d+\. Differences: \d+\.$/, name);
    assert.ok(t.includes('id="check"') && /Checked 20[0-9]{2}-/.test(t), name);
    keep(`cpa-${name}`, t);
    keep(`zh-cpa-${name}`, await cpa.page(page, 200, 'zh'));
    assert.ok((await client.page(page)).includes('Checked 20'), `the client sees the result of ${name}`);
  }
});

test('the client table shows the use of the month and its limit; a wrong entry says what is wrong', async () => {
  let t = await cpa.get(`/app/clients?company=${FX.a}`);
  assert.ok(t.includes('A123') && t.includes(FX.mail) && t.includes('<td class="num">1 / 30</td>'), t.match(/<table class="wide">.*?<\/table>/s)?.[0]);
  keep('cpa-clients', t);
  keep('zh-cpa-clients', await cpa.get('/app/clients', 200, 'zh'));
  assert.match(said(await cpa.send(t, '/app/clients/save', { gmail: 'somebody@example.com' }, FX.mail, 409)), /Gmail|Google/);
  t = await cpa.send(t, '/app/clients/save', { month_limit: '12' }, FX.mail);
  assert.equal(said(t), 'The client is saved.');
  assert.ok(t.includes('<td class="num">1 / 12</td>'));
});

test('the activity log of the company names each decision', async () => {
  const t = await cpa.get(`/app/status?company=${FX.a}`);
  assert.ok(t.includes('Activity log') && t.includes('Synthetic lease.pdf') && t.includes('Page 2 is missing'));
  keep('cpa-status', t);
});
