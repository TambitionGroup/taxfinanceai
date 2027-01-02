// WP-11 (FU-60 to FU-63): the Calendar page (calendar_view.js, web.js), the daily run (app.js scheduled) and the Todoist sync
// (todoist.js). The Worker runs unchanged in Node against an isolated synthetic instance set up by
// tests/test_wp11_calendar_web.py; Todoist is a small imitation that answers the requests the Worker makes. No real token,
// company or task.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { calendarRefusal } from '../src/calendar_view.js';
import { syncTodoist, taskOf } from '../src/todoist.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP11_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
const TOKEN = 'synthetic-todoist-token-0011';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
const backup = new pg.Pool({ connectionString: FX.backup, max: 2 });
after(async () => { await pool.end(); await backup.end(); });

// ------------------------------------------------------------------------------------------- the imitation of Todoist
const todo = { projects: [{ id: 'p0', name: 'Private' }], sections: [], tasks: [{ id: 't0', project_id: 'p0', content: 'Buy milk', description: '', due: null }], notes: [], seen: new Map(), requests: [], n: 0, fail: null, page: 200 };
const id = () => { todo.n += 1; return `x${todo.n}`; };
const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
function carryOut(commands) {
  const map = {};
  const status = {};
  for (const c of commands) {
    const a = Object.fromEntries(Object.entries(c.args).map(([k, v]) => [k, typeof v === 'string' && v in map ? map[v] : v]));
    if (!todo.seen.has(c.uuid)) {
      const made = {};
      const task = todo.tasks.find((t) => t.id === (a.id ?? a.item_id));
      if (c.type === 'project_add') todo.projects.push({ id: made[c.temp_id] = id(), name: a.name });
      else if (c.type === 'section_add') todo.sections.push({ id: made[c.temp_id] = id(), name: a.name, project_id: a.project_id });
      else if (c.type === 'item_add') todo.tasks.push({ id: made[c.temp_id] = id(), project_id: a.project_id, section_id: a.section_id, content: a.content, description: a.description, due: a.due, added_at: `2026-01-10T15:00:${String(todo.n % 60).padStart(2, '0')}Z` });
      else if (c.type === 'item_update') Object.assign(task, { content: a.content, description: a.description, due: a.due });
      else if (c.type === 'item_close') task.completed_at = '2026-01-10T15:00:00.000000Z';
      else if (c.type === 'item_uncomplete') task.completed_at = null;
      else if (c.type === 'note_add') todo.notes.push([a.item_id, a.content]);
      else assert.fail(c.type);
      todo.seen.set(c.uuid, made);
    }
    Object.assign(map, todo.seen.get(c.uuid));
    status[c.uuid] = 'ok';
  }
  return { sync_status: status, temp_id_mapping: map, sync_token: 's', full_sync: false };
}
async function todoist(input, init = {}) {
  const u = new URL(String(input));
  assert.equal(u.origin, 'https://api.todoist.com');
  assert.equal(new Headers(init.headers).get('authorization'), `Bearer ${TOKEN}`);
  assert.ok(!String(input).includes(TOKEN) && !String(init.body ?? '').includes(TOKEN));
  const path = u.pathname.replace('/api/v1/', '');
  todo.requests.push(path);
  if (todo.fail?.at === path) {
    const f = todo.fail;
    todo.fail = null;
    if (f.done) carryOut(JSON.parse(new URLSearchParams(init.body).get('commands')));
    if (f.lost) throw new TypeError('connection reset');
    return json({ error: 'synthetic' }, f.status);
  }
  if (path === 'sync') {
    assert.equal(init.method, 'POST');
    return json(carryOut(JSON.parse(new URLSearchParams(init.body).get('commands'))));
  }
  assert.ok((init.method ?? 'GET') === 'GET' && Number(u.searchParams.get('limit')) <= 200);
  const project = u.searchParams.get('project_id');
  const all = { projects: () => todo.projects, sections: () => todo.sections.filter((s) => s.project_id === project), tasks: () => todo.tasks.filter((t) => t.project_id === project && !t.completed_at),
    'tasks/completed/by_completion_date': () => {
      const [since, until] = ['since', 'until'].map((k) => Date.parse(u.searchParams.get(k)));
      assert.ok(until > since && until - since <= 92 * 86_400_000);
      return todo.tasks.filter((t) => t.project_id === project && t.completed_at && Date.parse(t.completed_at) >= since && Date.parse(t.completed_at) < until);
    } }[path];
  assert.ok(all, path);
  const from = Number(u.searchParams.get('cursor') ?? 0);
  const rows = all();
  return json({ [path.startsWith('tasks/completed') ? 'items' : 'results']: rows.slice(from, from + todo.page), next_cursor: from + todo.page < rows.length ? String(from + todo.page) : null });
}

