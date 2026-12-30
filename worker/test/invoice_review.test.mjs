// Step 4 of the next version: the page Review of the invoices (invoice_review_view.js; TFAI-NVR-002 OD-160, R-076 to R-081, R-160,
// R-171, R-172). What the page shows and what its three controls send; the rules have their tests in tests/test_invoice_review.py.
// Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { decideRefusal, reviewHtml, reviewLabels, reviewPost, reviewQuery } from '../src/invoice_review_view.js';
import { marksHtml } from '../src/mark_view.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111', S1 = '22222222-2222-4222-8222-222222222222', S2 = '33333333-3333-4333-8333-333333333333';
const Y = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31' };
const invoice = (over = {}) => ({ source_id: S1, record_id: S2, side: 'EXPENSE', kind: 'BILL', state: 'WAITING', currency: 'USD', name: 'synthetic <b>one</b>.pdf', copy_file_id: 'Synthetic-Copy-1', fiscal_year: 2025, period_end: '2026-05-31',
  values: { supplier: { value: 'Synthetic Supply & Co', page: 1, confidence: 0.9 }, document_number: { value: 'S-1' }, issue_date: { value: '2025-07-01' }, subtotal: { value: '100.00' }, tax_amount: { value: '13.00' }, total: { value: '114.00', page: 2 }, 'line.1.amount': { value: '100.00' }, 'line.1.description': { value: 'Paper' } },
  findings: [{ code: 'BAD_ARITHMETIC', weight: 'HARD' }, { code: 'DUPLICATE', weight: 'REASON', other: 'x', twin: { source_id: S2, party: 'Synthetic Supply', number: 'S-1', issue: '2025-07-02', total: '114.00', currency: 'USD', state: 'ACCEPTED' } }, { code: 'NO_TERMS', weight: 'NOTE' }, { code: 'OTHER_READING', weight: 'NOTE' }, { code: 'WRONG_YEAR', weight: 'REASON' },
    { code: 'NO_YEAR', weight: 'HARD' }, { code: 'INCOMPLETE', weight: 'HARD', field: 'issue_date', detail: 'E-INPUT-DATE' }],
  difference: { total: '1.00', lines: '0.50' }, cost: 'COMPANY', rate: { state: 'MISSING' }, numbers: [{ number: 'T-Y25-0002', state: 'VOID', reason: 'Moved to the next year' }],
  reviews: [{ actor: 'AI', result: 'QUESTION', current: true, points: [{ field: 'buyer', reason: 'Another <i>name</i>' }, { field: 'other', reason: 'Looks like a hobby' }], account: '5000', private_cost: true, at: '2026-12-27T01:00:00Z' }], ...over });
const answer = (inv = invoice(), over = {}) => ({ ok: true, documents: [], fiscal_year: 2025, review: { filter: 'ALL', invoice: inv, series: { EXPENSE: { prefix: 'T', used: true }, INCOME: { prefix: 'Tam', used: false } }, accounts: [{ account: '5000', name: 'Office', role: 'COST' }, { account: '5100', name: 'Travel', role: 'COST' }],
  void: [{ number: 'T-Y25-0002', reason: 'Moved to the next year', source_id: S1 }], other_kinds: [{ source_id: S2, document_kind: 'CRA_REPORT', name: 'letter.pdf' }],
  rows: [{ source_id: S1, side: 'EXPENSE', party: 'Synthetic Supply & Co', number: 'S-1', issue: '2025-07-01', currency: 'USD', total: '114.00', state: 'WAITING', ai: 'QUESTION', question: true }, { source_id: S2, side: 'INCOME', party: 'Client', number: '1042', issue: '2025-08-01', currency: 'CAD', total: '10.00', state: 'ACCEPTED', ai: 'OK', question: false, given: 'Tam-Y25-0001' }], ...over } });
const formOf = (html, i) => [...html.matchAll(/<form method="post" action="\/app\/review\/decide"[^>]*>([^]*?)<\/form>/g)][i][1];

