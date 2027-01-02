// Step 4 of the next version: the changes of the Inbox (files_view.js; TFAI-NVR-002, R-057, R-059 to R-063, R-066, R-067). What the page
// shows and what its forms send; the rules have their tests in tests/test_inbox_change.py. Synthetic data only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { backView, inboxPage, inboxPost } from '../src/files_view.js';
import { untranslated } from './chinese.mjs';

const CID = '11111111-1111-4111-8111-111111111111';
const FINDINGS = [{ code: 'DUPLICATE', name: 'Old <i>bill</i>.pdf', kind: 'BANKING', folder: '2025/21-Banking', at: '2026-01-02T10:00:00Z' }, { code: 'YEAR', proposed: 2024 }, { code: 'KIND', proposed: 'BANKING' }, { code: 'COMPANY' }, { code: 'LEGIBLE' }];
const file = (over = {}) => ({ file_id: 'synthfile00001', revision: 'r1', name: 'Bill.pdf', folder: '2025/24-Invoice-Expense', year: 2025, kind: 'INVOICE_EXPENSE', state: 'WAITING', ...over });
const list = (files, over = {}) => ({ ok: true, files, total: files.length, counts: { WAITING: files.filter((f) => f.state === 'WAITING').length, ACCEPTED: 0, REJECTED: 0, CORRECTION: 0, REMOVED: files.filter((f) => f.state === 'REMOVED').length, TO_COPY: 0 }, years: [2025], folders: [], ...over });
const STATUS = { ok: true, binding: { state: 'BOUND' }, requests: [], folders: [] };
const show = (files, opts = {}, over = {}) => inboxPage(STATUS, list(files, over), 't', CID, {}, { years: [{ year: 2025, filed: false }], ...opts }).body;
const F = (o) => new URLSearchParams({ csrf: 't', company_id: CID, file_id: 'synthfile00001', revision: 'r1', ...o });
async function press(action, fields, answers = {}) {
  const sent = [];
  const r = await inboxPost(action, F(fields), CID, { call: async (tool, p) => { sent.push([tool, p]); return answers[tool] ?? { ok: true }; } });
  return { r, sent };
}

test('what speaks against a new file stands beside it, with the earlier file by its name', () => {
  const t = show([file({ findings: FINDINGS })]);
  assert.ok(t.includes('Old &lt;i&gt;bill&lt;/i&gt;.pdf') && !t.includes('<i>bill</i>'));
  assert.equal((t.match(/<ul class="findings">[^]*?<\/ul>/)[0].match(/<li>/g) ?? []).length, 5);
  assert.deepEqual(untranslated(t), []);
});

test('year and kind can be changed, a file taken out and taken back; a closed year and a client offer none of it', () => {
  const t = show([file()]);
  assert.match(t, /action="\/app\/inbox\/change"/);
  assert.ok(t.includes('name="to_year"') && t.includes('name="to_kind"') && t.includes('value="TAKE_OUT"') && !t.includes('value="TAKE_BACK"'));
  const out = show([file({ state: 'REMOVED', reason: 'Not of <b>ours</b>' })]);
  assert.ok(out.includes('value="TAKE_BACK"') && !out.includes('value="TAKE_OUT"') && out.includes('Not of &lt;b&gt;ours&lt;/b&gt;'));
  assert.ok(!show([file({ locked: true })]).includes('/app/inbox/change'));
  const done = show([file({ state: 'ACCEPTED', processed: true })]);
  assert.ok(done.includes('name="reason_code"') && done.includes('<input type="text" name="reason"'));
  // the file changed after it was read: its earlier state counts, so the database asks for the reason as well
  assert.ok(show([file({ changed: true, processed_before: true })]).includes('<option value="OTHER">') && !show([file()]).includes('<option value="OTHER">'));
});