// ------------------------------------------------------------------------------------------------------- the Worker
const B = FX.binding ?? {};
const worker = createWorker({ query: () => async (text, params) => (await pool.query(text, params)).rows, backupQuery: () => async (text, params) => (await backup.query(text, params)).rows,
  fetch: todoist, now: () => Date.parse('2026-01-10T15:00:30Z') });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret', TODOIST_TOKEN: TOKEN,
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const CSRF = createHash('sha256').update(`csrf:${FX.token}`, 'utf8').digest('hex');
const cookie = `__Host-tfai_s=${FX.token}`;
let last = '';
async function answer(res, status) {
  last = await res.text();
  assert.equal(res.status, status, last.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? last.slice(0, 600));
  assert.ok(!last.includes(TOKEN));
  return last;
}
const page = async (status = 200, lang = '') => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${FX.a}/calendar`, { headers: { cookie: cookie + lang } }), env, ctx), status);
const post = async (action, values = {}, status = 200, over = {}) => answer(await worker.fetch(new Request(`${ORIGIN}/app/calendar/${action}`, { method: 'POST',
  body: new URLSearchParams({ csrf: CSRF, company_id: FX.a, ...values }).toString(), headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), { ...env, ...over }, ctx), status);
const said = (t) => t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '';
const card = (t, due) => t.split('<section class="card"').find((x) => x.includes(`<strong class="nb">${due}</strong>`)) ?? '';
const idOf = (c) => c.match(/name="deadline_id" value="([0-9]+)"/)[1];

test('only a task with a key or an association is handed to the database, without its text', () => {
  const t = { id: 7, content: 'Private', description: 'Nothing', section_id: null, due: { date: '2026-02-01T10:00:00' } };
  assert.equal(taskOf(t, new Set()), null);
  assert.deepEqual(taskOf(t, new Set(['7'])), { id: '7', section: null, key: null, due: '2026-02-01', done: null, added: null });
  assert.deepEqual(taskOf({ ...t, description: 'TFAI-DL-12\nmore', section_id: 's' }, new Set()), { id: '7', section: 's', key: '12', due: '2026-02-01', done: null, added: null });
  assert.equal(taskOf({ ...t, description: 'see TFAI-DL-12' }, new Set()), null);
  assert.match(calendarRefusal({ code: 'E-CALENDAR-STATE', field: 'deadline_id' }), /^this deadline is not in a state that allows it: deadline$/);
});

test('an empty calendar is filled by the user and shows each day with its source', async () => {
  let t = await page();
  assert.ok(t.includes(`href="/app/c/${FX.a}/calendar" aria-current="page"`) && t.includes('No deadline is stored yet. Update the calendar.') && t.includes('What the settings and records change'));
  t = await post('update');
  assert.match(said(t), /^The calendar is up to date\. New: [0-9]+\. Changed: 0\. Done: 0\.$/);
  const c = card(t, '2026-01-31');
  assert.ok(c.includes('GST/HST return and payment') && c.includes('2025-10-01 to 2025-12-31') && c.includes('in 21 days') && c.includes('on time until 2026-02-02') && c.includes('https://www.canada.ca/en/'));
  assert.equal(said(await post('update')), 'The calendar is up to date. Nothing changed.');
  assert.ok(t.includes('Does not apply') && t.includes('No dividends or interest paid'));
});

test('a deadline is marked as done and opened again', async () => {
  let t = await page();
  const d = idOf(card(t, '2026-02-28'));
  assert.match(said(await post('mark', { deadline_id: d, done: 'true', day: '2026-02-01' }, 409)), /^Not done: this entry is not right: day\.$/);
  t = await post('mark', { deadline_id: d, done: 'true', day: '2026-01-09', reason: 'Handed in by the CPA' });
  assert.equal(said(t), 'The deadline is marked as done.');
  assert.ok(t.includes('marked by you') && card(t, '2026-02-28') === '');
  t = await post('mark', { deadline_id: d, done: 'false' });
  assert.equal(said(t), 'The deadline is marked as not done.');
  assert.ok(card(t, '2026-02-28').includes('<span translate="no">Handed in by the CPA</span>') && card(t, '2026-02-28').includes('<span>Opened again by the user.</span>'));
});

test('the Home page names the deadlines of the next 30 days', async () => {
  const t = await answer(await worker.fetch(new Request(`${ORIGIN}/app/?company=${FX.a}&on=due`, { headers: { cookie } }), env, ctx), 200);
  assert.match(t, /[1-9] deadlines? (is|are) in the next 30 days/);
  assert.ok(t.includes('GST/HST return and payment') && t.includes('due 2026-01-31') && t.includes('in 21 days') && t.includes(`href="/app/c/${FX.a}/calendar"`));
});

test('the sync is off until the user turns it on; then every deadline has one task', async () => {
  assert.equal(said(await post('sync', {}, 409)), 'No company has the Todoist sync turned on.');
  assert.match(said(await post('set', { remind_days: '30, x', todoist: 'true' }, 409)), /days before/);
  let t = await post('set', { remind_days: '45 14, 1', todoist: 'true' });
  assert.equal(said(t), 'The settings of the calendar are saved.');
  assert.ok(t.includes('value="45, 14, 1"') && t.includes('Not synced yet.'));
  assert.equal(todo.requests.length, 0);
  assert.equal(said(await post('sync', {}, 409, { TODOIST_TOKEN: '' })), 'Todoist is not connected.');
  todo.page = 5;  // every list comes in several pages
  // the answer to the first request is lost although everything was carried out: the next run finds each task by its key
  todo.fail = { at: 'sync', lost: true, done: true };
  assert.match(said(await post('sync', {}, 409)), /^The result of a change is not known yet\./);
  assert.ok(todo.tasks.length > 5);
  t = await post('sync');
  assert.equal(said(t), 'Todoist and the calendar agree.');
  assert.match(t, /Last complete sync 2026-01-10 10:00\./);
  const open = t.split('<section class="card"').length - 1;
  const mine = todo.tasks.filter((x) => x.project_id !== 'p0');
  assert.equal(mine.length, open);
  assert.deepEqual([todo.projects.map((p) => p.name), todo.sections.map((s) => s.name)], [['Private', 'TaxFinanceAI'], ['S-WEB']]);
  assert.equal(todo.tasks.find((x) => x.id === 't0').content, 'Buy milk');
  const n = todo.seen.size;
  for (let i = 0; i < 3; i += 1) assert.equal(said(await post('sync')), 'Todoist and the calendar agree.');
  assert.equal(todo.seen.size, n);
});

test('the daily run brings a completion back; a changed day comes from the page of the CRA only', async () => {
  const [a, b] = todo.tasks.filter((x) => x.project_id !== 'p0');
  a.completed_at = '2026-01-10T14:00:00.000000Z';
  b.due = { date: '2026-06-06' };
  await worker.scheduled({ scheduledTime: Date.parse('2026-01-11T10:00:00Z') }, env, ctx);
  const t = await page();
  assert.ok(t.includes('completed in Todoist'));
  assert.ok(b.due.date !== '2026-06-06' && todo.notes.some(([i, c]) => i === b.id && /kept by TaxFinanceAI/.test(c)));
});

test('each failure says what it is and changes no deadline', async () => {
  const before = (await page()).split('<section class="card"').length;
  for (const [fail, text] of [[{ at: 'projects', status: 401 }, 'Todoist refused the connection.'], [{ at: 'tasks', status: 429 }, 'Too many requests.'], [{ at: 'sections', status: 503 }, 'Todoist was not reached.'], [{ at: 'projects', lost: true }, 'Todoist was not reached.']]) {
    todo.fail = fail;
    assert.ok(said(await post('sync', {}, 409)).startsWith(text), text);
    assert.ok(last.includes(text) && last.split('<section class="card"').length === before);
  }
});

test('a lost answer of a write, a refused command and a busy lock', async () => {
  const commands = [{ type: 'item_add', uuid: 'u1', temp_id: 'task-1', args: { content: 'x', project_id: 'p', section_id: 's' } }];
  const steps = [];
  const step = (answers) => async (name, p) => { steps.push([name, p]); return answers[name]; };
  const run = { ok: true, run: 'r', project_id: 'p', project_name: 'TaxFinanceAI', tasks: [], done_since: '2026-01-09T00:00:00Z' };
  const http = (sync) => async (u) => { const path = new URL(u).pathname; return path.endsWith('/sync') ? sync() : json(path.includes('completed') ? { items: [] } : { results: path.endsWith('/projects') ? [{ id: 'p', name: 'TaxFinanceAI' }] : [] }); };
  const go = (sync, answers = {}) => { steps.length = 0; return syncTodoist({ step: step({ BEGIN: run, PLAN: { ok: true, commands, more: false }, RESULT: { ok: true, end: 'OK' }, FAILED: { ok: true, end: 'SYNC_FAILED' }, ...answers }), token: 'x', by: 'USER', fetchImpl: http(sync), now: () => Date.parse('2026-01-10T00:00:00Z') }); };
  for (const [sync, reason] of [[() => { throw new TypeError('reset'); }, 'UNKNOWN_OUTCOME'], [() => json({}, 502), 'UNKNOWN_OUTCOME'], [() => new Response('<html>', { status: 200 }), 'UNKNOWN_OUTCOME'], [() => json({}), 'UNKNOWN_OUTCOME'],
    [() => json({}, 401), 'AUTH'], [() => json({}, 429), 'RATE_LIMIT'], [() => json({}, 400), 'REFUSED'], [() => new Response(null, { status: 302 }), 'REFUSED']]) {
    assert.deepEqual(await go(sync), { end: 'SYNC_FAILED', reason });
    assert.deepEqual(steps.at(-1), ['FAILED', { run: 'r', reason }]);
  }
  await go(() => json({ sync_status: { u1: { error_code: 22, error: 'Item not found' } }, temp_id_mapping: {} }));
  assert.deepEqual(steps.at(-1), ['RESULT', { run: 'r', status: { u1: 'refused' }, ids: {}, more: false }]);
  assert.deepEqual(await go(() => json({}), { BEGIN: { ok: false, code: 'BUSY' } }), { busy: true });
  // a plan that never ends stops after five rounds
  const all = { sync_status: { u1: 'ok' }, temp_id_mapping: { 'task-1': 't' } };
  let left = 0;
  const endless = await syncTodoist({ step: async (name, p) => { if (name === 'RESULT') { left += 1; return p.more ? { ok: true, go_on: true } : { ok: true, end: 'OK' }; } return name === 'BEGIN' ? run : { ok: true, commands, more: true }; }, token: 'x', by: 'DAILY', fetchImpl: http(() => json(all)), now: () => Date.parse('2026-01-10T00:00:00Z') });
  assert.deepEqual([endless.end, left], ['OK', 5]);
});

test('without the backup login the page works and only the sync is not available', async () => {
  const w = createWorker({ query: () => async (text, params) => (await pool.query(text, params)).rows, backupQuery: () => null, fetch: async () => assert.fail('no request') });
  await w.scheduled({}, env, ctx);
  const res = await w.fetch(new Request(`${ORIGIN}/app/calendar/sync`, { method: 'POST', body: new URLSearchParams({ csrf: CSRF, company_id: FX.a }).toString(), headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx);
  assert.match(await answer(res, 409), /The sync is not available now/);
  await page();
  if (FX.out) writeFileSync(FX.out, last);
});
