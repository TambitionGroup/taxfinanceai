// W-11: the Worker sources make no outbound request other than the Google token exchange; the database
// driver and R2 are bindings or the Neon client. No secret is committed in wrangler.toml.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

const dir = new URL('../src/', import.meta.url);
test('fetch is used only for the Google token endpoint', () => {
  const uses = [];
  for (const f of readdirSync(dir)) {
    const src = readFileSync(new URL(f, dir), 'utf8');
    for (const m of src.matchAll(/(?<![.\w])(?<!async )fetch(Impl)?\s*\(/g)) uses.push(`${f}:${src.slice(0, m.index).split('\n').length}`);
    assert.doesNotMatch(src, /\beval\s*\(|new Function\s*\(/, f);
  }
  assert.deepEqual(uses.sort(), ['app.js:28', 'google.js:23'].sort(), uses.join(', '));
});
test('wrangler.toml holds no secret values', () => {
  const t = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  for (const k of ['DATABASE_URL', 'GOOGLE_CLIENT_SECRET', 'TICKET_SECRET', 'R2_SECRET_ACCESS_KEY']) {
    assert.doesNotMatch(t, new RegExp(`^\\s*${k}\\s*=`, 'm'), k);
  }
});
