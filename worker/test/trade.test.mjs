// Next version, step 7, block 7.1: customers, suppliers, products and services, sales taxes, look and texts (trade_view.js, form_script.js; R-250, R-251;
// criteria 16.13 to 16.15). What each page shows, what each button sends, and the check of each field while it is typed. The rules of the database have their
// tests in tests/test_trade_records.py; the forms in a real browser in tests/test_step7_browser.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { csvText, partsHtml, tradeFile, tradeHtml, tradePart, tradePost, tradeQuery, tradeReads, tradeRefusal, tradeTitle, tradeValues } from '../src/trade_view.js';
import { OFFLINE, SAYS, checkField, formScript } from '../src/form_script.js';
import { formsScript, makeTranslator } from '../src/lang.js';
import { icon } from '../src/look.js';
import { ZH, ZH_FORMS } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CHOICES, CID, FILE, MAIL, VALUES, formAnswer, id, listAnswer, recordOf } from './trade_world.mjs';

const KINDS = { customers: 'CUSTOMER', suppliers: 'SUPPLIER', products: 'PRODUCT', taxes: 'TAX', look: 'LOOK' };
const q = (s) => tradeQuery(new URL(`https://tfai.test/app/c/${CID}/records${s}`));
const reads = (s) => tradeReads(new URL(`https://tfai.test/app/c/${CID}/records${s}`));
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
// the page of one record (or of an empty form) as the web app makes it
function page(kind, record, { typed = null, form = {}, list = {}, lang = 'en', query } = {}) {
  const k = KINDS[kind];
  const answer = formAnswer(k, record, form);
  return tradeHtml(kind === 'look' ? { trade: answer } : { trade: listAnswer(k, record ? [record] : [], list), record: answer }, 't', CID, query ?? { kind, ...(record && kind !== 'look' ? { id: record.id } : kind === 'look' ? {} : { fresh: true }) }, { lang, typed });
}
const formOf = (html, action) => html.match(new RegExp(`<form method="post" action="/app/records/[a-z]+/${action}"[^>]*>[^]*?</form>`))?.[0];
// what a browser sends of a form: texts, chosen options, marked boxes and areas of text
function sent(html) {
  const f = new FormData();
  for (const [, box, list, inner, area, words] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>|<textarea\b([^>]*)>([^]*?)<\/textarea>/g)) {
    const attrs = box ?? list ?? area;
    const at = (n) => attrs.match(new RegExp(`\\b${n}="([^"]*)"`))?.[1];
    if (!at('name') || /\bdisabled\b/.test(attrs) || /type="file"/.test(attrs) || (/type="(checkbox|radio)"/.test(attrs) && !/\bchecked\b/.test(attrs))) continue;
    f.append(at('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/) ?? [])[1] ?? '' : words ?? at('value') ?? ''));
  }
  return f;
}
const recorder = (...answers) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answers.length > 1 ? answers.shift() : answers[0]; } }; };
const field = (html, name) => html.match(new RegExp(`<div class="field[^"]*"><label for="t-${name}">[^]*?</div>`))?.[0] ?? '';

test('the address names the area, one record, an empty form, the names found or one file, and nothing else', () => {
  assert.deepEqual(q(''), { kind: 'customers' });
  assert.deepEqual(q('?kind=constructor&id=x&new=2&from=0'), { kind: 'customers' });
  assert.deepEqual(q(`?kind=products&id=${id(4)}&new=1&q=%20ab%20&from=50&state=archived`), { kind: 'products', id: id(4), archived: true, q: 'ab', from: 50 });
  assert.deepEqual(q('?kind=suppliers&new=1'), { kind: 'suppliers', fresh: true });
  assert.deepEqual(q(`?kind=look&id=${id(4)}`), { kind: 'look' });
  assert.deepEqual(q('?kind=customers&found=1'), { kind: 'customers', found: true });
  assert.deepEqual(q('?kind=products&found=1'), { kind: 'products' });
  assert.deepEqual(q(`?kind=customers&file=${id(9)}&c1=name&c2=contact&c3=&c4=contact&c5=toString&c0=name`), { kind: 'customers', file: id(9), map: { name: [1], contact: [2, 4] } });
  assert.deepEqual(q(`?kind=taxes&file=${id(9)}`), { kind: 'taxes' });
  assert.deepEqual(reads('?kind=suppliers&q=ab&from=50'), [['trade', 'catalog_list', { kind: 'SUPPLIER', q: 'ab', offset: 50 }]]);
  assert.deepEqual(reads(`?kind=customers&id=${id(4)}`), [['trade', 'catalog_list', { kind: 'CUSTOMER' }], ['record', 'catalog_list', { kind: 'CUSTOMER', id: id(4) }], ['account', 'settle_list', { view: 'CUSTOMER', customer: id(4) }]]);
  assert.deepEqual(reads(`?kind=suppliers&id=${id(4)}`)[2], ['account', 'settle_list', { view: 'CUSTOMER', side: 'EXPENSE', customer: id(4) }]);
  assert.deepEqual(reads('?kind=taxes&new=1')[1], ['record', 'catalog_list', { kind: 'TAX', view: 'FORM' }]);
  assert.deepEqual(reads(`?kind=customers&file=${id(9)}&c1=name&from=100`), [['trade', 'catalog_list', { kind: 'CUSTOMER', view: 'FILE', id: id(9), map: { name: [1] }, offset: 100 }]]);
  assert.deepEqual([tradePart('suppliers'), tradePart('look'), tradeTitle('taxes')], ['EXPENSE', 'INCOME', 'Sales taxes']);
});

