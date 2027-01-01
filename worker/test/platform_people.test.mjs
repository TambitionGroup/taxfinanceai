// Step 6 (OD-170, OD-172, OD-173, OD-181, OD-182): what people do on the platform, through the Worker as they use it: questions and answers, reports that the
// CPA releases, papers that are asked for, reading by the administrator with a permission, leaving with all files, another CPA, registration, the
// former address, and what a user of a CPA sees of the rest. The Worker runs unchanged in Node against an isolated synthetic instance set up by
// tests/test_platform_people.py; Google is fake_google.mjs. Synthetic names, addresses and files only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { FX, ORIGIN, admin, connected, cpa, ctx, enter, env, formOf, google, inbox, jar, lately, listed, lose, pdf, person, plain, settled, sha, uma, unescape, unzipped, upload, uri, user, work, worker } from './platform_tools.mjs';

const at = (company, page) => `/app/c/${company}/${page}`;
const NOWHERE = /does not exist, or it belongs to another company/;
let ben;

test('a user asks, the CPA answers, and nobody of another company reads or answers it', async () => {
  await connected();
  let t = await uma.post('/app/messages/add', { company_id: FX.k1, body: 'Synthetic question: which receipts are missing?', question: 'true' });
  assert.match(plain(t), /The message is saved\./);
  assert.match(plain(t), /Your questions in progress: 1/);
  assert.ok(plain(t).includes('The answer is in progress.') && !t.includes('/app/messages/approve'));
  assert.match(plain(await cpa.get('/app/overview')), /Questions without an answer ?: 1/);
  t = await cpa.get(at(FX.k1, 'messages'));
  assert.ok(plain(t).includes('Synthetic question: which receipts are missing?'));
  const f = formOf(t, '/app/messages/approve');
  assert.match(plain(await uma.post('/app/messages/approve', { ...f, body: 'Synthetic answer of the user' }, 409)), /Only the CPA can do this\./);
  assert.match(plain(await uri.get(at(FX.k1, 'messages'), 404)), NOWHERE);
  await uri.post('/app/messages/add', { company_id: FX.k1, body: 'Synthetic foreign text' }, 404);
  await uri.post('/app/messages/approve', { ...f, company_id: FX.k2, body: 'Synthetic foreign text' }, 409);
  assert.match(plain(await cpa.post('/app/messages/approve', { ...f, body: 'Synthetic answer: none are missing.' })), /The answer is released\./);
  assert.match(plain(await cpa.post('/app/messages/approve', { ...f, body: 'Synthetic second answer' }, 409)), /this question is answered already/);
  t = await uma.get(at(FX.k1, 'messages'));
  assert.ok(plain(t).includes('Synthetic answer: none are missing.') && plain(t).includes('Answered') && !t.includes('Synthetic foreign') && !t.includes('second answer'));
  assert.match(plain(await uma.post('/app/messages/add', { company_id: FX.k1, body: ' ' }, 409)), /write between 1 and 4,000 characters/);
  assert.match(plain(await uma.post('/app/messages/add', { company_id: FX.k1, body: 'x'.repeat(4001) }, 409)), /write between 1 and 4,000 characters/);
});

test('a text that looks like a page is shown as text', async () => {
  const t = await uma.post('/app/messages/add', { company_id: FX.k1, body: '<img src=x onerror="synthetic()"> & <script>synthetic()</script>' });
  assert.ok(!t.includes('<img src=x') && !t.includes('<script>synthetic') && plain(t).includes('<img src=x onerror="synthetic()"> & <script>synthetic()</script>'));
});

