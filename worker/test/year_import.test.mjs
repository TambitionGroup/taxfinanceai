// Step 4 of the next version: the page Import the year (import_view.js; TFAI-NVR-002, R-069 to R-072, R-075, R-169, R-170). What the
// page shows and what its forms send; the reader, the checks and the import have their tests in tests/test_year_import.py.
// Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { importHtml, importLabels, importPost, importQuery, importRefusal } from '../src/import_view.js';
import { makeTranslator } from '../src/lang.js';
import { ZH } from '../src/zh.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111', W1 = '22222222-2222-4222-8222-222222222222', L1 = '33333333-3333-4333-8333-333333333333', SHA = 'a'.repeat(64);
const Y = { name: '2025', year: 2025, start: '2025-06-10', end: '2026-05-31' };
const PASS = [1, 2, 3, 4, 5].map((no) => ({ no, result: 'PASS' }));
const report = (over = {}) => ({ report_id: W1, name: 'synthetic <b>ledger</b>.pdf', copy_file_id: 'Synthetic-Copy-1', medium: 'PDF', kind: 'GL_DETAIL', title: 'Account Transactions', company: 'Synthetic Company Inc.', from: '2025-06-10', to: '2026-05-31', basis: 'ACCRUAL', currency: 'CAD', state: 'USED',
  rows: 1304, pages: 85, content_sha256: SHA, ledger_report_id: L1, read_at: '2026-12-27T01:00:00Z', checks: PASS, second: { state: 'NONE' }, ...over });
const FAIL = [{ no: 1, result: 'FAIL', found: [{ rule: 'COMPANY', found: 'Other Synthetic Inc.' }, { rule: 'PERIOD', from: '2024-01-01', to: '2024-12-31' }] }, { no: 2, result: 'FAIL', found: [{ rule: 'PAGE_ROWS', page: 3, expected: 16, found: 15 }] },
  { no: 3, result: 'FAIL', found: [{ rule: 'BALANCE', page: 4, account: 'Office', row: 12, expected: 12345, found: 12354 }] }, { no: 4, result: 'FAIL', found: [{ rule: 'DAY', day: '2025-07-01', expected: 100, found: 200 }] }, { no: 5, result: 'NONE' }, { no: 0, result: 'FAIL', found: [{ rule: 'E-YEAR-LOCKED' }] }];
const answer = (over = {}) => ({ ok: true, fiscal_year: 2025, period_end: '2026-05-31', locked: false, files: [
  { kind: 'BANKING', found: 3, processed: 1, waiting: 1, refused: 1, names: [{ name: 'a.pdf', state: 'WAITING' }, { name: 'b.pdf', state: 'REFUSED', reason: 'Synthetic reason' }, { name: 'c.pdf', state: 'PROCESSED' }] },
  { kind: 'OTHER', found: 1, processed: 0, waiting: 1, refused: 0, names: [{ name: 'd.pdf', state: 'WAITING' }] }],
reports: [report()], not_known: [], early: [], reading: { files: 0, since: null }, ...over });
const show = (over) => importHtml(answer(over), 't', CID, { y: Y }).body;

test('the four numbers of every kind add up and every file is named', () => {
  const t = show();
  assert.match(t, /<th>All papers<\/th><th class="num">4<\/th><th class="num">1<\/th><th class="num">2<\/th><th class="num">1<\/th>/);
  for (const n of ['a.pdf', 'b.pdf', 'c.pdf', 'd.pdf', 'Synthetic reason']) assert.ok(t.includes(n), n);
  assert.match(t, /<form method="post" action="\/app\/import\/start">[^]*?name="fiscal_year" value="2025"/);
  assert.ok(!show({ locked: true }).includes('/app/import/start') && show({ locked: true }).includes('The fiscal year is closed.'));
});

test('a report without a second one says so, one that agrees does not; no figure of it waits for a confirmation', () => {
  assert.ok(show().includes('Checked without a second report') && !show().includes('/app/import/confirm') && !show().includes('<b>ledger</b>'));
  const t = show({ reports: [report({ second: { state: 'SAME', day: '2026-05-31', accounts: [], absent: [{ account: 'Old', trial: 100 }] } })] });
  assert.ok(!t.includes('Checked without a second report') && t.includes('The balances agree with the trial balance of 2026-05-31.') && t.includes('Accounts that stand only in the trial balance (1)'));
});

test('a stopped report names page, account and row, the company and the day', () => {
  const t = show({ reports: [report({ state: 'STOPPED', ledger_report_id: undefined, second: undefined, checks: FAIL })] }).replace(/<[^>]*>/g, '');
  for (const x of ['The report is of another company: Other Synthetic Inc.', 'Not every row of this page was read: Page 3 Expected 16, found 15', 'Page 4, Account Office, Row 12 Expected 123.45, found 123.54', 'Debits and credits of this day differ: 2025-07-01', 'the fiscal year is closed', 'Not imported']) assert.ok(t.includes(x), x);
});