test('the areas of one side stand in one row, and the open one is marked', () => {
  const sales = partsHtml(CID, 'INCOME', 'products');
  assert.deepEqual([...sales.matchAll(/<a href="([^"]+)"( aria-current="page")?>([^<]+)/g)].map((m) => [m[1].split('/').at(-1), !!m[2], m[3]]),
    [['sales', false, 'Invoices'], ['sales?kind=quotes', false, 'Quotes'], ['sales?kind=plans', false, 'Recurring invoices'], ['payments', false, 'Payments received'], ['invoices?side=INCOME', false, 'Invoices from files'], ['records?kind=customers', false, 'Customers'], ['records?kind=products', true, 'Products and services'], ['records?kind=taxes', false, 'Sales taxes'], ['records?kind=look', false, 'Look and texts']]);
  assert.deepEqual([...partsHtml(CID, 'EXPENSE', 'invoices').matchAll(/>([^<]+)<\/a>/g)].map((m) => m[1]), ['Invoices from files', 'Bills', 'To pay', 'Payments made', 'Suppliers']);
});

test('a form sends back exactly what the record holds: no field is lost or changed when a person only presses Save', () => {
  for (const [kind, k] of Object.entries(KINDS)) {
    const html = formOf(page(kind, recordOf(k)).body, 'save');
    const v = tradeValues(kind, sent(html), k === 'LOOK' ? MAIL : {});
    v.hide?.sort();
    if (v.rates) v.rates = v.rates.filter((x) => x.from || x.rate);  // the empty row for a further rate
    const { t4a, contacts, terms, remind, mail, colour, bill_province: bill, ship_province: ship, ...rest } = v;
    const { contacts: c0, terms: t0, remind: r0, mail: m0, colour: h0, bill_province: b0, ship_province: s0, ...was } = VALUES[k];
    assert.deepEqual(rest, was, kind);
    assert.deepEqual([t4a, contacts?.filter((x) => x.name), terms, remind, colour], [k === 'SUPPLIER' ? 'YES' : undefined, c0?.map((x) => ({ name: '', email: '', phone: '', ...x })), t0 === undefined ? undefined : String(t0), r0?.map(String), h0 && `#${h0}`]);
    assert.deepEqual([bill, ship], [{ ON: 'Ontario', QC: 'Quebec' }[b0], s0], 'a province stands with its name; the database takes the name');
    assert.deepEqual(mail && Object.entries(mail).filter(([, x]) => x), m0 && Object.entries(m0), 'a text of the program is not kept as an own text');
    assert.ok(html.includes(`name="id" value="${id(1)}"`) && html.includes('name="version_no" value="3"') && html.includes('name="csrf" value="t"') && html.includes(`name="company_id" value="${CID}"`), kind);
  }
});

