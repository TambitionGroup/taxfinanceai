// Step 7 (OD-206; R-287; 16.64): the administrator of the platform connects their own Outlook mailbox on the page of the settings, sees it there and disconnects
// it. The Worker runs unchanged in Node against an isolated synthetic instance set up by tests/test_outlook.py; Microsoft is graph_fake.mjs. Synthetic values only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { FX, ORIGIN, admin, cpa, env, graph, jar, lately, plain, uma, unescape, uri } from './platform_tools.mjs';

const settings = `/app/c/${FX.o1}/settings`;
const card = (t) => t.match(/<section class="panel" id="outlook">.*?<\/section>/s)?.[0] ?? '';
async function begin(more = {}, sub = 'owner-1') {
  const res = await admin.raw('/app/outlook/connect', { body: { company_id: FX.o1 } });
  assert.equal(res.status, 303, lately());
  const to = res.headers.get('location');
  const browser = jar(res);
  const back = graph.agree(to, sub, more);
  return { to: new URL(to), back, browser, finish: (held = browser) => admin.raw(`${back}&go=1`, { more: held }) };
}

test('only the administrator sees the card; a CPA and a user see nothing of it and reach none of its addresses', async () => {
  const res = await admin.raw(settings);
  const t = await res.text();
  assert.equal(res.status, 200, plain(t).slice(0, 400) + lately());
  const c = plain(card(t));
  assert.ok(c.includes('Invoices from Outlook') && c.includes('Not connected yet') && c.includes('Invoice RGA') && c.includes('Not read yet'), c);
  assert.ok(c.includes('It cannot send, move, change or delete a message.'));
  assert.ok(!card(t).includes('disabled'));
  // the browser may follow the form to the sign-in at Microsoft from this page, and from no other
  assert.match(res.headers.get('content-security-policy'), /form-action 'self' https:\/\/login\.microsoftonline\.com/);
  assert.ok(!(await admin.raw(`/app/c/${FX.o1}/costs`)).headers.get('content-security-policy').includes('microsoft'));
  for (const [u, k] of [[cpa, FX.k1], [uma, FX.k1], [uri, FX.k2]]) {
    const page = await u.raw(`/app/c/${k}/settings`);
    assert.ok(!(await page.text()).includes('id="outlook"') && !(page.headers.get('content-security-policy') ?? '').includes('microsoft'));
    await u.post('/app/outlook/connect', { company_id: k }, 404);
    await u.post('/app/outlook/disconnect', { company_id: k }, 404);
    await u.get(`/app/outlook/callback?go=1&code=x&state=outlook-${k}-${'a'.repeat(43)}`, 404);
  }
  assert.deepEqual(graph.log, []);
});

test('without the registration on the server the button is grey and says why; a press all the same is refused', async () => {
  const kept = env.MS_CLIENT_SECRET;
  env.MS_CLIENT_SECRET = '';
  const c = card(await admin.get(settings));
  assert.ok(/<button disabled>/.test(c) && plain(c).includes('The registration at Microsoft is not entered on the server yet.'), c);
  const t = plain(await admin.post('/app/outlook/connect', { company_id: FX.o1 }, 409));
  assert.match(t, /Not connected: the registration at Microsoft is not entered on the server yet\./);
  env.MS_CLIENT_SECRET = kept;
});

test('the sign-in asks for reading only; without that permission, in another browser, twice or with a wrong secret nothing is connected', async () => {
  let b = await begin({ scope: 'openid' });
  assert.equal(b.to.origin + b.to.pathname, 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize');
  assert.equal(b.to.searchParams.get('redirect_uri'), `${ORIGIN}/app/outlook/callback`);
  assert.deepEqual(b.to.searchParams.get('scope').split(' ').filter((s) => s.startsWith('https:')), ['https://graph.microsoft.com/Mail.Read']);
  assert.ok(!/Send|ReadWrite|Files/.test(b.to.searchParams.get('scope')));
  let res = await b.finish();
  assert.deepEqual([res.status, /the permission to read mail was not given/.test(plain(await res.text()))], [409, true]);
  b = await begin();
  // Microsoft leads back without the session cookie: a blank page opens the same address again
  const blank = await (await admin.raw(b.back, { more: b.browser })).text();
  assert.ok(unescape(blank).includes('&go=1') && /http-equiv="refresh"/.test(blank) && !plain(blank).includes('Outlook'));
  res = await b.finish({ '__Host-tfai_l': 'another' });
  assert.deepEqual([res.status, /from another browser/.test(plain(await res.text()))], [409, true]);
  graph.state.secret = 'a new one';
  b = await begin();
  res = await b.finish();
  assert.deepEqual([res.status, /the secret of the registration at Microsoft is wrong or has expired/.test(plain(await res.text()))], [409, true]);
  graph.state.secret = env.MS_CLIENT_SECRET;
  assert.match(plain(card(await admin.get(settings))), /Not connected yet/);
  b = await begin();
  res = await b.finish();
  const t = await res.text();
  assert.equal(res.status, 200, plain(t).slice(0, 600) + lately());
  assert.match(plain(t), /Outlook is connected\. The folder of each company is read with the next look at the Inbox\./);
  assert.equal((await b.finish()).status, 409);
});

test('the page names the mailbox only in part, says until when the secret is valid, and shows the folder on the page Inbox', async () => {
  const t = await admin.get(settings);
  const c = plain(card(t));
  assert.ok(c.includes('Connected since') && c.includes('sy…@outlook.example') && c.includes('Secret valid until 2028-06-30') && !c.includes('expires on'), c);
  assert.ok(!t.includes('synthetic.owner') && !/refresh-|access-|ms-secret/.test(t) && !t.includes(env.MS_CLIENT_ID));
  const i = plain(await admin.get(`/app/c/${FX.o1}/inbox?year=all`));
  assert.ok(i.includes('Folder in Outlook Invoice RGA') && i.includes('Connection Connected') && !i.includes('outlook.example'), i.slice(0, 3000));
  const day = (n) => new Date(Date.now() + n * 864e5).toISOString().slice(0, 10);
  const kept = env.MS_SECRET_ENDS;
  for (const [ends, says] of [[day(29), `expires on ${day(29)}`], [day(-1), `expired on ${day(-1)}`]]) {
    env.MS_SECRET_ENDS = ends;
    assert.ok(plain(card(await admin.get(settings))).includes(says), ends);
  }
  env.MS_SECRET_ENDS = kept;
});

test('another mailbox replaces the first one; Disconnect erases the permission, and a second press changes nothing', async () => {
  const res = await (await begin({ email: 'other.owner@hotmail.example' }, 'owner-2')).finish();
  assert.equal(res.status, 200, lately());
  assert.ok(plain(card(await admin.get(settings))).includes('ot…@hotmail.example'));
  for (let n = 0; n < 2; n += 1) assert.match(plain(await admin.post('/app/outlook/disconnect', { company_id: FX.o1 })), /Outlook is disconnected, and the permission is erased here\. What was saved before stays\./);
  const c = plain(card(await admin.get(settings)));
  assert.ok(c.includes('Not connected since') && c.includes('The connection was ended on this page.') && c.includes('Connect Outlook') && !c.includes('Disconnect'), c);
  assert.ok(plain(await admin.get(`/app/c/${FX.o1}/inbox?year=all`)).includes('Connection Not connected'));
  assert.ok(graph.log.every((x) => x === 'POST /common/oauth2/v2.0/token'), 'connecting reads no message');
});
