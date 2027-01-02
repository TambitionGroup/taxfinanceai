// Next version, step 7, block 7.2: quotes, invoices with their credit notes, and recurring invoices (sale_view.js, store_write.js, home_view.js; R-252 to R-257;
// criteria 16.19 to 16.32 as far as a page has a part in them). What each page shows, what each button sends, and what is said after a refusal. The rules and the
// figures of the database have their tests in tests/test_sale_papers.py; the script of the form is tried in a real browser in tests/test_step7_browser.py.
// Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { saleFile, saleHtml, saleLabels, salePost, salePreview, saleQuery, saleReads, saleRefusal, saleTitle, saleValues } from '../src/sale_view.js';
import { salePage } from '../src/store_write.js';
import { SALE_STEPS, clientMay, forRights } from '../src/role_view.js';
import { matters } from '../src/home_view.js';
import { icon } from '../src/look.js';
import { makeTranslator, textIn } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { ABROAD, CHOICES, FIGURES, LOGO, VALUES, countAnswer, draftOf, formAnswer, listAnswer, paperOf, rowOf, shownAnswer } from './sale_world.mjs';

const KINDS = { invoices: 'INVOICE', quotes: 'QUOTE', plans: 'PLAN' };
const address = (s) => new URL(`https://tfai.test/app/c/${CID}/sales${s}`);
const q = (s) => saleQuery(address(s));
const reads = (s) => saleReads(address(s));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<(script|style|template)\b[^]*?<\/\1>/g, ' ').replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/sales/[a-z]+/${action}"[^>]*>[^]*?</form>`))?.[0];
// what a browser sends of a form: texts, chosen options, marked boxes and areas of text. The model of a new line stands in a template, which a browser does not send
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner, area, words] of html.replace(/<template\b[^]*?<\/template>/g, '').matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>|<textarea\b([^>]*)>([^]*?)<\/textarea>/g)) {
    const attrs = box ?? list ?? area;
    const at = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : words ?? at('value') ?? ''));
  }
  return f;
}
const body = (o) => { const f = new FormData(); for (const [k, v] of Object.entries(o)) for (const x of [v].flat()) f.append(k, x); return f; };
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const draft = (kind, over = {}, more = {}) => saleHtml({ record: formAnswer(KINDS[kind], draftOf(KINDS[kind], over), more) }, 't', CID, { kind, id: id(5), edit: true }, {});
const shown = (kind, over = {}, row = {}, opts = {}) => { const key = Object.keys(KINDS).find((k) => KINDS[k] === kind) ?? 'invoices'; return saleHtml({ sale: listAnswer(KINDS[key], [rowOf(kind, row)]), record: shownAnswer(kind, over, row) }, 't', CID, { kind: key, id: id(5) }, opts); };
const list = (kind, rows, over = {}, query = {}) => saleHtml({ sale: listAnswer(KINDS[kind], rows, over) }, 't', CID, { kind, ...query }).body;
const actions = (html) => [...html.matchAll(/<form method="post" action="\/app\/sales\/([a-z]+\/[a-z]+)"/g)].map((m) => m[1]).sort();

test('the address names the list, one paper, an empty form or the state asked for, and nothing else', () => {
  assert.deepEqual(q(''), { kind: 'invoices' });
  assert.deepEqual(q('?kind=constructor&id=x&new=2&from=0&state=draft&q=%20'), { kind: 'invoices', state: 'draft' });
  assert.deepEqual(q(`?kind=quotes&id=${id(4).toUpperCase()}&edit=1&state=overdue&q=%20ab%20&from=50`), { kind: 'quotes', id: id(4), edit: true, q: 'ab', from: 50 });
  assert.deepEqual(q(`?new=1&customer=${id(1)}`), { kind: 'invoices', fresh: true, customer: id(1) });
  assert.deepEqual(q('?kind=plans&state=paused'), { kind: 'plans', state: 'paused' });
  assert.deepEqual(reads('?state=remind&q=ab&from=50'), [['sale', 'sale_list', { kind: 'INVOICE', state: 'REMIND', q: 'ab', offset: 50 }]]);
  assert.deepEqual(reads(`?kind=quotes&id=${id(4)}`), [['sale', 'sale_list', { kind: 'QUOTE' }], ['record', 'sale_list', { kind: 'QUOTE', view: 'FORM', id: id(4) }]]);
  assert.deepEqual(reads(`?kind=plans&id=${id(4)}&edit=1`), [['record', 'sale_list', { kind: 'PLAN', view: 'FORM', id: id(4) }]], 'a form needs the whole width: no list is read for it');
  assert.deepEqual(reads('?new=1'), [['record', 'sale_list', { kind: 'INVOICE', view: 'FORM' }]]);
  const known = JSON.parse(readFileSync(new URL('../../contracts/tools/sale_list.json', import.meta.url), 'utf8'));
  assert.ok(known['x-read-only'] && ['kind', 'view', 'id', 'state', 'q', 'offset', 'version_no'].every((k) => k in known.properties));
  assert.deepEqual(Object.keys(KINDS).map(saleTitle), ['Invoices', 'Quotes', 'Recurring invoices']);
});

test('a form sends back exactly what the draft holds: no field is lost or changed when a person only presses Save', () => {
  for (const [kind, k] of Object.entries(KINDS)) {
    const html = formOf(draft(kind).body, 'save');
    const got = saleValues(kind, sent(html));
    const filled = (v) => Object.fromEntries(Object.entries(v).filter(([, x]) => x !== null && x !== ''));
    const { due, lines, files, ...was } = VALUES[k];
    const { lines: now, files: papers, ...rest } = got;
    assert.deepEqual(filled(rest), was, `${kind}: a due day that follows from the days to pay is not sent as a chosen one (${due})`);
    assert.deepEqual(papers, files);
    // the name of a line belongs to its product; the database takes it from there
    assert.deepEqual(now.map(filled), lines.map(({ name, ...l }) => l), `the lines of ${kind}`);
    assert.ok(html.includes('name="version_no" value="2"') && html.includes(`name="id" value="${id(5)}"`) && !html.includes('name="new_id"'));
  }
  const own = formOf(draft('invoices', {}, { record: { ...draftOf('INVOICE'), values: { ...VALUES.INVOICE, terms: undefined, due: '2026-07-20' } } }).body, 'save');
  assert.equal(saleValues('invoices', sent(own)).due, '2026-07-20', 'a chosen due day stays');
});

