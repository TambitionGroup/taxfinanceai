// Full pass (R-289, F-528, F-446): what the scripts of the pages do in a real browser, one rule after the other: the fields that only some buttons need, the field that is needed
// for one entry of another, the boxes of which one must be ticked, a second press, and the box that takes files when a line breaks. Synthetic values only.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { uploadHtml } from '../src/upload_view.js';
import { browser, serve, sleep } from './chrome.mjs';
import { CID } from './trade_world.mjs';

const field = (name, more = '', label = name) => `<div class="field"><label><span>${label}</span><input type="text" name="${name}"${more}></label></div>`;
const PAGES = {
  rules: () => `<form method="post" action="/app/x">${field('a', ' required')}${field('b', ' data-if="a:ONE,TWO"')}${field('c', ' data-if="a:*" pattern="[0-9]{4}"')}${field('d', ' required data-always data-if="a:OTHER"')}`
    + '<table><tr><td><input type="checkbox" name="pick" value="1" aria-label="One"></td></tr></table>'
    + '<button id="plain">Save</button><button id="free" name="do" value="free" data-free="a d">Free</button><button id="all" name="do" value="all" data-free="a! b! c! d!">All free</button><button id="some" name="do" value="some" data-free="a! b! c! d!" data-some="pick">Some</button><button id="one" name="do" value="one" data-free="a! b! c! d!" data-one="a b">One</button></form>',
  upload: () => uploadHtml('c', CID, { years: [{ year: 2026 }], y: { year: 2026 }, kind: 'BANKING' }),
  grey: () => uploadHtml('c', CID, { years: [{ year: 2026 }], y: { year: 2026 }, kind: 'BANKING' }).replace('<select id="up-kind"', '<select disabled id="up-kind"'),
};
let b;
let t;
let site;
let answer = () => null;
before(async () => { site = await serve(PAGES, {}, {}, (x) => answer(x)); b = await browser(); t = await b.tab(); });
after(async () => { await b?.close(); site?.close(); });

const open = async (name) => { site.asked.length = 0; await t.go(`${site.at}/page?name=${name}`); };
// what is typed, then the press: the names of the fields that are wrong, each with its message, and what was sent
const press = async (id, typed = {}, ticks = false) => {
  await open('rules');
  await t.run((values, tick) => {
    for (const [k, v] of Object.entries(values)) { const el = document.querySelector(`[name="${k}"]`); el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }
    document.querySelector('[name="pick"]').checked = tick;
  }, typed, ticks);
  await t.run((x) => { document.getElementById(x).click(); }, id);
  await sleep(150);
  const wrong = await t.run(() => [...document.querySelectorAll('[aria-invalid="true"]')].map((el) => el.name));
  return { wrong, sent: site.asked.filter((x) => x.method === 'POST').length };
};

test('a button asks for exactly the fields that it needs', async () => {
  assert.deepEqual(await press('plain'), { wrong: ['a', 'd'], sent: 0 });
  assert.deepEqual(await press('plain', { a: 'TWO', d: 'x' }), { wrong: ['b', 'c'], sent: 0 }, 'A,B stands for both entries, * for any entry');
  assert.deepEqual(await press('plain', { a: 'else', c: '12', d: 'x' }), { wrong: ['c'], sent: 0 });
  assert.deepEqual(await press('plain', { a: 'else', c: '1234', d: 'x' }), { wrong: [], sent: 1 });
  assert.deepEqual(await press('free'), { wrong: [], sent: 1 }, 'data-free');
  assert.deepEqual(await press('free', { a: 'OTHER', c: '1234' }), { wrong: ['d'], sent: 0 }, 'without the mark ! the field stays needed while another entry asks for it');
  assert.deepEqual(await press('all', { a: 'OTHER' }), { wrong: [], sent: 1 });
});

test('a button that takes the ticked ones asks for a tick, and one that takes either field asks for one', async () => {
  assert.deepEqual(await press('some'), { wrong: ['pick'], sent: 0 });
  assert.deepEqual(await press('some', {}, true), { wrong: [], sent: 1 });
  assert.deepEqual(await press('one'), { wrong: ['a'], sent: 0 });
  assert.deepEqual(await press('one', { b: 'x' }), { wrong: [], sent: 1 });
});

test('a second press sends nothing while the first is on its way', async () => {
  await open('rules');
  await t.run(() => { const x = document.getElementById('all'); x.click(); setTimeout(() => x.click(), 300); });
  await sleep(600);
  assert.equal(site.asked.filter((x) => x.method === 'POST').length, 1);
});

const choose = (names) => t.run((list) => {
  const files = new DataTransfer();
  for (const n of list) files.items.add(new File(['synthetic'], n));
  document.querySelector('#up-files').files = files.files;
  document.querySelector('[data-start]').click();
}, names);
const says = async (want) => { let now = []; for (let i = 0; i < 120; i++) { now = await t.run(() => [...document.querySelectorAll('.uploads li')].map((x) => x.querySelector('span').textContent)); if (now.length && now.every((x) => want.test(x))) break; await sleep(100); } return now; };
const steps = () => site.asked.filter((x) => x.method === 'POST').map((x) => x.path.split('/').pop());

test('a file whose last answer was lost is asked for first and not taken for a second one', async () => {
  let lost = 0;
  answer = (x) => {
    if (x.path.endsWith('/begin')) return { json: lost ? { ok: false, text: 'the same file is there already' } : { ok: true, state: 'OPEN', way: 'SERVER', upload_id: 'u1' } };
    if (x.path.endsWith('/send')) { lost += 1; return null; }
    return { json: { ok: true, state: 'RECEIVED' } };
  };
  await open('upload');
  await choose(['synthetic.pdf']);
  assert.deepEqual(await says(/^Stored$|^Not stored/), ['Stored']);
  assert.deepEqual(steps(), ['begin', 'send', 'finish']);
});

test('what stops an upload stands beside the file: signed out, a wrong type, and a box that is grey stays grey', async () => {
  answer = () => ({ json: { ok: false, code: 'E-WEB-SESSION', text: 'you are signed out. Sign in again and choose the file once more' } });
  await open('upload');
  await choose(['synthetic.pdf', 'synthetic.exe']);
  const got = await says(/^Not stored/);
  assert.match(got[0], /you are signed out/);
  assert.match(got[1], /this type is not accepted/);
  assert.deepEqual(steps(), ['begin']);
  await open('grey');
  assert.equal(await t.run(() => document.querySelector('[data-start]').disabled), true);
});