test('every field of the database has its place in a form, and the form has no other field', () => {
  const sql = readFileSync(new URL('../../banking/sql/trade_run.sql', import.meta.url), 'utf8');
  const listed = sql.slice(sql.indexOf('CREATE FUNCTION public.tfai_trade_fields()'), sql.indexOf('CREATE FUNCTION public.tfai_trade_fault('));
  const fields = [...listed.matchAll(/\(ARRAY\[([^\]]+)\], [0-9]+, '([a-z0-9_]+)', '([^']+)'/g)].map((m) => [m[1].match(/[A-Z]+/g), m[2], m[3]]);
  assert.equal(fields.length, 55, 'the list of the database was read as a whole');
  for (const [kind, k] of Object.entries(KINDS)) {
    const html = formOf(page(kind, undefined).body, 'save');
    const names = new Set([...html.matchAll(/ name="([^"]+)"/g)].map((m) => m[1].replace(/^(contacts|rates)_[0-9]+_[a-z]+$/, '$1').replace(/^[A-Z]+_(EN|ZH|ZHT)_(subject|body)$/, 'mail')));
    for (const x of ['csrf', 'company_id', 'second']) names.delete(x);
    assert.deepEqual([...names].sort(), [...fields.filter(([kinds]) => kinds.includes(k)).map(([, f]) => f), ...(k === 'SUPPLIER' ? ['t4a'] : [])].sort(), kind);
    for (const [, f, spec] of fields.filter(([kinds]) => kinds.includes(k))) {
      const max = spec.match(/^(LINE|CODE|TEXT|NOTE):([0-9]+)$/)?.[2];
      if (max) assert.ok(field(html, f).includes(` maxlength="${max}"`), `${kind} ${f}: the form lets a person type ${max} characters`);
    }
  }
});

test('three wrong fields have three messages, each beside its field, and what was typed stays (16.13)', async () => {
  const faults = [{ field: 'name', rule: 'F-468', says: 'Enter a name.' }, { field: 'email', rule: 'F-469', says: SAYS.email }, { field: 'bill_postal', rule: 'F-472', says: SAYS.postal }];
  const f = sent(formOf(page('customers').body, 'save'));
  for (const [k, v] of Object.entries({ email: 'name@', bill_postal: 'M5V', bill_line1: '1 Synthetic Street', note: 'Synthetic <note>', contacts_1_name: 'Synthetic Second' })) f.set(k, v);
  const { calls, call } = recorder({ ok: false, code: 'E-FIELDS', faults });
  const r = await tradePost('customers', 'save', f, CID, { call });
  assert.equal(calls[0][0], 'catalog_set');
  assert.deepEqual([calls[0][1].kind, calls[0][1].id, calls[0][1].values.name, calls[0][1].values.email, calls[0][1].second], ['CUSTOMER', undefined, null, 'name@', undefined]);
  assert.deepEqual([r.ok, r.view, r.text], [false, '?kind=customers&new=1', 'Nothing was saved: some fields need a correction; the reason stands beside each.']);
  const html = page('customers', undefined, { typed: r.typed }).body;
  for (const x of faults) {
    const box = field(html, x.field);
    assert.ok(box.startsWith('<div class="field bad') && box.includes(`<span class="msg" id="m-${x.field}">${x.says}</span>`) && box.includes(`aria-describedby="m-${x.field}"`) && box.includes('aria-invalid="true"'), x.field);
  }
  assert.equal(html.match(/class="msg"/g).length, 3);
  assert.ok(field(html, 'email').includes('value="name@"') && field(html, 'bill_postal').includes('value="M5V"') && field(html, 'bill_line1').includes('value="1 Synthetic Street"') && html.includes('Synthetic &lt;note&gt;') && html.includes('value="Synthetic Second"'));
  assert.ok(/<details class="part" open><summary><h3>Further contacts/.test(html), 'a part with something typed in it is open');
});

test('the same name asks whether to open the record or to add a second one; the answer counts for that name only (16.14)', async () => {
  const typed = { values: { name: ['Synthetic Birch'], email: ['x@synthetic.example'] }, faults: [], exists: { id: id(8), name: 'Synthetic Birch Inc.', state: 'ACTIVE' } };
  const html = page('customers', undefined, { typed }).body;
  assert.ok(html.includes('exists already. Open it, or add a second one?') && html.includes(`href="/app/c/${CID}/records?kind=customers&amp;id=${id(8)}"`));
  assert.ok(html.includes('<button name="second" value="Synthetic Birch">Add a second one</button>'));
  const post = async (name, second) => { const f = new FormData(); f.set('name', name); if (second) f.set('second', second); const { calls, call } = recorder({ ok: true, outcome: 'RECORDED', record: { id: id(2) } }); const r = await tradePost('customers', 'save', f, CID, { call }); return [calls[0][1].second, r]; };
  assert.equal((await post('Synthetic Birch', 'Synthetic Birch'))[0], true);
  assert.equal((await post('Synthetic Cedar', 'Synthetic Birch'))[0], undefined, 'another name is asked about again');
  const [, saved] = await post('Synthetic Birch');
  assert.deepEqual([saved.ok, saved.text, saved.view], [true, 'The customer is saved.', `?kind=customers&id=${id(2)}`]);
  assert.ok(page('customers', recordOf('CUSTOMER'), { typed }).body.includes('Open it, or keep both?'), 'a record that gets the name of another one is kept, not added');
});

test('a record that stands on an invoice can be archived only; another one can be deleted, after a second press', () => {
  const used = page('customers', recordOf('CUSTOMER'), { form: { papers: 2 } }).body;
  assert.ok(used.includes('It stands on 2 accepted invoices.') && formOf(used, 'archive') && !formOf(used, 'delete'));
  const free = page('customers', recordOf('CUSTOMER')).body;
  assert.ok(/<details><summary>Delete<\/summary><form method="post" action="\/app\/records\/customers\/delete"/.test(free) && formOf(free, 'archive').includes('name="version_no" value="3"'));
  const old = page('customers', recordOf('CUSTOMER', { state: 'ARCHIVED' })).body;
  assert.ok(formOf(old, 'restore') && !formOf(old, 'archive') && !formOf(old, 'save').includes('Save</button>') && /<input disabled/.test(formOf(old, 'save')), 'an archived record is read, not changed');
});

test('archive, take back and delete name the version that the person saw and say what happened', async () => {
  const f = () => { const x = new FormData(); x.set('id', id(1)); x.set('version_no', '3'); return x; };
  for (const [action, text, view] of [['archive', /^It is archived\./, '?kind=products'], ['restore', /^It is in use again\.$/, `?kind=products&id=${id(1)}`], ['delete', /^It is deleted\.$/, '?kind=products']]) {
    const { calls, call } = recorder({ ok: true, outcome: 'RECORDED' });
    const r = await tradePost('products', action, f(), CID, { call });
    assert.deepEqual(calls, [['catalog_set', { company_id: CID, kind: 'PRODUCT', id: id(1), version_no: 3, action: action.toUpperCase() }]]);
    assert.ok(r.ok && text.test(r.text) && r.view === view, action);
  }
  const used = await tradePost('products', 'delete', f(), CID, recorder({ ok: false, code: 'E-TRADE-USED', name: 'x' }));
  assert.deepEqual([used.ok, used.text, used.view], [false, 'Nothing was saved: it stands on invoices and can be archived, not deleted.', `?kind=products&id=${id(1)}`]);
  const twin = await tradePost('taxes', 'restore', f(), CID, recorder({ ok: false, code: 'E-FIELDS', faults: [{ field: 'short', says: 'There is a tax with this short name already.' }] }));
  assert.equal(twin.text, 'There is a tax with this short name already.');
  assert.equal(await tradePost('look', 'delete', f(), CID, recorder({ ok: true })), null, 'the look is never deleted');
  assert.equal(await tradePost('customers', 'toString', f(), CID, recorder({ ok: true })), null);
  assert.equal(await tradePost('constructor', 'save', f(), CID, recorder({ ok: true })), null);
});

test('a record that somebody else changed keeps what was typed and shows the changes', async () => {
  const f = sent(formOf(page('products', recordOf('PRODUCT')).body, 'save'));
  f.set('price', '1300');
  const r = await tradePost('products', 'save', f, CID, recorder({ ok: false, code: 'E-STATE-TRANSITION', version_no: 4 }));
  assert.ok(!r.ok && r.typed.stale && /changed in the meantime/.test(r.text) && r.view === `?kind=products&id=${id(1)}`);
  const now = recordOf('PRODUCT', { version_no: 4, values: { ...VALUES.PRODUCT, price: '1275.00' } });
  const html = page('products', now, { typed: r.typed, form: { versions: [{ version_no: 4, state: 'ACTIVE', values: now.values, set_by: 'Synthetic Other', set_at: '2026-01-06T15:00:00Z' }, { version_no: 3, state: 'ACTIVE', values: VALUES.PRODUCT, set_by: 'Synthetic Owner', set_at: '2026-01-05T15:00:00Z' }] } }).body;
  assert.ok(html.includes('name="version_no" value="4"') && field(html, 'price').includes('value="1300"') && /id="changes" open/.test(html) && /1250\.00<\/span> → <span[^>]*>1275\.00/.test(html));
});

test('each value is checked while it is typed with the words of the database', () => {
  const says = (spec, v, country) => Object.keys(SAYS).find((k) => SAYS[k] === checkField(spec, v, SAYS, country)) ?? checkField(spec, v, SAYS, country);
  for (const [spec, right, wrong] of [
    ['NEED:need', ['x'], { '': 'need', '  ': 'need' }], ['EMAIL', ['', 'a@b.ca', 'A.B+c@x-y.example.com'], { 'name@': 'email', 'a b@c.ca': 'email', 'a@b': 'email', '@b.ca': 'email', 'a@b..ca': 'email' }],
    ['PHONE', ['', '4165550100', '+1 (416) 555-0100 ext. 12', '416.555.0100 #3'], { 123456: 'phone', '1234567890123456': 'phone', 'call me': 'phone' }],
    ['URL', ['', 'https://a.ca', 'http://a.b.example/c?d=1#e'], { 'a.ca': 'scheme', 'ftp://a.ca': 'scheme', 'https://a': 'url', 'https://a b.ca': 'url', 'https://a.ca/"': 'url' }],
    ['PRICE', ['0', '0.00', '1,250.5', '$ 12.1234', '999999999.99', 'CA$5'], { '1.23456': 'decimals', '-1': 'price', '1234567890': 'price', '1,2': 'price', abc: 'price' }],
    ['GSTNO', ['', '123456782RT0001', '123456782 rt 0001'], { '123456782': 'gst', '123456782RP0001': 'gst', '12345678RT0001': 'gst' }],
    ['COLOUR', ['1F4E79', '#000000', '767676'], { FFFFFF: 'colour', 777777: 'colour', '12345': 'hex', GGGGGG: 'hex' }],
    ['DAYS', ['', '7', '-3, 7, 14', '-60 180'], { 181: 'days', '-61': 'days', '1,2,3,4,5,6,7': 'days', 'a': 'days', 1.5: 'days' }],
    ['RATE', ['0', '13', '9.975', '100', '8 %'], { 101: 'rate', '9.97555': 'rate', '-1': 'rate', x: 'rate' }],
    ['PART', ['', '0', '120.00', '1,250.5', '-20.00', '$ 12.10'], { ten: 'part', '1,2': 'part', '1234567890': 'part', '--5': 'part' }],
    ['GIFI', ['', '8810', '1002'], { 88: 'gifi', 88101: 'gifi', '88a0': 'gifi', '88 10': 'gifi' }],
    ['CLASS', ['', '8', '50', '14.1'], { 150: 'cls', '14.10': 'cls', computers: 'cls' }]]) {
    for (const v of right) assert.equal(says(spec, v), '', `${spec} ${v}`);
    for (const [v, k] of Object.entries(wrong)) assert.equal(says(spec, v), k, `${spec} ${v}`);
  }
  assert.deepEqual([checkField('INT:0:365', '365', SAYS), checkField('INT:0:365', '366', SAYS), checkField('INT:0:365', '1.5', SAYS)], ['', 'Enter 0 to 365 days.', 'Enter 0 to 365 days.']);
  assert.deepEqual([says('POSTAL', 'm5v2t6', 'CA'), says('POSTAL', 'M5V', 'CA'), says('POSTAL', '10001', 'US'), says('POSTAL', 'D1A 1A1', 'CA')], ['', 'postal', '', 'postal']);
  assert.deepEqual([says('ORDER', '2026-06-30', '2026-06-30'), says('ORDER', '2026-06-29', '2026-06-30'), says('ORDER', '2026-06-29', ''), says('ORDER', '', '2026-06-30')], ['', 'order', '', ''], 'the last day against the first');
  const sql = ['trade_run', 'sale_run', 'sale_act', 'settle_run', 'bill_run', 'post_run', 'books_run', 'report_act', 'dividend_act'].map((f) => readFileSync(new URL(`../../banking/sql/${f}.sql`, import.meta.url), 'utf8')).join('');
  for (const [k, t] of Object.entries(SAYS)) if (!['big', 'csv'].includes(k)) assert.ok(sql.includes(`'${t}'`), `the database says it with other words: ${t}`);
  const checks = new Set(Object.keys(KINDS).flatMap((kind) => [...page(kind, undefined).body.matchAll(/data-check="([^"]+)"/g)].flatMap((m) => m[1].split(' '))));
  assert.deepEqual([...checks].map((c) => c.split(':')[0]).filter((c, i, a) => a.indexOf(c) === i).sort(), ['COLOUR', 'DAYS', 'EMAIL', 'GSTNO', 'INT', 'NEED', 'PHONE', 'POSTAL', 'PRICE', 'RATE', 'URL']);
  for (const c of checks) if (c.startsWith('NEED:')) assert.ok(SAYS[c.slice(5)], c);
});

test('the script of the forms parses, and every sentence it says has its Chinese text', () => {
  new Function(`return () => { ${formScript()} }`);  // it parses
  const zh = makeTranslator(ZH);
  assert.deepEqual(Object.values(SAYS).filter((t) => !ZH_FORMS[t] || zh(t) === null), []);
  assert.ok(zh('Enter 0 to 365 days.') !== null && zh(OFFLINE) !== null);
  assert.ok(formsScript('zh').includes(ZH_FORMS[SAYS.email]));
});

test('a file: its columns, the lines with a question and the button that takes the others (16.15)', async () => {
  const query = { kind: 'customers', file: FILE.id };
  const html = tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: FILE } }, 't', CID, query).body;
  assert.ok(html.includes('The file has 5 lines') && html.includes('3 are ready') && html.includes('2 have a question') && html.includes('1 column is left out.'));
  assert.ok(html.includes('=Synthetic Two') && html.includes('This is not an e-mail address. It has the form name@domain.'));
  assert.deepEqual([...html.matchAll(/<select id="c([0-9])" name="c\1">[^]*?<\/select>/g)].map((m) => m[0].match(/<option value="([^"]*)" selected/)?.[1] ?? ''), ['name', 'contact', 'email', 'contact', '']);
  const take = formOf(html, 'filetake');
  assert.ok(take.includes('Take 3 lines'));
  const { calls, call } = recorder({ ok: true, outcome: 'RECORDED', file: { id: FILE.id } });
  const r = await tradePost('customers', 'filetake', sent(take), CID, { call });
  assert.deepEqual(calls, [['catalog_csv_take', { company_id: CID, file_id: FILE.id, map: FILE.map }]]);
  assert.deepEqual([r.ok, r.view], [true, `?kind=customers&file=${FILE.id}`]);
  const taken = { id: FILE.id, kind: 'CUSTOMER', name: FILE.name, taken_at: '2026-01-05T16:00:00Z', taken: 47, left: [3, 9, 20].map((line) => ({ line, name: `Synthetic ${line}`, cells: ['x'], faults: FILE.doubtful[0].faults })) };
  const after = tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: taken } }, 't', CID, query).body;
  assert.ok(after.includes('47 lines were taken') && after.includes('3 were left') && after.includes(`/records/${FILE.id}.csv?kind=customers"`) && !formOf(after, 'filetake'));
  const nameless = tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: { ...FILE, map: {}, nameless: true } } }, 't', CID, query).body;
  assert.ok(nameless.includes('Choose the column that holds the name.') && !formOf(nameless, 'filetake') && /<details class="part" open><summary>Columns of the file/.test(nameless));
  assert.ok(tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: { id: FILE.id, name: FILE.name, replaced: true } } }, 't', CID, query).body.includes('A newer file took its place.'));
});

