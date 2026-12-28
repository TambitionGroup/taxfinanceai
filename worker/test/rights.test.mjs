// TFAI-DEC-NEXT-002, step 3 (R-010, R-011, R-016, R-023, R-044, R-201, R-202): the pages are the same for everybody, and what a person cannot do is grey, with
// the reason in words. The database refuses each of these steps as well (tests/test_rights.py); this file looks at the drawing alone. Every page of
// it also has its Chinese (chinese.mjs).
import test from 'node:test';
import assert from 'node:assert/strict';
import { untranslated } from './chinese.mjs';
import { clientMay, forClient, forRights } from '../src/role_view.js';
import { MARK, frame } from '../src/look.js';
import { clientsHtml, clientsPost } from '../src/client_view.js';

const A = '11111111-1111-4111-8111-111111111111', B = '22222222-2222-4222-8222-222222222222';
const form = (action, body = '<input name="x"><button>Send</button>') => `<form method="post" action="${action}"><input type="hidden" name="csrf" value="t">${body}</form>`;
const STEPS = ['/app/ask', '/app/reset/request', '/app/reset/confirm', '/app/inbox/decide', '/app/cpa/package', '/app/invoices/mark', '/app/todo/add', '/app/registers/report'];
const page = STEPS.map((a) => form(a)).join('') + form('/app/papers/lock', '<input type="hidden" name="act" value="LOCK"><button>Lock</button>') + form('/app/papers/lock', '<input type="hidden" name="act" value="UNLOCK"><button>Unlock</button>');
// the steps whose button is still open
const open = (html) => [...html.matchAll(/<form\b[^>]*action="([^"]*)">([^]*?)<\/form>/g)].filter((m) => /<button>/.test(m[2])).map((m) => m[1] + (/value="LOCK"/.test(m[2]) ? ' LOCK' : /value="UNLOCK"/.test(m[2]) ? ' UNLOCK' : ''));
const ALL = [...STEPS, '/app/papers/lock LOCK', '/app/papers/lock UNLOCK'];

test('the person who holds the company and does its CPA work has every button', () => {
  assert.equal(forRights(page), page);
  assert.deepEqual(open(page), ALL);
});

test('an added CPA does not reset, archive or delete; everything else is open', () => {
  const html = forRights(page, { holder: false });
  assert.deepEqual(open(html), ALL.filter((a) => !a.startsWith('/app/reset/')));
  assert.match(html, /<p class="hint grey">Grey buttons and fields are for the person who holds this company\.<\/p>$/);
  assert.match(html, /<form method="post" action="\/app\/reset\/request"><input type="hidden" name="csrf" value="t"><input disabled name="x"><button disabled>/, 'a hidden value stays as it is');
});

test('the owner of a company with a CPA sees the work of the CPA in grey and can open a closed year again', () => {
  const html = forRights(page, { cpaDoes: true });
  assert.deepEqual(open(html), ALL.filter((a) => !['/app/inbox/decide', '/app/cpa/package', '/app/papers/lock LOCK'].includes(a)));
  assert.match(html, /Grey buttons and fields are for the CPA of this company\./);
});

test('a suspended account reads and exports; a client keeps the few steps of a client', () => {
  const held = forRights(page, { suspended: true });
  assert.deepEqual(open(held), ['/app/ask', '/app/registers/report']);
  assert.match(held, /This account is suspended: it can read and export\. Please contact the administrator\./);
  assert.deepEqual(open(forClient(page)), STEPS.filter(clientMay));
  // a page without a grey button says nothing about grey buttons
  assert.equal(forRights(form('/app/ask'), { holder: false, cpaDoes: true }), form('/app/ask'));
  for (const p of [held, forRights(page, { holder: false }), forRights(page, { cpaDoes: true }), forClient(page)]) assert.deepEqual(untranslated(p.replace(/Send|Lock|Unlock/g, 'Save')), []);
});

const ctx = (more = {}) => ({ look: '1', lang: 'en', here: '/app/', csrf: 't', view: 'home', company: { id: A, name: 'CO-A Synthetic', code: 'COA' }, companies: [{ id: A, name: 'CO-A Synthetic', code: 'COA' }, { id: B, name: 'CO-B Synthetic', code: 'COB', marked: true }], ...more });

