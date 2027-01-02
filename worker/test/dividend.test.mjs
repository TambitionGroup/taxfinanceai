// Next version, step 7, block 7.7: the page "Dividends" (dividend_view.js; R-130, R-183, R-273; F-507, F-514, F-522 to F-527; criteria 17.5, 17.6, 17.8 and 17.30 to 17.33 as far as the
// page has a part in them): the amount that is possible today with its three limits, the plan, the draft of the resolution, the dividend that was declared, and its payment.
// The figures and the rules belong to the database and have their tests in tests/test_dividends.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { DIVIDEND_TITLE, dividendHtml, dividendLabels, dividendPost, dividendQuery, dividendReads, dividendRefusal } from '../src/dividend_view.js';
import { matterHtml, matters } from '../src/home_view.js';
import { DIVIDEND_STEPS, clientMay, forClient, forRights } from '../src/role_view.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';
import { CID, id } from './trade_world.mjs';
import { BIRCH, CARD } from './entry_world.mjs';
import { TODAY } from './report_world.mjs';
import { DIVIDEND_SQL, DOCUMENTS, ITEMS, KIM, LINES, NOTES, NOTHING, PERSONS, PLAN, PLANS, ROBIN, TESTS, WAITS, limits, paperOf, recordAnswer, startAnswer, stopAnswer } from './dividend_world.mjs';

const BASE = `/app/c/${CID}`;
const STAGES = ['OFFERED', 'PROPOSED', 'DECLARED', 'PAYABLE', 'PAID', 'VERIFIED', 'WITHDRAWN'];
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const plain = (html) => back(html.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ').trim();
const has = (t, ...words) => { for (const w of words.flat()) assert.ok(t.includes(w), `${w} is missing in: ${t}`); };
const hasNot = (t, ...words) => { for (const w of words) assert.ok(!t.includes(w), `${w} stands in: ${t}`); };
const links = (html) => [...html.matchAll(/ href="([^"]*)"/g)].map((m) => back(m[1]));
const count = (html, x) => html.split(x).length - 1;
const form = (html, step, n = 0) => html.match(new RegExp(`<form method="post" action="/app/dividends/${step}"[^]*?</form>`, 'g'))?.[n];
const steps = (html) => [...html.matchAll(/<form method="post" action="\/app\/dividends\/([a-z]+)"/g)].map((m) => m[1]);
const field = (html, name) => html.match(new RegExp(`<(?:input|select)\\b[^>]* name="${name}"[^>]*>`))?.[0] ?? '';
const options = (html, name) => [...html.match(new RegExp(`<select id="[^"]*" name="${name}"[^>]*>([^]*?)</select>`))[1].matchAll(/<option value="([^"]*)"[^>]*>([^<]*)</g)].map((m) => [m[1], back(m[2])]);
const sect = (html, name) => html.match(new RegExp(`<(section|details)\\b[^>]* id="${name}"[^]*?</\\1>`))?.[0];
// what a browser sends of a form: texts, the chosen entries of its lists and the boxes that are ticked
function sent(html, change = {}) {
  const f = new FormData();
  for (const [, box, list, inner] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>/g)) {
    const attrs = box ?? list;
    const of = (n) => attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`))?.[1];
    if (/type="checkbox"/.test(attrs) && !/ checked/.test(attrs)) continue;
    f.append(of('name'), back(inner !== undefined ? (inner.match(/<option value="([^"]*)"[^>]* selected/) ?? inner.match(/<option value="([^"]*)"/))[1] : of('value') ?? ''));
  }
  for (const [k, v] of Object.entries(change)) { assert.ok(html.includes(` name="${k}"`), k); f.set(k, v); }
  return f;
}
const recorder = (answer) => { const calls = []; return { calls, call: async (tool, p) => { calls.push([tool, p]); return answer; } }; };
const never = { call: async () => assert.fail('no tool is called') };
const contract = (tool) => JSON.parse(readFileSync(new URL(`../../contracts/tools/${tool}.json`, import.meta.url), 'utf8'));
const show = (r, q = {}, more = {}) => dividendHtml(r, CID, q, { csrf: 't', lang: 'en', ...more });
const page = (...a) => show(...a).body;
const one = (stage, over = {}, more = {}) => page(recordAnswer(stage, over), { id: PLAN }, more);
const press = async (step, html, answer, change = {}, n = 0) => { const k = recorder(answer); const r = await dividendPost(step, sent(form(html, step, n), change), CID, k); assert.equal(k.calls.length, 1); assert.equal(k.calls[0][0], 'dividend_do'); return [r, k.calls[0][1]]; };
const done = (stage, outcome = 'RECORDED') => ({ ok: true, outcome, record: recordAnswer(stage).record });
const refused = (faults) => ({ ok: false, code: 'E-FIELDS', faults });
const money = (v) => (v / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const SHEET = `${BASE}/reports?report=BALANCE_SHEET&span=DAYS&to=${TODAY}`;

// ------------------------------------------------------------------------------------------------------ the address
test('the address names a dividend, the part, or what to count with; anything else shows the page (17.30)', () => {
  const at = (s) => dividendQuery(new URL(`https://tfai.test${BASE}/dividends${s}`));
  assert.deepEqual([at(''), at(`?id=${PLAN}&part=declared`), at('?part=declared'), at('?part=other&id=7'), at('?months=6&value=40%2C000.00')], [{}, { id: PLAN }, { part: 'declared' }, {}, { months: '6', value: '40,000.00' }]);
  const reads = (s) => dividendReads(new URL(`https://tfai.test${BASE}/dividends${s}`))[0];
  // a number of months that is none still reaches the database, which says what is wrong with it
  assert.deepEqual([reads(''), reads(`?id=${PLAN}`), reads('?part=declared'), reads('?months=6&value=40%2C000.00'), reads('?months=six')], [{}, { id: PLAN }, {}, { months: 6, value: '40,000.00' }, { months: 0 }].map((p) => ['dividends', 'dividend_get', p]));
  assert.deepEqual(['id', 'months', 'value'].filter((k) => !(k in contract('dividend_get').properties)), []);
  assert.equal(DIVIDEND_TITLE, 'Dividends');
});