test('one kind is processed as a whole, with exactly the files that were shown', async () => {
  const files = [file(), file({ file_id: 'synthfile00002' }), file({ file_id: 'synthfile00003', kind: 'BANKING', folder: '2025/21-Banking' })];
  const t = show(files);
  assert.match(t, /action="\/app\/inbox\/process">[^]*?name="kind" value="INVOICE_EXPENSE"[^]*?name="seen" value="synthfile00001 r1,synthfile00002 r1"/);
  const { r, sent } = await press('process', { kind: 'INVOICE_EXPENSE', seen: 'synthfile00001 r1,synthfile00002 r1' }, { inbox_decide: { ok: true, files: 1, waiting: [{ file_id: 'synthfile00002', name: 'Second.pdf', findings: [{ code: 'LEGIBLE' }] }] } });
  assert.deepEqual(sent, [['inbox_decide', { company_id: CID, decision: 'ACCEPT', all: true, kind: 'INVOICE_EXPENSE', files: [{ file_id: 'synthfile00001', revision: 'r1' }, { file_id: 'synthfile00002', revision: 'r1' }] }], ['intake_request', { company_id: CID, entry: 'PROCESS_INBOX' }]]);
  assert.ok(r.ok && r.text === '1 file is accepted and being processed.' && r.more.includes('Second.pdf') && r.more.includes('class="findings"'));
  const none = await press('process', { kind: 'INVOICE_EXPENSE', seen: 'synthfile00001 r1' }, { inbox_decide: { ok: true, files: 0, waiting: [] } });
  assert.equal(none.sent.length, 1, 'nothing was accepted: the agent is not called');
  assert.equal((await press('process', { kind: 'constructor', seen: '' })).r, null);
  // a press for many takes only the files that stand on the page, and the page says how many others wait
  const many = show(Array.from({ length: 405 }, (_, i) => file({ file_id: `synthfile${String(i).padStart(5, '0')}`, name: `Bill ${i}.pdf` })));
  for (const [, seen] of many.matchAll(/name="seen" value="([^"]*)"/g)) assert.equal(seen.split(',').length, 400);
  assert.ok(many.includes('5 more files wait that are not shown here.'));
  assert.match((await press('decide', { decision: 'ACCEPT', all: 'true', seen: '', q_year: '2025', q_state: 'WAITING' }, { inbox_decide: { ok: false, code: 'E-NOT-FOUND', field: 'files' } })).r.text, /decided already/);
  assert.equal(backView(F({ q_year: '2025', q_folder: '2025/21-Banking', q_state: 'WAITING' }), 'inbox'), '?folder=2025%2F21-Banking&state=WAITING', 'the switch at the top keeps the year');
});

test('a change sends what the person chose and says what followed', async () => {
  const { r, sent } = await press('change', { action: 'CHANGE', to_year: '2024', to_kind: 'BANKING', reason: 'Wrong folder' }, { inbox_change: { ok: true, action: 'CHANGE', numbers: ['T-Y25-0001'], out_of_date: 2 } });
  assert.deepEqual(sent, [['inbox_change', { company_id: CID, file_id: 'synthfile00001', revision: 'r1', action: 'CHANGE', year: 2024, kind: 'BANKING', reason: 'Wrong folder' }]]);
  assert.ok(r.ok && r.more.includes('T-Y25-0001') && r.more.includes('2 reports of the year are out of date'));
  assert.deepEqual((await press('change', { action: 'TAKE_OUT', to_year: '2024', to_kind: 'BANKING' }, { inbox_change: { ok: true, action: 'TAKE_OUT' } })).sent[0][1], { company_id: CID, file_id: 'synthfile00001', revision: 'r1', action: 'TAKE_OUT' });
  const no = await press('change', { action: 'CHANGE', to_kind: 'constructor' }, { inbox_change: { ok: false, code: 'E-INPUT-MISSING', field: 'kind' } });
  assert.ok(!no.r.ok && !('kind' in no.sent[0][1]) && no.r.text.startsWith('Not done: '));
});

test('a change that moves the figures of a reviewed year shows the lines first and is sent again only with the confirmation', async () => {
  const items = [{ form: 'T2', line: '700', label: 'Tax', year: 2025, stated: 100000, calculated: 90000, difference: -10000 }];
  const { r } = await press('change', { action: 'TAKE_OUT', reason: 'Double' }, { inbox_change: { ok: false, code: 'E-FIGURES-CHANGE', field: 'confirm', items } });
  assert.ok(!r.ok && r.more.includes('700') && /1,?000\.00/.test(r.more) && /900\.00/.test(r.more));
  const again = Object.fromEntries([...r.more.matchAll(/<input type="hidden" name="([^"]+)" value="([^"]*)"/g)].map((m) => [m[1], m[2]]));
  assert.deepEqual([again.action, again.reason, again.confirm], ['TAKE_OUT', 'Double', 'yes']);
  const { sent } = await press('change', again, { inbox_change: { ok: true, action: 'TAKE_OUT' } });
  assert.equal(sent[0][1].confirm, true);
  assert.equal(untranslated(r.more).length, 0);
});