test('a reading of the AI is marked, stands beside its original, and is confirmed once with the content that was shown', async () => {
  const w = report({ medium: 'AI', state: 'WAITING', ledger_report_id: undefined, second: undefined });
  const r = importHtml({ ok: true, report: w, accounts: [{ key: 'Cash', name: 'Cash', open: 0, dr: 500, cr: 100, end: 400 }], lines: [{ n: 1, page: 1, date: '2025-07-01', account: 'Cash', text: 'Synthetic', dr: 500, cr: 0, bal: 500 }], next: 500 }, 't', CID, { y: Y });
  assert.ok(r.frame && r.body.includes('https://drive.google.com/file/d/Synthetic-Copy-1/preview') && r.body.includes('Read by AI') && r.body.includes('Accounts and their totals (1)'));
  assert.match(r.body, new RegExp(`action="/app/import/confirm">[^]*?name="report_id" value="${W1}"[^]*?name="content_sha256" value="${SHA}"`));
  assert.ok(r.body.includes(`?report=${W1}&amp;after=500`));
  const sent = [];
  let next = { ok: true, state: 'USED' };
  const call = async (tool, p) => { sent.push([tool, p]); return next; };
  const f = new URLSearchParams({ report_id: W1, content_sha256: SHA });
  assert.equal((await importPost('confirm', f, CID, { call })).ok, true);
  assert.deepEqual(sent.pop(), ['ledger_reading_confirm', { company_id: CID, report_id: W1, content_sha256: SHA }]);
  next = { ok: true, state: 'STOPPED' };
  assert.equal((await importPost('confirm', f, CID, { call })).ok, false);
  next = { ok: false, code: 'E-VALUE-CHANGED' };
  assert.equal((await importPost('confirm', f, CID, { call })).view, `?report=${W1}`);
  assert.equal((await importPost('confirm', new URLSearchParams({ report_id: 'x' }), CID, { call })).ok, false);
});

test('one press imports the year; rows before the first year get one of two answers', async () => {
  const sent = [];
  const call = async (tool, p) => { sent.push([tool, p]); return tool === 'year_import' ? { ok: true, files: 2, again: 1, solved: 1 } : { ok: true, rows: 2 }; };
  const r = await importPost('start', new URLSearchParams({ fiscal_year: '2025', period_end: '2026-05-31', reason_code: 'LATE_DOCUMENT' }), CID, { call });
  assert.deepEqual(sent.pop(), ['year_import', { company_id: CID, fiscal_year: 2025, period_end: '2026-05-31', reason_code: 'LATE_DOCUMENT' }]);
  assert.equal(r.text, '2 papers are accepted and are being processed. Reports checked again: 1, of these taken: 1.');
  const f = new URLSearchParams({ answer: 'OPENING' });
  f.append('row', 'k1'); f.append('row', 'k2');
  await importPost('early', f, CID, { call });
  assert.deepEqual(sent.pop(), ['early_row_answer', { company_id: CID, answer: 'OPENING', rows: ['k1', 'k2'] }]);
  await importPost('early', new URLSearchParams({ answer: 'YEAR', all: 'true' }), CID, { call });
  assert.deepEqual(sent.pop(), ['early_row_answer', { company_id: CID, answer: 'YEAR', all: true }]);
  assert.equal(await importPost('other', f, CID, { call }), null);
  const t = show({ early: [{ key: 'k1', day: '2025-06-01', account: 'Office', text: 'Synthetic', debit: 100, credit: 0 }, { key: 'k2', day: '2025-06-02', account: 'Cash', debit: 0, credit: 100, answer: 'YEAR' }] });
  assert.ok(t.includes('name="all" value="true" data-marks="row"'), 'the box for all rows ticks them');
  await importPost('early', new URLSearchParams({ answer: 'YEAR', all: 'true', reason_code: 'OTHER', reason: 'Paid by the owner' }), CID, { call });
  assert.deepEqual(sent.pop(), ['early_row_answer', { company_id: CID, answer: 'YEAR', all: true, reason_code: 'OTHER', reason: 'Paid by the owner' }]);
  const no = await importPost('early', new URLSearchParams({ answer: 'YEAR', all: 'true', reason_code: 'OTHER' }), CID, { call: async () => ({ ok: false, code: 'E-INPUT-TEXT', field: 'reason', min: 3 }) });
  assert.match(no.text, /^Not done: write the reason in your own words/);
  const filed = importHtml(answer({ early: [{ key: 'k1', day: '2025-06-01', account: 'Office', debit: 100, credit: 0 }] }), 't', CID, { y: Y, years: [{ ...Y, filed: true, closed: false }] }).body;
  assert.equal((filed.match(/name="reason_code"/g) ?? []).length, 2);
  assert.equal((filed.match(/<input type="text" name="reason"/g) ?? []).length, 2, 'own words can be typed wherever the list of reasons stands');
  assert.ok(t.includes('name="row" value="k1"') && t.includes('name="answer" value="YEAR"') && t.includes('name="answer" value="OPENING"') && t.includes('Answered rows (1)'));
});