// ------------------------------------------------------------------------------------------------------ the three limits
test('the page begins with the amount that is possible today; the three limits show their parts, and every part leads to its figure (17.5, 17.30)', () => {
  const html = page(startAnswer());
  has(plain(html.match(/<p class="lead-figure">[^]*?<\/p>/)[0]), 'The amount that is possible today CAD 6,764.00');
  const cards = [...html.matchAll(/<section class="card">([^]*?)<\/section>/g)].map((m) => m[1]);
  assert.deepEqual(cards.map((c) => plain(c.match(/<h3>([^]*?)<\/h3>/)[1])), ['Earnings that can be given out', 'Assets less debts and share capital', 'Cash that is free']);
  cards.forEach((c, n) => {
    const rows = [...c.matchAll(/<dt(?: class="total")?>([^]*?)<\/dt><dd[^>]*>([^<]*)<\/dd>/g)].map((m) => [plain(m[1]), m[2]]);
    assert.deepEqual(rows, [...TESTS[n].parts.map((p) => [p.says, money(p.minor)]), ['Possible by this limit', money(TESTS[n].minor)]]);
    assert.equal(TESTS[n].parts.reduce((s, p) => s + p.minor, 0), TESTS[n].minor, 'the parts add up');
    assert.deepEqual([c.includes('The lowest counts'), c.includes('Stops a dividend')], [n === 2, false]);
  });
  const tax = `${BASE}/reports?part=inside&of=TAX`;
  assert.deepEqual(cards.map(links), [[`${SHEET}&line=A%3A${id(703)}&col=v`, `${SHEET}&line=YEAR&col=v`, SHEET, tax], [`${SHEET}&line=ASSETS&col=v`, `${SHEET}&line=DEBTS&col=v`, tax, `${SHEET}&line=A%3A${id(704)}&col=v`],
    [`${SHEET}&line=CASH&col=v`, ...['bill', 'card', 'wages', 'staff', 'remittance', 'hst', 'tax', 'other_tax', 'loan', 'recurring', 'dividend'].map((k) => `#ahead-${k}`)]]);
  for (const x of links(html).filter((y) => y.startsWith('#'))) assert.ok(html.includes(` id="${x.slice(1)}"`), x);
  has(plain(html), 'The second and the third limit follow section 38(3) of the Business Corporations Act (Ontario).', 'The personal income tax of the shareholders is not counted.', 'A capital dividend needs an election at the CRA first; the CPA does that.', 'The system never pays.');
  hasNot(html, 'What these figures do not know', 'No dividend is possible today.');
  // a lower value of the assets is no line of the balance sheet, and an amount of nil has nothing behind it
  const lower = limits({ tests: [{ ...TESTS[0], parts: [{ says: 'Retained earnings', minor: 0 }, ...TESTS[0].parts.slice(1)] }, { ...TESTS[1], parts: [{ says: 'Assets at the lower value', minor: 4500000 }, ...TESTS[1].parts.slice(1)] }, TESTS[2]] });
  const less = page(startAnswer({ limits: lower }));
  has(less, '<dt>Retained earnings</dt>', '<dt>Assets at the lower value</dt>');
});

test('the payments of the months ahead stand in the groups of the third limit, each with its way to the record behind it (17.30)', () => {
  const html = sect(page(startAnswer()), 'ahead');
  has(plain(html), 'Payments up to 2026-10-10', 'Money that customers still owe is not counted');
  const rows = [...html.matchAll(/<tr([^>]*)>([^]*?)<\/tr>/g)].slice(1).map(([, attrs, x]) => ({ head: attrs.match(/id="ahead-([a-z_]+)"/)?.[1], cells: [...x.matchAll(/<td[^>]*>([^]*?)<\/td>/g)].map((m) => plain(m[1])), to: links(x)[0]?.replace(BASE, '') }));
  assert.equal(rows.filter((r) => !r.head).length, ITEMS.filter((x) => x.side === 'OUT').length);
  assert.ok(!plain(html).includes('S-121'), 'an invoice to a customer does not count');
  // each group has the sum of its rows, the same as in the limit
  const sums = {};
  let at = '';
  for (const r of rows) if (r.head) { at = r.head; sums[at] = [r.cells[1], 0]; } else sums[at][1] += Math.round(Number(r.cells[3].replaceAll(',', '')) * 100);
  for (const [k, [says, v]] of Object.entries(sums)) assert.equal(says, money(v), k);
  const group = (k) => { const n = rows.findIndex((r) => r.head === k); const end = rows.findIndex((r, i) => i > n && r.head); return rows.slice(n + 1, end < 0 ? undefined : end).map((r) => [...r.cells, r.to]); };
  assert.deepEqual(group('bill'), [['2026-07-17', `${BIRCH} · PP-31`, 'Overdue', '3,000.00', '/transactions?id=431'], ['2026-08-09', `${BIRCH} · PP-28`, 'Known', '900.00', '/transactions?id=428']]);
  assert.deepEqual(group('wages'), [[TODAY, '', 'Overdue', '2,100.00', '/payroll'], ['2026-07-31', '', 'Estimate', '2,100.00', `/payroll/${id(671)}`]]);
  assert.deepEqual(['card', 'staff', 'remittance', 'hst', 'tax', 'loan', 'recurring', 'dividend'].map((k) => group(k)[0]), [['2026-07-24', CARD, 'Estimate', '450.00', '/reports?report=AP_AGING'], [TODAY, '', 'Overdue', '40.00', '/accounts'], ['2026-08-17', '', 'Estimate', '900.00', '/payroll'],
    ['2026-07-31', '', 'Known', '1,130.00', '/gst'], ['2027-03-31', '', 'Estimate', '1,400.00', '/reports?part=inside&of=TAX'], ['2026-08-01', 'Synthetic Bank', 'Known', '500.00', `/registers?item=${id(678)}#form`], ['2026-08-05', 'Synthetic rental', 'Estimate', '32.00', '/registers'],
    ['2026-07-20', KIM, 'Known', '600.00', `/dividends?id=${id(709)}`]]);
  has(plain(page(startAnswer({ limits: limits({ items: [], tests: [TESTS[0], TESTS[1], { key: 'CASH', minor: 2100000, parts: [TESTS[2].parts[0]] }] }) }))), 'No payment is known for these months.');
});