test('a CSV file is read in the letters it was saved in, and one that cannot be read is refused with what to do', async () => {
  const wide = (t) => new Uint8Array([0xff, 0xfe, ...Buffer.from(t, 'utf16le')]);
  assert.deepEqual([csvText(new TextEncoder().encode('\ufeffName\nSynthetic é 中')), csvText(wide('Name\tCity')), csvText(new Uint8Array([0x4e, 0xe9, 0x0a])), csvText(new Uint8Array([0x50, 0x4b, 3, 4, 0, 0]))], ['Name\nSynthetic é 中', 'Name\tCity', null, null]);
  const post = async (bytes, answer = { ok: true, file: { id: id(9) } }, name = 'synthetic.csv') => { const f = new FormData(); if (bytes) f.set('file', new File([bytes], name)); const { calls, call } = recorder(answer); return [await tradePost('suppliers', 'file', f, CID, { call }), calls]; };
  const [good, calls] = await post(new TextEncoder().encode('Name\nSynthetic'));
  assert.deepEqual([good.ok, good.view, calls], [true, `?kind=suppliers&file=${id(9)}`, [['catalog_csv_add', { company_id: CID, kind: 'SUPPLIER', name: 'synthetic.csv', text: 'Name\nSynthetic' }]]]);
  for (const [bytes, answer, re] of [[null, null, /choose a file first/], [new Uint8Array([0x4e, 0xe9, 0x0a]), null, /CSV UTF-8/], [new Uint8Array(2097153).fill(65), null, /larger than 2 MB/],
    [new Uint8Array([65]), { ok: false, code: 'E-CSV-QUOTE', line: 7 }, /a quotation mark is not closed in line 7/], [new Uint8Array([65]), { ok: false, code: 'E-CSV-PRIVATE', line: 4 }, /line 4 holds a social insurance number/], [new Uint8Array([65]), { ok: false, code: 'E-CSV-LINES', lines: 1200 }, /has 1200 lines; at most 1,000/]]) {
    const [r, seen] = await post(bytes, answer);
    assert.ok(!r.ok && re.test(r.text) && r.view === '?kind=suppliers' && seen.length === (answer ? 1 : 0), String(re));
  }
});