test('a report is written into the storage; the user sees no figure and no file of it before the CPA releases it', async () => {
  await work();
  let t = await cpa.get(at(FX.k1, 'reports?part=made'));
  const id = t.match(/name="output" value="([^"]+)"/)?.[1];
  assert.ok(id, plain(t) + lately());
  const file = t.match(new RegExp(`href="(/app/c/${FX.k1}/file/pf_[0-9a-f]{32})"`))[1];
  assert.equal((await cpa.raw(file)).status, 200);
  t = await uma.get(at(FX.k1, 'reports'));
  assert.ok(plain(t).includes('Not released by the CPA yet') && !t.includes('/file/pf_') && !t.includes('/app/reports/release'));
  assert.match(plain(await uma.get(file, 404)), /not there|does not exist/);
  await uma.post('/app/reports/release', { company_id: FX.k1, output: id }, 409);
  assert.match(plain(await cpa.post('/app/reports/release', { company_id: FX.k1 }, 409)), /Not done:/);
  assert.match(plain(await cpa.post('/app/reports/release', { company_id: FX.k2, output: id }, 409)), /Not done:/);
  assert.match(plain(await cpa.post('/app/reports/release', { company_id: FX.k1, output: id })), /1 report is released to the client\./);
  t = await uma.get(at(FX.k1, 'reports'));
  assert.ok(plain(t).includes('Released to the client') && t.includes(file), plain(t));
  assert.equal((await uma.raw(file)).status, 200);
  assert.match(plain(await uri.get(file, 404)), /not there|does not exist/);
});

test('missing statements are asked for once a day, and the user sees each of them', async () => {
  assert.ok(!plain(await uma.get(at(FX.k1, 'confirm'))).includes('Statement missing'));
  await work('2026-07-01T10:00:00Z', 1);
  const t = plain(await uma.get(at(FX.k1, 'confirm')));
  const first = t.match(/Statement missing ?: Chequing/g)?.length;
  assert.ok(first >= 1, t.slice(0, 900) + lately());
  await work('2026-07-02T10:00:00Z', 1);
  assert.equal(plain(await uma.get(at(FX.k1, 'confirm'))).match(/Statement missing ?: Chequing/g)?.length, first);
  assert.ok(!plain(await uri.get(at(FX.k2, 'confirm'))).includes('Statement missing'));
});

test('the CPA describes a company document, and the user reads it with its original', async () => {
  await upload(cpa, FX.k1, pdf('articles'), 'Synthetic articles.pdf', { kind: 'CORPORATION' });
  let t = await cpa.get(at(FX.k1, 'settings'));
  assert.ok(t.includes('id="documents"') && plain(t).includes('Synthetic articles.pdf') && !t.includes('/app/documents/set'));
  const row = (await cpa.get(inbox(FX.k1))).match(/<tr><td><a [^>]*>Synthetic articles\.pdf<\/a>.*?<\/tr>/s)[0];
  const hidden = Object.fromEntries([...row.matchAll(/<input type="hidden" name="([^"]*)" value="([^"]*)"/g)].map((m) => [m[1], unescape(m[2])]));
  await cpa.post('/app/inbox/decide', { ...hidden, company_id: FX.k1, decision: 'ACCEPT' });
  await cpa.post('/app/intake/request', { company_id: FX.k1 });
  await work();
  const f = formOf(await cpa.get(at(FX.k1, 'settings')), '/app/documents/set');
  const entry = { ...f, kind: 'ARTICLES', title: 'Synthetic articles of the company', day: '2020-02-03' };
  await uma.post('/app/documents/set', entry, 409);
  await uri.post('/app/documents/set', entry, 404);
  assert.match(plain(await cpa.post('/app/documents/set', { ...entry, valid_to: '2019-01-01' }, 409)), /Not done:/);
  assert.match(plain(await cpa.post('/app/documents/set', entry)), /The document is described\./);
  t = await uma.get(at(FX.k1, 'settings'));
  const panel = t.slice(t.indexOf('id="documents"'));
  assert.ok(plain(panel).includes('Synthetic articles of the company') && plain(panel).includes('2020-02-03') && !t.includes('/app/documents/set'));
  const res = await uma.raw(listed(panel, 'Synthetic articles of the company'));
  assert.deepEqual([res.status, sha(new Uint8Array(await res.arrayBuffer()))], [200, sha(pdf('articles'))]);
  for (const u of [cpa, uma]) for (const p of ['banking', 'cra', 'slips', 'reports', 'people', 'messages', 'leave']) assert.ok((await u.get(at(FX.k1, p))).includes('<main'), p);
});

