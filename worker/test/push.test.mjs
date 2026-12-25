// The notifications on the users' devices (push.js, device_view.js; Owner order of 2026-12-25): the signature a push service checks
// (RFC 8292), what each answer of the service means, and what the page, the manifest and the device's worker say. Synthetic keys only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import vm from 'node:vm';
import { deviceAsset, deviceHtml, NEWS } from '../src/device_view.js';
import { guardedFetch } from '../src/egress.js';
import { localize } from '../src/lang.js';
import { pushKey, sendPush, vapid } from '../src/push.js';
import { reminder } from '../src/reminder.js';
import { untranslated } from './chinese.mjs';

const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
const { kty, crv, x, y, d } = await crypto.subtle.exportKey('jwk', pair.privateKey);
const KEY = JSON.stringify({ kty, crv, x, y, d });
const bytes = (t) => Buffer.from(t, 'base64url');
const NOW = Date.parse('2026-12-25T12:00:00Z');

test('the key is one P-256 key; anything else is no key', () => {
  const k = pushKey(KEY);
  assert.equal(bytes(k.publicKey).length, 65);
  assert.equal(bytes(k.publicKey)[0], 4);
  assert.ok(!JSON.stringify(k.publicKey).includes(d));
  for (const bad of [undefined, '', 'x', '{}', '[]', JSON.stringify({ kty, crv, x, y }), JSON.stringify({ kty, crv: 'P-384', x, y, d }), JSON.stringify({ kty, crv, x: 'AA', y, d })]) assert.equal(pushKey(bad), null, bad);
});

test('the signature names the service, this application and an end, and the public key verifies it; it is used again for three hours', async () => {
  const k = pushKey(KEY);
  const h = await vapid(k, 'https://web.push.apple.com', 'https://tfai.test', NOW);
  const [, token, pub] = h.match(/^vapid t=([^,]+), k=([\w-]+)$/);
  assert.equal(pub, k.publicKey);
  const [head, body, sig] = token.split('.');
  assert.deepEqual(JSON.parse(bytes(head)), { typ: 'JWT', alg: 'ES256' });
  assert.deepEqual(JSON.parse(bytes(body)), { aud: 'https://web.push.apple.com', exp: NOW / 1000 + 43200, sub: 'https://tfai.test' });
  const verify = await crypto.subtle.importKey('raw', bytes(pub), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
  assert.ok(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, verify, bytes(sig), Buffer.from(`${head}.${body}`)));
  assert.equal(await vapid(k, 'https://web.push.apple.com', 'https://tfai.test', NOW + 3600_000), h);
  assert.notEqual(await vapid(k, 'https://web.push.apple.com', 'https://tfai.test', NOW + 4 * 3600_000), h);
  assert.notEqual(await vapid(k, 'https://fcm.googleapis.com', 'https://tfai.test', NOW), h);
});

test('each device that is due gets one message without content; the answers are handed back', async () => {
  const to = { a: 'https://fcm.googleapis.com/fcm/send/a', b: 'https://web.push.apple.com/b', c: 'https://updates.push.services.mozilla.com/wpush/v2/c', e: 'https://example.test/e' };
  const calls = [], seen = [];
  const query = async (sql, [binding, report]) => {
    calls.push([sql, binding, report]);
    return [{ r: report ? { ok: true } : { ok: true, due: Object.entries(to).map(([id, endpoint]) => ({ id, endpoint })) } }];
  };
  const fetchImpl = guardedFetch(async (u, init) => {
    seen.push([u, init]);
    return new Response(null, { status: { a: 201, b: 410, c: 503 }[u.slice(-1)] });
  });
  assert.deepEqual(await sendPush({ query, binding: { b: 1 }, key: KEY, subject: 'https://tfai.test', fetchImpl, now: () => NOW }), { sent: 1, gone: 1, failed: 2 });
  assert.equal(seen.length, 3, 'a host that is no push service is not contacted');
  for (const [, init] of seen) {
    assert.equal(init.method, 'POST');
    assert.equal(init.body, undefined);
    assert.deepEqual([init.headers.ttl, init.headers.urgency, init.headers.topic], ['86400', 'normal', 'tfai']);
    assert.match(init.headers.authorization, /^vapid t=/);
  }
  assert.deepEqual(JSON.parse(calls[1][2]), [{ id: 'a', result: 'SENT' }, { id: 'b', result: 'GONE' }, { id: 'c', result: 'FAILED' }, { id: 'e', result: 'FAILED' }]);
});