test('a new paper begins with today, the notes of the company and the customer it was opened for, and its number of the form stays the same', () => {
  const html = saleHtml({ record: formAnswer('INVOICE') }, 't', CID, { kind: 'invoices', fresh: true, customer: id(2) }).body;
  const f = sent(formOf(html, 'save'));
  assert.deepEqual(['customer', 'date', 'notes', 'footer', 'currency', 'language'].map((k) => f.get(k)), [id(2), '2026-07-10', CHOICES.notes, CHOICES.footer, '', '']);
  assert.match(f.get('new_id'), /^[0-9a-f-]{36}$/);
  assert.ok(html.includes('Currency of the customer') && html.includes('Language of the customer') && html.includes('Save the draft first.') && !formOf(html, 'issue') && html.includes('data-paper="live"') && /data-form data-sale data-now/.test(html));
  assert.deepEqual(actions(html), ['invoices/save']);
  const empty = saleHtml({ record: formAnswer('INVOICE', undefined, { choices: { ...CHOICES, customers: [], products: [] } }) }, 't', CID, { kind: 'invoices', fresh: true }).body;
  assert.ok(empty.includes('The first step is a customer.') && empty.includes(`/app/c/${CID}/records?kind=customers&new=1`.replace('&', '&amp;')));
  assert.deepEqual(sent(formOf(empty, 'save')).getAll('line'), ['k1'], 'without products the first line is there already');
  const plan = saleHtml({ record: formAnswer('PLAN') }, 't', CID, { kind: 'plans', fresh: true }).body;
  const p = sent(formOf(plan, 'save'));
  assert.deepEqual(['every', 'unit', 'first', 'end_kind'].map((k) => p.get(k)), ['1', 'MONTH', '2026-07-10', 'NEVER']);
});