test('a limit of nothing or less stops the dividend: the page names it and offers no plan (17.5, 17.31)', () => {
  const html = page(startAnswer({ limits: NOTHING, faults: [], form: { pay_day: '2026-07-24', months: 3, class: 'Common shares', designation: 'NOT_ELIGIBLE' } }));
  has(plain(html), 'The amount that is possible today CAD 0.00 No dividend is possible today. Earnings that can be given out: CAD -1,400.00 Cash that is free: CAD -3,236.00');
  assert.deepEqual([count(html, 'Stops a dividend'), count(html, 'The lowest counts'), steps(html)], [2, 0, []]);
  hasNot(html, 'New plan');
  has(html, '<dt>Retained earnings</dt>');
});

test('what the figures do not know stands beside them', () => {
  const html = page(startAnswer({ limits: limits({ notes: NOTES }) }));
  has(plain(html), 'What these figures do not know', NOTES);
});

test('the months ahead and a lower value of the assets are asked for at the top; a wrong entry says what is wrong (F-514)', () => {
  const ask = (html) => html.match(/<form method="get"[^]*?<\/form>/)[0];
  const first = ask(page(startAnswer()));
  assert.ok(first.includes(`action="${BASE}/dividends"`));
  assert.deepEqual([...sent(first)], [['months', '3'], ['value', '']]);
  assert.match(field(first, 'months'), /data-check="MONTHS"/);
  assert.match(field(first, 'value'), /data-check="AMOUNT"/);
  const html = page(startAnswer({ faults: [{ field: 'months', rule: 'F-514', says: 'Enter 1 to 12 months.' }] }), { months: '13' });
  has(ask(html), 'id="t-q-months" name="months" data-check="MONTHS" inputmode="numeric" aria-invalid="true" aria-describedby="m-q-months"', '<span class="msg" id="m-q-months">Enter 1 to 12 months.</span>');
  assert.deepEqual([...sent(ask(html))], [['months', '13'], ['value', '']]);
  // the plan is made with what the limits were counted with
  const plan = form(page(startAnswer({ form: { amount: '5000.00', pay_day: '2026-07-24', months: 6, value: '40000.00', class: 'Common shares', designation: 'NOT_ELIGIBLE' } }), { months: '6', value: '40,000.00' }), 'accept');
  assert.deepEqual([sent(plan).get('months'), sent(plan).get('value')], ['6', '40000.00']);
  has(plain(plan), 'The assets could be sold for at least CAD 40,000.00.');
});

test('without books here, without a fiscal year or in a closed year no plan can be made; the dividends stay readable (R-273)', () => {
  const at = (stop) => { const r = show(stopAnswer(stop)); assert.equal(r.status, 200); assert.deepEqual(steps(r.body), []); has(plain(r.body), stop, 'Plans that wait Dividend 7'); return links(r.body.match(/<p class="notice">[^]*?<\/p>/)[0]); };
  assert.deepEqual([at('The books of this company are not kept here. A plan needs them.'), at('There is no fiscal year for this day.'), at('The year 2026 is closed.')], [[`${BASE}/change`], [`${BASE}/settings`], []]);
});

// ------------------------------------------------------------------------------------------------------ the plan
test('one press accepts the plan as it was counted; every value can be changed before (17.6)', async () => {
  const html = page(startAnswer());
  assert.deepEqual(steps(html), ['accept']);
  const f = form(html, 'accept');
  has(plain(f), 'At most CAD 6,764.00', 'The assets could be sold for at least CAD 45,000.00.', 'Accept the plan', 'The draft of the resolution is made from it. Nothing is booked and nothing is paid.', 'Enter 0 for a person who gets nothing.', `${ROBIN}`, KIM);
  assert.match(field(f, 'amount'), /value="6764\.00"/);
  assert.match(field(f, 'amount'), /data-check="AMOUNT:above"/);
  assert.match(field(f, 'pay_day'), /data-check="NEED:payday".*value="2026-07-24"/);
  assert.match(field(f, 'shares_2_number'), /data-check="NEED:shares SHARES".*value="40"/);
  assert.ok(!/ checked/.test(f), 'the person confirms the value of the assets');
  const [r, input] = await press('accept', html, done('PROPOSED'), { sure: 'YES', amount: '6,000.00' });
  const { new_id, ...rest } = input;
  assert.match(new_id, /^[0-9a-f-]{36}$/);
  assert.deepEqual(rest, { company_id: CID, action: 'ACCEPT', values: { amount: '6,000.00', class: 'Common shares', designation: 'NOT_ELIGIBLE', pay_day: '2026-07-24', months: '3', value: '', sure: 'YES', shares: [{ item: PERSONS[0].item, number: '60' }, { item: PERSONS[1].item, number: '40' }] } });
  assert.deepEqual(Object.keys(input).filter((k) => !(k in contract('dividend_do').properties)), []);
  assert.deepEqual(r, { ok: true, text: 'The plan is accepted. The draft of the resolution is being made.', view: `?id=${PLAN}` });
  assert.equal((await press('accept', html, done('PROPOSED', 'UNCHANGED')))[0].text, 'Nothing was changed.');
});

test('who does not hold the company saves the plan for the holder (17.6)', async () => {
  const html = page(startAnswer({ holder: false }));
  assert.deepEqual(steps(html), ['propose']);
  has(plain(form(html, 'propose')), 'Save the plan', 'The person who holds the company accepts it or not.');
  const [r, input] = await press('propose', html, done('OFFERED'));
  assert.deepEqual([input.action, 'sure' in input.values, r.text], ['PROPOSE', false, 'The plan is saved. The person who holds the company accepts it or not.']);
});

