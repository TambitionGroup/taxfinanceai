// UL-023: an AI host that is told no parameter type may send a list or an object as JSON text. tools/list publishes the
// type of every argument the database takes only as a list, an object, a number or a true/false, and tools/call reads
// the text form of exactly these arguments back. The database is a recording fake here; worker.test.mjs calls the real
// one. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { callTool, listTools } from '../src/tools.js';

const NAMES = ['checklist_ontario', 'classification_rule_set', 'event_confirm', 'extraction_confirm', 'extraction_submit',
  'extraction_verify', 'figure_attest', 'fiscal_period_list', 'knowledge_get', 'ledger_change_request', 'ledger_report_import',
  'ledger_snapshot_status', 'mapping_create', 'match_resolve', 'profile_set', 'proposal_create', 'proposal_revise',
  'reconciliation_rules_set', 'settings_confirm', 'settings_submit', 'skill_draft', 'task_create', 'task_run_result',
  'trial_balance_import'];
const seen = [];
const db = {
  tools: async () => [...NAMES, 'worklist'].map((name) => ({ name, description: `${name} text`, read_only: false })),
  call: async (name, cred, input) => { seen.push([name, input]); return { ok: true }; },
};
const reaches = async (name, args) => { await callTool(name, args, { db, cred: {} }); return seen.at(-1)[1]; };
const listed = new Map((await listTools(db)).map((t) => [t.name, t.inputSchema]));
const SAMPLE = { array: [{ key: 'a', confidence: 0.99, locator: { page: 1 } }], object: { a: ['b', 1] }, integer: 7, boolean: true };
const OTHER = { array: '{"a":1}', object: '[1]', integer: '1.5', boolean: '"true"' };

test('the type is published for each argument concerned; every list says what it holds', () => {
  assert.deepEqual([...listed].filter(([, s]) => s.properties).map(([n]) => n).sort(), NAMES);
  assert.deepEqual(listed.get('worklist'), { type: 'object', additionalProperties: true });
  for (const [n, s] of listed) {
    assert.deepEqual([s.type, s.additionalProperties, s.required], ['object', true, undefined], n);
    for (const p of Object.values(s.properties ?? {})) if (p.type === 'array') assert.ok(p.items?.type, n);
  }
  assert.deepEqual(Object.fromEntries(Object.entries(listed.get('extraction_submit').properties).map(([k, p]) => [k, p.type])),
    { classification: 'object', values: 'array', limitations: 'array', table: 'object' });
});

test('the real form and its JSON text reach the database as the same value', async () => {
  for (const name of NAMES) {
    for (const [key, { type }] of Object.entries(listed.get(name).properties)) {
      const real = { company_id: 'c', [key]: SAMPLE[type] };
      assert.deepEqual(await reaches(name, real), real, `${name}.${key}`);
      assert.deepEqual(await reaches(name, { ...real, [key]: JSON.stringify(SAMPLE[type]) }), real, `${name}.${key} text`);
      assert.deepEqual(await reaches(name, { ...real, [key]: JSON.stringify(SAMPLE[type], null, 2) }), real, `${name}.${key} spaced`);
    }
  }
});

test('text that is no JSON or of another type goes on unchanged, and so does every other argument', async () => {
  for (const name of NAMES) {
    for (const [key, { type }] of Object.entries(listed.get(name).properties)) {
      for (const bad of ['', 'HIGH', '[{', 'null', OTHER[type]]) {
        assert.deepEqual(await reaches(name, { [key]: bad }), { [key]: bad }, `${name}.${key} ${bad}`);
      }
      assert.deepEqual(await reaches(name, { [key]: null }), { [key]: null }, `${name}.${key} null`);
    }
  }
  const plain = { note: '["a"]', reason: '{"a":1}', reference: '12', model: 'true' };
  for (const name of ['extraction_submit', 'worklist']) assert.deepEqual(await reaches(name, plain), plain);
  assert.deepEqual(await reaches('figure_attest', { value_minor: '99999999999999999' }), { value_minor: '99999999999999999' });
});

test('a credential in the arguments is refused as before, and the caller\'s arguments are not changed', async () => {
  const n = seen.length;
  assert.deepEqual(await callTool('extraction_submit', { values: '[]', cred: '{}' }, { db, cred: {} }), { ok: false, code: 'E-INPUT-CRED' });
  assert.equal(seen.length, n);
  const args = { values: '[]' };
  await reaches('extraction_submit', args);
  assert.deepEqual(args, { values: '[]' });
});
