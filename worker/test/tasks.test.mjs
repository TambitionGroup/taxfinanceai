// WP-07 (FU-6, FU-12, FU-22, FU-23): the page AI tasks (task_view.js, web.js). The Worker runs unchanged in Node against an isolated
// synthetic instance set up by tests/test_wp07_tasks_web.py; the user has a web session, every page and form goes through
// tfai_web_call, and K3 decides. Synthetic companies and texts only.
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { after, test } from 'node:test';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { taskRefusal, tasksHtml } from '../src/task_view.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

const FX = JSON.parse(process.env.TFAI_WP07_FIXTURE ?? '{}');
const ORIGIN = 'https://tfai.test';
guardNetwork();

const pool = new pg.Pool({ connectionString: FX.dsn, max: 2 });
after(() => pool.end());
const B = FX.binding ?? {};
const worker = createWorker({ query: () => async (text, params) => (await pool.query(text, params)).rows, fetch: async (u) => { throw new Error(`unexpected outbound request ${String(u)}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret',
  INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest, SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head),
  DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const cookie = `__Host-tfai_s=${FX.token}`;
async function answer(res, status) {
  const t = await res.text();
  assert.equal(res.status, status, t.match(/<p class="notice[^>]*>[^<]*/)?.[0] ?? t.slice(t.indexOf('<main')).replace(/<[^>]*>/g, ' ').slice(0, 600));
  assert.ok(!t.includes('undefined') && !t.includes('[object') && !t.includes('NaN') && !t.includes('>null<') && !t.includes('"null"'), 'a value that is not there is shown');
  return t;
}
const open = async (path, status = 200, cid = FX.a) => answer(await worker.fetch(new Request(`${ORIGIN}/app/c/${cid}/${path}`, { headers: { cookie } }), env, ctx), status);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
// one form of a page as the browser sends it, with the values of `put` typed in
async function send(text, action, put = {}, status = 200, holds = '') {
  const f = [...text.matchAll(/<form method="post" action="([^"]*)">(.*?)<\/form>/gs)].find((m) => m[1] === action && m[2].includes(holds));
  assert.ok(f, `no form ${action}`);
  const list = [];
  for (const m of f[2].matchAll(/<input ([^>]*)>|<select [^>]*name="([^"]*)"[^>]*>(.*?)<\/select>/gs)) {
    if (m[2]) list.push([m[2], unescape((m[3].match(/<option [^>]*value="([^"]*)" selected>/) ?? m[3].match(/<option [^>]*value="([^"]*)"/))[1])]);
    else list.push([m[1].match(/name="([^"]*)"/)[1], unescape(m[1].match(/value="([^"]*)"/)?.[1] ?? '')]);
  }
  for (const k of Object.keys(put)) assert.ok(list.some(([n]) => n === k), `the form has no field ${k}`);
  return answer(await worker.fetch(new Request(`${ORIGIN}${action}`, { method: 'POST', body: new URLSearchParams(list.map(([k, v]) => [k, put[k] ?? v])).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx), status);
}
const said = (t) => unescape(t.match(/<p class="notice[^>]*>([^<]*)/)?.[1] ?? '');

test('a refusal is said in words with its reason and its code', () => {
  assert.equal(taskRefusal({ code: 'E-TASK-STALE', reason: 'VERSION' }), 'this is not possible with the task as it is now: it has changed meanwhile; look at it again (E-TASK-STALE)');
  assert.equal(taskRefusal({ code: 'E-INPUT-TEXT', field: 'evidence' }), 'write it in a few words: what you looked at (E-INPUT-TEXT)');
  assert.match(taskRefusal(undefined), /E-UNAVAILABLE/);
});

test('what waits for the user comes first; the menu and the Worklist lead to it', async () => {
  const t = await open('tasks');
  assert.ok(t.includes(`href="/app/c/${FX.a}/tasks" aria-current="page"`));
  const wait = t.slice(t.indexOf('What waits for you'), t.indexOf('id="list"'));
  for (const x of ['Which month first?', 'It is not known whether a step outside this system happened', 'Stopped: its time ran out']) assert.ok(wait.includes(x), x);
  const list = t.slice(t.indexOf('id="list"'), t.indexOf('id="packages"'));
  for (const x of ['Reconcile April', 'Look at the ledger export', 'Reconcile a month', 'In work', 'ChatGPT']) assert.ok(list.includes(x), x);
  const lines = t.slice(t.indexOf('id="instructions"'));
  assert.ok(lines.includes('Answer in three lines.') && lines.includes('All companies') && lines.includes('Work the bank account before the cards.') && lines.includes('This company'));
  assert.ok((await open('exceptions')).includes(`<a href="/app/c/${FX.a}/tasks">3 AI tasks wait for you</a>`));
  if (FX.out) writeFileSync(`${FX.out}/tasks.html`, t);
});

test('the page of one task shows all that the next assistant gets', async () => {
  const t = await open(`tasks?task=${FX.lost}`);
  for (const x of ['Look at the ledger export', 'Did these steps happen?', 'Put the export into the ledger folder', 'The connection broke', 'Taken over by another assistant', 'Claude', 'ChatGPT', 'Writing calls']) assert.ok(t.includes(x), x);
  const a = await open(`tasks?task=${FX.ask}`);
  for (const x of ['Read the first bill', 'Second bill', 'The date of bill 2', 'Page 1 line 10', 'Question to you']) assert.ok(a.includes(x), x);
  await open('tasks?task=x', 404);
  await open(`tasks?task=${crypto.randomUUID()}`, 404);
  await open(`tasks?task=${FX.ask}`, 404, FX.b);
  if (FX.out) writeFileSync(`${FX.out}/task.html`, t);
});

test('the answer opens the task again, once', async () => {
  const before = await open('tasks');
  assert.match(said(await send(before, '/app/tasks/answer', {}, 409)), /write it in a few words: answer \(E-INPUT-TEXT\)/);
  const t = await send(before, '/app/tasks/answer', { answer: 'April first' });
  assert.match(said(t), /^Your answer is recorded\. Tell your AI assistant: go on with task 1\.$/);
  assert.ok(t.includes('Ready to start') && t.includes('April first'));
  assert.match(said(await send(before, '/app/tasks/answer', { answer: 'May first' }, 409)), /E-TASK-STALE/);
});

test('a step of unknown outcome needs an outcome and what was looked at', async () => {
  let t = await open(`tasks?task=${FX.lost}`);
  assert.match(said(await send(t, '/app/tasks/step', { evidence: 'The file is in the folder' }, 409)), /choose how the step ended \(E-INPUT-STATE\)/);
  assert.match(said(await send(t, '/app/tasks/step', { state: 'DONE' }, 409)), /what you looked at \(E-INPUT-TEXT\)/);
  t = await send(t, '/app/tasks/step', { state: 'DONE', evidence: 'The file is in the folder' });
  assert.equal(said(t), 'It is recorded how the step ended.');
  assert.ok(!t.includes('Did these steps happen?') && t.includes('The file is in the folder'));
});

test('a task is stopped, and one whose time ran out is opened again', async () => {
  let t = await send(await open(`tasks?task=${FX.lost}`), '/app/tasks/stop', { reason: 'Not needed' });
  assert.match(said(t), /^The task is stopped\./);
  assert.ok(t.includes('Stopped by you') && t.includes('Not needed'));
  t = await send(await open(`tasks?task=${FX.late}`), '/app/tasks/restart');
  assert.match(said(t), /^The task is open again\./);
  assert.ok(!(await open('tasks')).includes('It is not known whether'));
});

test('a package that an assistant wrote shows its changes and is taken over by the user; the packages of the release in one press', async () => {
  let t = await open('tasks');
  const card = t.slice(t.indexOf('An AI assistant wrote this version'));
  assert.ok(card.includes('Work through the pay period in this order. Ask first.') && card.includes('<span>Most writing calls</span>: 50'));
  const csrf = unescape(t.match(/name="csrf" value="([^"]*)"/)[1]);
  const post = (path, body) => worker.fetch(new Request(`${ORIGIN}/app/tasks/${path}`, { method: 'POST', body: new URLSearchParams({ csrf, company_id: FX.a, ...body }).toString(),
    headers: { cookie, origin: ORIGIN, 'sec-fetch-site': 'same-origin', 'content-type': 'application/x-www-form-urlencoded' } }), env, ctx);
  assert.match(said(await answer(await post('skill', { skill_version_id: FX.draft, delta_sha256: '0'.repeat(64) }), 409)), /it has changed meanwhile/);
  assert.equal((await post('send', {})).status, 404);
  t = await send(t, '/app/tasks/skill');
  assert.equal(said(t), 'The package is tested and in use.');
  assert.ok(!t.includes('An AI assistant wrote this version'));
  t = await open('tasks', 200, FX.b);
  assert.ok(t.includes('Not in use yet') && t.includes('No task is open.'));
  t = await send(t, '/app/tasks/packages');
  assert.equal(said(t), 'The packages of this release are tested and in use.');
  assert.ok(!t.includes('Not in use yet'));
});

test('what an assistant or a document wrote cannot become part of the page', () => {
  const x = '"><script>1</script>';
  const t = { task_id: x, task_no: x, task_version: x, purpose: x, state: x, host_label: x, question: x, outcome: x, skill: { key: x }, period: { label: x }, budget: { calls_used: x }, unknown_operations: 1,
    checkpoint: { done: [x], answers: [{ question: x, answer: x }] }, sources: [{ file: x }], records: [{ object_type: x, state: x, needs_check: true }], operations: [{ key: x, what: x, state: 'UNKNOWN', result: x, evidence: x }], history: [{ at: x, event: x, host_label: x }] };
  const s = { skill_version_id: x, skill_key: x, version_no: x, status: 'DRAFT', spec: { kind: 'HOST', instructions: x, tools: [x], budget: { [x]: x } } };
  const all = [tasksHtml({ task: t }, x, x), tasksHtml({ list: { work_tasks: [t, { ...t, state: 'WAITING_OPERATOR' }] }, skills: { skills: [s, { ...s, status: 'ACTIVE' }] }, templates: { templates: [{ key: x, enabled: true, spec: s.spec }] }, deltas: { [x]: x },
    lines: { version: x, lines: [{ requirement_no: x, text: x, scope: x }] } }, x, x)];
  for (const { body } of all) assert.ok(!body.includes('<script'));
});
