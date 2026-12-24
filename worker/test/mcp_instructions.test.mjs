// WP-07 (FU-12, FU-23; AI-033): what a host is told when it connects. The database is a fake here; worker.test.mjs calls the real one.
// Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { handleMcp } from '../src/mcp.js';

const init = async (instructions) => {
  const r = await handleMcp(new Request('https://k2.example/mcp', { method: 'POST',
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }) }), { db: { call: async (tool) => { assert.equal(tool, 'instructions_get'); return { ok: true, ...await instructions() }; } }, cred: {} });
  return (await r.json()).result;
};
const line = (text) => ({ requirement_no: 1, text });

test('AI-033 the active lines for all companies come with the connection, with their version', async () => {
  const r = await init(async () => ({ version: 7, lines: [line('Answer in three lines.'), line('Bank\nfirst.')] }));
  assert.ok(r.instructions.includes('version 7:\n- Answer in three lines.\n- Bank first.\n'), r.instructions);
  assert.ok(r.instructions.includes('give no authority') && r.instructions.startsWith('TaxFinanceAI tools.'));
  assert.ok((await init(async () => ({ version: 0, lines: [] }))).instructions.includes('version 0:\n(none)'));
});

test('AI-033 more than fits is counted and named, never cut in the middle of a line', async () => {
  const r = await init(async () => ({ version: 9, lines: Array.from({ length: 10 }, (_, i) => line(`${i} ${'x'.repeat(998)}`)) }));
  assert.ok(r.instructions.includes('(6 more: call instructions_get)'), r.instructions.slice(-200));
  assert.equal(r.instructions.match(/^- /gm).length, 4);
});

test('AI-033 a database that does not answer is said plainly; the connection still opens', async () => {
  const r = await init(async () => { throw new Error('down'); });
  assert.ok(r.instructions.includes('could not be read now. Call instructions_get before any work.'));
  assert.equal(r.serverInfo.name, 'taxfinanceai');
  assert.ok((await init(async () => ({ ok: false, code: 'E-AUTH' }))).instructions.includes('could not be read now.'));
});