test('a plan that is refused keeps what was typed and says beside each field what is wrong (F-514, F-522 to F-527)', async () => {
  const faults = [['amount', 'F-514', 'At most 6,764.00 is possible today.'], ['class', 'F-522', 'At most 60 characters; 61 were typed.'], ['designation', 'F-523', 'The CPA has entered no balance of the general rate income pool (GRIP). Choose: not eligible.'], ['pay_day', 'F-524', 'The day of payment cannot lie in the past.'],
    ['shares_2_number', 'F-525', 'Enter a number with at most 4 decimals.'], ['sure', 'F-527', 'Confirm that the assets could be sold for at least this value.'], ['months', 'F-514', 'Enter 1 to 12 months.']].map(([name, rule, says]) => ({ field: name, rule, says }));
  const first = page(startAnswer());
  const [r, input] = await press('accept', first, refused(faults), { amount: '9,000.00', pay_day: '2026-07-01', shares_2_number: '4x' });
  assert.deepEqual([r.ok, r.text, r.view, r.typed.form, r.typed.values.new_id, r.typed.faults], [false, 'Nothing was saved. Look at the marked fields.', '?months=3', 'plan', [input.new_id], faults]);
  const html = page(startAnswer(), { months: '3' }, { typed: r.typed });
  const f = form(html, 'accept');
  for (const name of ['amount', 'class', 'designation', 'pay_day', 'shares_2_number']) { assert.match(field(f, name), new RegExp(`aria-invalid="true" aria-describedby="m-${name}"`)); has(back(f), `id="m-${name}">${faults.find((x) => x.field === name).says}</span>`); }
  has(f, '<p class="msg" id="m-sure">Confirm that the assets could be sold for at least this value.</p>');
  // a fault without a field of its own stands above the form, and nothing is said twice
  has(f, '<p class="notice warn"><span>Enter 1 to 12 months.</span></p>');
  assert.deepEqual(faults.map((x) => count(back(f), x.says)), faults.map(() => 1));
  // the same press again makes the same plan, not a second one
  assert.deepEqual([sent(f).get('new_id'), sent(f).get('amount'), sent(f).get('shares_2_number')], [input.new_id, '9,000.00', '4x']);
  const [other] = await press('accept', first, { ok: false, code: 'E-AUTH-ROLE' });
  assert.deepEqual([other.text, other.typed.faults], ['Nothing was done: only the owner or the CPA does this.', []]);
});

test('the persons come from the registers: nobody, one person, or one without a number of shares (F-525)', () => {
  const nobody = page(startAnswer({ people: [] }));
  has(plain(nobody), 'No shareholder stands in the registers. Open the registers');
  assert.ok(links(nobody).includes(`${BASE}/registers`));
  const single = form(page(startAnswer({ people: [{ item: PERSONS[0].item, name: ROBIN }] })), 'accept');
  has(plain(single), `${ROBIN} gets the whole amount.`);
  assert.equal(field(single, 'shares_1_number'), '');
  const unknown = form(page(startAnswer({ people: PERSONS.map(({ item, name }) => ({ item, name })) })), 'accept');
  assert.deepEqual([sent(unknown).get('shares_1_number'), sent(unknown).get('shares_1_item')], ['', PERSONS[0].item]);
  const fault = { form: 'plan', values: {}, faults: [{ field: 'shares', says: 'No shareholder stands in the registers. Enter the shareholders there first.' }] };
  has(form(page(startAnswer({ people: [] }), {}, { typed: fault }), 'accept'), '<p class="msg" id="m-shares">No shareholder stands in the registers. Enter the shareholders there first.</p>');
});

test('an eligible dividend is offered only when the CPA has entered a balance of the GRIP (17.33, F-523)', () => {
  const kinds = (grip) => options(form(page(startAnswer({ grip })), 'accept'), 'designation').map((x) => x[0]);
  assert.deepEqual([kinds(0), kinds(null), kinds(500000)], [['NOT_ELIGIBLE'], ['NOT_ELIGIBLE'], ['NOT_ELIGIBLE', 'ELIGIBLE']]);
  has(plain(page(startAnswer({ grip: 500000 }))), 'Eligible is possible up to CAD 5,000.00, the balance of the general rate income pool (GRIP).');
  has(plain(page(startAnswer())), 'Eligible is possible when the CPA has entered a balance of the general rate income pool (GRIP).');
});

// ------------------------------------------------------------------------------------------------------ the lists
test('plans that wait, what was declared and what was withdrawn stand apart, each with its state (17.8)', () => {
  const html = page(startAnswer());
  const row = (x) => `Dividend ${x.no} CAD ${money(x.minor)} ${x.declared_on ?? x.pay_day}`;
  const open = html.slice(html.indexOf('Plans that wait'), html.indexOf('</ul>', html.indexOf('Plans that wait')));
  assert.deepEqual(links(open), [PLANS[0], PLANS[1]].map((x) => `${BASE}/dividends?id=${x.id}`));
  has(plain(open), `${row(PLANS[0])} Waits for acceptance`, `${row(PLANS[1])} Proposed`);
  has(plain(html), `Withdrawn ${row(PLANS[6])} Withdrawn`);
  hasNot(plain(html), row(PLANS[2]));
  const signed = page(startAnswer(), { part: 'declared' });
  has(plain(signed), PLANS.slice(2, 6).map((x, n) => `${row(x)} ${['Declared', 'Payable', 'Paid', 'Verified'][n]}`), `From the registers`, `${ROBIN} 2025-06-30 2025-07-15 300.00`, `${KIM} 2025-12-31 200.00`);
  has(signed, `<a href="${BASE}/dividends?part=declared" aria-current="page">Dividends declared</a>`);
  has(html, `<a href="${BASE}/dividends" aria-current="page">Plan</a>`);
  has(plain(page(startAnswer({ plans: [], others: [] }), { part: 'declared' })), 'No dividend was declared from a plan yet. Open the plan');
});

