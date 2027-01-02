// Full pass (R-289, F-528; criteria 5.37 and 22.14): a form that is refused comes back with what was typed, and the reason stands beside the field it speaks of, on
// every page; the browser has a sentence of its own for every rule that stands on a field. What the browser itself does is in tests/test_standard.py. Synthetic data only.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { FIELD_SAYS, PATTERN_SAYS } from '../src/field_script.js';
import { formState, formsOf, reasonIn } from '../src/form_state.js';
import { makeTranslator } from '../src/lang.js';
import { ZH_FORMS } from '../src/zh.js';
import { PAGES } from './all_pages.mjs';
import { untranslated } from './chinese.mjs';

const HIDDEN = new Set(['hidden', 'submit', 'button', 'reset', 'image']);
const shown = (f) => f.controls.filter((c) => c.name && !HIDDEN.has(c.type) && !('disabled' in c.attrs));
const first = (c) => c.options.find((o) => o.attrs.value)?.attrs.value ?? '';
const typed = (c, i) => (c.type === 'select' ? first(c) : ['checkbox', 'radio'].includes(c.type) ? c.attrs.value ?? 'on' : `Synthetic "<${i}>"`);
const textAt = (html, id) => html.match(new RegExp(`<span class="msg wrong" id="m-${id.replace(/[^\w-]/g, '\\$&')}" translate="no">([^<]*)</span>`))?.[1];

test('a refused form of any page comes back with what was typed and with the reason beside the field', () => {
  let n = 0;
  const wrong = [];
  for (const [name, page] of Object.entries(PAGES)) {
    const body = page('en');
    if (body.includes('id="refused-field"')) continue;  // it came back refused already
    const forms = formsOf(body);
    forms.forEach((f, at) => {
      if ('data-form' in f.attrs || 'data-upload' in f.attrs || f.attrs.method !== 'post') return;
      const fields = shown(f);
      const sent = new URLSearchParams(f.controls.filter((c) => c.type === 'hidden' && c.name).map((c) => [c.name, c.attrs.value ?? '']));
      fields.forEach((c, i) => { if (c.type !== 'file' && !(c.type === 'radio' && sent.has(c.name))) sent.append(c.name, typed(c, i)); });
      for (const c of new Map(fields.map((x) => [x.name, x])).values()) {
        n += 1;
        const out = formState(body, { action: f.action, form: sent, refusal: { ok: false, code: 'E-INPUT', field: c.name }, says: 'Synthetic <reason>.' });
        const now = formsOf(out);
        const marked = now.flatMap((g, k) => g.controls.filter((x) => 'aria-invalid' in x.attrs && x.attrs['aria-describedby']?.startsWith('m-') && textAt(out, x.attrs['aria-describedby'].slice(2)) === 'Synthetic &lt;reason&gt;.').map((x) => [k, x.name]));
        const want = c.name === 'reason_code' && fields.some((x) => x.name === 'reason') ? 'reason' : c.name;  // a reason was chosen: then the own words are missing
        if (marked.length !== 1 || marked[0][0] !== at || marked[0][1] !== want) { wrong.push(`${name} | ${f.action} (${at}) | ${c.name} | ${JSON.stringify(marked)}`); continue; }
        for (const x of shown(now[at])) {
          if (['password', 'file'].includes(x.type) || 'data-secret' in x.attrs) { if (x.attrs.value && x.attrs.value !== f.controls.find((y) => y.name === x.name).attrs.value) wrong.push(`${name} | ${f.action} | ${x.name} came back`); continue; }
          const got = x.type === 'select' ? x.options.find((o) => 'selected' in o.attrs)?.attrs.value ?? '' : ['checkbox', 'radio'].includes(x.type) ? ('checked' in x.attrs ? x.attrs.value ?? 'on' : null) : x.tag === 'textarea' ? out.slice(x.after, x.close).replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>') : x.attrs.value;
          if (got !== null && !sent.getAll(x.name).includes(got)) wrong.push(`${name} | ${f.action} | ${x.name} has ${got}, not what was typed`);
        }
      }
    });
  }
  assert.deepEqual([...new Set(wrong)], []);
  assert.ok(n > 100, String(n));
});

test('every sentence of every page has its Chinese', () => {
  const left = new Map();
  for (const [name, page] of Object.entries(PAGES)) for (const t of untranslated(page('en'))) left.set(t, name);
  assert.deepEqual([...left].map(([t, name]) => `${name} | ${t}`), []);
});

