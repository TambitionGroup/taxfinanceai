// Step 4 of the next version: the exchange rates (rates.js, rates_view.js; TFAI-NVR-002 OD-160). What the Bank is asked, what goes to the database, and the
// page. The Bank and the database are played here; the rules of the rates have their tests in tests/test_exchange_rates.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fetchRates, ratesUrl } from '../src/rates.js';
import { rateText, ratesHtml, ratesPost } from '../src/rates_view.js';
import { untranslated } from './chinese.mjs';

const binding = { instance_uid: 'synthetic' };
const ask = (n, over = {}) => ({ ok: true, state: 'ASK', request_id: `r${n}`, currencies: ['EUR', 'USD'], from: '2026-07-03', to: '2026-07-10', ...over });
function database(...answers) {
  const calls = [];
  const query = async (text, params) => {
    calls.push([params[1], JSON.parse(params[2])]);
    assert.match(text, /^SELECT tfai_bk\.fx_step\(/);
    return [{ r: answers.shift() ?? { ok: true, state: 'NOTHING' } }];
  };
  return { query, calls };
}

test('the question to the Bank holds currencies and days and nothing else; the answer goes to the database as it came', async () => {
  const seen = [];
  const db = database(ask(1), { ok: true, state: 'RECORDED', changed: 2 });
  const fetchImpl = async (url, init) => { seen.push([url, init]); return new Response('{"observations": []}', { status: 200 }); };
  assert.equal(await fetchRates({ query: db.query, binding, fetchImpl }), 'NOTHING');
  assert.equal(seen[0][0], 'https://www.bankofcanada.ca/valet/observations/FXEURCAD,FXUSDCAD/json?start_date=2026-07-03&end_date=2026-07-10');
  assert.deepEqual([seen.length, Object.keys(seen[0][1]).sort(), seen[0][1].headers, seen[0][1].redirect], [1, ['headers', 'redirect', 'signal'], { accept: 'application/json' }, 'manual']);
  assert.deepEqual(db.calls, [['CLAIM', {}], ['RECORD', { request_id: 'r1', status: 200, body: '{"observations": []}' }], ['CLAIM', {}]]);
  assert.equal(ratesUrl({ currencies: ['USD'], from: 'a', to: 'b' }).startsWith('https://www.bankofcanada.ca/'), true);
});

test('a failure is told to the database, which says whether to go on; an unusual question is never sent', async () => {
  for (const [fetchImpl, told] of [[async () => { throw new Error('down'); }, { error: 'NETWORK' }], [async () => new Response('no', { status: 503 }), { status: 503, body: '' }],
    [async () => new Response('x', { status: 200, headers: { 'content-length': '3000000' } }), { error: 'TOO_LARGE' }]]) {
    const db = database(ask(1), { ok: true, state: 'FAILED' }, { ok: true, state: 'WAIT' });
    assert.equal(await fetchRates({ query: db.query, binding, fetchImpl }), 'WAIT');
    assert.deepEqual(db.calls, [['CLAIM', {}], ['RECORD', { request_id: 'r1', ...told }], ['CLAIM', {}]]);
  }
  const db = database(ask(1, { currencies: ['USD/../x'] }), { ok: true, state: 'FAILED' }, { ok: true, state: 'WAIT' });
  assert.equal(await fetchRates({ query: db.query, binding, fetchImpl: () => assert.fail('no request') }), 'WAIT');
  assert.equal(await fetchRates({ query: null, binding, fetchImpl: () => assert.fail('no request') }), 'UNAVAILABLE');
  assert.equal(await fetchRates({ query: async () => { throw new Error('closed'); }, binding, fetchImpl: () => assert.fail('no request') }), 'UNAVAILABLE');
});

test('a currency without an answer holds no other one up: the next question follows, and the page names the silent one (9.41)', async () => {
  const asked = [];
  const db = database(ask(1, { currencies: ['XTS'] }), { ok: true, state: 'FAILED' }, ask(2, { currencies: ['USD'] }), { ok: true, state: 'RECORDED', changed: 1 });
  const fetchImpl = async (url) => { asked.push(url.match(/observations\/([^/]+)/)[1]); return asked.length === 1 ? new Response('{"message": "Series not found"}', { status: 404 }) : new Response('{"observations": []}', { status: 200 }); };
  assert.equal(await fetchRates({ query: db.query, binding, fetchImpl }), 'NOTHING');
  assert.deepEqual([asked, db.calls.map(([step]) => step)], [['FXXTSCAD', 'FXUSDCAD'], ['CLAIM', 'RECORD', 'CLAIM', 'RECORD', 'CLAIM']]);
  const show = (silent) => ratesHtml({ ok: true, currencies: ['USD'], used: [], changes: [], typed: [], own: [], service: { silent } }, 'c', 'id').body;
  const page = show([{ currency: 'XTS', reason: 'NO_SERIES', since: '2026-07-10T15:00:00Z' }]);
  assert.ok(page.includes('The Bank of Canada gives no usable rates for XTS. Enter an own rate for the days you need.') && page.includes('The Bank of Canada publishes no such rate') && !page.includes('undefined'));
  assert.deepEqual(untranslated(page), []);
  assert.ok(!show([]).includes('no usable rates') && !show(undefined).includes('no usable rates'));
});

test('a rate is shown with its source, its day, the time of retrieval and its marks; what a person wrote stays data', () => {
  const t = rateText({ state: 'OK', rate: '1.3900', from: 'BANK', rate_date: '2026-03-13', retrieved_at: '2026-07-10T15:00:00+00:00', old: true, provisional: true });
  for (const x of ['1.3900', 'Bank of Canada', '2026-03-13', 'retrieved', 'Provisional', 'Old rate']) assert.ok(t.includes(x), x);
  assert.ok(rateText({ state: 'FETCHING' }).includes('is being fetched') && rateText({ state: 'MISSING' }).includes('is missing') && rateText(null).includes('is missing'));
  const page = ratesHtml({ ok: true, currencies: ['USD'], used: [], changes: [], typed: [], service: {}, own: [{ currency: 'USD', day: '2026-05-05', rate: '1.4050', reason: '<b>x</b>', source: 'Contract', set_by: 'Synthetic', set_at: '2026-07-10T15:00:00Z', latest: true }] }, 'c', 'id').body;
  assert.ok(page.includes('&lt;b&gt;x&lt;/b&gt;') && !page.includes('<b>x</b>') && page.includes('value="USD|2026-05-05"'));
});

test('the forms send one own rate or withdraw one, and a refusal says why', async () => {
  const sent = [];
  const call = async (tool, p) => { sent.push([tool, p]); return p.rate === '0' ? { ok: false, code: 'E-INPUT', field: 'rate' } : { ok: true, outcome: 'RECORDED' }; };
  const form = (o) => new URLSearchParams(o);
  assert.equal((await ratesPost('set', form({ currency: 'USD', day: '2026-05-05', rate: '1.4050', reason: 'Contract', source: 'Page 2' }), 'cid', { call })).ok, true);
  assert.equal((await ratesPost('set', form({ withdraw: 'yes', own: 'USD|2026-05-05', reason: 'Over' }), 'cid', { call })).ok, true);
  const no = await ratesPost('set', form({ currency: 'USD', day: '2026-05-05', rate: '0', reason: 'x', source: 'y' }), 'cid', { call });
  assert.deepEqual([no.ok, no.text], [false, 'Not done: this entry is not right: exchange rate.']);
  assert.deepEqual(sent.slice(0, 2), [['fx_rate_set', { company_id: 'cid', currency: 'USD', day: '2026-05-05', reason: 'Contract', rate: '1.4050', source: 'Page 2' }],
    ['fx_rate_set', { company_id: 'cid', currency: 'USD', day: '2026-05-05', reason: 'Over', withdraw: true }]]);
  assert.equal(await ratesPost('other', form({}), 'cid', { call }), null);
});