test('beside the form stands what the first step does and what it still needs; the button works only when nothing is missing (16.26)', () => {
  for (const [kind, title, button, action] of [['invoices', 'Issue the invoice', 'Issue', 'issue'], ['quotes', 'Open the quote', 'Open the quote', 'open'], ['plans', 'Start the recurring invoice', 'Start now', 'start']]) {
    const ready = draft(kind).body;
    const f = formOf(ready, action);
    assert.ok(ready.includes(`<h3>${title}</h3>`) && f.includes(`${button}</button>`) && /<button data-saved>/.test(f), kind);
    assert.deepEqual([sent(f).get('id'), sent(f).get('version_no'), sent(f).get('seal')], [id(5), '2', 'cd'.repeat(32)]);
    assert.ok(/data-needs-box hidden/.test(ready));
  }
  const html = draft('invoices', {}, { faults: [{ field: 'rate', rule: 'F-491', says: 'There is no rate for this day. Enter one with its source.' }], missing: [{ field: 'customer', rule: 'F-479', says: 'The customer has no address. Add street and city to the customer.' },
    { field: 'company', rule: 'F-017', says: 'The company has no address. Add it to the company settings.' }, { field: 'lines', rule: 'F-484', says: 'Add at least one line.' }] }).body;
  const needs = [...html.match(/data-needs>([^]*?)<\/ul>/)[1].matchAll(/<li><span>([^<]+)<\/span>(?: <a href="([^"]+)">Open it<\/a>)?<\/li>/g)].map((m) => [m[1], back(m[2] ?? '')]);
  assert.deepEqual(needs, [['There is no rate for this day. Enter one with its source.', `/app/c/${CID}/rates`], ['The customer has no address. Add street and city to the customer.', `/app/c/${CID}/records?kind=customers&id=${id(1)}`],
    ['The company has no address. Add it to the company settings.', `/app/c/${CID}/settings`], ['Add at least one line.', '']]);
  assert.ok(/<button data-saved disabled>/.test(formOf(html, 'issue')));
  const own = draft('invoices').body;
  assert.ok(/<dt>Income account<\/dt><dd translate="no">Synthetic rent income, Sales and services<\/dd>/.test(own), 'the accounts it will be booked on stand before the press');
});

test('the figures beside the lines are those of the database (16.19, 16.28)', () => {
  const html = draft('invoices').body;
  const sums = (h) => [...h.match(/data-sums[^>]*>([^]*?)<\/dl>/)[1].matchAll(/<dt[^>]*>([^<]*)<\/dt><dd[^>]*>([^<]*)<\/dd>/g)].map((m) => [m[1], m[2]]);
  assert.deepEqual(sums(html), [['Subtotal', '150.00'], ['Discount', '-15.00'], ['HST 13 %', '17.55'], ['Total', 'CAD 152.55']]);
  assert.deepEqual([...html.matchAll(/<output data-amount="(k[0-9])"[^>]*>([^<]*)</g)].map((m) => [m[1], m[2]]), [['k1', '100.00'], ['k2', '50.00']]);
  assert.deepEqual(sums(draft('invoices', { currency: 'USD' }, { figures: ABROAD }).body), [['Subtotal', '1,000.00'], ['GST/HST at 0 %', '0.00'], ['Total', 'USD 1,000.00'], ['Value in CAD', '1,400.00'], ['Rate of the Bank of Canada', '1.4000 (2026-07-10)']]);
  assert.deepEqual(sums(draft('quotes', {}, { figures: { ...FIGURES, deposit: '40.00' } }).body).at(-1), ['Deposit asked for', '40.00']);
});

test('save sends the whole form with the version the person saw, and says what happened', async () => {
  const form = sent(formOf(draft('invoices').body, 'save'));
  const k = recorder({ ok: true, outcome: 'RECORDED', record: draftOf('INVOICE', { version_no: 3 }) });
  const r = await salePost('invoices', 'save', form, CID, k);
  assert.deepEqual([r.ok, r.text, r.view], [true, 'The draft is saved.', `?kind=invoices&id=${id(5)}&edit=1`]);
  const [tool, p] = k.calls[0];
  assert.deepEqual([tool, p.company_id, p.kind, p.id, p.version_no, p.new_id, k.calls.length], ['sale_set', CID, 'INVOICE', id(5), 2, undefined, 1]);
  assert.deepEqual(p.values, saleValues('invoices', form));
  const known = JSON.parse(readFileSync(new URL('../../contracts/tools/sale_set.json', import.meta.url), 'utf8')).properties;
  assert.deepEqual(Object.keys(p).filter((x) => !(x in known)), []);
  assert.equal((await salePost('invoices', 'save', form, CID, recorder({ ok: true, outcome: 'UNCHANGED', record: draftOf('INVOICE') }))).text, 'Nothing was changed.');
  assert.equal((await salePost('quotes', 'save', sent(formOf(draft('quotes').body, 'save')), CID, recorder({ ok: true, outcome: 'RECORDED', record: rowOf('QUOTE') }))).text, 'The quote is changed. Its new PDF is being made.');
  assert.equal((await salePost('plans', 'save', sent(formOf(draft('plans').body, 'save')), CID, recorder({ ok: true, outcome: 'RECORDED', record: rowOf('PLAN') }))).text, 'The recurring invoice is changed. The change counts for the drafts to come.');
  const fresh = sent(formOf(saleHtml({ record: formAnswer('QUOTE') }, 't', CID, { kind: 'quotes', fresh: true }).body, 'save'));
  const n = recorder({ ok: false, code: 'E-STATE-TRANSITION', version_no: 1 });
  const again = await salePost('quotes', 'save', fresh, CID, n);
  assert.equal(n.calls[0][1].new_id, fresh.get('new_id'));
  assert.deepEqual([again.ok, again.view, n.calls.length], [false, `?kind=quotes&id=${fresh.get('new_id')}&edit=1`, 1], 'the first press arrived already: its draft opens instead of a second one');
});

test('a wrong field has its message beside it, on the right line, and everything that was typed stays (16.26)', async () => {
  const form = sent(formOf(draft('invoices').body, 'save'));
  form.set('k1.price', 'abc'); form.set('customer', ''); form.set('terms', '400');
  // the lines were moved: the second line of the form is the first of the database
  form.delete('line'); form.append('line', 'k2'); form.append('line', 'k1');
  const faults = [{ field: 'customer', rule: 'F-479', says: 'Choose a customer.' }, { field: 'terms', rule: 'F-482', says: 'Enter a number from 0 to 365.' }, { field: 'lines_2_price', rule: 'F-486', says: 'Enter a price. 0.00 is possible.' }];
  const count = countAnswer('INVOICE', { at: [1], figures: { ...FIGURES, lines: ['50.00'] }, faults, missing: [] });
  const k = recorder({ ok: false, code: 'E-FIELDS', faults }, count);
  const r = await salePost('invoices', 'save', form, CID, k);
  assert.deepEqual([r.ok, r.text, k.calls.map((c) => c[0])], [false, 'Nothing was saved: some fields need a correction; the reason stands beside each.', ['sale_set', 'sale_count']]);
  const html = saleHtml({ record: formAnswer('INVOICE', draftOf('INVOICE')) }, 't', CID, { kind: 'invoices', id: id(5), edit: true }, { typed: r.typed }).body;
  const f = formOf(html, 'save');
  const beside = (n) => f.match(new RegExp(`<div class="field bad[^"]*"><label for="t-${n.replace('.', '\\.')}">[^]*?</div>`))?.[0] ?? '';
  assert.ok(beside('customer').includes('Choose a customer.') && beside('terms').includes('Enter a number from 0 to 365.') && beside('k1.price').includes('Enter a price. 0.00 is possible.') && !beside('k2.price'));
  assert.equal([...f.matchAll(/<span class="msg"/g)].length, 3);
  const now = sent(f);
  assert.deepEqual([now.getAll('line'), now.get('k1.price'), now.get('terms'), now.get('k1.description')], [['k2', 'k1'], 'abc', '400', 'Synthetic work\nby the hour']);
  assert.deepEqual([...f.matchAll(/<output data-amount="(k[0-9])"[^>]*>([^<]*)</g)].map((m) => [m[1], m[2]]), [['k2', '50.00'], ['k1', '']]);
  assert.ok(/<button data-saved disabled>/.test(formOf(html, 'issue')) && html.includes('data-unsaved>Save the changes first.') && html.includes('Save the draft to see the paper.'), 'nothing is issued that was not saved');
});

test('a draft that somebody else changed keeps what was typed and is saved on the newer version', async () => {
  const form = sent(formOf(draft('invoices').body, 'save'));
  form.set('reference', 'SYN-78');
  const r = await salePost('invoices', 'save', form, CID, recorder({ ok: false, code: 'E-STATE-TRANSITION', version_no: 4 }, countAnswer('INVOICE')));
  assert.ok(r.typed.stale && r.text.includes('it was changed in the meantime'));
  const f = sent(formOf(saleHtml({ record: formAnswer('INVOICE', draftOf('INVOICE', { version_no: 4 })) }, 't', CID, { kind: 'invoices', id: id(5), edit: true }, { typed: r.typed }).body, 'save'));
  assert.deepEqual([f.get('reference'), f.get('version_no')], ['SYN-78', '4']);
});

test('without the script a press on Add brings one more line, filled from the product, and nothing is stored (16.18)', async () => {
  const form = sent(formOf(draft('invoices').body, 'save'));
  form.set('add', '1'); form.set('add_product', id(11));
  const values = { ...VALUES.INVOICE, lines: [...VALUES.INVOICE.lines, { product: id(11), name: 'Synthetic hour', description: 'Synthetic work', quantity: '1', unit: 'hour', price: '90.00', taxes: ['HST_ON', 'T1'], account: id(61) }] };
  const k = recorder(countAnswer('INVOICE', { values, at: [1, 2, 3], figures: { ...FIGURES, lines: [...FIGURES.lines, '90.00'] } }));
  const r = await salePost('invoices', 'save', form, CID, k);
  assert.deepEqual([r.ok, r.text, r.view, k.calls.map((c) => c[0])], [true, '', `?kind=invoices&id=${id(5)}&edit=1`, ['sale_count']]);
  assert.deepEqual(k.calls[0][1].values.lines[2], { product: id(11) });
  const html = saleHtml({ record: formAnswer('INVOICE', draftOf('INVOICE')) }, 't', CID, { kind: 'invoices', id: id(5), edit: true }, { typed: r.typed }).body;
  const f = sent(formOf(html, 'save'));
  assert.deepEqual([f.getAll('line'), f.get('k3.price'), f.get('k3.product'), f.getAll('k3.taxes'), f.get('k1.price')], [['k1', 'k2', 'k3'], '90.00', id(11), ['HST_ON', 'T1'], '80.00'], 'the line that stood there keeps its price');
  assert.ok(html.includes('data-amount="k3" translate="no">90.00<'));
  form.set('add_product', '');
  const own = await salePost('invoices', 'save', form, CID, recorder(countAnswer('INVOICE', { faults: [{ field: 'lines_3_description', says: 'Describe what is sold. The CRA asks for it from $500 on.' }, { field: 'lines_1_price', says: 'Enter a price. 0.00 is possible.' }] })));
  assert.deepEqual([own.typed.values['k3.quantity'], own.typed.count.faults.map((x) => x.field)], [['1'], ['lines_1_price']], 'an empty new line is not a mistake yet');
  assert.deepEqual((await salePost('invoices', 'save', form, CID, recorder({ ok: false, code: 'E-INPUT' }))).typed.values.line, ['k1', 'k2', 'k3'], 'also when it cannot be counted');
});

test('every step sends its own values and says what happened', async () => {
  const known = JSON.parse(readFileSync(new URL('../../contracts/tools/sale_do.json', import.meta.url), 'utf8')).properties;
  const draftNow = draftOf('INVOICE', { id: id(6) });
  const steps = [['invoices', 'issue', rowOf('INVOICE'), 'The invoice is issued. Its PDF is being made.'], ['invoices', 'sent', rowOf('INVOICE'), 'It is marked as sent.'], ['invoices', 'remind', rowOf('INVOICE'), 'The reminder is noted.'], ['invoices', 'credit', rowOf('CREDIT_NOTE', { id: id(7) }), 'The credit note is made. Its PDF is being made.'],
    ['invoices', 'correct', draftNow, 'The invoice is credited in full. This draft holds the same lines: correct it and issue it.'], ['invoices', 'copy', draftNow, 'The copy is a new draft.'], ['invoices', 'paper', rowOf('INVOICE'), 'The PDF is being made again.'], ['quotes', 'open', rowOf('QUOTE'), 'The quote is open. Its PDF is being made.'],
    ['quotes', 'accept', rowOf('QUOTE'), 'The quote is marked as accepted.'], ['quotes', 'decline', rowOf('QUOTE'), 'The quote is marked as declined.'], ['quotes', 'convert', draftNow, 'The invoice draft is ready. Look at it and issue it.'], ['plans', 'start', rowOf('PLAN'), 'The recurring invoice is started.'],
    ['plans', 'pause', rowOf('PLAN'), 'The recurring invoice is paused. No draft is prepared until you go on.'], ['plans', 'resume', rowOf('PLAN'), 'The recurring invoice goes on.'], ['plans', 'end', rowOf('PLAN'), 'The recurring invoice is ended.']];
  for (const [kind, action, record, says] of steps) {
    const k = recorder({ ok: true, outcome: 'RECORDED', action: action.toUpperCase(), record });
    const r = await salePost(kind, action, body({ id: id(5), version_no: '2', new_id: id(8), seal: 'cd', day: '2026-07-12', amount: '10.00', reason: 'Synthetic reason', note: 'Synthetic note', file: id(22), foreign: 'x' }), CID, k);
    assert.deepEqual([r.ok, r.text], [true, says], `${kind} ${action}`);
    assert.equal(r.view, `?kind=${record.kind === 'QUOTE' ? 'quotes' : record.kind === 'PLAN' ? 'plans' : 'invoices'}&id=${record.id}${record.state === 'DRAFT' ? '&edit=1' : ''}`);
    assert.deepEqual(k.calls, [['sale_do', { company_id: CID, id: id(5), action: action.toUpperCase(), version_no: 2, day: '2026-07-12', amount: '10.00', reason: 'Synthetic reason', note: 'Synthetic note', file: id(22), seal: 'cd', new_id: id(8) }]]);
    assert.deepEqual(Object.keys(k.calls[0][1]).filter((x) => !(x in known)), []);
  }
  const gone = await salePost('quotes', 'delete', body({ id: id(5), version_no: '2' }), CID, recorder({ ok: true, outcome: 'DELETED' }));
  assert.deepEqual([gone.ok, gone.text, gone.view], [true, 'The draft is deleted.', '?kind=quotes']);
  const never = recorder({ ok: true });
  for (const [kind, action] of [['invoices', 'open'], ['invoices', 'constructor'], ['quotes', 'issue'], ['plans', 'credit'], ['toString', 'save'], ['bills', 'save']]) assert.equal(await salePost(kind, action, body({ id: id(5) }), CID, never), null, `${kind} ${action}`);
  assert.equal(never.calls.length, 0);
  // the user of a CPA may take each of these steps in the companies of this CPA; the database decides about the company
  for (const [kind, list_] of Object.entries(SALE_STEPS)) for (const a of list_) assert.ok(clientMay(`/app/sales/${kind}/${a}`), `${kind} ${a}`);
  assert.ok(!clientMay('/app/sales/invoices/constructor'));
});

test('a second press on Issue changes nothing and says who issued it; a changed amount is looked at again (16.24)', async () => {
  const press = (answer, kind = 'invoices', action = 'issue') => salePost(kind, action, body({ id: id(5), version_no: '2', seal: 'cd' }), CID, recorder(answer));
  const second = await press({ ok: true, outcome: 'UNCHANGED', record: rowOf('INVOICE'), by: 'Synthetic Owner', at: '2026-07-10T15:00:00Z' });
  assert.ok(second.ok && /^This was done already, by Synthetic Owner at 2026-07-10/.test(second.text), second.text);
  assert.equal((await press({ ok: true, outcome: 'UNCHANGED', record: rowOf('PLAN') }, 'plans', 'pause')).text, 'Nothing was changed.');
  const other = await press({ ok: false, code: 'E-SALE-CHANGED', next: 'CAD 90.40' });
  assert.deepEqual([other.ok, other.text, other.view], [false, 'Nothing was done: the amounts were counted anew and the total is now CAD 90.40. Look at the paper and press again.', `?kind=invoices&id=${id(5)}&edit=1`]);
  assert.equal((await press({ ok: false, code: 'E-SALE-STATE', state: 'CREDITED' }, 'invoices', 'credit')).text, 'Nothing was done: this step does not fit its state. The state is: Credited.');
  const missing = await press({ ok: false, code: 'E-FIELDS', faults: [{ field: 'customer', says: 'Choose a customer.' }] });
  assert.deepEqual([missing.text, missing.typed], ['Nothing was done: something is still needed. It stands beside the paper.', undefined]);
  assert.equal((await press({ ok: false, code: 'E-NOT-FOUND' })).view, '?kind=invoices');
  assert.equal((await press({ ok: false, code: 'E-USER-ACTION-REQUIRED' })).text, 'Nothing was done: a person does this in the web application.');
  assert.equal(saleRefusal(undefined).length > 5, true);
});

test('an issued invoice: its facts, its PDF, its entry and the steps that fit its state (16.23, 16.29)', () => {
  const one = (over, row) => shown('INVOICE', over, row).body;
  const html = one({}, {});
  assert.deepEqual(actions(html), ['invoices/copy', 'invoices/correct', 'invoices/credit', 'invoices/remind', 'invoices/sent']);
  const t = plain(html);
  for (const x of ['Syn-Y26-0001', 'Not paid yet CAD 152.55', 'Due date 2026-08-09', 'Entry in the books 7', 'Sent on Not marked yet', 'Reference SYN-77', 'What happened', 'If left empty, all that is left : CAD 152.55']) assert.ok(t.includes(x), `${x}: ${t.slice(0, 1500)}`);
  assert.ok(html.includes('Synthetic Birch &amp; Co &lt;b&gt;') && !html.includes('Co <b>') && !formOf(html, 'save'), 'an issued invoice is not changed any more');
  assert.ok(!/action="[^"]*\/paper"/.test(html) && html.includes('Open the PDF') && html.includes(`<iframe title="The paper for the customer" src="/app/c/${CID}/paper/${id(5)}?kind=invoices&amp;v=2">`));
  const waiting = one({ output: { state: 'REQUESTED' } });
  assert.ok(waiting.includes('The PDF is being made. The number is given and stays.') && waiting.includes('data-poll') && !waiting.includes('Open the PDF'));
  const failed = one({ output: { state: 'FAILED', code: 'E-OUTPUT-WRITE' } });
  assert.deepEqual([sent(formOf(failed, 'paper')).get('id'), failed.includes('The PDF could not be made.')], [id(5), true]);
  assert.ok(one({ output: { state: 'REQUESTED' }, desk: 'E-OUTPUT-NO-FOLDERS' }).includes('The PDF follows as soon as this is settled. The number is given and stays.'));
  const credited = one({ left: '0.00', remind: undefined }, { state: 'CREDITED', open: undefined, credited: '152.55' });
  assert.deepEqual(actions(credited), ['invoices/copy', 'invoices/sent']);
  const part = one({ left: '565.00' }, { total: '1,130.00', open: '565.00', credited: '565.00', state: 'ISSUED' });
  assert.ok(plain(part).includes('CAD 565.00') && plain(part).includes('Credited 565.00'));
  const note = shown('CREDIT_NOTE').body;
  assert.deepEqual([actions(note), plain(note).includes('Reason Synthetic reason')], [['invoices/sent'], true]);
  const abroad = one({ figures: ABROAD }, { currency: 'USD', total: '1,000.00' });
  assert.ok(plain(abroad).includes('Value in CAD 1,400.00 (1.4000, 2026-07-10, Bank of Canada)'));
  const kin = one({ related: [rowOf('CREDIT_NOTE', { id: id(7) }), draftOf('INVOICE', { id: id(8) }), rowOf('QUOTE', { id: id(9), state: 'CONVERTED' })] });
  assert.deepEqual([...kin.match(/<section class="related">[^]*?<\/section>/)[0].matchAll(/href="([^"]+)"/g)].map((m) => back(m[1]).split('?')[1]), [`kind=invoices&id=${id(7)}`, `kind=invoices&id=${id(8)}&edit=1`, `kind=quotes&id=${id(9)}`]);
});

test('what was typed for a credit note comes back with its reason (16.29)', async () => {
  const f = sent(formOf(shown('INVOICE').body, 'credit'));
  f.set('amount', '600.00'); f.set('reason', 'Synthetic return');
  const k = recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'amount', rule: 'F-492', says: 'Only 565.00 of this invoice can still be credited.' }] });
  const r = await salePost('invoices', 'credit', f, CID, k);
  assert.deepEqual([r.ok, r.view, r.text], [false, `?kind=invoices&id=${id(5)}`, 'Nothing was done: some fields need a correction; the reason stands beside each.']);
  assert.match(k.calls[0][1].new_id, /^[0-9a-f-]{36}$/);
  const html = shown('INVOICE', {}, {}, { typed: r.typed }).body;
  const again = html.match(/<details class="part" open><summary><h3>Credit a part or all<\/h3>[^]*?<\/details>/)[0];
  assert.ok(again.includes('Only 565.00 of this invoice can still be credited.') && again.includes('value="600.00"') && again.includes('value="Synthetic return"') && again.includes('aria-invalid="true"'));
  assert.ok(!html.match(/<details class="part"><summary><h3>Correct this invoice<\/h3>[^]*?<\/details>/)[0].includes('Synthetic return'), 'the other form stays as it was');
});