test('rows before the first fiscal year are named on the page of every year, with the way to them', () => {
  const years = [{ ...Y, filed: false }];
  const one = importHtml(answer({ early_open: { rows: 1, fiscal_year: 2025, period_end: '2026-05-31' } }), 't', CID, { y: Y, years }).body;
  assert.ok(one.includes('1 row of the ledger is dated before the first fiscal year and waits for an answer.') && one.includes(`/app/c/${CID}/import?year=2025#early`));
  const many36 = importHtml(answer({ early_open: { rows: 36, fiscal_year: 2025, period_end: '2026-05-31' } }), 't', CID, { y: Y, years }).body;
  assert.ok(many36.includes('36 rows of the ledger are dated before the first fiscal year and wait for an answer.') && !show().includes('#early'));
  assert.deepEqual([...untranslated(one), ...untranslated(many36)], []);
});

test('the address names one report and a line, and nothing else', () => {
  assert.deepEqual(importQuery(new URL(`https://x/?report=${W1}&after=500&a=1`)), { report_id: W1, after_line: 500 });
  assert.deepEqual(importQuery(new URL('https://x/?report=1&after=500')), {});
});

const many = () => [answer(), answer({ files: [], reports: [], locked: true }), answer({ reading: { files: 1, since: '2026-12-27T01:00:00Z' } }), answer({ reading: { files: 3, since: null }, not_known: [{ name: 'x.csv', copy_file_id: 'Synthetic-2' }] }),
  answer({ reports: [report({ state: 'STOPPED', checks: FAIL, second: undefined }), report({ second: { state: 'DIFFERS', day: '2026-05-31', accounts: [{ account: 'Synthetic', ledger: 1, trial: 2 }] } }), report({ state: 'WAITING', medium: 'AI', second: undefined }), report({ medium: 'AI', state: 'WAITING', unread: true, checks: [] }), report({ state: 'SAME', second: undefined }),
    report({ kind: 'PROFIT_LOSS', state: 'KEPT', second: undefined, compare: { state: 'DIFFERS', accounts: [{ account: 'Synthetic', report: 1, ledger: 2 }] } }), report({ kind: 'BALANCE_SHEET', from: undefined, state: 'KEPT', second: undefined, compare: { state: 'SAME' } }), report({ kind: 'PROFIT_LOSS', state: 'KEPT', second: undefined, compare: { state: 'NO_PERIOD' } }),
    report({ left_out: { parts: [{ from: '2025-06-10', to: '2025-07-01', rows: 3 }] }, changes: { added: 1, missing: 0, changed: 1, rows: [{ what: 'ADDED', day: '2025-07-01', account: 'Synthetic', text: 'Synthetic', after: 5 }, { what: 'CHANGED', account: 'Synthetic', before: 1, after: 2 }] } }), report({ changes: { added: 0, missing: 0, changed: 0, rows: [] } })],
  early: [{ key: 'k1', day: '2025-06-01', account: 'Synthetic', text: 'Synthetic', debit: 100, credit: 0 }, { key: 'k2', day: '2025-06-02', account: 'Synthetic', debit: 0, credit: 100, answer: 'YEAR' }] }),
  ...['WAITING', 'STOPPED'].flatMap((state) => [{ ok: true, report: report({ medium: 'AI', state }), accounts: [{ key: 'Synthetic', open: 0, dr: 1, cr: 1, end: 0 }], lines: [{ n: 1 }], next: 500 }, { ok: true, report: report({ kind: 'TRIAL_BALANCE', state }), accounts: [], lines: [{ account: '1', name: 'Synthetic', dr: 1, cr: 0 }] }, { ok: true, report: report({ kind: 'CASH_FLOW', state }), accounts: [], lines: [{ cells: ['Synthetic', '1.00'] }] }])];

test('every label, refusal and page of the import has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(importLabels().filter((x) => t(x) === null), []);
  const said = [...['E-VALUE-CHANGED', 'E-CONFIRM-PERSON', 'E-REASON-MISSING', 'E-YEAR-LOCKED', 'E-NOT-FOUND', 'E-INBOX-CHANGED'].map((code) => `Not done: ${importRefusal({ code })}.`), 'The report is confirmed, and its figures are used.', 'The report was confirmed, but a check stopped its import.', '1 row is answered.', '2 rows are answered.',
    '1 paper is accepted and is being processed.', '2 papers are accepted and are being processed.', 'No new paper waits in the Inbox.', '2 papers are accepted and are being processed. Reports checked again: 1, of these taken: 1.'];
  for (const x of said) assert.ok(t(x) && !/[a-z]{4}/.test(t(x)), `${x} -> ${t(x)}`);
  assert.deepEqual([...new Set(many().flatMap((r) => untranslated(importHtml(r, 't', CID, { y: Y, years: [{ ...Y, filed: true, closed: false }] }).body)))], []);
});