// ------------------------------------------------------------------------------------------------------ one dividend
test('the five states stand in their order, none is left out, and each says what it means (17.8)', () => {
  const way = (html) => [...html.matchAll(/<li([^>]*)><span class="at">[^]*?<\/b><span>([^<]*)<\/span><span class="vh">([^<]*)</g)].map((m) => [m[2], m[3], m[1].includes('aria-current="step"')]);
  const five = ['Proposed', 'Declared', 'Payable', 'Paid', 'Verified'];
  for (const [n, stage] of ['OFFERED', 'PROPOSED', 'DECLARED', 'PAYABLE', 'PAID', 'VERIFIED'].entries()) assert.deepEqual(way(one(stage)), five.map((x, i) => [x, i < n ? 'Done' : 'Open', i === n - 1]), stage);
  assert.deepEqual(way(one('WITHDRAWN')), []);
  const means = { OFFERED: 'nobody has accepted it', PROPOSED: 'Nothing stands in the register or in the books before the resolution is signed and entered here.', DECLARED: 'The company owes this amount to its shareholders until it is paid.', PAYABLE: 'Pay each person from your own bank.',
    PAID: 'At least one payment still has to be looked at.', VERIFIED: 'Resolution, bank and register agree on amount, day and person.', WITHDRAWN: 'This plan has no effect any more.' };
  for (const s of STAGES) { const html = one(s); has(plain(html), means[s], 'Dividend 7', 'Amount CAD 6,000.00', 'Common shares', 'Not eligible'); assert.deepEqual(links(html.match(/<p class="back">[^]*?<\/p>/)[0]), [`${BASE}/dividends${['OFFERED', 'PROPOSED', 'WITHDRAWN'].includes(s) ? '' : '?part=declared'}`], s); }
  // what can be done in each state, by the holder and by somebody else with the right to work here
  assert.deepEqual(STAGES.map((s) => steps(one(s))), [['accept', 'withdraw'], ['declare', 'accept', 'withdraw'], ['withdraw'], [], ['check'], [], []]);
  assert.deepEqual(STAGES.slice(0, 3).map((s) => steps(one(s, { holder: false }))), [['propose', 'withdraw'], ['declare', 'withdraw'], ['withdraw']]);
});

test('a dividend shows each person with the part, the entry in the books and everything that happened (17.8)', () => {
  const html = one('DECLARED');
  has(plain(html), 'Still to be paid CAD 6,000.00', 'Day of the resolution 2026-07-10', 'Day of payment 2026-07-24', 'Entry in the books 441', `${ROBIN} CAD 3,600.00 Shares: 60 Open Not paid yet`, `${KIM} CAD 2,400.00 Shares: 40 Open Not paid yet`, 'When the line of the statement is confirmed, this dividend is offered for it.');
  assert.ok(links(html).includes(`${BASE}/transactions?id=441`) && links(html).includes(`${BASE}/transactions?state=clarify`));
  const log = html.slice(html.indexOf('What happened'));
  has(plain(log), 'What happened 2026-07-10 10:00 Synthetic Robin Declared CAD 6,000.00 2026-07-10 2026-07-09 14:00 Synthetic Robin Proposed CAD 6,000.00 2026-07-09 09:30 Synthetic Alex Waits for acceptance CAD 6,000.00');
  has(plain(one('WITHDRAWN')), 'Reason: Synthetic reason');
  const single = one('PROPOSED', { record: { shares: [{ n: 1, name: ROBIN, minor: 600000 }] } });
  has(plain(single), `${ROBIN} CAD 6,000.00 The whole amount`);
  const changed = one('DECLARED', { record: { shares: [{ n: 1, name: ROBIN, minor: 600000, register: 'CHANGED' }] } });
  has(plain(changed), 'The entry in the register was changed by hand. It differs from this dividend. Open the registers');
  has(plain(html), 'The limits when the plan was counted Counted on 2026-07-10');
});

test('the limits are counted again with the figures of today: a dividend that is too high is named with both amounts (17.32)', () => {
  const now = (html) => html.match(/<section id="now">[^]*?<\/details><\/section>/)[0];
  const good = now(one('DECLARED'));
  has(plain(good), 'Counted again today: the amount is still possible.', 'This dividend, counted again 6,000.00');
  hasNot(good, '<details class="part" open>');
  // the payments ahead stand on the page with the same months, not in this record
  assert.ok(links(good).includes(`${BASE}/dividends?months=3#ahead-wages`));
  const low = (stage) => now(one(stage, { record: { now: { ...limits({ possible: 100000 }), enough: false } } }));
  has(plain(low('PAYABLE')), 'Counted again today, this dividend is too high. Possible today: CAD 1,000.00 To be paid: CAD 2,400.00 The company has to be able to pay its debts on the day of payment as well.');
  has(plain(low('PROPOSED')), 'To be paid: CAD 6,000.00 Change the amount, or do not take the plan.');
  has(low('PROPOSED'), '<details class="part" open>');
  // the figures of the day of the plan lead to the balance sheet, but not to payments that are no longer the ones of that day
  const then = one('DECLARED').split('The limits when the plan was counted')[1];
  assert.ok(links(then).includes(`${SHEET}&line=ASSETS&col=v`) && !links(then).some((x) => x.includes('#ahead')));
  for (const s of ['PAID', 'VERIFIED', 'WITHDRAWN']) hasNot(one(s), 'id="now"');
});

