// Step 7 (OD-206; R-287; 16.64): the owner's own Outlook mailbox in the Worker (outlook.js), without a database: what is asked of Microsoft, what the automation
// agent receives, and that neither the permission nor the secret of the registration is in an answer. Microsoft is graph_fake.mjs. Synthetic values only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { withoutBackupSecret } from '../src/backup.js';
import { openText, sealText } from '../src/seal.js';
import { OUTLOOK_SECRETS, maskedAddress, outlookConsent, outlookEnds, outlookGrant, outlookMail, outlookReady } from '../src/outlook.js';
import { guardNetwork } from './fakes.mjs';
import { FakeGraph, MS } from './graph_fake.mjs';

guardNetwork();
const ENV = { ...MS, STORE_KEY: 'ab'.repeat(32) };
const ORIGIN = 'https://tfai.test';
const ACCOUNT = 'c'.repeat(64);
let n = 0;
// one mailbox with its own connection: the tokens are kept by the id of the connection
async function mailbox(state, { env = ENV, renew = false, refresh = 'refresh-1' } = {}) {
  const graph = new FakeGraph({ folders: [{ id: 'f-top', name: 'Archive' }, { id: 'f-a', name: 'invoice  RGA', parent: 'inbox' }, { id: 'f-b', name: 'Invoice RGB' }], ...state });
  const steps = [];
  const kept = await sealText(ENV, `outlook:${ACCOUNT}`, JSON.stringify({ refresh, address: 'owner@outlook.example' }));
  const query = async (sql, [, name, p]) => { assert.match(sql, /tfai_bk\.mail_step/); steps.push([name, JSON.parse(p)]); return [{ r: { ok: true } }]; };
  const answer = outlookMail({ query, binding: { any: 1 }, env, fetchImpl: graph.fetch, wait: async (ms) => { steps.push(['WAIT', ms]); } });
  const o = { id: `connection-${n += 1}`, account: ACCOUNT, ...kept, renew, folder: 'Invoice RGA' };
  const ask = async (step, more = {}) => {
    const res = await answer({ ...o, step, ...more });
    if (/octet-stream/.test(res.headers.get('content-type'))) return { status: res.status, bytes: await res.text() };
    const text = await res.text();
    assert.ok(!/refresh-|access-|ms-secret|"sealed"/.test(text), text);
    return { status: res.status, ...JSON.parse(text) };
  };
  return { graph, steps, ask };
}
const MESSAGES = [
  { id: 'm1', folder: 'f-a', at: '2026-03-01T03:30:00Z', from: 'Acme Supplies <billing@acme.example>', subject: 'Invoice 17', html: '<p>See attached é</p>', files: [
    { id: 'a1', name: 'Invoice 17.pdf', data: '%PDF-1.7 synthetic invoice' }, { id: 'a2', name: 'logo.png', type: 'image/png', inline: true, data: 'png' },
    { id: 'a3', name: 'In the cloud', kind: 'reference', data: '' }, { id: 'a4', name: 'Forwarded', kind: 'item', type: null, data: 'From: x' }] },
  { id: 'm2', folder: 'f-a', at: '2026-03-02T12:00:00Z', from: 'owner@outlook.example', to: ['someone@else.example'], subject: 'My answer', text: 'plain' },
  { id: 'm3', folder: 'f-a', at: '2026-03-03T12:00:00Z', from: 'owner@outlook.example', subject: 'To myself', text: 'plain' },
  { id: 'm4', folder: 'f-a', at: '2026-03-04T12:00:00Z', from: 'owner@outlook.example', subject: 'A draft', text: 'x', draft: true },
  { id: 'm5', folder: 'f-b', at: '2026-03-05T12:00:00Z', from: 'x@y.example', subject: 'Of another company', text: 'x' }];

test('only the folder of the company is listed, in all its pages; a draft and the messages of another folder are not', async () => {
  const { graph, ask } = await mailbox({ messages: MESSAGES });
  const r = await ask('LOOK');
  assert.deepEqual([r.status, r.ok, r.result.messages], [200, true, [
    { remote: 'm3', received_at: '2026-03-03T12:00:00Z', sender: '<owner@outlook.example>', subject: 'To myself' },
    { remote: 'm2', received_at: '2026-03-02T12:00:00Z', sender: '<owner@outlook.example>', subject: 'My answer' },
    { remote: 'm1', received_at: '2026-03-01T03:30:00Z', sender: 'Acme Supplies <billing@acme.example>', subject: 'Invoice 17' }]]);
  assert.ok(graph.log.every((x) => x === 'POST /common/oauth2/v2.0/token' || x.startsWith('GET /mailFolders')), graph.log.join());
  assert.ok(!graph.log.includes('GET /mailFolders/f-b/messages'));
  assert.equal(graph.log.filter((x) => x.startsWith('POST')).length, 1, 'one sign-in for all calls of an hour');
});

