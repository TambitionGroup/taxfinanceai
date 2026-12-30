// W-11: the Worker sources make no outbound request other than the Google token exchange; the database
// driver is the Neon client. No secret is committed in wrangler.toml. H-2 §1, §12: no object store, no
// Google Drive API and no Drive credential outside drive.js, store.js and seal.js (the Drive of the platform, step 6).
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
  // WP00-REV-002: the platform fetch is called only by the egress allowlist; the Google exchange and the WP-02 wake-up
  // of the agent's Apps Script web app (intake.js, FU-2 step 1) Todoist (todoist.js, WP-11), the push services (push.js) the rates of the Bank of Canada (rates.js) and the Drive of the platform
  // (drive.js, store.js; step 6) and the owner's Outlook mailbox (outlook.js; step 7) get the guarded fetch. system_ai.js gives it to the SDK of the AI service and calls no fetch itself
  assert.deepEqual(uses.sort(), ['drive.js:35', 'drive.js:63', 'egress.js:91', 'google.js:25', 'intake.js:61', 'outlook.js:47', 'outlook.js:152', 'push.js:64', 'rates.js:20', 'store.js:48', 'todoist.js:32'].sort(), uses.join(', '));
});
test('WP00-REV-002: only egress.js refers to the global fetch; the entry point and the database driver are guarded', () => {
  for (const f of readdirSync(dir)) {
    if (f === 'egress.js') continue;
    const src = readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1');
    assert.doesNotMatch(src, /(?<![.\w$-])(?<!async )fetch\b(?!\s*:)(?!Impl)|globalThis/, f);
  }
  assert.match(readFileSync(new URL('index.js', dir), 'utf8'), /^installGlobalEgress\(\);\nexport default createWorker\(\);$/m);
  assert.match(readFileSync(new URL('db.js', dir), 'utf8'), /^neonConfig\.fetchFunction = egressFetch;$/m);
  assert.match(readFileSync(new URL('app.js', dir), 'utf8'),
    /const fetchImpl = deps\.fetch \? guardedFetch\(deps\.fetch\) : egressFetch;/);
});
test('wrangler.toml holds no secret values', () => {
  const t = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  for (const k of ['DATABASE_URL', 'BACKUP_DATABASE_URL', 'GOOGLE_CLIENT_SECRET', 'DAILY_LOG_URL', 'SIN_KEY', 'TODOIST_TOKEN', 'PUSH_KEY', 'STORE_KEY', 'AI_KEY', 'MS_CLIENT_ID', 'MS_CLIENT_SECRET', 'MS_SECRET_ENDS']) {
    assert.doesNotMatch(t, new RegExp(`^\\s*${k}\\s*=`, 'm'), k);
  }
});
test('H-2 §12: no R2 binding, R2 secret or presigning library anywhere in the Worker; the Drive of the platform (OD-168) is reached by drive.js alone, with the narrow permission', () => {
  const t = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  assert.doesNotMatch(t, /r2_buckets|R2_|BLOBS|TICKET_SECRET/);
  const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  assert.ok(!('aws4fetch' in (pkg.dependencies ?? {})));
  for (const f of readdirSync(dir)) {
    const src = readFileSync(new URL(f, dir), 'utf8');
    assert.doesNotMatch(src, /aws4fetch|BLOBS|R2_|drive\.readonly|auth\/drive(?!\.file')/, f);
    if (f !== 'drive.js') assert.doesNotMatch(src, /googleapis\.com\/(auth\/)?drive|drive\.file/, f);
  }
});
test('WP-14 FU-40: the key of the employee numbers is named in sin.js alone; app.js gets the encrypting half, backup.js the other', () => {
  const of = (re) => readdirSync(dir).filter((f) => re.test(readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1')));
  assert.deepEqual(of(/'SIN_KEY'/), ['sin.js']);
  assert.deepEqual(of(/\bsealer\b/), ['app.js', 'sin.js']);
  assert.deepEqual(of(/\bopenSins\b/), ['backup.js', 'sin.js', 'store.js']);  // store.js writes the pay slips of a company whose files lie in the Drive of the platform
  assert.doesNotMatch(readFileSync(new URL('web.js', dir), 'utf8'), /openSins|STORE_KEY|platformStore/);
});
test('WP-11 FU-63: the token of Todoist is read in app.js alone, taken from every handler, and used in todoist.js alone', () => {
  const src = (f) => readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1');
  const of = (re) => readdirSync(dir).filter((f) => re.test(src(f)));
  assert.deepEqual(of(/'TODOIST_TOKEN'/), ['todoist.js']);
  assert.deepEqual(of(/TODOIST_SECRET/), ['app.js', 'backup.js', 'todoist.js']);
  assert.match(src('backup.js'), /delete out\[TODOIST_SECRET\];/);
  assert.equal(src('app.js').match(/TODOIST_SECRET\]/g).length, 1);
  assert.deepEqual(of(/api\.todoist\.com/), ['egress.js', 'todoist.js']);
  assert.equal(src('todoist.js').match(/\$\{token\}/g).length, 1);
});
test('the key of the notifications is read in app.js alone, taken from every handler, and used in push.js alone; the pages get its public half', () => {
  const src = (f) => readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1');
  const of = (re) => readdirSync(dir).filter((f) => re.test(src(f)));
  assert.deepEqual(of(/'PUSH_KEY'/), ['push.js']);
  assert.deepEqual(of(/PUSH_SECRET/), ['app.js', 'backup.js', 'push.js']);
  assert.match(src('backup.js'), /delete out\[PUSH_SECRET\];/);
  assert.match(src('app.js'), /notifyKey: pushKey\(workerEnv\[PUSH_SECRET\]\)\?\.publicKey \?\? null/);
  assert.equal(src('app.js').match(/PUSH_SECRET\]/g).length, 3);
});
test('step 6: the key of the AI service is taken from every handler and read in system_ai.js alone; the pages learn only whether there is one', () => {
  const src = (f) => readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1');
  const of = (re) => readdirSync(dir).filter((f) => re.test(src(f)));
  assert.deepEqual(of(/\bAI_KEY\b/), ['backup.js', 'system_ai.js']);
  assert.deepEqual(of(/\bAI_SECRET\b/), ['app.js', 'system_ai.js']);
  assert.match(src('backup.js'), /delete out\.AI_KEY;/);
  assert.match(src('app.js'), /aiReady: Boolean\(String\(workerEnv\[AI_SECRET\] \?\? ''\)\.trim\(\)\)/);
  assert.deepEqual(of(/api\.anthropic\.com/), ['egress.js', 'system_ai.js']);  // the list of allowed hosts, and the one caller
  assert.deepEqual(of(/from '@anthropic-ai\/sdk'/), ['system_ai.js']);
  assert.match(src('system_ai.js'), /fetch: fetchImpl/);
  for (const f of readdirSync(dir)) assert.doesNotMatch(src(f), /\bclaude-(opus|sonnet|haiku|fable)/, `${f}: a model is a setting of the administrator`);
});
test('step 7 (OD-206): the registration at Microsoft is named and read in outlook.js alone and taken from every handler; the mailbox can only be read', () => {
  const src = (f) => readFileSync(new URL(f, dir), 'utf8').replace(/(^|\s)\/\/ .*$/gm, '$1');
  const of = (re) => readdirSync(dir).filter((f) => re.test(src(f)));
  assert.deepEqual(of(/\bMS_(CLIENT|SECRET)_/), ['outlook.js']);
  assert.deepEqual(of(/OUTLOOK_SECRETS/), ['backup.js', 'outlook.js']);  // backup.js takes them from the environment of the pages and tools
  assert.deepEqual(of(/login\.microsoftonline\.com|graph\.microsoft\.com/), ['egress.js', 'outlook.js']);
  assert.deepEqual(of(/Mail\.Read/), ['outlook.js']);
  assert.match(src('outlook.js'), /const SCOPES = `openid email offline_access \$\{OUTLOOK_SCOPE\}`;/);
  assert.doesNotMatch(src('outlook.js'), /Mail\.(ReadWrite|Send)|method: '(PATCH|PUT|DELETE)'|\/(send|move|copy|reply|forward)\b/i);
  assert.equal(src('outlook.js').match(/method: 'POST'/g).length, 1);  // the sign-in alone; the mailbox is only asked
});
test('WP-09a BDR §2: only the backup module names the backup login secret, and only app.js routes to it', () => {
  const named = [];
  const importers = [];
  for (const f of readdirSync(dir)) {
    const src = readFileSync(new URL(f, dir), 'utf8');
    if (src.includes('BACKUP_DATABASE_URL')) named.push(f);
    if (/from '\.\/backup\.js'/.test(src)) importers.push(f);
  }
  assert.deepEqual(named, ['backup.js']);
  assert.deepEqual(importers, ['app.js']);
  const app = readFileSync(new URL('app.js', dir), 'utf8');
  // the agent route is decided before the secret is removed; nothing else sees the Worker's own environment
  const route = app.indexOf("path.startsWith('/agent/v1/')");
  const strip = app.indexOf('const env = withoutBackupSecret(workerEnv);');
  assert.ok(route > 0 && strip > route, 'agent route first, then the stripped environment');
  assert.equal(app.match(/workerEnv/g).length, 35, 'the mailbox at Outlook (step 7: for the agent route, for the page that connects it, for its two secrets), a run of the storage that stopped at its limit goes on with the second timer (step 6), the former address (step 6), the AI that the server calls (step 6), workerEnv is used only by the origin, the agent route, the strip, the rates of the Bank of Canada, the waker, the public half of the key of the notifications, the sealer (WP-14: one key, encrypt only), the sync and the daily run (WP-11), the storage of the platform (step 6: for the pages, for sealing a permission, for the timer)');
  assert.equal(app.match(/calendar\(workerEnv\)/g).length, 2);
  assert.equal(app.match(/seal: sealer\(workerEnv\)/g).length, 1);
  // WP-02 (FU-2 step 1): the handlers receive the waker, a function; the backup login stays inside it, where it reaches
  // only the wake-up statement (intake.js sendWake) with the build binding
  assert.ok(app.indexOf('wakers.set(env, waker(workerEnv, ctx, origin));') > strip);
  const body = app.slice(app.indexOf('function waker(ownEnv, ctx, origin) {'), app.indexOf('const providers = new Map();'));
  assert.deepEqual(body.match(/ownEnv/g).length, 6);  // the sixth: the work on the storage of the platform (step 6)
  assert.match(body, /rates\(ownEnv, ctx\);/);  // R-187: the missing exchange rates, on the backup login too
  assert.match(body, /query \?\?= makeBackupQuery\(ownEnv\);/);
  assert.match(body, /sendWake\(query, bindingOf\(ownEnv\), requestId, fetchImpl\)/);
  assert.doesNotMatch(readFileSync(new URL('intake.js', dir), 'utf8'), /BACKUP_DATABASE_URL|env\b/);
});
