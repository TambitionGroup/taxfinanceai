// What the tests of the platform share (platform*.test.mjs): the Worker unchanged in Node against an isolated synthetic instance (tests/platform_world.py), Google
// as fake_google.mjs, and four people: the administrator, a CPA, and the users of two companies of this CPA. Synthetic values only.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { after } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { FakeKV, guardNetwork } from './fakes.mjs';
import { FakeGoogle } from './fake_google.mjs';

export const FX = JSON.parse(process.env.TFAI_PLATFORM_FIXTURE ?? '{}');
export const ORIGIN = 'https://tfai.test';
const CLIENT = 'tfai-test.apps.example';
guardNetwork();

const app = new pg.Pool({ connectionString: FX.dsn, max: 4 });
const jobs = new pg.Pool({ connectionString: FX.backup, max: 2 });
after(() => Promise.all([app.end(), jobs.end()]));
const B = FX.binding ?? {};
export const google = new FakeGoogle(CLIENT);
let clock = Date.now();
export const pass = (ms) => { clock += ms; };
// the AI service, when a test has one: (body, request) -> Response
export const service = { answer: null };
const reach = (u, init) => (new URL(String(u)).origin === 'https://api.anthropic.com' && service.answer ? service.answer(new URL(String(u)), init) : google.fetch(u, init));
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
export const lately = () => ` [${trouble.slice(-6).join(' | ')}]`;
export const worker = createWorker({ query: asked(app), backupQuery: asked(jobs),
  fetch: reach, wait: async () => {}, now: () => clock });
export const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: CLIENT, GOOGLE_CLIENT_SECRET: 'google-secret', STORE_KEY: 'ab'.repeat(32), AI_KEY: 'synthetic-platform-key',
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const later = [];
export const ctx = { waitUntil(p) { later.push(p); }, passThroughOnException() {} };
export const settled = async () => { while (later.length) await later.shift(); };
// the waiting jobs of the storage, as the schedule of the Worker runs them
export const work = async (at = '2026-07-01T14:00:00Z', times = 4, cron = '0 * * * *') => {
  for (let n = 0; n < times; n += 1) await worker.scheduled({ scheduledTime: Date.parse(at), cron }, env, ctx);
  await settled();
};

export const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
export const plain = (t) => unescape(t.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
export const sha = (b) => createHash('sha256').update(b).digest('hex');
export const jar = (res) => Object.fromEntries((res.headers.getSetCookie?.() ?? []).map((x) => x.split(';')[0].split(/=(.*)/s).slice(0, 2)));
export function user(token) {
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
export const admin = user(FX.admin);
export const cpa = user(FX.ada);
export const uma = user(FX.uma);
export const uri = user(FX.uri);
export const pdf = (t) => new TextEncoder().encode(`%PDF-1.4 synthetic ${t}`);
export const announce = (company, bytes, name, more = {}) => ({ company_id: company, year: '2026', kind: 'INVOICE_EXPENSE', name, size: String(bytes.length), sha256: sha(bytes), ...more });
// a file on the way that the script of the page takes
export async function upload(u, company, bytes, name, more = {}) {
  const r = await u.json('/app/upload/begin', announce(company, bytes, name, more));
  assert.ok(r.ok && r.state === 'OPEN' && r.url, JSON.stringify({ ...r, url: undefined }));
  assert.equal((await google.fetch(r.url, { method: 'PUT', body: bytes })).status, 200);
  const f = await u.json('/app/upload/finish', { company_id: company, upload_id: r.upload_id });
  assert.deepEqual([f.ok, f.state], [true, 'RECEIVED'], f.text);
}
export const listed = (t, name) => t.match(new RegExp(`href="(/app/c/[^"]*/file/pf_[0-9a-f]{32})"[^>]*>${name}</a>`))?.[1];
export const inbox = (company, more = '') => `/app/c/${company}/inbox?year=all${more}`;
export async function connect(purpose, sub, more) {
  const res = await admin.raw('/app/drive/connect', { body: { purpose } });
  assert.equal(res.status, 303);
  const to = res.headers.get('location');
  const back = google.agree(to, sub, more);
  const browser = jar(res);
  return { to, back, browser, finish: async () => admin.raw(`${back}&go=1`, { more: browser }) };
}

// both accounts of the platform, as the administrator connects them
export async function connected() {
  for (const [purpose, sub] of [['FILES', 'store'], ['BACKUP', 'copies']]) {
    const res = await (await connect(purpose, sub)).finish();
    assert.equal(res.status, 200, plain(await res.text()) + lately());
    await settled();
  }
}
// the hidden values of the form of a page that goes to this address, and nothing else of it
export function formOf(page, action, holds = '') {
  const f = [...page.matchAll(/<form [^>]*action="([^"]*)"[^>]*>(.*?)<\/form>/gs)].find((m) => m[1] === action && m[2].includes(holds));
  assert.ok(f, `no form ${action} ${holds}`);
  return Object.fromEntries([...f[2].matchAll(/<input type="hidden" name="([^"]*)" value="([^"]*)"/g)].map((m) => [m[1], unescape(m[2])]).filter(([k]) => k !== 'csrf'));
}