test('the names on accepted invoices are taken only when a person marks them', async () => {
  const found = [{ key: 'SYNTHETIC ONE', name: 'Synthetic One', papers: 3, currency: 'CAD', last_day: '2025-11-02' }, { key: 'SYNTHETIC TWO', name: 'Synthetic Two', papers: 1, currency: 'USD', last_day: '2025-10-02' }];
  const html = tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FOUND', may: true, found, count: 2 } }, 't', CID, { kind: 'customers', found: true }).body;
  const f = sent(formOf(html, 'take'));
  assert.deepEqual(f.getAll('keys'), found.map((x) => x.key));
  const { calls, call } = recorder({ ok: true, outcome: 'RECORDED', taken: 2 });
  assert.equal((await tradePost('customers', 'take', f, CID, { call })).text, '2 names were taken.');
  assert.deepEqual(calls[0], ['catalog_take', { company_id: CID, kind: 'CUSTOMER', keys: found.map((x) => x.key) }]);
  const none = await tradePost('customers', 'take', new FormData(), CID, recorder({ ok: true }));
  assert.ok(!none.ok && /mark at least one name/.test(none.text) && none.view === '?kind=customers&found=1');
  assert.ok(tradeHtml({ trade: { ok: true, found: [], count: 0 } }, 't', CID, { kind: 'customers', found: true }).body.includes('Every name on your accepted invoices has a record.'));
});