test('without a key or a login nothing is asked; a database that does not answer changes nothing', async () => {
  const never = async () => { throw new Error('asked'); };
  assert.equal(await sendPush({ query: never, key: '' }), 'OFF');
  assert.equal(await sendPush({ query: null, key: KEY }), 'OFF');
  assert.equal(await sendPush({ query: never, key: KEY, binding: {} }), 'UNAVAILABLE');
  assert.equal(await sendPush({ query: async () => [{ r: { ok: true, due: [] } }], key: KEY, binding: {} }), 'NONE');
});

test('the manifest, the icons and the worker of the device are served without a sign-in; the worker shows one fixed sentence', async () => {
  const m = await deviceAsset('/app/manifest.webmanifest', 'en').json();
  assert.deepEqual([m.name, m.short_name, m.display, m.start_url, m.scope], ['TaxFinanceAI', 'TaxFinanceAI', 'standalone', '/app/', '/app/']);
  for (const i of [...m.icons.map((k) => [k.src, Number(k.sizes.split('x')[0])]), ['/app/assets/apple-touch-icon.png', 180], ['/app/assets/badge-96.png', 96]]) {
    const png = Buffer.from(await deviceAsset(i[0], 'en').arrayBuffer());
    assert.deepEqual([png.subarray(1, 4).toString(), png.readUInt32BE(16), png.readUInt32BE(20)], ['PNG', i[1], i[1]], i[0]);
  }
  assert.equal(deviceAsset('/app/assets/look.css', 'en'), null);
  for (const [lang, says] of [['en', NEWS], ['zh', '您在 TaxFinanceAI 有新的待办事项。']]) {
    const on = {}, shown = [], opened = [];
    const self = { addEventListener: (k, f) => { on[k] = f; }, skipWaiting() {}, registration: { showNotification: async (t, o) => { shown.push([t, o]); } },
      clients: { claim() {}, matchAll: async () => [], openWindow: async (u) => { opened.push(u); } } };
    vm.runInNewContext(await deviceAsset('/app/sw.js', lang).text(), { self, URL });
    await new Promise((done) => { on.push({ waitUntil: (p) => p.then(done) }); });
    await new Promise((done) => { on.notificationclick({ notification: { close() {} }, waitUntil: (p) => p.then(done) }); });
    assert.deepEqual([shown[0][0], shown[0][1].body, shown[0][1].tag, opened], ['TaxFinanceAI', says, 'tfai', ['/app/']]);
    assert.equal(on.fetch, undefined);
  }
});

test('the page says how to install on each kind of device; without the key it says so and shows no button', async () => {
  const k = pushKey(KEY).publicKey;
  const html = deviceHtml(k, 'c');
  assert.equal(html.match(/<details>/g).length, 3);
  assert.ok(html.includes(`data-key="${k}"`) && !html.includes(d));
  assert.ok(deviceHtml(null, 'c').includes('Notifications are not set up') && !deviceHtml(null, 'c').includes('data-do="on"'));
  assert.deepEqual(untranslated(html + deviceHtml(null, 'c')), []);
  new Function(await deviceAsset('/app/assets/device.js', 'en').text());  // it parses
  assert.ok(localize(html, 'zh').includes('安装应用'));
});

test('the reminder names the company and the number of to-dos in the language of the client, and never breaks its subject line', () => {
  const link = 'https://tfai.test/app/';
  const one = reminder({ language: 'en', todos: 1, company: 'Synthetic Co' }, link), two = reminder({ language: 'en', todos: 2, company: 'Synthetic\nCo' }, link), zh = reminder({ language: 'zh', todos: 3, company: 'Synthetic Co' }, link);
  assert.equal(one.subject, 'TaxFinanceAI: 1 open to-do for Synthetic Co');
  assert.equal(two.subject, 'TaxFinanceAI: 2 open to-dos for Synthetic Co');
  assert.ok([one, two, zh].every((m) => m.body.includes(link) && !m.subject.includes('\n')));
  assert.equal(zh.subject, 'TaxFinanceAI：Synthetic Co 有 3 项待办');
});
