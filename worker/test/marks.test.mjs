// Correction 2 (Owner, 2026-12-28): the box "all of them" of a list ticks every box of the list, and "Another reason" has a field for the
// person's own words on every page that offers the list of reasons. Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { pageScript } from '../src/look.js';
import { reasonAsk, reasonLabels, reasonOf, reasonRefusal } from '../src/reason_view.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

// the script of the pages as the browser runs it, on a document that holds only what the boxes need
function page() {
  const on = {};
  const doc = { body: { classList: { add() {}, remove() {}, contains: () => false } }, querySelector: () => null, querySelectorAll: () => [], addEventListener: (name, f) => { const before = on[name]; on[name] = before ? (ev) => { before(ev); f(ev); } : f; } };
  new Function('document', 'window', pageScript())(doc, { addEventListener() {}, clearTimeout() {}, setTimeout() {}, location: {} });
  const form = { boxes: [], noValidate: true, querySelectorAll: (q) => {
    const name = /^input\[type="checkbox"\]\[name="([a-z_]+)"\]$/.exec(q)?.[1];
    assert.ok(name || q === 'input[data-marks]', q);
    return form.boxes.filter((b) => (name ? b.name === name : b.dataset.marks));
  } };
  const box = (name, checked, marks) => { const b = { type: 'checkbox', name, checked, dataset: marks ? { marks } : {}, form }; form.boxes.push(b); return b; };
  return { box, set: (b, checked) => { b.checked = checked; on.change({ target: b }); }, on };
}

test('the box "all of them" ticks the boxes of its list and no other; one tick taken away takes it from "all" as well', () => {
  const p = page();
  const rows = [p.box('row', false), p.box('row', true), p.box('row', false)];
  const other = p.box('confirm', false);
  const all = p.box('all', false, 'row');
  p.set(all, true);
  assert.deepEqual([...rows.map((b) => b.checked), other.checked], [true, true, true, false]);
  p.set(rows[1], false);
  assert.deepEqual([all.checked, ...rows.map((b) => b.checked)], [false, true, false, true]);
  p.set(rows[1], true);
  assert.equal(all.checked, false, 'every box ticked by hand is not "all": the list may hold more than it shows');
  p.set(all, true);
  p.set(all, false);
  assert.deepEqual(rows.map((b) => b.checked), [false, false, false]);
  p.set(other, true);
  p.on.change({ target: { type: 'text' } });
  p.on.change({ target: { type: 'checkbox', form: null } });
});

test('every box of a page that stands for all rows is bound to them', () => {
  const src = new URL('../src/', import.meta.url);
  for (const f of readdirSync(src).filter((x) => x.endsWith('_view.js'))) for (const m of readFileSync(new URL(f, src), 'utf8').matchAll(/<input type="checkbox"[^>]*name="all"[^>]*>/g)) assert.match(m[0], /data-marks="[a-z_]+"/, `${f}: ${m[0]}`);
});

test('the list of reasons comes with a field for own words, which are sent as they were typed', () => {
  const t = reasonAsk('OTHER', 'A "short" <b>word</b>');
  assert.ok(t.includes('<option value="OTHER" selected>') && t.includes('name="reason"') && t.includes('value="A &quot;short&quot; &lt;b&gt;word&lt;/b&gt;"'));
  const f = (o) => new URLSearchParams(o);
  assert.deepEqual(reasonOf(f({ reason_code: 'OTHER', reason: '  Paid   before the\nfirst year ' })), { reason_code: 'OTHER', reason: 'Paid before the first year' });
  assert.deepEqual(reasonOf(f({ reason_code: 'LATE_DOCUMENT', reason: '' })), { reason_code: 'LATE_DOCUMENT' });
  assert.deepEqual(reasonOf(f({ reason_code: 'constructor' })), {});
  const no = reasonRefusal({ code: 'E-INPUT-TEXT', field: 'reason', min: 3 });
  assert.equal(no, 'write the reason in your own words, in at least three letters');
  assert.equal(reasonRefusal({ code: 'E-INPUT-TEXT', field: 'note', min: 3 }), undefined);
  const zh = makeTranslator(ZH);
  assert.deepEqual([...untranslated(t.replaceAll('A &quot;short&quot; &lt;b&gt;word&lt;/b&gt;', '')), ...reasonLabels().filter((x) => zh(x) === null)], []);
  assert.ok(zh(`Not done: ${no}.`) && !/[a-z]{4}/.test(zh(`Not done: ${no}.`)));
});