test('the company for development and tests carries its mark in the list and on its pages, and no other company does', () => {
  const other = frame('Home', '<p>Home</p>', ctx());
  assert.equal(other.split(MARK).length, 2, 'once, beside the company in the list');
  assert.match(other, new RegExp(`COB CO-B Synthetic</a> <small class="mark-co">${MARK}</small>`));
  const own = frame('Home', '<p>Home</p>', ctx({ company: { id: B, name: 'CO-B Synthetic', code: 'COB', marked: true } }));
  assert.match(own, new RegExp(`</h1><p class="mark-co">${MARK}</p>`));
  // whoever is not told of a mark sees none: the page draws what the database says and guesses nothing from a name
  const plain = frame('Home', '<p>Home</p>', ctx({ companies: [{ id: A, name: 'CO-A Synthetic', code: 'COA' }, { id: B, name: 'CO-B Development Synthetic', code: 'COB' }] }));
  assert.ok(!plain.includes(MARK));
  assert.deepEqual([other, own].flatMap(untranslated), []);
});

test('whoever may open companies adds as many as they need; for the others the way is grey', () => {
  const add = /<li class="add"><a href="\/app\/clients\?company=[0-9a-f-]{36}#add">/, off = /<li class="add"><span class="off" aria-disabled="true">/;
  const many = Array.from({ length: 40 }, (_, i) => ({ id: B.replace(/2$/, String(i % 10)), name: `CO-${i} Synthetic`, code: `C${i}X` }));
  for (const [c, may] of [[ctx(), true], [ctx({ companies: many }), true], [ctx({ mayOpen: false }), false]]) {
    const html = frame('Home', '<p>Home</p>', c);
    assert.deepEqual([add.test(html), off.test(html)], [may, !may]);
  }
  const lines = { ok: true, clients: [{ company_id: A, legal_name: 'CO-A Synthetic', code: 'COA', code_set: true, used: 0, language: 'zh' }, { company_id: B, legal_name: 'CO-B Synthetic', code: 'COB', code_set: true, used: 0, language: 'zh' }] };
  const mine = clientsHtml(lines, 't', { mayOpen: true, companies: [{ company_id: A, holder: true }, { company_id: B, holder: false }] }).body;
  const theirs = clientsHtml(lines, 't', { mayOpen: false, companies: [{ company_id: A, holder: false }, { company_id: B, holder: false }] }).body;
  assert.match(mine, /action="\/app\/clients\/create">[^]*?<input type="text"[^>]*name="legal_name"/);
  assert.match(theirs, /action="\/app\/clients\/create">[^]*?<input disabled type="text"[^>]*name="legal_name"/);
  const saves = (html) => [...html.matchAll(/action="\/app\/clients\/save">[^]*?<button([^>]*)>/g)].map((m) => m[1].includes('disabled'));
  assert.deepEqual([saves(mine), saves(theirs)], [[false, true], [true, true]], 'the client of a company is changed by the person who holds it');
  assert.deepEqual([mine, theirs].flatMap(untranslated), []);
});

test('a further company is made with its short code in one step, and needs no client', async () => {
  const sent = [];
  const call = async (tool, input) => { sent.push([tool, input]); return { ok: true, company_id: B }; };
  const f = (o) => new Map(Object.entries({ csrf: 't', legal_name: 'CO-B Synthetic', code: 'cob', language: 'zh', gmail: '', month_limit: '', ...o }));
  assert.equal((await clientsPost('create', f({}), { call })).ok, true);
  assert.deepEqual(sent, [['company_create', { legal_name: 'CO-B Synthetic', code: 'COB' }]]);
  sent.length = 0;
  assert.equal((await clientsPost('create', f({ gmail: 'uma.synthetic@gmail.com' }), { call })).ok, true);
  assert.deepEqual(sent.map(([t, i]) => [t, i.company_id ?? null, i.gmail ?? null]), [['company_create', null, null], ['client_set', B, 'uma.synthetic@gmail.com']]);
  sent.length = 0;
  for (const bad of [{ legal_name: '' }, { code: '1X' }]) assert.equal((await clientsPost('create', f(bad), { call })).ok, false);
  assert.deepEqual(sent, [], 'nothing is made from an entry that is not right');
});