test('the logo is sent as its bytes, a large one is not sent, and it can be taken away', async () => {
  const post = async (action, bytes) => { const f = new FormData(); if (bytes) f.set('logo', new File([bytes], 'logo.png')); const { calls, call } = recorder({ ok: true, outcome: 'RECORDED' }); return [await tradePost('look', action, f, CID, { call }), calls]; };
  const bytes = new Uint8Array(200000).fill(7);
  const [a, calls] = await post('logo', bytes);
  assert.deepEqual([a.text, a.view, calls[0][0], calls[0][1].data], ['The logo is saved.', '?kind=look', 'catalog_logo_set', Buffer.from(bytes).toString('base64')]);
  const [b, none] = await post('logo', new Uint8Array(524289));
  assert.ok(!b.ok && !none.length && b.typed.faults[0].says === SAYS.small);
  assert.ok(page('look', recordOf('LOOK'), { typed: b.typed }).body.includes(SAYS.small));
  assert.ok(!(await post('logo'))[0].ok);
  assert.deepEqual((await post('logoremove'))[1], [['catalog_logo_set', { company_id: CID, remove: true }]]);
  const shown = page('look', recordOf('LOOK'), { form: { logo: { width: 300, height: 100, version_no: 2 } } }).body;
  assert.ok(shown.includes(`<img src="/app/c/${CID}/logo?v=2" alt="Logo" width="300" height="100">`) && formOf(shown, 'logoremove') && /enctype="multipart\/form-data"/.test(formOf(shown, 'logo')));
  const url = new URL(`https://tfai.test/app/c/${CID}/logo`);
  const got = await tradeFile(url, CID, undefined, async () => ({ ok: true, type: 'image/png', data: Buffer.from('synthetic').toString('base64') }));
  assert.deepEqual([got.media_type, got.name, Buffer.from(got.bytes).toString()], ['image/png', 'logo.png', 'synthetic']);
  assert.equal((await tradeFile(url, CID, undefined, async () => ({ ok: false, code: 'E-NOT-FOUND' }))).bytes, undefined);
  const csv = await tradeFile(new URL(`https://tfai.test/x?kind=products`), CID, id(9), async (tool, p) => { assert.deepEqual([tool, p], ['catalog_list', { company_id: CID, kind: 'PRODUCT', view: 'LEFT', id: id(9) }]); return { ok: true, name: 'synthetic.CSV', csv: 'Line,Reason\r\n' }; });
  assert.deepEqual([csv.media_type, csv.name, new TextDecoder('utf-8', { ignoreBOM: true }).decode(csv.bytes)], ['text/csv', 'left-synthetic.csv', '\ufeffLine,Reason\r\n']);
});