test('a waiting plan can be changed or accepted as it stands, and a plan that is not wanted is closed with one press (17.6)', async () => {
  const html = one('OFFERED');
  has(plain(html), 'Accept this plan', 'Do not take this plan The plan stays readable, but it has no effect any more.');
  const [r, input] = await press('accept', html, done('PROPOSED'), { sure: 'YES', months: '4', value: '40,000.00' });
  assert.deepEqual([input.id, input.version_no, 'new_id' in input, input.values.months, input.values.value, input.values.amount, r.view], [PLAN, 1, false, '4', '40,000.00', '6,000.00', `?id=${PLAN}`]);
  const [w, off] = await press('withdraw', html, done('WITHDRAWN'));
  assert.deepEqual([off, w.text], [{ company_id: CID, action: 'WITHDRAW', id: PLAN, version_no: 1 }, 'It is withdrawn.']);
  has(plain(one('OFFERED', { holder: false })), 'Change this plan', 'Save the plan');
  // an accepted plan keeps its form closed until something in it was refused
  const shut = (x) => x.match(/<details class="part" id="plan"[^>]*>/)[0];
  const typed = { form: 'plan', values: { amount: ['0'] }, faults: [{ field: 'amount', says: 'Enter an amount above 0.00.' }] };
  assert.deepEqual([shut(one('PROPOSED')), shut(one('PROPOSED', {}, { typed }))], ['<details class="part" id="plan">', '<details class="part" id="plan" open>']);
});

test('an accepted plan or a declared dividend is withdrawn with a reason; after the first payment there is no such button (F-507)', async () => {
  for (const s of ['PROPOSED', 'DECLARED']) {
    const f = form(one(s), 'withdraw');
    assert.match(field(f, 'reason'), /data-check="NEED:why"/);
  }
  has(plain(one('DECLARED')), 'The entry in the books is taken back and the register follows. Do this only when the resolution was entered by mistake.');
  const faults = [{ field: 'reason', rule: 'F-507', says: 'Enter the reason, at least 3 characters.' }];
  const [r, input] = await press('withdraw', one('DECLARED'), refused(faults), { reason: 'x' });
  assert.deepEqual([input.reason, input.version_no, r.ok, r.view, r.typed], ['x', 3, false, `?id=${PLAN}`, { form: 'withdraw', values: { reason: ['x'] }, faults }]);
  const html = one('DECLARED', {}, { typed: r.typed });
  has(html, '<details class="part" id="withdraw" open>', '<span class="msg" id="m-w-reason">Enter the reason, at least 3 characters.</span>');
  assert.equal(sent(form(html, 'withdraw')).get('reason'), 'x');
  for (const s of ['PAYABLE', 'PAID', 'VERIFIED', 'WITHDRAWN']) assert.equal(form(one(s), 'withdraw'), undefined, s);
  assert.equal(dividendRefusal({ code: 'E-DIVIDEND-PAID', name: 'Synthetic Kim', number: '7' }), 'Synthetic Kim was paid already. Set the bank line free first');
});

// ------------------------------------------------------------------------------------------------------ the resolution
test('the draft of the resolution is written by itself; its state stands beside it, and it can be made again (17.6)', async () => {
  const of = (paper, over = {}) => sect(one('PROPOSED', { ...over, record: { paper } }), 'paper');
  const ready = of(paperOf('WRITTEN'));
  has(plain(ready), 'Open the PDF', 'The draft has no effect before it is signed. Have the CPA or a lawyer check it.');
  assert.ok(links(ready).some((x) => x.includes('synthetic_file_0719')));
  const waits = of(paperOf('REQUESTED'));
  has(waits, 'The draft of the resolution is being made.', `data-poll="${BASE}/dividends?id=${PLAN}"`);
  has(plain(of(paperOf('REQUESTED'), { desk: 'E-OUTPUT-NO-AGENT' })), 'No automation agent is bound to this company, so nothing can be written to Google Drive. The draft follows as soon as this is settled.');
  const failed = one('PROPOSED', { record: { paper: paperOf('FAILED') } });
  has(plain(sect(failed, 'paper')), 'The PDF could not be made. Make the PDF again');
  const [r, input] = await press('paper', failed, done('PROPOSED'));
  assert.deepEqual([input, r.text], [{ company_id: CID, action: 'PAPER', id: PLAN }, 'The draft of the resolution is being made again.']);
  const signed = one('DECLARED');
  has(plain(sect(signed, 'paper')), 'Signed resolution: synthetic resolution.pdf');
  assert.ok(links(signed).some((x) => x.includes('synthetic_file_0717')));
  assert.equal(sect(one('OFFERED'), 'paper'), undefined);
});

test('only the signed resolution declares the dividend: its day, the day of payment and the file (17.8, F-526)', async () => {
  const html = one('PROPOSED');
  const f = form(html, 'declare');
  has(plain(sect(html, 'declare')), 'The directors sign the resolution. Put the signed file into the Inbox; then enter its day here. Only this writes the register and the books.');
  assert.deepEqual(options(f, 'source'), [['', 'Choose a file'], ...DOCUMENTS.map((d) => [d.source_id, `${d.name} (${d.day})`])]);
  assert.match(field(f, 'declared'), /data-check="NEED:declared"/);
  assert.deepEqual([field(f, 'anyway'), field(f, 'reason'), sent(f).get('pay_day')], ['', '', '2026-07-24']);
  const [r, input] = await press('declare', html, done('DECLARED'), { declared: '2026-07-10', source: id(717) });
  assert.deepEqual([input, r.text], [{ company_id: CID, action: 'DECLARE', id: PLAN, version_no: 2, values: { declared: '2026-07-10', pay_day: '2026-07-24', source: id(717) } }, 'The dividend is declared. It stands in the register and in the books.']);
  has(plain(form(one('PROPOSED', { documents: [] }), 'declare')), 'No file is here yet.');
});

test('a resolution above the limit of its day is a question: it is entered as it was signed only when the person says so; a reviewed year asks for the reason (F-526, F-507)', async () => {
  const faults = [{ field: 'anyway', rule: 'F-526', says: 'On this day only 1,000.00 was possible. Talk to the CPA, or confirm that the resolution is entered as it was signed.' }, { field: 'reason', rule: 'F-507', says: 'The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters.' }, { field: 'source', rule: 'F-526', says: 'Choose the file with the signed resolution.' }];
  const [r] = await press('declare', one('PROPOSED'), refused(faults), { declared: '2026-07-10' });
  assert.deepEqual([r.typed.form, r.typed.values], ['declare', { declared: ['2026-07-10'], pay_day: ['2026-07-24'], source: [''] }]);
  const html = one('PROPOSED', {}, { typed: r.typed });
  const f = form(html, 'declare');
  has(back(f), `id="m-d-anyway">${faults[0].says}</span>`, `id="m-d-reason">${faults[1].says}</span>`, `id="m-d-source">${faults[2].says}</span>`);
  has(plain(f), 'Enter the resolution as it was signed.');
  const [, input] = await press('declare', html, done('DECLARED'), { anyway: 'YES', reason: 'Synthetic reason', source: id(718) });
  assert.deepEqual([input.reason, input.values], ['Synthetic reason', { declared: '2026-07-10', pay_day: '2026-07-24', source: id(718), anyway: 'YES' }]);
});