test('the mail opens in the own mailbox with address, text and subject; the user of a CPA sees the control grey (16.32)', () => {
  const html = shown('INVOICE').body;
  const mail = html.match(/<details class="part"><summary><h3>Write the mail<\/h3>[^]*?<\/details>/)[0];
  const links = [...mail.matchAll(/<a class="button[^"]*" href="([^"]+)"/g)].map((m) => new URL(back(m[1])));
  assert.deepEqual([links[0].host, links[0].searchParams.get('to'), links[0].searchParams.get('su'), links[0].searchParams.get('body')], ['mail.google.com', 'books@synthetic.example', 'Synthetic paper', 'Synthetic text of the paper\nSynthetic Seller']);
  assert.deepEqual([links[1].protocol, links[1].pathname], ['mailto:', 'books@synthetic.example']);
  assert.ok(mail.includes('nothing is sent from here') && /data-copy="mail-text" hidden/.test(mail) && !/<form/.test(mail));
  assert.ok(html.includes('Write a reminder') && !html.includes('A reminder has been due since'));
  const due = shown('INVOICE', { remind: { due: '2026-08-06', mail: { to: null, subject: 'Synthetic reminder', body: 'Synthetic words' } } }, { state: 'OVERDUE' }).body;
  assert.ok(due.includes('A reminder has been due since 2026-08-06.') && /<details class="part" open><summary><h3>Write a reminder/.test(due) && due.includes('The customer has no e-mail address; enter it in the mail'));
  for (const kind of ['INVOICE', 'CREDIT_NOTE', 'QUOTE']) {
    const user = shown(kind, { may: false, mail: undefined, remind: undefined }).body;
    assert.ok(/<button class="quiet" disabled><svg[^]*?Write the mail<\/button>/.test(user) && user.includes('The owner or the CPA of the company writes the mail.') && !user.includes('mail.google.com') && !user.includes('mailto:'), kind);
  }
});

test('an open quote: the answer of the customer with its file, the invoice from it, and its earlier version (16.21, 16.22)', async () => {
  const open = shown('QUOTE').body;
  assert.deepEqual(actions(open), ['quotes/accept', 'quotes/convert', 'quotes/copy', 'quotes/sent']);
  assert.ok(open.includes('formaction="/app/sales/quotes/decline"') && open.includes(`?kind=quotes&amp;id=${id(5)}&amp;edit=1`) && open.includes('synthetic yes.pdf'));
  const versions = [...open.matchAll(/<a href="([^"]+)" target="_blank" rel="noopener">Version ([0-9])<\/a>/g)].map((m) => [back(m[1]), m[2]]);
  assert.deepEqual(versions, [[`/app/c/${CID}/paper/${id(5)}?kind=quotes&v=2`, '2']], 'a version that was never a paper has no link');
  assert.ok(plain(open).includes('Version 1 CAD 113.00'));
  assert.deepEqual(actions(shown('QUOTE', {}, { state: 'DECLINED' }).body), ['quotes/accept', 'quotes/copy', 'quotes/sent']);
  const over = shown('QUOTE', {}, { state: 'EXPIRED' }).body;
  assert.ok(over.includes('Expired') && actions(over).includes('quotes/convert'));
  const done = shown('QUOTE', { related: [draftOf('INVOICE', { id: id(8) })] }, { state: 'CONVERTED' }).body;
  assert.deepEqual([actions(done), done.includes('edit=1')], [['quotes/copy', 'quotes/sent'], true]);
  // both answers go through one form; what was typed comes back into it
  const f = sent(formOf(open, 'accept'));
  f.set('day', '2027-01-01'); f.set('note', 'Synthetic yes');
  const r = await salePost('quotes', 'decline', f, CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'day', says: 'The day is today or earlier.' }] }));
  const html = shown('QUOTE', {}, {}, { typed: r.typed }).body;
  assert.ok(/<details class="part" open><summary><h3>Answer of the customer/.test(html) && html.includes('The day is today or earlier.') && html.includes('value="Synthetic yes"'));
  const change = saleHtml({ record: formAnswer('QUOTE', rowOf('QUOTE')) }, 't', CID, { kind: 'quotes', id: id(5), edit: true }).body;
  assert.ok(change.includes('Save the change</button>') && !formOf(change, 'open') && !formOf(change, 'delete'), 'a quote that has its number is changed, not opened or deleted');
});