test('a message comes in the form the agent knows from Gmail; its files come as bytes, a link to a file in a cloud store is counted as not taken', async () => {
  const { ask } = await mailbox({ messages: MESSAGES });
  const { result } = await ask('OPEN', { remote: 'm1' });
  assert.deepEqual(result.message, { received_at: '2026-03-01T03:30:00Z', sender: 'Acme Supplies <billing@acme.example>', subject: 'Invoice 17', own: false });
  assert.equal(result.skipped, 1);
  assert.deepEqual(result.parts.files.map((f) => [f.filename, f.mimeType, f.body.attachmentId, f.headers.length]),
    [['Invoice 17.pdf', 'application/pdf', 'a1', 0], ['logo.png', 'image/png', 'a2', 1], ['Forwarded.eml', 'message/rfc822', 'a4', 0]]);
  assert.equal(Buffer.from(result.parts.html[0].body.data, 'base64url').toString(), '<p>See attached é</p>');
  assert.deepEqual(result.parts.text, []);
  assert.deepEqual(await ask('PART', { remote: 'm1', part: 'a1' }), { status: 200, bytes: '%PDF-1.7 synthetic invoice' });
  assert.deepEqual([(await ask('OPEN', { remote: 'm2' })).result.message.own, (await ask('OPEN', { remote: 'm3' })).result.message.own], [true, false], 'an answer the owner wrote to someone else; one they sent to themselves is read');
});

test('a message that left the folder, a missing folder, a busy and a refusing service each have their own code', async () => {
  const { graph, steps, ask } = await mailbox({ messages: structuredClone(MESSAGES) });
  graph.state.messages[0].folder = 'f-top';
  assert.deepEqual(await ask('OPEN', { remote: 'm1' }), { status: 409, ok: false, code: 'E-MAIL-MOVED' });
  assert.equal((await ask('OPEN', { remote: 'gone' })).code, 'E-MAIL-MOVED');
  graph.state.busy = 2;
  assert.equal((await ask('LOOK')).ok, true, 'asked again after a pause');
  assert.deepEqual(steps, [['WAIT', 1000], ['WAIT', 1000]]);
  graph.state.busy = 9;
  assert.equal((await ask('LOOK')).code, 'E-MAIL-BUSY');
  graph.state.busy = 0;
  graph.state.refuse = { part: '/mailFolders', status: 403 };
  assert.equal((await ask('LOOK')).code, 'E-MAIL-ACCESS');
  graph.state.refuse = null;
  graph.state.folders = [];
  assert.equal((await ask('LOOK')).code, 'E-MAIL-LABEL');
});

test('16.66: only the reading calls that the program knows are made, also when a list names another address for its next page', async () => {
  const { graph, ask } = await mailbox({ messages: structuredClone(MESSAGES) });
  for (const next of ['https://graph.microsoft.com/v1.0/me/sendMail', 'https://graph.microsoft.com/v1.0/me/messages/m1/move', 'https://graph.microsoft.com/v1.0/me/drive/root/children', 'https://graph.microsoft.com/beta/me/messages/m1', 'https://graph.example/v1.0/me/mailFolders']) {
    graph.state.next = next;
    const before = graph.log.length;
    assert.equal((await ask('LOOK')).code, 'E-MAIL-BOX', next);
    assert.ok(!graph.log.slice(before).some((x) => /sendMail|move|drive|beta|example/.test(x)), next);
  }
  graph.state.next = undefined;
  assert.equal((await ask('LOOK')).ok, true);
  assert.ok(graph.log.every((x) => /^GET \/(mailFolders|messages)|^POST \/common\/oauth2\/v2\.0\/token$/.test(x)), graph.log.join(', '));
  // an access that does not hold the permission to read mail is not used
  const { ask: again, graph: g2 } = await mailbox({ messages: structuredClone(MESSAGES), scope: 'openid https://graph.microsoft.com/User.Read' });
  assert.equal((await again('LOOK')).code, 'E-MAIL-ACCESS');
  assert.ok(!g2.log.some((x) => x.startsWith('GET')), g2.log.join(', '));
});

test('a renewed permission is stored encrypted; one that Microsoft ended ends the connection; a wrong secret of the registration does not', async () => {
  let m = await mailbox({ rotate: true }, { renew: true });
  assert.equal((await m.ask('LOOK')).ok, true);
  assert.equal(m.steps[0][0], 'RENEWED');
  assert.ok(!JSON.stringify(m.steps).includes('refresh-'));
  assert.deepEqual(JSON.parse(await openText(ENV, `outlook:${ACCOUNT}`, m.steps[0][1].sealed)), { refresh: 'refresh-2', address: 'owner@outlook.example' });
  m = await mailbox({ rotate: true });
  await m.ask('LOOK');
  assert.deepEqual(m.steps, [], 'not at every use');
  m = await mailbox({}, { refresh: 'refresh-0' });
  assert.equal((await m.ask('LOOK')).code, 'E-MAIL-SIGNIN');
  assert.deepEqual(m.steps.map(([s, p]) => [s, p.code]), [['ENDED', 'E-MAIL-SIGNIN']]);
  m = await mailbox({ secret: 'a new one' });
  assert.equal((await m.ask('LOOK')).code, 'E-MAIL-SECRET');
  assert.deepEqual(m.steps, []);
  // 16.66: the permission became wider later on: nothing is read with it, and the connection stays for the day it is narrow again
  m = await mailbox({ messages: MESSAGES, scope: 'https://graph.microsoft.com/Mail.Read https://graph.microsoft.com/Mail.Send' }, { renew: true });
  assert.equal((await m.ask('LOOK')).code, 'E-MAIL-WIDE');
  assert.deepEqual([m.steps, m.graph.log.filter((x) => x.startsWith('GET'))], [[], []]);
  m.graph.state.scope = undefined;
  assert.equal((await m.ask('LOOK')).ok, true);
  m = await mailbox({}, { env: { ...ENV, STORE_KEY: 'cd'.repeat(32) } });
  assert.equal((await m.ask('LOOK')).code, 'E-MAIL-KEY');
  assert.deepEqual(m.steps.map(([s, p]) => [s, p.code]), [['ENDED', 'E-MAIL-KEY']]);
  m = await mailbox({}, { env: { STORE_KEY: ENV.STORE_KEY } });
  assert.equal((await m.ask('LOOK')).code, 'E-MAIL-SECRET');
});