// ------------------------------------------------------------------------------------------------------ the payment
test('a payment is found in the bank statement; where name or day do not agree a person looks at it (17.8)', async () => {
  const part = one('PAYABLE');
  has(plain(sect(part, 'persons')), `${ROBIN} CAD 3,600.00 Shares: 60 Verified 2026-07-24 E-TRANSFER ROBIN Open the transaction`, `${KIM} CAD 2,400.00 Shares: 40 Open Not paid yet`);
  assert.ok(links(part).includes(`${BASE}/transactions?id=451`));
  const html = one('PAID');
  has(plain(sect(html, 'persons')), `${KIM} CAD 2,400.00 Shares: 40 Paid 2026-07-24 CHEQUE 0031 Open the transaction The bank line does not name this person. The day of the bank line is far from the day of payment. It is this payment`);
  const [r, input] = await press('check', html, done('VERIFIED'));
  assert.deepEqual([input, r], [{ company_id: CID, action: 'CHECK', id: PLAN, version_no: 3, n: 2 }, { ok: true, text: 'The payment is marked as checked.', view: `?id=${PLAN}` }]);
  has(plain(sect(one('VERIFIED'), 'persons')), `${KIM} CAD 2,400.00 Shares: 40 Verified 2026-07-24 CHEQUE 0031 Open the transaction Checked Synthetic Robin 2026-07-27 11:00`);
  const byHand = one('DECLARED', { record: { open: 600000, shares: [{ n: 1, name: ROBIN, minor: 600000, paid_on: '2026-07-20', paid_entry_no: 460 }] } });
  has(plain(byHand), 'Entered as paid on 2026-07-20. No bank line proves it yet. Open the transaction');
  assert.equal(form(byHand, 'withdraw'), undefined);
  assert.ok(!one('PAID').includes(LINES[1]), 'the number of the bank line is not shown');
});

test('a refusal is said in words, and an unknown step does nothing', async () => {
  const says = async (step, stage, answer) => { const [r] = await press(step, one(stage), answer); return [r.ok, r.text, r.view, 'typed' in r]; };
  assert.deepEqual([await says('declare', 'PROPOSED', { ok: false, code: 'E-STATE-TRANSITION', version_no: 3 }), await says('declare', 'PROPOSED', { ok: false, code: 'E-DIVIDEND-STATE', number: '7', state: 'DECLARED' }), await says('withdraw', 'DECLARED', { ok: false, code: 'E-DIVIDEND-PAID', number: '7', name: 'Synthetic Kim' }),
    await says('check', 'PAID', { ok: false, code: 'E-DIVIDEND-STATE', number: '7', state: 'DECLARED', name: 'Synthetic Kim' }), await says('withdraw', 'DECLARED', { ok: false, code: 'E-YEAR-LOCKED', period_end: '2026-12-31' }), await says('withdraw', 'PROPOSED', { ok: false, code: 'E-NOT-FOUND', field: 'id' })], [
    [false, 'Nothing was done: it was changed in the meantime. Look at it again and press once more.', `?id=${PLAN}`, true], [false, 'Nothing was done: the dividend is declared already.', `?id=${PLAN}`, true], [false, 'Nothing was done: Synthetic Kim was paid already. Set the bank line free first.', `?id=${PLAN}`, true],
    [false, 'Nothing was done: no bank line is linked to the share of Synthetic Kim yet.', `?id=${PLAN}`, false], [false, 'Nothing was done: the fiscal year is closed and takes no change.', `?id=${PLAN}`, true], [false, 'Nothing was done: it is no longer there.', '', true]]);
  for (const step of ['pay', 'constructor', '']) assert.equal(await dividendPost(step, new FormData(), CID, never), null);
  const gone = show({ ok: false, code: 'E-NOT-FOUND', field: 'id' }, { id: PLAN });
  assert.equal(gone.status, 409);
  has(plain(gone.body), 'Nothing can be shown: it is no longer there. Back to the list');
  for (const x of [undefined, null, { ok: false }]) assert.ok(!/undefined|null/.test(plain(page(x))));
});

// ------------------------------------------------------------------------------------------------------ who may, the overview, and the languages
test('a user of a CPA sees that the CPA plans the dividends; who only reads presses nothing; only the holder accepts (16.25, R-276)', () => {
  const held = show({ ok: true, today: TODAY, held: true });
  assert.deepEqual([held.status, held.body.includes('<form')], [200, false]);
  has(plain(held.body), 'The CPA plans the dividends of this company.');
  for (const s of DIVIDEND_STEPS) assert.equal(clientMay(`/app/dividends/${s}`), false, s);
  const grey = (html, step) => [...form(html, step).matchAll(/<button[^>]*>/g)].every((b) => / disabled/.test(b[0]));
  for (const html of [page(startAnswer()), one('PROPOSED'), one('PAID')]) for (const x of [forClient(html), forRights(html, { reader: true })]) for (const s of new Set(steps(html))) assert.ok(grey(x, s), s);
  hasNot(forRights(page(startAnswer()), { reader: true }).match(/<form method="get"[^]*?<\/form>/)[0], 'disabled');
  const guest = forRights(one('PROPOSED'), { holder: false });
  assert.deepEqual([grey(guest, 'accept'), grey(guest, 'declare')], [true, false]);
});