test('a recurring invoice: pause, go on, end, and what is still open about it (16.30)', () => {
  const on = shown('PLAN').body;
  assert.deepEqual(actions(on), ['plans/copy', 'plans/end', 'plans/pause']);
  for (const x of ['Rhythm Every month', 'Next draft 2026-08-31', 'End 12 invoices', 'First invoice 2026-07-31']) assert.ok(plain(on).includes(x), x);
  assert.ok(!on.includes('Open the PDF') && !on.includes('The PDF could not be made') && !on.includes('Write the mail'));
  assert.deepEqual(actions(shown('PLAN', {}, { state: 'PAUSED' }).body), ['plans/copy', 'plans/end', 'plans/resume']);
  assert.deepEqual(actions(shown('PLAN', {}, { state: 'ENDED' }).body), ['plans/copy']);
  const change = saleHtml({ record: formAnswer('PLAN', rowOf('PLAN')) }, 't', CID, { kind: 'plans', id: id(5), edit: true }).body;
  assert.ok(/<input type="date" id="t-first"[^>]* readonly/.test(change) && change.includes('It stays as it was at the start'));
  const typed = { form: 'save', values: { line: ['k1'], every: ['3'], unit: ['WEEK'] }, faults: [], count: countAnswer('PLAN') };
  assert.ok(plain(saleHtml({ record: formAnswer('PLAN', draftOf('PLAN')) }, 't', CID, { kind: 'plans', id: id(5), edit: true }, { typed }).body).includes('The next days : 2026-07-31, 2026-08-31, 2026-09-30'));
});