test('who may only read sees every page, with grey controls', () => {
  for (const kind of Object.keys(KINDS)) {
    const html = page(kind, recordOf(KINDS[kind]), { form: { may: false }, list: { may: false } }).body;
    for (const [form] of html.matchAll(/<form method="post"[^>]*>[^]*?<\/form>/g)) for (const [tag, type] of form.matchAll(/<(input|select|textarea|button)\b[^>]*>/g)) if (!/type="hidden"/.test(tag)) assert.ok(/ disabled/.test(tag), `${kind}: ${type} ${tag}`);
  }
});

test('the list: an empty one says what belongs there, a long one has pages and a search, and what it shows is data', () => {
  const list = (kind, rows, over = {}, query = { kind }) => tradeHtml({ trade: listAnswer(KINDS[kind], rows, over) }, 't', CID, query).body;
  for (const kind of ['customers', 'suppliers', 'products', 'taxes']) {
    const html = list(kind, []);
    assert.ok(/No (customer|supplier|product|own sales tax) is recorded/.test(html) && html.includes(`records?kind=${kind}&amp;new=1"`), kind);
  }
  const row = recordOf('CUSTOMER');
  const html = list('customers', [row], { count: 120, active: 120, archived: 2, found: 3 }, { kind: 'customers', from: 50 });
  assert.ok(html.includes('Synthetic Birch &amp; Co &lt;b&gt;') && !html.includes('Co <b>') && html.includes('51 to 51 of 120') && html.includes('role="search"') && html.includes('3 names on your accepted invoices have no record yet.') && html.includes('state=archived'));
  assert.ok(list('products', [recordOf('PRODUCT')]).includes('1,250.00 CAD / hour'));
  const taxes = list('taxes', [recordOf('TAX', { code: 'T1' })]);
  assert.ok(taxes.includes('9.975 %') && taxes.includes('HST Ontario') && taxes.includes('The company is registered for the GST/HST from 2025-03-01.') && taxes.includes('https://www.example.org/rates') && taxes.includes('(read on 2026-12-30)'));
  assert.ok(list('taxes', [], { registration: { registered: null, since: null } }).includes('is not answered yet') && list('taxes', [], { registration: { registered: false } }).includes('The company is not registered for the GST/HST'));
});

