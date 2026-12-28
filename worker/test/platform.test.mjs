// Step 6 (OD-168 to OD-172): the storage of the platform through the Worker as people use it: the administrator connects two Google accounts, a user and
// their CPA upload files, open them again, and nobody reaches a file of somebody else. The Worker runs unchanged in Node against an
// isolated synthetic instance set up by tests/test_platform_store.py; Google is fake_google.mjs. Synthetic names, addresses and files only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { openBytes } from '../src/seal.js';
import { FakeKV, guardNetwork } from './fakes.mjs';
import { FakeGoogle } from './fake_google.mjs';

const FX = JSON.parse(process.env.TFAI_PLATFORM_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const CLIENT = 'tfai-test.apps.example';
guardNetwork();

const app = new pg.Pool({ connectionString: FX.dsn, max: 4 });
const jobs = new pg.Pool({ connectionString: FX.backup, max: 2 });
after(() => Promise.all([app.end(), jobs.end()]));
const B = FX.binding ?? {};
const google = new FakeGoogle(CLIENT);
let clock = Date.now();
// what the database refused or could not do stands beside a finding: the pages say it in general words only
const trouble = [];
const asked = (pool) => () => async (t, p) => {
  try {
    const { rows } = await pool.query(t, p);
    if (rows[0]?.r?.ok === false) trouble.push(`${p[1]}: ${JSON.stringify(rows[0].r).slice(0, 200)}`);
    return rows;
  } catch (x) {
    trouble.push(`${p?.[1]}: ${x.message} ${String(x.where ?? '').slice(0, 300)}`);
    throw x;
  }
};
const lately = () => ` [${trouble.slice(-6).join(' | ')}]`;
const worker = createWorker({ query: asked(app), backupQuery: asked(jobs),
  fetch: google.fetch, wait: async () => {}, now: () => clock });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: CLIENT, GOOGLE_CLIENT_SECRET: 'google-secret', STORE_KEY: 'ab'.repeat(32),
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const later = [];
const ctx = { waitUntil(p) { later.push(p); }, passThroughOnException() {} };
const settled = async () => { while (later.length) await later.shift(); };
// the waiting jobs of the storage, as the schedule of the Worker runs them
const work = async (at = '2026-07-01T14:00:00Z') => {
  for (let n = 0; n < 4; n += 1) await worker.scheduled({ scheduledTime: Date.parse(at), cron: '0 * * * *' }, env, ctx);
  await settled();
};

const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const plain = (t) => unescape(t.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const sha = (b) => createHash('sha256').update(b).digest('hex');
const jar = (res) => Object.fromEntries((res.headers.getSetCookie?.() ?? []).map((x) => x.split(';')[0].split(/=(.*)/s).slice(0, 2)));
function user(token) {
  const csrf = createHash('sha256').update(`csrf:${token}`, 'utf8').digest('hex');
  const cookies = { '__Host-tfai_s': token, '__Host-tfai_g': 'en' };
  const cookie = (more) => Object.entries({ ...cookies, ...more }).map(([k, v]) => `${k}=${v}`).join('; ');
  const raw = async (path, { body, more = {}, method = body ? 'POST' : 'GET' } = {}) => {
    const data = body instanceof FormData ? body : body && new URLSearchParams({ csrf, ...body });
    if (data instanceof FormData) data.append('csrf', csrf);
    return worker.fetch(new Request(`${ORIGIN}${path}`, { method, ...(data ? { body: data } : {}),
      headers: { cookie: cookie(more), 'accept-language': 'en', ...(data ? { origin: ORIGIN, 'sec-fetch-site': 'same-origin' } : {}) } }), env, ctx);
  };
  const text = async (res, status) => {
    const t = await res.text();
    await settled();
    assert.equal(res.status, status, plain(t).slice(0, 700) + lately());
    assert.ok(!t.includes('undefined') && !t.includes('[object') && !t.includes('NaN') && !t.includes('>null<'), 'a value that is not there is shown');
    return t;
  };
  return { raw, get: async (path, status = 200) => text(await raw(path), status), post: async (path, body, status = 200) => text(await raw(path, { body }), status),
    json: async (path, body) => { const r = JSON.parse(await text(await raw(path, { body }), 200)); await settled(); return r; } };
}
const admin = user(FX.admin);
const cpa = user(FX.ada);
const uma = user(FX.uma);
const uri = user(FX.uri);
const pdf = (t) => new TextEncoder().encode(`%PDF-1.4 synthetic ${t}`);
const announce = (company, bytes, name, more = {}) => ({ company_id: company, year: '2026', kind: 'INVOICE_EXPENSE', name, size: String(bytes.length), sha256: sha(bytes), ...more });
// a file on the way that the script of the page takes
async function upload(u, company, bytes, name, more = {}) {
  const r = await u.json('/app/upload/begin', announce(company, bytes, name, more));
  assert.ok(r.ok && r.state === 'OPEN' && r.url, JSON.stringify({ ...r, url: undefined }));
  assert.equal((await google.fetch(r.url, { method: 'PUT', body: bytes })).status, 200);
  const f = await u.json('/app/upload/finish', { company_id: company, upload_id: r.upload_id });
  assert.deepEqual([f.ok, f.state], [true, 'RECEIVED'], f.text);
}
const listed = (t, name) => t.match(new RegExp(`href="(/app/c/[^"]*/file/pf_[0-9a-f]{32})"[^>]*>${name}</a>`))?.[1];
const inbox = (company, more = '') => `/app/c/${company}/inbox?year=all${more}`;
async function connect(purpose, sub, more) {
  const res = await admin.raw('/app/drive/connect', { body: { purpose } });
  assert.equal(res.status, 303);
  const to = res.headers.get('location');
  const back = google.agree(to, sub, more);
  const browser = jar(res);
  return { to, back, browser, finish: async () => admin.raw(`${back}&go=1`, { more: browser }) };
}

test('before an account is connected the page says so, and only the administrator finds the page Administration', async () => {
  const t = await admin.get('/app/admin');
  assert.ok(plain(t).includes('Not connected yet') && t.includes('href="/app/admin"'));
  for (const u of [cpa, uma, uri]) {
    assert.ok(!(await u.get('/app/')).includes('/app/admin'));
    assert.match(plain(await u.get('/app/admin', 404)), /does not exist/);
    await u.post('/app/admin/settings', { storage_mb: '900', upload_way: 'DIRECT' }, 404);
    await u.post('/app/drive/connect', { purpose: 'FILES' }, 404);
  }
  const page = await uma.get(inbox(FX.k1));
  assert.match(plain(page), /storage of the platform is not connected yet/);
  assert.ok(!page.includes('data-upload'));
  assert.equal((await uma.json('/app/upload/begin', announce(FX.k1, pdf('0'), 'Early.pdf'))).ok, false);
});

test('the administrator connects two Google accounts; a second use, another browser, the same account and a missing permission are refused', async () => {
  let c = await connect('FILES', 'store', { scope: 'openid' });
  assert.match(plain(await (await c.finish()).text()), /permission for the files of this program was not given/);
  c = await connect('FILES', 'store');
  const asked = new URL(c.to);
  assert.equal(asked.origin, 'https://accounts.google.com');
  assert.equal(asked.searchParams.get('scope'), 'openid https://www.googleapis.com/auth/drive.file');
  // Google leads back without the session cookie: a blank page opens the same address again
  const first = await admin.raw(c.back, { more: c.browser });
  const blank = await first.text();
  assert.ok(unescape(blank).includes('&go=1') && /http-equiv="refresh"/.test(blank) && !plain(blank).includes('Administration'));
  const other = await admin.raw(`${c.back}&go=1`, { more: { '__Host-tfai_l': 'another' } });
  assert.equal(other.status, 409);
  c = await connect('FILES', 'store');
  let res = await c.finish();
  const said = plain(await res.text());
  assert.equal(res.status, 200, said);
  assert.match(said, /The Google account is connected\./);
  assert.equal((await c.finish()).status, 409);
  await settled();
  c = await connect('BACKUP', 'store');
  res = await c.finish();
  assert.match(plain(await res.text()), /need a Google account of their own/);
  c = await connect('BACKUP', 'copies');
  const copies = await c.finish();
  assert.equal(copies.status, 200, plain(await copies.text()));
  await settled();
  const t = await admin.get('/app/admin');
  assert.equal(plain(t).match(/Connected since/g).length, 2);
  assert.ok(!t.includes('refresh-store') && !t.includes('store@gmail.com'));
});

test('a user uploads a file; it lies in a folder without the name of the company, and the user and the CPA open it', async () => {
  const page = await uma.get(inbox(FX.k1));
  assert.ok(page.includes('data-upload') && !page.includes('drive.google.com'));
  await upload(uma, FX.k1, pdf('one'), 'Synthetic receipt.pdf');
  const names = [...google.drive('store').values()].map((f) => f.name);
  assert.ok(names.includes('Synthetic receipt.pdf') && !names.some((n) => /CO-RG|Synthetic$|RGK/.test(n)), names.join(' | '));
  assert.ok(google.log.some((x) => x.url.includes('uploadType=resumable') && x.origin === ORIGIN));
  for (const u of [uma, cpa]) {
    const t = await u.get(inbox(FX.k1));
    const link = listed(t, 'Synthetic receipt.pdf');
    assert.ok(link, 'the file is not in the list');
    const res = await u.raw(link);
    assert.equal(res.status, 200, lately());
    assert.deepEqual([res.headers.get('content-type'), res.headers.get('cache-control')], ['application/pdf', 'private, no-store']);
    assert.match(res.headers.get('content-disposition'), /^inline; filename="Synthetic receipt\.pdf"/);
    assert.equal(sha(new Uint8Array(await res.arrayBuffer())), sha(pdf('one')));
  }
  await upload(cpa, FX.k1, new TextEncoder().encode('a,b\n1,2\n'), 'Synthetic list.csv', { kind: 'OTHER' });
  const csv = await cpa.raw(listed(await cpa.get(inbox(FX.k1)), 'Synthetic list.csv'));
  assert.match(csv.headers.get('content-disposition'), /^attachment;/);
  assert.equal(csv.headers.get('content-type'), 'application/octet-stream');
});

test('a wrong type, an empty file, a large file, the same file, other bytes and a full account are refused with the reason', async () => {
  const no = async (bytes, name, more, say) => {
    const r = await uma.json('/app/upload/begin', announce(FX.k1, bytes, name, more));
    assert.equal(r.ok, false);
    assert.equal(r.url, undefined);
    assert.match(r.text, say);
  };
  await no(pdf('x'), 'Program.exe', {}, /this type is not accepted/);
  await no(new Uint8Array(), 'Empty.pdf', {}, /the file is empty/);
  await no(pdf('x'), 'Large.pdf', { size: String(35 * 1048576) }, /has 35\.0 MB; at most 20 MB/);
  await no(pdf('one'), 'Again.pdf', {}, /the same file is there already under the name Synthetic receipt\.pdf/);
  await no(pdf('x'), 'NoYear.pdf', { year: '' }, /choose the fiscal year/);
  // what arrives is not what was announced
  const r = await uma.json('/app/upload/begin', announce(FX.k1, pdf('two'), 'Synthetic other.pdf'));
  await google.fetch(r.url, { method: 'PUT', body: pdf('TWO') });
  const f = await uma.json('/app/upload/finish', { company_id: FX.k1, upload_id: r.upload_id });
  assert.match(f.text, /what arrived is not the file that was chosen/);
  assert.equal(listed(await uma.get(inbox(FX.k1)), 'Synthetic other.pdf'), undefined);
  // the limit of the account: the CPA holds the company
  const limit = (mb) => admin.post('/app/admin/limit', { user_id: String(FX.ada_id), storage_mb: String(mb) });
  await limit(1);
  await no(pdf('x'), 'Full.pdf', { size: String(2 * 1048576) }, /storage of this account is full: .* of 1\.0 MB are used and this file needs 2\.0 MB/);
  await limit(500);
});

test('nobody reaches a file of another company, and what does not exist looks the same', async () => {
  await upload(uri, FX.k2, pdf('second company'), 'Synthetic second.pdf');
  const [own, other] = [listed(await uma.get(inbox(FX.k1)), 'Synthetic receipt.pdf'), listed(await uri.get(inbox(FX.k2)), 'Synthetic second.pdf')];
  const none = await uma.get(`/app/c/${FX.k1}/file/pf_${'0'.repeat(32)}`, 404);
  const id = (l) => l.split('/').at(-1);
  for (const [u, path] of [[uma, other], [uri, own], [uma, `/app/c/${FX.k1}/file/${id(other)}`], [cpa, `/app/c/${FX.k1}/file/${id(other)}`], [admin, own], [admin, `/app/c/${FX.o1}/file/${id(own)}`]]) {
    assert.match(plain(await u.get(path, 404)), /This page or record does not exist, or it belongs to another company\./, path);
  }
  assert.match(plain(none), /does not exist, or it belongs to another company/);
  await uma.get(inbox(FX.k2), 404);
  assert.equal((await uma.json('/app/upload/begin', announce(FX.k2, pdf('foreign'), 'Foreign.pdf'))).ok, false);
  const r = await uri.json('/app/upload/begin', announce(FX.k2, pdf('third'), 'Synthetic third.pdf'));
  assert.equal((await uma.json('/app/upload/finish', { company_id: FX.k1, upload_id: r.upload_id })).ok, false);
  assert.equal((await uma.json('/app/upload/finish', { company_id: FX.k2, upload_id: r.upload_id })).ok, false);
  // an address with a file number in no company, and one that is no number
  await uma.get(`/app/c/${FX.k1}/file/${'x'.repeat(20)}`, 404);
});

test('an accepted file is copied to Processed, and every file goes encrypted into the other account', async () => {
  const t = await cpa.get(inbox(FX.k1));
  const row = t.match(/<tr><td><a [^>]*>Synthetic receipt\.pdf<\/a>.*?<\/tr>/s)[0];
  const hidden = Object.fromEntries([...row.matchAll(/<input type="hidden" name="([^"]*)" value="([^"]*)"/g)].map((m) => [m[1], unescape(m[2])]));
  await cpa.post('/app/inbox/decide', { ...hidden, company_id: FX.k1, decision: 'ACCEPT' });
  await cpa.post('/app/intake/request', { company_id: FX.k1 });
  await work();
  const done = await cpa.get(`/app/c/${FX.k1}/processed?year=all`);
  const links = [...new Set([...done.matchAll(/href="(\/app\/c\/[^"]*\/file\/pf_[0-9a-f]{32})"/g)].map((m) => m[1]))];
  assert.ok(links.length >= 1, plain(done).slice(400, 900) + lately());
  for (const l of links) assert.equal(sha(new Uint8Array(await (await cpa.raw(l)).arrayBuffer())), sha(pdf('one')));
  await work('2026-07-02T07:00:00Z');
  const copies = [...google.drive('copies').values()].filter((f) => f.name.endsWith('.tfai'));
  const originals = [...google.drive('store').values()].filter((f) => f.bytes && !f.trashed && /Synthetic (receipt|list|second)/.test(f.name));
  assert.ok(copies.length >= originals.length, `${copies.length} copies of ${originals.length} files`);
  for (const f of copies) assert.ok(!Buffer.from(f.bytes).toString('latin1').includes('synthetic') && !/Synthetic/.test(f.name));
  const l = listed(await cpa.get(inbox(FX.k1)), 'Synthetic receipt.pdf').split('/').at(-1);
  const copy = copies.find((f) => f.name === `${l}.tfai`);
  assert.equal(sha(await openBytes(env, `file:${FX.k1}:${l}`, copy.bytes)), sha(pdf('one')));
  assert.equal(await openBytes(env, `file:${FX.k2}:${l}`, copy.bytes).catch(() => null), null);
});

test('an original that is gone is said, reported and brought back from its copy', async () => {
  const link = listed(await uma.get(inbox(FX.k1)), 'Synthetic list.csv');
  const f = [...google.drive('store').values()].find((x) => x.name === 'Synthetic list.csv');
  google.drive('store').delete(f.id);
  assert.match(plain(await uma.get(link, 409)), /The original is not available at present\. The administrator has been notified/);
  await work();
  const res = await uma.raw(link);
  assert.equal(res.status, 200);
  assert.equal(await res.text(), 'a,b\n1,2\n');
});

test('a permission that ended stops uploads and files, every page says so, and a new connection brings both back', async () => {
  const link = listed(await uma.get(inbox(FX.k1)), 'Synthetic receipt.pdf');
  google.revoked.add('store');
  assert.match(plain(await uma.get(link, 409)), /storage of the platform is not available at present/);
  const r = await uma.json('/app/upload/begin', announce(FX.k1, pdf('late'), 'Late.pdf'));
  assert.equal(r.ok, false);
  for (const p of [`/app/?company=${FX.k1}`, inbox(FX.k1), `/app/c/${FX.k1}/settings`]) assert.match(plain(await uma.get(p)), /files cannot be uploaded or opened/, p);
  assert.match(plain(await admin.get('/app/admin')), /the permission was withdrawn or has expired/);
  assert.equal((await (await connect('FILES', 'store')).finish()).status, 200);
  await settled();
  assert.equal((await uma.raw(link)).status, 200);
  assert.ok(!plain(await uma.get(`/app/?company=${FX.k1}`)).includes('files cannot be uploaded or opened'));
});

test('the second way sends a file through the server, and only the announced one', async () => {
  await admin.post('/app/admin/settings', { storage_mb: '500', upload_way: 'SERVER' });
  const bytes = pdf('through the server');
  const r = await uma.json('/app/upload/begin', announce(FX.k1, bytes, 'Synthetic server.pdf'));
  assert.deepEqual([r.ok, r.way, r.url], [true, 'SERVER', undefined]);
  const send = async (body) => {
    const data = new FormData();
    data.append('company_id', FX.k1);
    data.append('upload_id', r.upload_id);
    data.append('file', new File([body], 'Synthetic server.pdf', { type: 'application/pdf' }));
    return uma.json('/app/upload/send', data);
  };
  assert.match((await send(pdf('something else'))).text, /what arrived is not the file/);
  assert.equal((await send(bytes)).state, 'RECEIVED', lately());
  assert.ok(listed(await uma.get(inbox(FX.k1)), 'Synthetic server.pdf'));
  await admin.post('/app/admin/settings', { storage_mb: '500', upload_way: 'DIRECT' });
});

test('the sign-in leads straight to the page that was asked for and to no foreign address', async () => {
  const ask = async (path, more = '') => worker.fetch(new Request(`${ORIGIN}${path}`, { headers: { 'accept-language': 'en', cookie: more } }), env, ctx);
  const page = `/app/c/${FX.k1}/inbox?year=2026`;
  const t = await (await ask(page)).text();
  assert.ok(t.includes(`href="/app/signin?to=${encodeURIComponent(page)}"`));
  for (const [to, next] of [[page, page], ['https://elsewhere.example/', '/app/'], ['//elsewhere.example', '/app/']]) {
    const go = await ask(`/app/signin?to=${encodeURIComponent(to)}`);
    const c = jar(go);
    const back = google.agree(go.headers.get('location'), FX.uma_sub, { email: FX.uma_mail });
    const res = await ask(back, Object.entries(c).map(([k, v]) => `${k}=${v}`).join('; '));
    const text = await res.text();
    assert.equal(res.status, 200, plain(text));
    assert.equal(unescape(text.match(/http-equiv="refresh" content="0;url=([^"]*)"/)[1]), next);
    assert.ok(jar(res)['__Host-tfai_s'] && !plain(text).includes('Signed in'));
  }
  clock += 1;
});