test('the sign-in asks for reading only and keeps the permission encrypted; a missing permission, another request and another registration are refused', async () => {
  const graph = new FakeGraph();
  const go = await outlookConsent(ENV, ORIGIN, 'state-1');
  const u = new URL(go.url);
  assert.deepEqual([u.origin, u.pathname, u.searchParams.get('scope'), u.searchParams.get('redirect_uri'), u.searchParams.get('code_challenge_method')],
    ['https://login.microsoftonline.com', '/common/oauth2/v2.0/authorize', 'openid email offline_access https://graph.microsoft.com/Mail.Read', `${ORIGIN}/app/outlook/callback`, 'S256']);
  assert.ok(!go.url.includes(MS.MS_CLIENT_SECRET));
  const code = (more) => new URL(graph.agree(go.url, 'sub-1', more), ORIGIN).searchParams.get('code');
  const grant = (more, env = ENV, login = go) => outlookGrant(env, ORIGIN, code(more), login, graph.fetch);
  const r = await grant({});
  assert.deepEqual([r.account, Object.keys(r).sort()], ['sy…@outlook.example', ['account', 'account_sha256', 'key_mark', 'sealed']]);
  assert.ok(!JSON.stringify(r).includes('refresh-') && !JSON.stringify(r).includes('synthetic.owner'));
  assert.deepEqual(JSON.parse(await openText(ENV, `outlook:${r.account_sha256}`, r.sealed)), { refresh: 'refresh-1', address: 'synthetic.owner@outlook.example' });
  assert.deepEqual(await grant({ scope: 'openid email' }), { error: 'E-MAIL-SCOPE' });
  // 16.66: another program under the same registration got more from this person; Microsoft then gives it to this program as well
  for (const more of ['https://graph.microsoft.com/Mail.ReadWrite', 'Mail.Send', 'https://graph.microsoft.com/MailboxSettings.ReadWrite', 'https://outlook.office.com/SMTP.Send']) {
    assert.deepEqual(await grant({ scope: `openid email https://graph.microsoft.com/Mail.Read ${more}` }), { error: 'E-MAIL-WIDE' }, more);
  }
  assert.equal((await grant({ scope: 'openid email User.Read Mail.Read' })).error, undefined, 'a permission that touches no mail is not used and does no harm');
  assert.deepEqual(await grant({ nonce: 'of another request' }), { error: 'E-MAIL-DENIED' });
  assert.deepEqual(await outlookGrant(ENV, ORIGIN, null, go, graph.fetch), { error: 'E-MAIL-DENIED' });
  assert.deepEqual(await grant({}, { ...ENV, MS_CLIENT_SECRET: 'old' }), { error: 'E-MAIL-SECRET' });
  assert.deepEqual(await grant({}, { STORE_KEY: ENV.STORE_KEY }), { error: 'E-MAIL-SETUP' });
  assert.deepEqual(await outlookGrant(ENV, ORIGIN, 'x', go, async () => { throw new Error('no answer'); }), { error: 'E-MAIL-BUSY' });
});

test('the three values of the registration are taken from every other handler; without them, or without the key, nothing can be connected', () => {
  assert.deepEqual(OUTLOOK_SECRETS, ['MS_CLIENT_ID', 'MS_CLIENT_SECRET', 'MS_SECRET_ENDS']);
  assert.deepEqual(withoutBackupSecret({ ...ENV, DATA_CLASS: 'SYNTHETIC' }), { DATA_CLASS: 'SYNTHETIC' });
  assert.deepEqual([outlookReady(ENV), outlookReady({ ...ENV, STORE_KEY: '' }), outlookReady({ ...ENV, MS_CLIENT_ID: 'x' }), outlookReady({ ...ENV, MS_CLIENT_SECRET: ' ' })], [true, false, false, false]);
  assert.deepEqual([outlookEnds(ENV), outlookEnds({ MS_SECRET_ENDS: 'next year' }), outlookEnds({})], ['2028-06-30', '', '']);
  assert.deepEqual([maskedAddress('someone@outlook.example'), maskedAddress('')], ['so…@outlook.example', 'Outlook']);
});