test('the lists: what belongs into an empty one, the sums, the states, the search, the pages, and a company that keeps its books elsewhere', () => {
  for (const [kind, says] of [['invoices', 'No invoice was made here yet.'], ['quotes', 'No quote was made here yet.'], ['plans', 'No recurring invoice is set up yet.']]) {
    const html = list(kind, []);
    assert.ok(html.includes(says) && html.includes(`sales?kind=${kind}&amp;new=1"`) && !html.includes('role="search"'), kind);
  }
  const rows = [draftOf('INVOICE', { id: id(8) }), rowOf('INVOICE', { state: 'OVERDUE' }), rowOf('CREDIT_NOTE', { id: id(7) })];
  const html = list('invoices', rows, { count: 120, all: 130, states: { DRAFT: 1, OVERDUE: 1, CREDIT_NOTE: 1, REMIND: 1 } }, { from: 50 });
  assert.deepEqual([...html.matchAll(/<li><a href="([^"]+)"/g)].map((m) => back(m[1]).split('?')[1]), [`kind=invoices&id=${id(8)}&edit=1&from=50`, `kind=invoices&id=${id(5)}&from=50`, `kind=invoices&id=${id(7)}&from=50`], 'a draft opens in its form');
  const t = plain(html);
  for (const x of ['Overdue 152.55 CAD', 'Due within 30 days 152.55 CAD', 'Not paid 305.10 CAD', 'GST/HST in it 35.10 CAD', 'All 130', 'Draft 1', 'Not paid 1', 'Overdue 1', 'Reminder due 1', 'Credit notes 1', '51 to 53 of 120', 'Rows before', 'Next rows', 'Draft 3', 'CAD -152.55']) assert.ok(t.includes(x), `${x}: ${t}`);
  assert.ok(!t.includes('Average days'), 'nothing was paid yet');
  assert.ok(plain(list('invoices', [rowOf('INVOICE', { state: 'PAID' })], { sums: { unpaid: '0.00', overdue: '0.00', due_soon: '0.00', gst: '0.00', days: 24 } })).includes('GST/HST in it 0.00 CAD Average days until paid 24'));
  assert.ok(html.includes('role="search"') && !html.includes('>Credited <small>') && !html.includes('Co <b>'));
  assert.ok(list('invoices', [], { all: 9, q: 'x' }, { q: 'x' }).includes('Nothing in this list fits your words.') && list('invoices', [], { all: 9 }, { state: 'credited' }).includes('Nothing is in this state.'));
  assert.ok(plain(list('plans', [rowOf('PLAN')])).includes('Every month Next draft 2026-08-31') && plain(list('quotes', [rowOf('QUOTE')])).includes('Valid until 2026-08-09'));
  const away = 'The books of this company are kept in another program.';
  assert.deepEqual(Object.keys(KINDS).map((k) => list(k, [], { own_books: false }).includes(away)), [true, false, true], 'quotes work with the books in another program');
  const wave = draft('quotes', {}, { own_books: false, choices: { ...CHOICES, accounts: [] } }).body;
  assert.ok(/<select id="t-k1\.account"[^>]* disabled>/.test(wave) && wave.includes('Accounts can be chosen when the company keeps its books here.'));
  const no = saleHtml({ record: { ok: false, code: 'E-NOT-FOUND' } }, 't', CID, { kind: 'quotes', id: id(1), edit: true });
  assert.ok(no.status === 409 && no.body.includes('it is no longer there') && no.body.includes('Back to the list'));
  assert.equal(saleHtml({ sale: { ok: false, code: 'E-COMPANY-FROZEN' } }, 't', CID, { kind: 'invoices' }).status, 409);
});

const counted = (html) => JSON.parse(back(html.match(/<body data-count="([^"]*)"/)[1]));
test('the paper beside the form is drawn from what is typed; nothing is stored, and its figures and faults come with it', async () => {
  const form = sent(formOf(draft('invoices').body, 'save'));
  form.delete('line'); form.append('line', 'k2'); form.append('line', 'k1');
  const answer = countAnswer('INVOICE', { faults: [{ field: 'lines_1_price', says: 'Enter a price. 0.00 is possible.' }], missing: [{ field: 'company', says: 'The company has no address. Add it to the company settings.' }], at: [2], figures: { ...FIGURES, lines: ['100.00'] } });
  const k = recorder(answer);
  const r = await salePreview(form, CID, { call: k.call });
  assert.deepEqual(k.calls.map((c) => [c[0], c[1].kind, c[1].id, c[1].company_id]), [['sale_count', 'INVOICE', id(5), CID]]);
  assert.ok(r.ok && r.html.includes('Syn-Y26-0001') && r.html.includes('<style>html{background:#fff}'));
  const c = counted(r.html);
  assert.deepEqual([c.lines, c.faults, c.fill, c.total, c.tax, c.days], [{ k1: '100.00' }, { 'k2.price': 'Enter a price. 0.00 is possible.' }, { due: '2026-08-09', until: '' }, 'CAD 152.55', '17.55', []]);
  assert.deepEqual([c.sums[0], c.needs.at(-1)], [['Subtotal', '150.00', ''], ['The company has no address. Add it to the company settings.', `/app/c/${CID}/settings`]]);
  const zh = counted((await salePreview(form, CID, { call: recorder(answer).call, lang: 'zh' })).html);
  assert.ok([zh.sums[0][0], zh.faults['k2.price'], zh.needs[0][0], zh.needs.at(-1)[0], zh.open].every((x) => /[\u4e00-\u9fff]/.test(x) && !/[a-z]{3}/.test(x)), JSON.stringify(zh));
  assert.equal(zh.sums[2][0], 'HST 13 %');
  const refused = await salePreview(form, CID, { call: recorder({ ok: false, code: 'E-COMPANY-FROZEN' }).call });
  assert.deepEqual([refused.ok, counted(refused.html)], [false, { refused: 'The paper cannot be shown: a reset, archive or deletion request holds the company.' }]);
  assert.equal(await salePreview(body({ kind: 'constructor' }), CID, k), null);
});

test('the stored paper, also of an earlier version, with the logo it was made with', async () => {
  const url = (v) => new URL(`https://tfai.test/app/c/${CID}/paper/${id(5)}?kind=quotes${v}`);
  const k = recorder({ ok: true, paper: paperOf('QUOTE', { logo: LOGO }) }, { ok: true, type: 'image/png', data: 'c3ludGhldGlj' });
  const r = await saleFile(url('&v=1'), CID, id(5), k.call);
  assert.deepEqual(k.calls, [['sale_list', { company_id: CID, kind: 'QUOTE', id: id(5), version_no: 1 }], ['catalog_logo', { company_id: CID, version_no: 2 }]]);
  assert.ok(r.ok && r.html.includes('src="data:image/png;base64,c3ludGhldGlj"') && !r.html.includes('data-count'));
  for (const v of ['', '&v=0', '&v=1x', '&v=-1', '&v=1234567']) {
    const n = recorder({ ok: true, paper: paperOf('QUOTE') });
    await saleFile(url(v), CID, id(5), n.call);
    assert.deepEqual(n.calls, [['sale_list', { company_id: CID, kind: 'QUOTE', id: id(5) }]], v);
  }
  assert.equal((await saleFile(url(''), CID, id(5), async () => ({ ok: true }))).code, 'E-NOT-FOUND');
  assert.equal((await saleFile(url(''), CID, id(5), async () => ({ ok: false, code: 'E-WEB-SESSION' }))).code, 'E-WEB-SESSION');
});

test('nine papers: three layouts in three languages, each with everything the CRA asks for (16.31)', () => {
  const WORDS = { EN: ['Invoice', 'Bill to', 'Due date', 'Terms', '30 days', 'GST/HST number', 'Subtotal', 'Total', 'Notes and terms'], ZH: ['发票', '客户', '到期日', '付款条件', '30 天', 'GST/HST 号码', '小计', '合计', '备注和条款'], ZHT: ['發票', '客戶', '到期日', '付款條件', '30 天', 'GST/HST 號碼', '小計', '合計', '備註和條款'] };
  const seen = new Set();
  for (const layout of ['CLEAR', 'FRAMED', 'TWO_LANGUAGES']) for (const language of ['EN', 'ZH', 'ZHT']) {
    const html = salePage(paperOf('INVOICE', { layout, language, logo: LOGO }), 'data:image/png;base64,c3lu');
    const t = plain(html);
    // name and number of the seller, number and day, buyer, terms, description, rate and amount of the tax
    for (const x of ['CO-A Synthetic Seller Inc', '123456782 RT0001', 'Syn-Y26-0001', 'July 10, 2026', 'August 9, 2026', 'Synthetic Birch & Co <b>', '1 Synthetic Lane', 'Synthetic work', 'Synthetic <i>report</i>', 'HST 13 %', '17.55', '152.55', '-15.00', '100.00', '1.25 hour', ...WORDS[language]]) assert.ok(t.includes(x), `${layout} ${language}: ${x}: ${t}`);
    if (layout === 'TWO_LANGUAGES') for (const x of WORDS[language === 'EN' ? 'ZH' : 'EN']) assert.ok(t.includes(x), `${layout} ${language} beside it: ${x}`);
    else for (const x of WORDS[language === 'EN' ? 'ZH' : 'EN'].slice(0, 4)) assert.ok(!t.includes(x), `${layout} ${language}: one language only`);
    assert.ok(!html.includes('<b>report') && !/Co <b>/.test(html) && !/undefined|\[object|NaN/.test(html) && !/<script|<link|class=/.test(html), 'only tables, widths and styles in the text, which every converter keeps');
    assert.match(html, /<img src="data:image\/png;base64,c3lu" width="248" height="83"/);
    seen.add(html);
  }
  assert.equal(seen.size, 9);
});

test('a paper follows the settings: columns that are left out, own words, other papers, the value in Canadian dollars', () => {
  const page = (kind, over, logo) => salePage(paperOf(kind, over), logo);
  const bare = plain(page('INVOICE', { hide: ['QUANTITY', 'PRICE', 'TAX'], columns: { item: 'Synthetic item', amount: 'Synthetic sum' }, title: 'Synthetic bill', subheading: 'Synthetic line' }));
  assert.ok(['Synthetic item', 'Synthetic sum', 'Synthetic bill', 'Synthetic line'].every((x) => bare.includes(x)) && !bare.includes('1.25') && !bare.includes('80.00') && !bare.includes('Quantity') && !bare.includes('Price'));
  assert.ok(!plain(page('INVOICE', { hide: ['UNIT'] })).includes('1.25 hour'));
  assert.ok(!page('INVOICE', { logo: LOGO }, null).includes('<img'), 'a logo that cannot be read is left out');
  assert.ok(page('INVOICE', { colour: '"><script>' }).includes('#1F4E79') && !page('INVOICE', { colour: '"><script>' }).includes('<script'));
  const quote = plain(page('QUOTE', { sums: [{ key: 'TOTAL', value: '152.55' }, { key: 'DEPOSIT', value: '40.00' }] }));
  assert.ok(['Quote', 'Q-Y26-0001', 'Valid until August 9, 2026', 'Deposit requested 40.00'].every((x) => quote.includes(x)), quote);
  const credit = plain(page('CREDIT_NOTE', {}));
  assert.ok(['Credit note', 'For invoice Syn-Y26-0001 , July 10, 2026', 'Reason Synthetic reason'].every((x) => credit.includes(x)), credit);
  assert.ok(plain(page('INVOICE', { number: undefined, terms: 0 })).includes('Number Draft') && plain(page('INVOICE', { terms: 0 })).includes('Due on receipt'));
  const abroad = page('INVOICE', { currency: 'USD', cad: { total: '1,400.00', tax: '0.00', rate: '1.4000', day: 'July 10, 2026', source: 'Bank of Canada' }, sums: [{ key: 'TAX', code: 'GST_ZERO', rate: '0', value: '0.00' }, { key: 'TOTAL', value: '1,000.00' }] });
  assert.ok(plain(abroad).includes('In Canadian dollars: 1,400.00 CAD; rate of July 10, 2026, Bank of Canada: 1.4000') && plain(abroad).includes('GST/HST, zero-rated') && plain(abroad).includes('Total USD'), plain(abroad));
  const ship = plain(page('INVOICE', { ship: { name: 'Synthetic Store', lines: ['2 Synthetic Road'], phone: '416-555-0111', note: 'Synthetic bell' } }));
  assert.ok(['Ship to', 'Synthetic Store', '2 Synthetic Road', 'Synthetic bell'].every((x) => ship.includes(x)));
});

test('Home names the drafts that a recurring invoice prepared and the reminders that are due', () => {
  const base = { st: { accepted: { unresolved: [] } }, n: {}, docs: {}, years: [], intake: {} };
  const keys = (sales, more = {}) => matters({ ...base, sales, ...more }).map((m) => [m.key, m.title]);
  assert.deepEqual(keys({ drafts: 1, reminders: 2 }), [['saledrafts', '1 draft of a recurring invoice waits to be issued'], ['reminders', '2 reminders to customers are due']]);
  assert.deepEqual(keys({ drafts: 0, reminders: 0 }), []);
  assert.deepEqual(matters({ ...base, sales: { drafts: 1, reminders: 1 }, client: true }).map((m) => [m.key, m.mine]), [['saledrafts', true], ['reminders', false]], 'the reminder is a mail, which the CPA writes');
});

test('who may only read sees every page with grey controls', () => {
  for (const html of [draft('invoices').body, shown('INVOICE').body, shown('QUOTE').body, shown('PLAN').body]) {
    const grey = forRights(html, { reader: true });
    for (const [form] of grey.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag] of form.matchAll(/<(?:input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), tag);
  }
});

test('every text of the pages and of the answers has its Chinese text, and every drawing exists', () => {
  const pages = [...Object.entries(KINDS).flatMap(([kind, k]) => [draft(kind).body, saleHtml({ record: formAnswer(k) }, 't', CID, { kind, fresh: true }).body, list(kind, []), list(kind, [rowOf(k), draftOf(k)], { all: 130, count: 120, own_books: false })]),
    ...['AI', 'PLAN'].map((origin) => draft('invoices', { origin }).body), draft('invoices', {}, { figures: ABROAD }).body, shown('INVOICE').body, shown('CREDIT_NOTE').body, shown('QUOTE').body, shown('PLAN').body, shown('PLAN', {}, { state: 'PAUSED', every: '2' }).body,
    shown('INVOICE', { output: { state: 'FAILED' }, may: false, mail: undefined, remind: { due: '2026-08-06' }, figures: ABROAD }).body, shown('INVOICE', { output: { state: 'REQUESTED' }, desk: 'E-OUTPUT-NO-AGENT' }).body, shown('INVOICE', { output: { state: 'REQUESTED' }, related: [rowOf('CREDIT_NOTE', { id: id(7) }), draftOf('PLAN', { id: id(8) })] }).body,
    ...['PARTLY_PAID', 'PAID', 'WRITTEN_OFF', 'CREDITED', 'OVERDUE'].map((state) => shown('INVOICE', {}, { state }).body), ...['ACCEPTED', 'DECLINED', 'EXPIRED', 'CONVERTED'].map((state) => shown('QUOTE', {}, { state }).body),
    list('invoices', [], { all: 9 }, { q: 'x' }), list('quotes', [], { all: 9 }, { state: 'declined' })];
  for (const html of pages) {
    assert.deepEqual(untranslated(html), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(html), 'a button without its drawing');
    assert.ok(!/undefined|\[object|NaN/.test(html), html.match(/.{60}(undefined|\[object|NaN).{60}/)?.[0]);
  }
  const say = makeTranslator(ZH);
  for (const t of new Set(saleLabels())) assert.ok(/[\u4e00-\u9fff]/.test(say(t) ?? textIn(t, 'zh')), t);
  const used = [...readFileSync(new URL('../src/sale_view.js', import.meta.url), 'utf8').matchAll(/icon\('([a-z]+)'\)/g)].map((m) => m[1]);
  assert.deepEqual([used.length > 8, used.filter((n) => !icon(n))], [true, []]);
});