test('the administrator opens no company of a CPA without a permission, and with one reads for a limited time and changes nothing', async () => {
  assert.match(plain(await admin.get(at(FX.k1, 'banking'), 404)), NOWHERE);
  assert.ok(!(await admin.get('/app/admin')).includes(FX.k1));
  assert.match(plain(await cpa.post('/app/people/allow', { company_id: FX.k1, hours: '1', reason: '' }, 409)), /Not done:/);
  assert.match(plain(await cpa.post('/app/people/allow', { company_id: FX.k1, hours: '5', reason: 'Synthetic reason' }, 409)), /Not done:/);
  await uma.post('/app/people/allow', { company_id: FX.k1, hours: '1', reason: 'Synthetic reason' }, 409);
  assert.match(plain(await cpa.post('/app/people/allow', { company_id: FX.k1, hours: '1', reason: 'Synthetic reason' })), /can read this company until the time shown/);
  assert.ok((await admin.get('/app/admin')).includes(FX.k1));
  for (const p of ['banking', 'cra', 'reports']) {
    const page = await admin.get(at(FX.k1, p));
    assert.ok(!/<button(?![^>]*disabled)[^>]*>[^<]*(<svg.*?<\/svg>)?(Accept|Release|Approve)/s.test(page), p);
  }
  await admin.post('/app/messages/add', { company_id: FX.k1, body: 'Synthetic text of the administrator' }, 409);
  await admin.get(at(FX.k2, 'banking'), 404);
  const t = await cpa.get(at(FX.k1, 'people'));
  assert.ok(plain(t).includes('Synthetic reason') && plain(t).includes('Open for reading until') && !plain(t).includes('Nothing was opened.'));
  const views = plain(t.slice(t.indexOf('Synthetic reason')));
  assert.ok(['Banking', 'CRA', 'Company reports'].every((p) => views.includes(` ${p} `)) && !/area_|_list/.test(views), views.slice(0, 900));  // each page that was opened stands there
  await cpa.post('/app/people/close', formOf(t, '/app/people/close'));
  assert.match(plain(await admin.get(at(FX.k1, 'banking'), 404)), NOWHERE);
});