test('the original stands on the left, the values on the right, each doubt beside its field, with three controls and one key each', () => {
  const { status, body } = reviewHtml(answer(), 't', CID, {}, Y);
  assert.equal(status, 200);
  assert.match(body, /<div class="review"><div class="document"><iframe src="https:\/\/drive\.google\.com\/file\/d\/Synthetic-Copy-1\/preview"/);
  const f = formOf(body, 0);
  assert.deepEqual([...f.matchAll(/data-key="(.)"/g)].map((m) => m[1]), ['a', 'c', 'r']);
  assert.match(f, /name="v_party" value="Synthetic Supply &amp; Co"/);
  assert.match(f, /name="v_total" value="114\.00"[^]*?The parts do not add up to the total[^]*?difference<\/span> <span translate="no">1\.00/);
  assert.match(f, /id="correct" name="v_/, 'the control Correct leads to a field that needs a look');
  assert.equal((body.match(/id="correct"/g) ?? []).length, 1);
  assert.match(f, /name="v_buyer"[^]*?<strong>AI<\/strong>: <span translate="no">Another &lt;i&gt;name&lt;\/i&gt;/);
  assert.match(f, new RegExp(`The same document twice</span>: <a href="/app/c/${CID}/review\\?id=${S2}">`));
  assert.match(f, /<option value="PERSONAL" selected>/, 'the AI took it for a private cost');
  assert.match(f, /<option translate="no" value="5000" selected>/);
  assert.match(f, /name="reason"/, 'a doubt needs a reason');
  assert.ok(body.includes('This file was read more than once; compare the values with the original, only this reading will count'));
  assert.ok(body.includes('The exchange rate is missing') && body.includes(`/app/c/${CID}/rates`));
  assert.ok(!body.includes('<b>one</b>') && !/accept (all|every)/i.test(body.replace(/<[^>]*>/g, ' ')), 'nothing accepts several invoices');
  assert.ok(body.includes('1 of 2 invoices wait for your review.') && body.includes('Tam-Y25-0001') && body.includes('T-Y25-0002'));
  assert.ok(!body.includes('name="expense"') && body.includes('name="income"'), 'a beginning that was used stays');
});

test('an invoice in order asks for no reason; an accepted one asks for the reason of a change; a closed year has no form', () => {
  const clean = invoice({ findings: [], difference: undefined, currency: 'CAD', reviews: [{ actor: 'AI', result: 'OK', current: true, points: [], at: '2026-12-27T01:00:00Z' }] });
  assert.ok(!formOf(reviewHtml(answer(clean), 't', CID, {}, Y).body, 0).includes('name="reason"'));
  const done = invoice({ ...clean, state: 'ACCEPTED', changed: { by: 'Synthetic CPA', at: '2026-12-27T02:00:00Z', result: 'ACCEPTED' }, numbers: [{ number: 'T-Y25-0001', state: 'GIVEN' }],
    reviews: [{ actor: 'PERSON', result: 'ACCEPTED', by: 'Synthetic CPA', at: '2026-12-27T02:00:00Z', account: '5100', reason: 'WRONG_AMOUNT', change: { total: { old: '1.00', new: '2.00' }, result: { old: 'REJECTED', new: 'ACCEPTED' }, cost: { old: 'COMPANY', new: 'PERSONAL' } }, number: 'T-Y25-0001' }, ...clean.reviews] });
  const { body } = reviewHtml(answer(done), 't', CID, {}, Y);
  assert.ok(formOf(body, 0).includes('name="reason_code"') && body.includes('Another person changed your decision') && body.includes('Wrong amount') && body.includes('T-Y25-0001'));
  assert.match(body, /<option translate="no" value="5100" selected>/, 'the account of the person counts');
  assert.ok(!reviewHtml(answer(invoice({ locked: true })), 't', CID, {}, Y).body.includes('/app/review/decide'));
  assert.ok(reviewHtml(answer(null), 't', CID, {}, Y).body.includes('Every invoice of this fiscal year is reviewed.') === false, 'one still waits outside the filter');
  assert.equal(reviewHtml({ ok: false, code: 'E-ACCESS' }, 't', CID, {}, Y).status, 409);
});

test('one press sends one invoice with what the page held, and the next one follows; a refusal keeps what was typed', async () => {
  const sent = [];
  let next = { ok: true, outcome: 'RECORDED', number: 'T-Y25-0001' };
  const call = async (tool, p) => { sent.push([tool, p]); return next; };
  const base = { source_id: S1, filter: 'question', fiscal_year: '2025' };
  const f = (o) => new URLSearchParams({ ...base, ...o });
  const r = await reviewPost('decide', f({ mark: 'ACCEPTED', v_total: ' 113.00 ', v_currency: 'usd', v_party: 'X', side: 'EXPENSE', cost: 'COMPANY', account: '5000', reason: '', other: 'x' }), CID, { call });
  assert.deepEqual(sent.pop(), ['invoice_mark', { company_id: CID, source_id: S1, mark: 'ACCEPTED', values: { total: '113.00', currency: 'USD', party: 'X' }, side: 'EXPENSE', account: '5000', cost: 'COMPANY' }]);
  assert.deepEqual([r.ok, r.text, r.view], [true, 'Accepted. Number: T-Y25-0001.', `?filter=question&after=${S1}`]);
  await reviewPost('decide', f({ mark: 'ACCEPTED', side: 'INCOME', cost: 'COMPANY' }), CID, { call });
  assert.ok(!('cost' in sent.pop()[1]), 'an invoice to a customer is no cost');
  await reviewPost('decide', f({ mark: 'NOT_INVOICE', document_kind: 'CRA_REPORT', note: '' }), CID, { call });
  assert.deepEqual(sent.pop()[1], { company_id: CID, source_id: S1, mark: 'NOT_INVOICE', document_kind: 'CRA_REPORT' });
  next = { ok: false, code: 'E-INVOICE-CHECK', field: 'mark' };
  const typed = f({ mark: 'ACCEPTED', v_total: '99.00' });
  const no = await reviewPost('decide', typed, CID, { call });
  assert.deepEqual([no.ok, no.view, no.text], [false, `?filter=question&id=${S1}`, 'Not done: a check does not pass; correct the marked fields.']);
  assert.match(reviewHtml(answer(), 't', CID, {}, Y, no).body, /name="v_total" value="99\.00"/);
  assert.match(reviewHtml(answer(), 't', CID, {}, Y, { typed, refusal: { code: 'E-NUMBER-TAKEN' } }).body, /name="next_number" value="yes"/);
  assert.equal((await reviewPost('decide', new URLSearchParams({ source_id: 'a,b', mark: 'ACCEPTED' }), CID, { call })).ok, false);
  assert.equal(await reviewPost('all', f({}), CID, { call }), null);
  next = { ok: true };
  await reviewPost('series', new URLSearchParams({ income: 'Inc' }), CID, { call });
  assert.deepEqual(sent.pop(), ['invoice_series_set', { company_id: CID, income: 'Inc' }]);
});

const CLEAR = [{ source_id: S1, record_id: S2, side: 'EXPENSE', party: 'Synthetic <b>Supply</b>', number: 'S-1', issue: '2025-07-01', currency: 'CAD', total: '113.00', account: '5000', copy_file_id: 'Synthetic-Copy-1' }, { source_id: S2, record_id: S1, side: 'INCOME', party: 'Client', number: '1042', issue: '2025-08-01', currency: 'USD', total: '10.00' }];
const clearPage = (over = {}) => reviewHtml(answer(undefined, { invoice: undefined, series: undefined, void: undefined, other_kinds: undefined, filter: 'CLEAR', clear: CLEAR, clear_more: false, accounts: [{ account: '5000', name: 'Office' }], ...over }), 't', CID, { view: 'REVIEW', filter: 'CLEAR' }, Y);

test('the invoices without a question stand in one list, each ticked and each with its original; one press sends the ticked ones', async () => {
  const { status, body } = clearPage();
  assert.equal(status, 200);
  const f = body.match(/<form method="post" action="\/app\/review\/list">[^]*?<\/form>/)[0];
  assert.deepEqual([...f.matchAll(/name="invoice" value="([^"]+)" checked/g)].map((m) => m[1]), [`${S1}:${S2}`, `${S2}:${S1}`]);
  assert.ok(/<input type="checkbox" checked data-marks="invoice">/.test(f) && f.includes('113.00 CAD') && f.includes('5000 Office') && f.includes('/file/d/Synthetic-Copy-1/') && f.includes(`review?id=${S1}`) && !f.includes('<b>Supply'));
  assert.ok(!body.includes('/app/review/decide') && !body.includes('More of them follow') && clearPage({ clear_more: true }).body.includes('More of them follow after these.'));
  assert.ok(clearPage({ clear: [] }).body.includes('No invoice without a question waits.') && !clearPage({ clear: [] }).body.includes('<form'));
  assert.deepEqual([...untranslated(body), ...untranslated(clearPage({ clear: [], clear_more: true }).body)], []);
  const sent = [];
  let next = { ok: true, outcome: 'RECORDED', accepted: 1, numbers: ['T-Y25-0001'], left: [{ source_id: S2, code: 'E-STATE-TRANSITION', name: 'b <i>x</i>.pdf' }] };
  const call = async (tool, p) => { sent.push([tool, p]); return next; };
  const form = (...x) => { const p = new URLSearchParams(); for (const v of x) p.append('invoice', v); return p; };
  let r = await reviewPost('list', form(`${S1}:${S2}`, `${S1}:${S2}`, `${S2}:${S1}`, 'x:y', S1), CID, { call });
  assert.deepEqual(sent.pop(), ['invoice_mark', { company_id: CID, mark: 'ACCEPTED', invoices: [{ source_id: S1, record_id: S2 }, { source_id: S2, record_id: S1 }] }]);
  assert.deepEqual([r.ok, r.view, r.text], [true, '?filter=clear', '1 invoice is accepted.']);
  assert.ok(r.more.includes(`review?id=${S2}`) && r.more.includes('it is decided already') && r.more.includes('b &lt;i&gt;x&lt;/i&gt;.pdf'));
  const more = [r.more];
  next = { ok: true, outcome: 'UNCHANGED', accepted: 0, numbers: [], left: ['E-INVOICE-REASON', 'E-YEAR-LOCKED', 'E-NOT-FOUND'].map((code) => ({ source_id: S1, code, name: 'a.pdf' })) };
  r = await reviewPost('list', form(`${S1}:${S2}`), CID, { call });
  assert.deepEqual([r.ok, r.text], [false, '0 invoices are accepted.']);
  more.push(r.more);
  assert.deepEqual(more.flatMap((x) => untranslated(x)), []);
  sent.length = 0;
  assert.deepEqual([(await reviewPost('list', form(), CID, { call })).text, sent.length], ['Mark at least one invoice.', 0]);
  next = { ok: false, code: 'E-CONFIRM-PERSON' };
  assert.match((await reviewPost('list', form(`${S1}:${S2}`), CID, { call })).text, /^Not done: /);
  const t = makeTranslator(ZH);
  for (const x of ['Mark at least one invoice.', '1 invoice is accepted.', '12 invoices are accepted.']) assert.ok(t(x), x);
});

// R-243, R-244 (9.36 to 9.39): the invoices with the same question in one list, one reason for all of them
const ASKED = [{ ...CLEAR[0], fits: true, others: [], said: [{ field: 'total', reason: 'Synthetic <i>doubt</i>' }] }, { ...CLEAR[1], fits: false, others: ['WRONG_YEAR'], said: [] }];
const findingPage = (over = {}, note) => reviewHtml(answer(undefined, { invoice: undefined, series: undefined, void: undefined, other_kinds: undefined, filter: 'FINDING', finding: 'SMALL_DIFFERENCE', accept: true, reason: true,
  groups: [{ code: 'SMALL_DIFFERENCE', count: 2, weight: 'REASON' }, { code: 'BAD_ARITHMETIC', count: 1, weight: 'HARD' }, { code: 'AI_QUESTION', count: 1, weight: 'REASON' }], list: ASKED, more: false, accounts: [{ account: '5000', name: 'Office' }], ...over }), 't', CID, { view: 'REVIEW', filter: 'FINDING' }, Y, note).body;
const listOf = (body) => body.match(/<form method="post" action="\/app\/review\/list">[^]*?<\/form>/)[0];

test('the invoices with the same question stand in one list; one with another question besides is named and not ticked', () => {
  const body = findingPage(), f = listOf(body);
  assert.deepEqual([...f.matchAll(/name="invoice" value="([^"]+)"( checked)?/g)].map((m) => [m[1], m[2] !== undefined]), [[`${S1}:${S2}`, true], [`${S2}:${S1}`, false]]);
  assert.ok(f.includes('Another question') && f.includes('Synthetic &lt;i&gt;doubt&lt;/i&gt;') && f.includes('113.00 CAD') && f.includes('/file/d/Synthetic-Copy-1/') && f.includes('name="finding" value="SMALL_DIFFERENCE"'));
  assert.deepEqual([...f.matchAll(/<button name="mark" value="(\w+)"/g)].map((m) => m[1]), ['ACCEPTED', 'REJECTED', 'NOT_INVOICE']);
  assert.deepEqual([...body.matchAll(/filter=finding&amp;code=(\w+)"( aria-current="true")?><span>[^<]+<\/span> <span translate="no">(\d+)</g)].map((m) => [m[1], m[2] !== undefined, m[3]]), [['SMALL_DIFFERENCE', true, '2'], ['BAD_ARITHMETIC', false, '1'], ['AI_QUESTION', false, '1']]);
  assert.ok(body.includes('The parts and the total differ by a small amount'));
  // a question that only a correction settles offers no acceptance, and of two copies nobody is chosen beforehand
  const hard = listOf(findingPage({ finding: 'BAD_ARITHMETIC', accept: false }));
  assert.ok(!hard.includes('value="ACCEPTED"') && hard.includes('value="REJECTED"') && !/name="invoice"[^>]*checked/.test(hard));
  assert.ok(!/name="invoice"[^>]*checked/.test(listOf(findingPage({ finding: 'DUPLICATE' }))));
  assert.ok(findingPage({ more: true }).includes('More of them follow after these.') && findingPage({ groups: [] }).includes('No invoice with a question waits.') && !findingPage({ groups: [] }).includes('/app/review/list'));
  assert.deepEqual([body, findingPage({ finding: 'BAD_ARITHMETIC', accept: false, more: true }), findingPage({ finding: 'AI_QUESTION' }), findingPage({ finding: 'DUPLICATE', reason: false }), findingPage({ groups: [] })].flatMap(untranslated), []);
});

test('one press answers the question for the marked invoices with one reason; what is refused keeps the words and the marks', async () => {
  const sent = [], more = [];
  let next = { ok: true, outcome: 'RECORDED', mark: 'ACCEPTED', decided: 2, accepted: 2, numbers: ['T-Y25-0001', 'T-Y25-0002'], left: [] };
  const call = async (tool, p) => { sent.push([tool, p]); return next; };
  const form = (o, ...x) => { const p = new URLSearchParams({ filter: 'finding', finding: 'SMALL_DIFFERENCE', reason: '', document_kind: '', ...o }); for (const v of x) p.append('invoice', v); return p; };
  const two = [`${S1}:${S2}`, `${S2}:${S1}`], both = [{ source_id: S1, record_id: S2 }, { source_id: S2, record_id: S1 }];
  let r = await reviewPost('list', form({ mark: 'ACCEPTED', reason: ' Rounded by the supplier ' }, ...two), CID, { call });
  assert.deepEqual(sent.pop(), ['invoice_mark', { company_id: CID, mark: 'ACCEPTED', invoices: both, finding: 'SMALL_DIFFERENCE', reason: 'Rounded by the supplier' }]);
  assert.deepEqual([r.ok, r.view, r.text], [true, '?filter=finding&code=SMALL_DIFFERENCE', '2 invoices are accepted.']);
  const said = [];
  for (const [mark, extra, one, many] of [['REJECTED', { reason: 'Synthetic reason' }, /^1 invoice is rejected\./, /^2 invoices are rejected\./], ['NOT_INVOICE', { document_kind: 'CRA_REPORT' }, /^1 file is no longer an invoice\./, /^2 files are no longer invoices\./]]) {
    for (const [n, text] of [[1, one], [2, many]]) {
      next = { ok: true, outcome: 'RECORDED', mark, decided: n, accepted: 0, numbers: [], left: [] };
      r = await reviewPost('list', form({ mark, ...extra }, ...two), CID, { call });
      assert.deepEqual(sent.pop()[1], { company_id: CID, mark, invoices: both, ...extra });
      assert.match(r.text, text);
      said.push(r.text);
    }
  }
  // what was left as it is says why, and names the other question
  next = { ok: true, outcome: 'UNCHANGED', mark: 'ACCEPTED', decided: 0, accepted: 0, numbers: [], left: [{ source_id: S2, name: 'b.pdf', code: 'E-INVOICE-REASON', findings: ['WRONG_YEAR'] }, { source_id: S1, name: 'a.pdf', code: 'E-YEAR-LOCKED' }] };
  r = await reviewPost('list', form({ mark: 'ACCEPTED', reason: 'Synthetic' }, ...two), CID, { call });
  assert.ok(!r.ok && r.more.includes('there is another question about it; open it and decide') && r.more.includes('its fiscal year is closed') && r.more.includes(`review?id=${S2}`));
  more.push(r.more);
  next = { ok: false, code: 'E-INPUT-TEXT', field: 'reason' };
  const typed = form({ mark: 'REJECTED', reason: 'no' }, two[1]);
  r = await reviewPost('list', typed, CID, { call });
  assert.match(r.text, /^Not done: /);
  const again = listOf(findingPage({}, r));
  assert.ok(again.includes('name="reason" value="no"') && !again.includes(`value="${two[0]}" checked`) && again.includes(`value="${two[1]}" checked`), 'the page keeps what was typed and marked');
  sent.length = 0;
  r = await reviewPost('list', form({ mark: 'REJECTED', reason: 'Synthetic' }), CID, { call });
  assert.deepEqual([r.text, sent.length], ['Mark at least one invoice.', 0]);
  // a mark or a question that the page does not have goes nowhere as it came
  next = { ok: true, decided: 1, accepted: 1, numbers: [], left: [] };
  await reviewPost('list', form({ mark: 'DELETE', finding: "x' OR 1" }, two[0]), CID, { call });
  assert.deepEqual(sent.pop()[1], { company_id: CID, mark: 'ACCEPTED', invoices: [both[0]] });
  const t = makeTranslator(ZH);
  for (const x of said) assert.ok(t(x), x);
  assert.deepEqual(more.flatMap((x) => untranslated(x)), []);
});

test('the address names the invoice, the one before and the filter, and nothing else', () => {
  assert.deepEqual(reviewQuery(new URL(`https://x/?id=${S1}&filter=question&view=ALL`)), { view: 'REVIEW', source_id: S1, filter: 'QUESTION' });
  assert.deepEqual(reviewQuery(new URL('https://x/?filter=clear')), { view: 'REVIEW', filter: 'CLEAR' });
  assert.deepEqual(reviewQuery(new URL('https://x/?filter=finding&code=NO_TERMS')), { view: 'REVIEW', filter: 'FINDING', finding: 'NO_TERMS' });
  assert.deepEqual(reviewQuery(new URL('https://x/?filter=finding&code=no%20terms%27')), { view: 'REVIEW', filter: 'FINDING' });
  assert.deepEqual(reviewQuery(new URL(`https://x/?after=${S2}&id=1%27`)), { view: 'REVIEW', after: S2 });
});

test('the list on the page Invoices shows the state and the number and leads to the review; it decides nothing', () => {
  const r = { ok: true, documents: [{ source_id: S1, side: 'EXPENSE', party: 'P', number: '7', total_minor: 11400, currency: 'USD', mark: 'WAITING', name: 'a.pdf' }, { source_id: S2, side: 'INCOME', party: 'Q', number: '1042', given: 'Tam-Y25-0001', total_minor: 1000, currency: 'CAD', mark: 'ACCEPTED', name: 'b.pdf', changed: {} }] };
  const t = marksHtml(r, { from: 0 }, CID, 'EXPENSE');
  assert.ok(t.includes(`/app/c/${CID}/review?id=${S1}`) && t.includes('Tam-Y25-0001') && t.includes('Waits for your review') && !t.includes('<form'));
  assert.ok(!marksHtml(r, { from: 0 }, CID, 'EXPENSE', true).includes('/review'));
  // an acceptance given before the review was introduced says where it came from, in the list and on the invoice
  for (const [from, text] of [['MARK', 'Accepted before the review was introduced'], ['INBOX', 'Accepted in the Inbox before the review was introduced'], ['YEAR', 'Accepted with the closing of the fiscal year, before the review was introduced']]) {
    const list = marksHtml({ ...r, documents: [{ ...r.documents[1], given: undefined, carried: from }] }, { from: 0 }, CID, 'INCOME');
    const { body } = reviewHtml(answer(invoice({ state: 'ACCEPTED', reviews: [], carried: { from, by: 'Synthetic CPA', at: '2025-12-01T10:00:00Z' } })), 't', CID, {}, Y);
    assert.ok(list.includes(text) && body.includes(`<span>${text}</span>: <span translate="no">Synthetic CPA</span>`), from);
    assert.deepEqual(untranslated(list), []);
  }
  assert.deepEqual(untranslated(t), []);
});

test('every label, refusal and page of the review has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(reviewLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-INVOICE-CHECK', field: 'mark' }, { code: 'E-INVOICE-REASON', field: 'reason' }, { code: 'E-FIELD-RULE', field: 'supplier_gst_hst_number' }, { code: 'E-CURRENCY', field: 'currency' }, { code: 'E-YEAR-LOCKED' }]) {
    const zh = t(`Not done: ${decideRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{4}/.test(zh), `${decideRefusal(r)} -> ${zh}`);
  }
  const pages = [invoice(), invoice({ side: 'INCOME', kind: 'INVOICE' }), invoice({ state: 'ACCEPTED', locked: true }), invoice({ state: 'REJECTED', note: 'x', reviews: [] }), null].flatMap((d) => [{}, { filter: 'QUESTION' }].map((q) => reviewHtml(answer(d), 't', CID, q, Y, { refusal: { code: 'E-NUMBER-TAKEN' } }).body));
  assert.deepEqual([...new Set(pages.flatMap(untranslated))], []);
});

// Step 5 (limit 39 of step 4): a document that was entered before as a cost of the home or a vehicle
test('the invoice shows what it takes over from the cost entered before, and what no person has reviewed', () => {
  const item = { use: 'INTERNET', party: 'Synthetic <i>Net</i>', total: 11300, share: '27.5', payer: 'OWNER' };
  const at = (state, over = {}) => reviewHtml(answer(invoice({ entered_cost: { state, items: [item] }, ...over })), 't', CID, {}, Y).body;
  const kept = at('ACCEPTED'), open = at('ENTERED');
  assert.ok(kept.includes('With your acceptance the invoice takes over its kind, the part of the company and who paid.') && kept.includes('27.5 %') && kept.includes('113.00 CAD') && kept.includes('the owner'));
  assert.ok(!kept.includes('<i>Net</i>') && kept.includes('Synthetic &lt;i&gt;Net&lt;/i&gt;'));
  assert.ok(open.includes('No person has reviewed this cost, so the invoice takes nothing over from it.') && open.includes('class="notice warn"'));
  assert.ok(!at('ACCEPTED', { state: 'ACCEPTED' }).includes('This document was entered as a cost.'), 'after the acceptance the invoice counts');
  assert.deepEqual([kept, open].flatMap(untranslated), []);
});

// Step 5, finding F2 of its review: the AI takes the document for a private one, and the page chose "private" for a cost that a person had reviewed
test('the mark "private" of the AI chooses nothing against a reviewed cost', () => {
  const at = (cost) => formOf(reviewHtml(answer(invoice({ entered_cost: cost })), 't', CID, {}, Y).body, 0);
  const kept = at({ state: 'ACCEPTED', share: '27.5', items: [] });
  assert.match(kept, /<option value="COMPANY" selected>/);
  assert.ok(!/<option value="PERSONAL" selected>/.test(kept) && kept.includes('It may be a private cost.') && kept.includes('stays, unless you choose otherwise.'), 'the person sees what the AI thinks');
  assert.deepEqual(untranslated(kept), []);
  for (const cost of [undefined, { state: 'ENTERED', share: '27.5', items: [] }, { state: 'ACCEPTED', share: '0', items: [] }]) {
    const f = at(cost);
    assert.match(f, /<option value="PERSONAL" selected>/);
    assert.ok(!f.includes('It may be a private cost.'));
  }
});

test('a press that is refused for the entered cost names it beside its reason', () => {
  const page = (code) => reviewHtml(answer(invoice({ findings: [] })), 't', CID, {}, Y, { typed: new URLSearchParams({}), refusal: { code: 'E-INVOICE-REASON', field: 'reason', items: [{ code }] } }).body;
  for (const [code, text] of [['COST_ENTERED', 'It was entered as a cost that no person has reviewed'], ['COST_DIFFERS', 'It was entered as a cost with another amount, another part of the company or two payers'], ['COST_AS_INCOME', 'It was entered as a cost and would now count as income']]) {
    const body = page(code);
    assert.ok(body.includes(text) && formOf(body, 0).includes('name="reason"'), code);
    assert.deepEqual(untranslated(body), []);
  }
});