test('a refusal without a field stands beside the field that its code means, and otherwise only above the page', () => {
  const page = '<form method="post" action="/app/x"><input type="hidden" name="file_id" value="a"><details><div class="field"><input name="note" value=""></div></details><input type="password" name="pin" value=""></form><form method="post" action="/app/x"><input type="hidden" name="file_id" value="b"><input name="note"></form>';
  const form = new URLSearchParams({ file_id: 'a', note: '', pin: '1234' });
  const out = formState(page, { action: '/app/x', form, refusal: { code: 'E-REASON-MISSING' }, says: 'Write a note.' });
  assert.match(out, /<details open><div class="field bad"><input name="note" value="" id="refused-field" aria-invalid="true" aria-describedby="m-refused-field" autofocus><span class="msg wrong" id="m-refused-field" translate="no">Write a note\.<\/span><\/div><\/details>/);
  assert.ok(!out.includes('1234') && !out.slice(out.indexOf('</form>') + 7).includes('wrong'), 'a secret does not come back, and the form of the other record is left alone');
  assert.ok(!formState(page, { action: '/app/x', form, refusal: { code: 'E-YEAR-LOCKED' }, says: 'The year is closed.' }).includes('class="msg'));
  assert.equal(formState(page, { action: '/app/y', form, refusal: { field: 'note' }, says: 'x' }), page);
  assert.deepEqual([reasonIn('Not done: write a note.'), reasonIn('未完成：请写备注。'), reasonIn('A sentence.'), reasonIn('')], ['Write a note.', '请写备注。', 'A sentence.', '']);
});

test('a text area, a box outside its form and a secret: each comes back as it must', () => {
  const page = '<input type="checkbox" name="pick" value="1" form="many"><input type="checkbox" name="pick" value="2" form="many"><form method="post" id="many" action="/app/m"><input name="note"></form>'
    + '<form method="post" action="/app/t"><textarea name="body">What the draft said</textarea><input type="text" name="sin" data-secret></form>';
  const many = formState(page, { action: '/app/m', form: new URLSearchParams([['pick', '2'], ['note', 'a']]), refusal: { field: 'note' }, says: 'Synthetic.' });
  assert.ok(many.includes('value="2" form="many" checked') && !many.includes('value="1" form="many" checked'), many);
  const text = formState(page, { action: '/app/t', form: new URLSearchParams([['body', 'Mine <b>'], ['sin', '123 456 782']]), refusal: { code: 'E-SIN' }, says: 'Not valid.' });
  assert.ok(text.includes('<textarea name="body">Mine &lt;b&gt;</textarea>') && !text.includes('123 456 782'), text);
  assert.match(text, /name="sin" data-secret id="refused-field"/);
  // an offer that the sent page did not show yet keeps its tick; one that the person took away stays away
  const offers = ['a', 'b'].map((v) => `<input type="hidden" name="offer" value="${v}"><input type="checkbox" name="take" value="${v}" checked data-of="offer">`).join('');
  const back = formState(`<form method="post" action="/app/o">${offers}<input name="note"></form>`, { action: '/app/o', form: new URLSearchParams([['offer', 'a'], ['note', 'x']]), refusal: { field: 'note' }, says: 'Synthetic.' });
  assert.deepEqual(formsOf(back)[0].controls.filter((c) => c.name === 'take').map((c) => 'checked' in c.attrs), [false, true]);
});

test('a refusal finds the field that the page calls otherwise', () => {
  const form = (fields) => `<form method="post" action="/app/x">${fields}</form>`;
  const at = (fields, field, sent = {}) => formsOf(formState(form(fields), { action: '/app/x', form: new URLSearchParams(sent), refusal: { field }, says: 'Synthetic.' }))[0].controls.find((c) => 'aria-invalid' in c.attrs)?.name;
  assert.deepEqual([at('<input name="v_total">', 'total'), at('<input name="v_party">', 'supplier'), at('<input name="km:2025"><input name="km:2026">', 'opening_km', { 'km:2026': '5' }), at('<input name="km:2025">', 'opening_km'), at('<input name="note">', 'total')],
    ['v_total', 'v_party', 'km:2026', 'km:2025', undefined]);
});

test('each rule on a field has its own sentence, and each sentence its Chinese one', () => {
  const src = new URL('../src/', import.meta.url);
  const rules = new Map();
  const add = (p, where) => rules.set(p, where);
  for (const f of readdirSync(src).filter((x) => x.endsWith('_view.js'))) {
    const text = readFileSync(new URL(f, src), 'utf8');
    for (const m of text.matchAll(/pattern="([^"$]+)"/g)) add(m[1].replaceAll('\\\\', '\\'), f);
    for (const line of text.split('\n')) if (/\bpattern\b|const (MONEY|NUMBER|CODE) = '/.test(line)) for (const m of line.matchAll(/'((?:-\?)?\(?[[(][^' ]*(?:\[ [^']*)?)'/g)) if (/\[[0-9A-Za-z]/.test(m[1])) add(m[1].replaceAll('\\\\', '\\'), f);
  }
  for (const [name, page] of Object.entries(PAGES)) for (const f of formsOf(page('en'))) if (!('data-form' in f.attrs)) for (const c of f.controls) if (c.attrs.pattern) add(c.attrs.pattern, name);
  assert.ok(rules.size > 15, String(rules.size));
  assert.deepEqual([...rules].filter(([p]) => !PATTERN_SAYS[p]), []);
  for (const p of Object.keys(PATTERN_SAYS)) new RegExp(`^(?:${p})$`, 'v');  // as the browser reads it
  const zh = makeTranslator(ZH_FORMS);
  assert.deepEqual([...Object.values(FIELD_SAYS), ...Object.values(PATTERN_SAYS)].filter((t) => !/[\u4e00-\u9fff]/.test(zh(t) ?? '')), []);
});