test('the pages of the CPA are readable and closed for a user, and hold no record', async () => {
  for (const p of ['/app/overview', '/app/ai-use', '/app/clients', at(FX.k1, 'import'), at(FX.k1, 'reset')]) {
    const t = await uma.get(p, 403);
    assert.ok(plain(t).includes('This page is for the CPA.') && t.includes('aria-disabled="true"') && !t.includes('CO-RGL') && !/<form method="post" action="\/app\/(ai-use|clients|reset)/.test(t), p);
  }
  assert.match(plain(await uma.get('/app/admin', 404)), /does not exist/);
  const t = await uma.get(`/app/?company=${FX.k1}`);
  for (const p of [`href="/app/c/${FX.k1}/banking"`, `href="/app/c/${FX.k1}/cra"`, `href="/app/c/${FX.k1}/slips"`, `href="/app/c/${FX.k1}/reports"`, `href="/app/c/${FX.k1}/sales"`, `href="/app/c/${FX.k1}/invoices?side=EXPENSE"`, 'data-find']) assert.ok(t.includes(p), p);
  assert.ok(!t.includes('data-k="wave"') && !t.includes('data-k="admin"') && !t.includes(FX.k2));
  assert.ok((await cpa.get(`/app/?company=${FX.k1}`)).includes('data-k="wave"'));
  assert.ok((await admin.get('/app/')).includes('data-k="admin"'));
});

// Step 7 (R-250, R-253, R-255; 16.21, 16.32): from the first page to the PDF, with the database, the storage and the writer that the platform uses
test('a user writes a quote for a customer: both sides have the paper and its PDF, the mail is for the CPA, and nobody else sees any of it', async () => {
  const quotes = (q = '') => at(FX.k1, `sales?kind=quotes${q}`);
  assert.match(plain(await uma.get(quotes())), /No quote was made here yet\./);
  let t = await uma.post('/app/records/customers/save', { company_id: FX.k1, name: 'Synthetic Cedar Works', email: 'cedar@synthetic.invalid', bill_line1: '7 Synthetic Road', bill_city: 'Ottawa', bill_province: 'ON', bill_postal: 'K1A 0B1', bill_country: 'CA', currency: 'CAD', language: 'EN' });
  assert.ok(plain(t).includes('The customer is saved.'), plain(t) + lately());
  const customer = t.match(/sales\?new=1&(?:amp;)?customer=([0-9a-f-]{36})/)[1];
  t = await uma.get(quotes(`&new=1&customer=${customer}`));
  const blank = formOf(t, '/app/sales/quotes/save');
  // a field that is missing is named beside it, and what was typed stands there again
  t = await uma.post('/app/sales/quotes/save', { ...blank, customer, line: 'k1', 'k1.description': 'Synthetic survey of the roof', 'k1.quantity': '3', 'k1.price': 'forty' }, 409);
  assert.ok(plain(t).includes('some fields need a correction') && t.includes('value="forty"') && t.includes('Synthetic survey of the roof'), plain(t));
  t = await uma.post('/app/sales/quotes/save', { ...formOf(t, '/app/sales/quotes/save'), customer, line: 'k1', 'k1.description': 'Synthetic survey of the roof', 'k1.quantity': '3', 'k1.price': '40.00' });
  assert.ok(plain(t).includes('The draft is saved.') && plain(t).includes('120.00'), plain(t) + lately());
  const open = formOf(t, '/app/sales/quotes/open');
  const paper = at(FX.k1, `paper/${open.id}?kind=quotes`);
  t = await uma.get(paper);
  for (const x of ['CO-RGK Synthetic', 'Synthetic Cedar Works', '7 Synthetic Road', 'Synthetic survey of the roof', '120.00']) assert.ok(plain(t).includes(x), x);
  // the first step out of the draft gives the number, once
  t = await uma.post('/app/sales/quotes/open', open);
  assert.ok(plain(t).includes('The quote is open. Its PDF is being made.'), plain(t) + lately());
  const number = plain(t).match(/Q-Y\d\d-\d{4}/)[0];
  assert.match(number, /-0001$/);
  t = await uma.post('/app/sales/quotes/open', open);
  assert.ok(plain(t).includes('This was done already at 20') && plain(t).includes(number) && !/Q-Y\d\d-0002/.test(t), plain(t));
  await work();
  t = await uma.get(quotes(`&id=${open.id}`));
  const file = t.match(new RegExp(`href="(/app/c/${FX.k1}/file/pf_[0-9a-f]{32})"`))?.[1];
  assert.ok(file && plain(t).includes('Open the PDF'), plain(t) + lately());
  for (const u of [uma, cpa]) {
    const res = await u.raw(file);
    assert.deepEqual([res.status, res.headers.get('content-type'), new TextDecoder().decode(new Uint8Array(await res.arrayBuffer())).slice(0, 5)], [200, 'application/pdf', '%PDF-']);
    await settled();
  }
  // the mail is written by the CPA from an own mailbox; the user sees the control closed, with the reason
  assert.ok(plain(t).includes('The owner or the CPA of the company writes the mail.') && !t.includes('Open in Gmail') && !plain(t).includes('cedar@synthetic.invalid'), plain(t));
  t = await cpa.get(quotes(`&id=${open.id}`));
  assert.ok(plain(t).includes('Open in Gmail') && plain(t).includes('cedar@synthetic.invalid') && !plain(t).includes('The owner or the CPA of the company writes the mail.'), plain(t));
  assert.ok(!google.log.some((x) => /\/gmail\/|:send|\/messages/.test(x.url)));  // the server asked no mail service
  // the user of another company, and the administrator without a permission, get none of it
  for (const u of [uri, admin]) {
    for (const p of [quotes(), quotes(`&id=${open.id}`), at(FX.k1, `records?kind=customers&id=${customer}`)]) assert.match(plain(await u.get(p, 404)), NOWHERE, p);
    for (const p of [paper, file]) assert.match(plain(await u.get(p, 404)), /not there|does not exist/, p);
    await u.post('/app/sales/quotes/delete', { company_id: FX.k1, id: open.id }, 404);
  }
  t = await uri.get(at(FX.k2, `sales?kind=quotes&id=${open.id}`), 409);
  assert.ok(plain(t).includes('it is no longer there') && !t.includes(number), plain(t));
  // the customer accepts, and one press makes the invoice; its books are kept in the other program, so it stays a draft and says why
  t = await uma.post('/app/sales/quotes/accept', { company_id: FX.k1, id: open.id, note: 'Synthetic answer by phone' });
  assert.ok(plain(t).includes('The quote is marked as accepted.') && plain(t).includes('Synthetic answer by phone'), plain(t));
  t = await uma.post('/app/sales/quotes/convert', { company_id: FX.k1, id: open.id });
  assert.ok(plain(t).includes('The invoice draft is ready. Look at it and issue it.') && /The books of \d{4} are not kept here|There is no fiscal year for this day/.test(plain(t)) && t.includes('Synthetic survey of the roof') && plain(t).includes('120.00'), plain(t));
  t = await uma.post('/app/sales/invoices/issue', formOf(t, '/app/sales/invoices/issue'), 409);
  assert.ok(plain(t).includes('Nothing was done: something is still needed.') && !/[A-Z][a-z]{2}-Y\d\d-\d{4}/.test(plain(t).replace(number, '')), plain(t));
});

test('a user takes all files and records along and ends the access; nothing is deleted', async () => {
  const bytes = { 'Synthetic lease.pdf': pdf('lease'), 'Synthetic rent.pdf': pdf('rent') };
  for (const [name, b] of Object.entries(bytes)) await upload(uri, FX.k2, b, name);
  await work();
  assert.match(plain(await uri.get(at(FX.k2, 'leave'))), /This step opens when every part is downloaded/);
  let t = await uri.post('/app/leave/begin', { company_id: FX.k2 });
  assert.match(plain(t), /The download is prepared\. Take all parts\./);
  const link = t.match(/href="(\/app\/c\/[^"]*\/leave\/([^"/]+)\/1)"/);
  assert.match(plain(await uri.post('/app/leave/confirm', { company_id: FX.k2, leave_id: link[2], sure: 'yes' }, 409)), /download every part first/);
  assert.match(plain(await uma.get(link[1], 404)), NOWHERE);
  assert.match(plain(await cpa.get(link[1], 404)), NOWHERE);
  let res = await uri.raw(link[1]);
  assert.deepEqual([res.status, res.headers.get('content-type')], [200, 'application/zip'], lately());
  const files = unzipped(new Uint8Array(await res.arrayBuffer()));
  await settled();
  for (const [name, b] of Object.entries(bytes)) assert.ok([...files].some(([n, x]) => n.endsWith(`/${name}`) && Buffer.compare(Buffer.from(x), Buffer.from(b)) === 0), `${name} in ${[...files.keys()].join(', ')}`);
  const list = new TextDecoder().decode(files.get('Records/Files and fingerprints.csv'));
  assert.ok(list.includes('Synthetic lease.pdf') && /[0-9a-f]{64}/.test(list) && files.has('Records/Messages.csv'));
  // a file that arrives after that has to be taken as well
  await upload(uri, FX.k2, pdf('late'), 'Synthetic late.pdf');
  assert.match(plain(await uri.post('/app/leave/confirm', { company_id: FX.k2, leave_id: link[2], sure: 'yes' }, 409)), /new files have arrived/);
  t = await uri.post('/app/leave/begin', { company_id: FX.k2 });
  const again = t.match(/href="(\/app\/c\/[^"]*\/leave\/([^"/]+)\/1)"/);
  res = await uri.raw(again[1]);
  await res.arrayBuffer();
  await settled();
  assert.match(plain(await uri.post('/app/leave/confirm', { company_id: FX.k2, leave_id: again[2] }, 409)), /please tick that you have the files/);
  res = await uri.raw('/app/leave/confirm', { body: { company_id: FX.k2, leave_id: again[2], sure: 'yes' } });
  t = await res.text();
  assert.equal(res.status, 200, plain(t) + lately());
  assert.ok(plain(t).includes('Your access has ended.') && jar(res)['__Host-tfai_s'] === '');
  assert.ok(!(await (await uri.raw(at(FX.k2, 'inbox'))).text()).includes('Synthetic lease.pdf'));
  const back = await enter('google-rights-uri', 'uri.rights@gmail.com');
  assert.ok(back.status === 403 && !back.held['__Host-tfai_s'], plain(back.text));
  assert.ok(listed(await cpa.get(inbox(FX.k2)), 'Synthetic lease.pdf'));
  assert.match(plain(await cpa.get(at(FX.k2, 'people'))), /Ended/);
});

test('a user changes to another CPA: the first one is told, cannot prevent it, and loses the access when the new one accepts', async () => {
  assert.match(plain(await admin.post('/app/admin/admit', { gmail: 'ben.rights@gmail.com', name: 'Ben Example', allowance_usd: '' }, 409)), /enter an amount in US dollars/);
  await admin.post('/app/admin/admit', { gmail: 'ben.rights@gmail.com', name: 'Ben Example', allowance_usd: '12.50' });
  const page = await admin.get('/app/admin');
  assert.ok(page.includes('name="allowance_usd" value="0"') && page.includes('name="month_usd" value="12.50"'));  // a new CPA starts with none (20.1)
  ben = await person('google-rights-ben', 'ben.rights@gmail.com');
  assert.match(plain(await ben.get(at(FX.k1, 'people'), 404)), NOWHERE);
  await cpa.post('/app/people/change', { company_id: FX.k1, gmail: 'ben.rights@gmail.com', name: 'Ben Example' }, 409);
  assert.match(plain(await uma.post('/app/people/change', { company_id: FX.k1, gmail: 'no address', name: 'Ben Example' }, 409)), /this is not a Google e-mail address/);
  assert.match(plain(await uma.post('/app/people/change', { company_id: FX.k1, gmail: 'ada.rights@gmail.com', name: 'Ada Example' }, 409)), /this person cannot take the company over/);
  assert.match(plain(await uma.post('/app/people/change', { company_id: FX.k1, gmail: 'ben.rights@gmail.com', name: 'Ben Example' })), /The request is saved\. The company changes hands when the new CPA accepts\./);
  assert.match(plain(await uma.post('/app/people/change', { company_id: FX.k1, gmail: 'dot.rights@gmail.com', name: 'Dot Example' }, 409)), /an offer is open already/);
  const told = await cpa.get(at(FX.k1, 'people'));
  assert.ok(plain(told).includes('The user of this company asked for another CPA:') && !told.includes('/app/people/withdraw'));
  let t = await ben.get('/app/clients');
  const offer = formOf(t, '/app/people/accept');
  assert.ok(plain(t).includes('CO-RGK Synthetic') && !plain(t).includes('uma.rights'));
  await ben.get(at(FX.k1, 'inbox'), 404);  // the name and the years only, until the company changes hands
  assert.match(plain(await cpa.post('/app/people/withdraw', { company_id: FX.k1, ...offer }, 409)), /only the person who asked can end this request/);
  assert.match(plain(await uma.post('/app/people/stay', { company_id: FX.k1 })), /Your CPA stays the same\./);
  await ben.post('/app/people/accept', offer, 409);
  await cpa.get(at(FX.k1, 'people'));

  // one original is lost: the person who takes the company over sees it by name before they accept
  await upload(uma, FX.k1, pdf('lost'), 'Synthetic lost.pdf');
  const [kept, lost] = await cpa.get(inbox(FX.k1)).then((p) => ['Synthetic articles.pdf', 'Synthetic lost.pdf'].map((n) => listed(p, n)));
  lose(lost, 'Synthetic lost.pdf');
  assert.match(plain(await cpa.get(lost, 409)), /The original is not available at present/);
  assert.equal((await cpa.raw(kept)).status, 200);

  // a CPA who is not on the platform: the administrator decides, and the offer comes by itself with the admission
  assert.match(plain(await uma.post('/app/people/change', { company_id: FX.k1, gmail: 'dot.rights@gmail.com', name: 'Dot Example' })), /The request is saved/);
  assert.match(plain(await uma.get(at(FX.k1, 'people'))), /does not work on the platform yet/);
  t = await admin.get('/app/admin');
  assert.ok(t.includes('id="wanted"') && plain(t).includes('dot.rights@gmail.com'));
  await admin.post('/app/admin/admit', { gmail: 'dot.rights@gmail.com', name: 'Dot Example' });
  const dot = await person('google-rights-dot', 'dot.rights@gmail.com');
  await dot.get(kept, 404);
  t = await dot.get('/app/clients');
  assert.match(plain(t), /The original of these files is not available at present\..*Synthetic lost\.pdf/);
  assert.ok(!plain(t).includes('Synthetic articles'));
  const objects = google.drive('store').size;
  assert.match(plain(await dot.post('/app/people/accept', formOf(t, '/app/people/accept'))), /You hold the company now\./);
  assert.match(plain(await cpa.get(at(FX.k1, 'people'), 404)), NOWHERE);
  assert.match(plain(await cpa.get(kept, 404)), NOWHERE);  // an old link gives the first CPA nothing
  const same = await dot.raw(kept);
  assert.deepEqual([same.status, sha(new Uint8Array(await same.arrayBuffer())), google.drive('store').size], [200, sha(pdf('articles')), objects]);
  t = plain(await dot.get(at(FX.k1, 'messages')));
  assert.ok(t.includes('Synthetic answer: none are missing.'));
  assert.ok(plain(await uma.get(at(FX.k1, 'people'))).includes('Dot Example'));
  await cpa.get(at(FX.k2, 'people'));
});

const reg = (held, body, more = {}) => worker.fetch(new Request(`${ORIGIN}/app/register`, { method: body ? 'POST' : 'GET', ...(body ? { body: new URLSearchParams(body) } : {}),
  headers: { cookie: `__Host-tfai_r=${held}; __Host-tfai_g=en`, 'accept-language': 'en', ...(body ? { origin: ORIGIN, 'sec-fetch-site': 'same-origin' } : {}), ...more } }), env, ctx);
const TERMS = `# Synthetic terms\n\n${'These terms are invented for this instance. '.repeat(6)}<b>not bold</b>`;

test('an unknown Google account is turned away while the registration is closed, and it opens only with terms', async () => {
  const no = await enter('synthetic-self-1', 'self.one@gmail.com');
  assert.deepEqual([no.status, no.held['__Host-tfai_r'], no.held['__Host-tfai_s']], [403, undefined, undefined]);
  assert.ok(plain(no.text).includes('Registration is not open at present. Nothing about you was stored.'), plain(no.text));
  assert.match(plain(await admin.post('/app/admin/opening', { self_registration: 'true', registrations_per_day: '1' }, 409)), /Not done:/);
  await cpa.post('/app/admin/opening', { self_registration: 'true', registrations_per_day: '1' }, 404);
  await admin.post('/app/admin/terms', { body: 'too short' }, 409);
  await admin.post('/app/admin/terms', { body: TERMS });
  const t = await (await enter('synthetic-self-1', 'self.one@gmail.com')).ask('/app/terms');
  const text = await t.text();
  assert.ok(t.status === 200 && text.includes('<h3>Synthetic terms</h3>') && text.includes('&lt;b&gt;not bold&lt;/b&gt;'));
  assert.match(plain(await admin.post('/app/admin/opening', { self_registration: 'true', registrations_per_day: '1' })), /The setting of the registration is saved\./);
});

test('a person registers alone, keeps a company of their own, and sees no other', async () => {
  const r = await enter('synthetic-self-1', 'self.one@gmail.com');
  const held = r.held['__Host-tfai_r'];
  assert.ok(held && !r.held['__Host-tfai_s'] && unescape(r.text).includes('url=/app/register'), plain(r.text));
  const page = await (await reg(held)).text();
  const f = formOf(page, '/app/register');
  const csrf = page.match(/name="csrf" value="([^"]*)"/)[1];
  assert.ok(plain(page).includes('self.one@gmail.com'));
  const no = async (body, status, says) => { const x = await reg(held, body); assert.deepEqual([x.status, says.test(plain(await x.text()))], [status, true], lately()); };
  await no({ ...f, csrf: 'another', name: 'Synthetic Person', accept: 'yes' }, 403, /form has expired/);
  await no({ ...f, csrf, name: 'Synthetic Person' }, 409, /Please accept the terms to go on\./);
  await no({ ...f, csrf, name: 'S', accept: 'yes' }, 409, /Please enter your name/);
  await no({ ...f, csrf, name: 'Synthetic Person', accept: 'yes', terms_version: '99' }, 409, /The terms have changed/);
  assert.equal((await reg(held, { ...f, csrf, name: 'Synthetic Person', accept: 'yes' }, { origin: 'https://elsewhere.example', 'sec-fetch-site': 'cross-site' })).status, 403);
  const done = await reg(held, { ...f, csrf, name: 'Synthetic Person', accept: 'yes' });
  assert.equal(done.status, 200, plain(await done.text()) + lately());
  const self = user(jar(done)['__Host-tfai_s']);
  let t = await self.get('/app/clients');
  assert.ok(!t.includes('CO-RG') && !t.includes('/app/admin'));
  t = await self.post('/app/clients/create', { legal_name: 'CO-SELF Synthetic', code: 'SLF', gmail: '', month_limit: '', language: 'en' });
  assert.match(plain(t), /The company is added\./);
  const id = [...(await self.get('/app/clients')).matchAll(/href="\/app\/\?company=([0-9a-f-]{36})"/g)][0][1];
  await upload(self, id, pdf('self'), 'Synthetic own.pdf');
  assert.equal((await self.raw(listed(await self.get(inbox(id)), 'Synthetic own.pdf'))).status, 200);
  for (const u of [admin, cpa, uma]) assert.match(plain(await u.get(at(id, 'inbox'), 404)), NOWHERE);
  await self.get(at(FX.k1, 'inbox'), 404);
  // the reading by the platform's AI begins at nothing until the administrator allows an amount
  assert.match(plain(await self.get('/app/ai-use')), /The AI of the platform is switched off\./);
  // the number of the day is used up, and the account signs in from now on
  const next = await enter('synthetic-self-2', 'self.two@gmail.com');
  assert.ok(next.status === 403 || next.held['__Host-tfai_r']);
  if (next.held['__Host-tfai_r']) {
    const p = await (await reg(next.held['__Host-tfai_r'])).text();
    const x = await reg(next.held['__Host-tfai_r'], { ...formOf(p, '/app/register'), csrf: p.match(/name="csrf" value="([^"]*)"/)[1], name: 'Synthetic Second', accept: 'yes' });
    assert.ok(x.status === 403 && plain(await x.text()).includes('No further registration is possible today.'));
  } else assert.ok(plain(next.text).includes('No further registration is possible today.'), plain(next.text));
  assert.ok((await enter('synthetic-self-1', 'self.one@gmail.com')).held['__Host-tfai_s']);
  await admin.post('/app/admin/opening', { self_registration: 'false', registrations_per_day: '1' });
  assert.equal((await enter('synthetic-self-3', 'self.three@gmail.com')).status, 403);
});

test('the former address leads to the same page of the new one, and what is connected there goes on', async () => {
  const old = 'https://former.tfai.test';
  const moved = { ...env, FORMER_ORIGIN: old };
  const go = (url, init) => worker.fetch(new Request(url, init), moved, ctx);
  for (const [from, to] of [['/', '/app/'], ['/app', '/app'], [at(FX.k1, 'inbox?year=2026'), at(FX.k1, 'inbox?year=2026')], ['/app/signin?to=%2Fapp%2F', '/app/'], ['/app/callback?code=synthetic&state=s', '/app/']]) {
    const r = await go(`${old}${from}`);
    assert.ok([301, 302, 303, 307, 308].includes(r.status), `${from}: ${r.status}`);
    assert.equal(r.headers.get('location'), `${ORIGIN}${to}`);
  }
  const sent = await go(`${old}/app/decide`, { method: 'POST', body: new URLSearchParams({ decision: 'APPROVE' }) });
  assert.deepEqual([sent.status, sent.headers.get('location')], [303, `${ORIGIN}/app/`]);
  for (const o of [old, ORIGIN]) {
    const r = await go(`${o}/.well-known/oauth-authorization-server`);
    assert.equal(r.status, 200);
    assert.equal(new URL((await r.json()).authorization_endpoint).origin, o);
    assert.equal((await go(`${o}/mcp`, { method: 'POST', body: '{}' })).status, 401);
  }
  assert.equal((await go(`${ORIGIN}/app/`)).status, 200);
  assert.equal(google.log.some((x) => x.url.includes('former.')), false);
});

test('every page of the platform stands in each of the three languages', async () => {
  for (const [lang, sign] of [['zh', /[\u4e00-\u9fff]/], ['zht', /[\u4e00-\u9fff]/]]) {
    for (const [u, pages] of [[uma, [`/app/?company=${FX.k1}`, at(FX.k1, 'messages'), at(FX.k1, 'people'), at(FX.k1, 'leave'), at(FX.k1, 'banking'), at(FX.k1, 'cra'), at(FX.k1, 'slips'), at(FX.k1, 'reports'), at(FX.k1, 'sales?kind=quotes'), at(FX.k1, 'records?kind=customers')]], [admin, ['/app/admin', '/app/ai-use', '/app/overview', '/app/clients']]]) {
      for (const p of pages) {
        const t = await (await u.raw(p, { more: { '__Host-tfai_g': lang } })).text();
        await settled();
        assert.ok(sign.test(plain(t)) && t.includes(lang === 'zh' ? 'lang="zh-Hans"' : 'lang="zh-Hant"'), `${lang} ${p}`);
      }
    }
  }
});
