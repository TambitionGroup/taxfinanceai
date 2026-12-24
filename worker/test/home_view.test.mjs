// UL-031, OD-082: the Home page of one company (worker/src/home_view.js) from the tools' answers. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { companyHtml, figuresHtml, nextSteps, yearHtml } from '../src/home_view.js';
import { confirmRecordHtml } from '../src/review_view.js';

const YEAR = { start: '2025-06-10', end: '2026-05-31', status: 'FINALIZED', rows: [{ name: 'Chequing <A>', months: [
  { month: '2025-06', state: 'RECEIVED' }, { month: '2025-07', state: 'MISSING' }, { month: '2026-05', state: 'NOT_DUE' }] }] };
const D = { st: { ok: true, accepted: { version_no: 2, unresolved: [], content: {} } }, intake: { ok: true, binding: {} },
  n: { confirm: 1, exceptions: 0, decisions: 0 }, docs: { received: 3, unread: 2, latest: [{ name: '<i>x</i>.pdf', kind: 'BANK_STATEMENT',
    state: 'NOT_READ', received_at: '2026-12-23T03:00:00Z' }] }, years: [YEAR],
  accounts: [{ name: 'Chequing', currency: 'CAD', last_statement: '2025-06-30', closing_minor: 123456 }] };

test('the year has one column for each month and one mark for each document', () => {
  const html = yearHtml(YEAR);
  assert.equal((html.match(/<th class="m">/g) ?? []).length, 12);
  assert.ok(html.includes('title="2025-07 missing"') && html.includes('title="2026-05 not due yet"'));
  assert.ok(html.includes('1 of 3') && html.includes('Chequing &lt;A&gt;') && !html.includes('<A>'));
});

test('the next steps are in the order of the work and lead to their pages', () => {
  const html = nextSteps('/app/c/x', D);
  const at = ['read 2 documents', 'Confirm the values of 1 reading', 'Put 1 missing document'].map((t) => html.indexOf(t));
  assert.ok(at[0] > 0 && at[0] < at[1] && at[1] < at[2], html);
  assert.ok(html.includes('href="/app/c/x/confirm"'));
  assert.match(nextSteps('/a', { ...D, n: {}, docs: { unread: 0 }, years: [] }), /Nothing waits for you/);
});

test('figures and tables show names, amounts and local days, escaped', () => {
  assert.match(figuresHtml('/a', D), /3<\/b>documents, 2 not read/);
  const html = companyHtml('/a', D);
  assert.ok(html.includes('1,234.56 CAD') && html.includes('2026-12-22') && html.includes('&lt;i&gt;x&lt;/i&gt;.pdf'), html);
});

test('a value with a long number says why it differs from the document (UL-046)', () => {
  const v = (key, value) => ({ value_id: key, key, value, present: true, state: 'PROPOSED', locator: {} });
  const { body } = confirmRecordHtml({ ok: true, records: [{ record_id: 'r', values: [v('line.1.description', 'TELCO ****6789'), v('line.2.description', 'RENT')] }] }, 'c', 'i');
  assert.equal(body.match(/stands for the digits before the last four/g).length, 1);
});
