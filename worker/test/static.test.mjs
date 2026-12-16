// W-11: the Worker sources make no outbound request other than the Google token exchange; the database
// driver is the Neon client. No secret is committed in wrangler.toml. H-2 §1, §12: no object store, no
// Google Drive API and no Drive credential in the Worker.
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
  assert.deepEqual(uses.sort(), ['app.js:47', 'google.js:24'].sort(), uses.join(', '));
});
test('wrangler.toml holds no secret values', () => {
  const t = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  for (const k of ['DATABASE_URL', 'GOOGLE_CLIENT_SECRET', 'DAILY_LOG_URL']) {
    assert.doesNotMatch(t, new RegExp(`^\\s*${k}\\s*=`, 'm'), k);
  }
});
test('H-2 §12: no R2 binding, R2 secret, presigning library or Drive API anywhere in the Worker', () => {
  const t = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  assert.doesNotMatch(t, /r2_buckets|R2_|BLOBS|TICKET_SECRET/);
  const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  assert.ok(!('aws4fetch' in (pkg.dependencies ?? {})));
  for (const f of readdirSync(dir)) {
    const src = readFileSync(new URL(f, dir), 'utf8');
    assert.doesNotMatch(src, /aws4fetch|BLOBS|R2_|googleapis\.com\/drive|drive\.readonly|drive\.file/, f);
  }
});