test('a company with its books in Wave has all fields but the accounts', () => {
  const html = page('products', undefined, { form: { own_books: false, choices: { ...CHOICES, accounts: [] } } }).body;
  assert.ok(/<select id="t-income_account"[^>]* disabled>/.test(html) && html.includes('Accounts can be chosen when the company keeps its books here.') && !/<select id="t-currency"[^>]* disabled>/.test(html));
  assert.equal(tradeValues('products', sent(formOf(html, 'save'))).income_account, undefined, 'a field that cannot be chosen is not sent and stays as it is');
});

test('the names of accounts, countries and currencies follow the language of the page', () => {
  const zh = page('customers', recordOf('CUSTOMER'), { lang: 'zh' }).body;
  assert.ok(zh.includes('咨询收入') && zh.includes('加拿大') && zh.includes('USD 美元'));
  assert.ok(page('customers', recordOf('CUSTOMER'), { lang: 'zht' }).body.includes('諮詢收入'));
  assert.ok(page('customers', recordOf('CUSTOMER')).body.includes('Synthetic consulting income'));
});

test('a refusal says in words why, and a page that cannot be read says it too', () => {
  assert.equal(tradeRefusal({ code: 'E-TRADE-ARCHIVED' }), 'it is archived; take it back into use first');
  const r = tradeHtml({ trade: { ok: true }, record: { ok: false, code: 'E-NOT-FOUND' } }, 't', CID, { kind: 'customers', id: id(1) });
  assert.ok(r.status === 409 && r.body.includes('it is no longer there') && r.body.includes('Back to the list'));
});

test('every text of the pages has its Chinese text, and every drawing exists', () => {
  const pages = [...Object.entries(KINDS).flatMap(([kind, k]) => [page(kind, recordOf(k)), page(kind, undefined), page(kind, recordOf(k, { state: 'ARCHIVED' }), { form: { papers: 1 } })]),
    tradeHtml({ trade: { ok: true, kind: 'CUSTOMER', view: 'FILE', may: true, file: FILE } }, 't', CID, { kind: 'customers', file: FILE.id })];
  for (const { body } of pages) {
    assert.deepEqual(untranslated(body), []);
    assert.ok(!/<a class="button[^"]*" href="[^"]*">(?!<svg)/.test(body), 'a button without its drawing');
    assert.ok(!body.includes('undefined') && !body.includes('[object'), body.match(/.{60}(undefined|\[object).{60}/)?.[0]);
  }
  const used = [...readFileSync(new URL('../src/trade_view.js', import.meta.url), 'utf8').matchAll(/icon\('([a-z]+)'\)/g)].map((m) => m[1]);
  assert.ok(used.length > 8);
  assert.deepEqual(used.filter((n) => !icon(n)), []);
});