test('the overview lists a share to be paid, a payment to be looked at and a plan that waits, each with its link (17.8)', () => {
  const base = { st: { accepted: { unresolved: [] } }, n: {}, docs: {}, years: [], intake: {} };
  assert.deepEqual([1, 3].map((n) => matters({ ...base, dividends: WAITS.slice(0, n) }).map((m) => [m.key, m.title])), [[['dividends', '1 step of a dividend waits for you']], [['dividends', '3 steps of dividends wait for you']]]);
  assert.deepEqual([matters({ ...base, dividends: [] }), matters({ ...base, dividends: WAITS, client: true })], [[], []]);
  const d = { ...base, dividends: WAITS };
  const card = matterHtml(matters(d)[0], d, {}, { company_id: CID, legal_name: 'Synthetic Company' }, 't');
  has(plain(card.body), `Pay this share from your own bank ${KIM} · 500.00 CAD · 2026-07-08`, 'Accept this plan or not 6,000.00 CAD · 2026-07-24', `Look at this payment ${ROBIN} · 700.00 CAD · 2026-05-15`, 'The system never pays. It only notes what the bank statement shows.');
  assert.deepEqual(links(card.body), WAITS.map((x) => `${BASE}/dividends?id=${x.id}`));
  assert.deepEqual(untranslated(card.body), []);
});

test('every state of the page is in Chinese, and names stay as they are', () => {
  const plan = { form: 'plan', values: { amount: ['x'] }, faults: [{ field: 'amount', says: 'At most 6,764.00 is possible today.' }, { field: 'sure', says: 'Confirm that the assets could be sold for at least this value.' }, { field: 'shares', says: 'At most 99 persons can receive one dividend.' }] };
  const declare = { form: 'declare', values: { anyway: ['YES'], reason: ['x'] }, faults: [{ field: 'anyway', says: 'On this day only 1,000.00 was possible. Talk to the CPA, or confirm that the resolution is entered as it was signed.' }, { field: 'reason', says: 'Enter the reason, at least 3 characters.' }] };
  const pages = [page(startAnswer()), page(startAnswer({ holder: false, grip: 500000, limits: limits({ notes: NOTES }) })), page(startAnswer({ limits: NOTHING })), page(startAnswer({ people: [], plans: [] })), page(startAnswer({ people: [PERSONS[0]].map(({ item, name }) => ({ item, name })) })), page(startAnswer(), {}, { typed: plan }),
    page(startAnswer({ faults: [{ field: 'months', says: 'Enter 1 to 12 months.' }, { field: 'value', says: 'The value is above the assets in the books, 45,000.00. Enter a lower value or nothing.' }] }), { months: '13', value: '9' }), page(startAnswer(), { part: 'declared' }), page(startAnswer({ plans: [], others: [] }), { part: 'declared' }),
    ...['The books of this company are not kept here. A plan needs them.', 'There is no fiscal year for this day. Choose a day from 2026-01-01.', 'The year 2026 is closed. Choose a day from 2027-01-01.'].map((x) => page(stopAnswer(x))), ...STAGES.flatMap((s) => [one(s), one(s, { holder: false })]), one('PROPOSED', { documents: [] }, { typed: declare }),
    ...['REQUESTED', 'FAILED'].map((s) => one('PROPOSED', { record: { paper: paperOf(s) } })), one('PROPOSED', { desk: 'E-OUTPUT-NO-AGENT', record: { paper: paperOf('REQUESTED') } }), one('DECLARED', { record: { now: { ...limits({ possible: 100000, notes: NOTES }), enough: false }, shares: [{ n: 1, name: ROBIN, minor: 600000, paid_on: '2026-07-20', paid_entry_no: 460, register: 'CHANGED' }] } }),
    page({ ok: true, held: true }), page({ ok: false, code: 'E-NOT-FOUND' }, { id: PLAN })];
  pages.forEach((x, n) => assert.deepEqual(untranslated(x), [], `page ${n}`));
  const zh = makeTranslator(ZH);
  assert.deepEqual(dividendLabels().filter((t) => zh(t) === null), []);
  for (const x of [ROBIN, KIM]) has(plain(pages[0]), x);
});

// the words of the limits, the notes and the faults come from the database; a new one there cannot stay English on the page
test('every text that the program gives to this page has its Chinese', () => {
  const zh = makeTranslator(ZH);
  // what goes into the file alone: the words of the resolution and its table, which are English in every language of the page
  const file = /tfai_dividend_paper\(p_company uuid[^]*?\$fn\$;/;
  assert.match(DIVIDEND_SQL[1], file);
  const code = [DIVIDEND_SQL[0], DIVIDEND_SQL[1].replace(file, '')].map((x) => x.split('DO $do$')[0].split('DO $own$')[0].replace(/^\s*--.*$|\s--\s.*$/gm, '')).join('\n');
  const all = new Set([...code.matchAll(/'((?:[^'\n]|'')*)'/g)].map((m) => m[1].replaceAll("''", "'")).filter((x) => /^[A-Z][A-Za-z0-9/]*[a-z]/.test(x) && !/\s$/.test(x)));
  assert.ok(all.size > 40, String(all.size));
  // the class of shares is a value of the company and keeps its words
  assert.deepEqual([...all].filter((x) => zh(x) === null), ['Common shares']);
  const made = [...NOTES, 'At most 6,764.00 is possible today.', 'This day is too far ahead. Choose a day up to 2027-07-10.', 'At most 5,000.00 can be an eligible dividend, the balance of the general rate income pool (GRIP).', 'The value is above the assets in the books, 45,000.00. Enter a lower value or nothing.', 'The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters.',
    ...['On this day only 5,000.00 was possible.', 'The general rate income pool (GRIP) covers only 4,000.00 of this eligible dividend.', 'On this day only 0.00 was possible. The general rate income pool (GRIP) covers only 4,000.00 of this eligible dividend.'].map((x) => `${x} Talk to the CPA, or confirm that the resolution is entered as it was signed.`)];
  assert.deepEqual(made.filter((x) => zh(x) === null), []);
});
