// Invented answers of the database for the pages Inbox and Processed (full pass; criteria 5.37, 5.38 and 22.14): every state of a file, of a run, of the set-up and of the
// storage that the pages can show. The field names are those of the SQL functions (tfai_inbox_list, tfai_intake_status, tfai_processed_list). Synthetic values only.
import { CID, id } from './trade_world.mjs';
import { inboxPost } from '../src/files_view.js';

export const LONG = 'Synthetic Company With A Very Long Name That Goes On For Quite A While Incorporated';
export const YEARS = [{ year: 2026, name: '2026', filed: false, locked: false }, { year: 2025, name: '2025', filed: true, locked: false }, { year: 2024, name: '2024', filed: true, locked: true }];
const AT = '2026-12-18T15:00:00Z';
const fileId = (n) => `Synthetic-File-${n}`;
const KINDS = { '21-Banking': 'BANKING', '24-Invoice-Expense': 'INVOICE_EXPENSE', '23-Invoice-Income': 'INVOICE_INCOME', '25-Tax-Form': 'TAX_SLIP' };
export const fileOf = (n, over = {}) => {
  const folder = over.folder ?? '2026/24-Invoice-Expense';
  return { file_id: fileId(n), revision: `r${n}`, name: `synthetic paper ${n}.pdf`, folder, year: Number(folder.slice(0, 4)) || null, kind: KINDS[folder.slice(5)] ?? null, state: 'WAITING', ...over };
};
const FINDINGS = [{ code: 'DUPLICATE', name: 'synthetic paper 1.pdf', kind: 'BANKING', folder: '2026/21-Banking', at: AT }, { code: 'YEAR', proposed: 2025 }, { code: 'KIND', proposed: 'BANKING' }, { code: 'COMPANY', note: LONG }, { code: 'LEGIBLE' }];
export const FILES = [fileOf(1), fileOf(2, { name: `${LONG}.pdf`, findings: FINDINGS }), fileOf(3, { changed: true, by: LONG, sent_at: AT }), fileOf(4, { mail: { at: AT, sender: 'billing@synthetic.invalid' }, drive_folder: '2026/21-Banking' }),
  fileOf(5, { state: 'ACCEPTED' }), fileOf(6, { state: 'ACCEPTED', processed: true, copy_name: 'T-Y26-0006_$113.00.pdf' }), fileOf(7, { state: 'REJECTED', reason: 'Synthetic reason' }), fileOf(8, { state: 'CORRECTION', reason: 'Synthetic page 2 is missing', recheck_at: AT, recheck_note: 'Synthetic page added' }),
  fileOf(9, { state: 'REMOVED', reason: 'Recorded twice' }), fileOf(10, { state: 'REMOVED', processed: true, copy_name: 'T-Y26-0010_$56.50.pdf' }), fileOf(11, { away: true }), fileOf(12, { folder: '2025/21-Banking' }), fileOf(13, { folder: '2025/21-Banking', state: 'REJECTED' }),
  fileOf(14, { folder: '2024/21-Banking', state: 'ACCEPTED', processed: true, locked: true, copy_name: 'synthetic statement.pdf' }), fileOf(15, { folder: '', year: null, kind: null })];
const COUNT = (files) => Object.fromEntries(['WAITING', 'ACCEPTED', 'REJECTED', 'CORRECTION', 'REMOVED'].map((k) => [k, files.filter((f) => f.state === k).length]));
export const MAIL = { label: 'Synthetic label', looked_at: AT, saved: 12, code: 'E-MAIL-ACCESS', open: [{ sender: 'billing@synthetic.invalid', subject: LONG, received_at: AT, saved: 1, skipped: 2 }, { sender: 'shop@synthetic.invalid', subject: 'Synthetic bill', received_at: AT, asked: true }, { box: 'OUTLOOK', sender: 'post@synthetic.invalid', subject: 'Synthetic note', received_at: AT, begun: true }],
  outlook: { folder: 'Synthetic folder', connected: true, looked_at: AT, saved: 3 } };
export const SYSTEM = [{ file_id: fileId(31), name: 'synthetic pay slip.pdf', folder: '2026/35-Payroll' }, { file_id: fileId(32), name: 'synthetic timesheet.xlsx', folder: '2026/35-Payroll', replaced: true }, { file_id: fileId(33), name: 'synthetic pay slip 2.pdf', folder: '2026/35-Payroll', again: true }];
export const listAnswer = (files = FILES, over = {}) => ({ ok: true, files, total: files.length, counts: { ...COUNT(files), TO_COPY: files.filter((f) => f.state === 'ACCEPTED' && !f.processed).length }, years: [2026, 2025], folders: ['2026/21-Banking', '2026/24-Invoice-Expense', '2026/25-Tax-Form'], folder_id: 'Synthetic-Folder-1', ...over });
export const UPLOADS = [{ name: 'synthetic paper 41.pdf', year: 2026, kind: 'BANKING', at: AT, by: LONG }, { name: `${LONG}.pdf`, year: 2026, kind: 'OTHER', at: AT, by: null }];

const ROOTS = { INBOX: { folder_id: 'Synthetic-Folder-1', version: 1 }, PROCESSED: { folder_id: 'Synthetic-Folder-2', version: 1 } };
const ITEMS = [{ file_id: fileId(1), name: 'synthetic paper 1.pdf', folder: '2026/24-Invoice-Expense', step: 'REGISTERED', state: 'DONE', outcome: 'REGISTERED' }, { file_id: fileId(2), name: `${LONG}.pdf`, folder: '2026/24-Invoice-Expense', step: 'LISTED', state: 'FAILED', error_code: 'E-INTAKE-FOLDER-DEPTH' },
  { file_id: fileId(3), name: '35-Payroll', folder: '2026/35-Payroll', revision: 'folder', step: 'LISTED', state: 'FAILED', error_code: 'E-INTAKE-FOLDER-PAYROLL' }];
const RUN = { request_id: id(1), scope: 'INBOX', state: 'DONE', requested_at: AT, files_seen: 3, files_done: 2, files_failed: 1, items: ITEMS, folders: [{ folder: '2026/24-Invoice-Expense', year: 2026, kind: 'INVOICE_EXPENSE', files: 2, registered: 1, refused: 0, failed: 1 }, { folder: '2026/35-Payroll', year: 2026, kind: 'TIMESHEET_PAYROLL', files: 1, registered: 0, refused: 0, failed: 0, not_read: true }] };
export const statusAnswer = (over = {}) => ({ ok: true, binding: { agent_id: id(2), bound_at: AT, webapp_registered: true }, roots: ROOTS, root_requests: [], setup: { state: 'DONE', result: { state: 'READY', folders: [{ role: 'INBOX', path: 'TaxFinanceAI/Synthetic/10-Inbox', how: 'FOUND' }, { role: 'PROCESSED', path: 'TaxFinanceAI/Synthetic/20-Processed', how: 'CREATED' }] } },
  request: RUN, reports: [{ file_id: fileId(2), name: `${LONG}.pdf`, code: 'COPY_DUPLICATES', reported_at: AT }, { file_id: fileId(3), code: 'EXPORT_UNANCHORED', reported_at: AT }], ...over });
export const RUNNING = { request: { ...RUN, state: 'RUNNING', process_now: true }, root_requests: [{ role: 'INBOX', folder_id: 'Synthetic-Folder-9', state: 'PENDING' }] };
export const setUp = (result, over = {}) => statusAnswer({ binding: null, roots: {}, request: null, reports: [], setup: result === undefined ? null : { state: 'DONE', result }, ...over });
export const CHOICES = { state: 'CHOOSE', choices: [{ folder_id: 'Synthetic-Folder-3', name: LONG }, { folder_id: 'Synthetic-Folder-4', name: 'Synthetic Birch' }], folders: [{ role: 'INBOX', path: 'TaxFinanceAI/Synthetic/10-Inbox', how: 'SEVERAL' }] };

// the files of record
const copyOf = (n, over = {}) => ({ source_id: id(n + 20), copy_file_id: `Synthetic-Copy-${n}`, inbox_file_id: fileId(n), name: `T-Y26-000${n}_$113.00.pdf`, folder: '2026/24-Invoice-Expense', year: 2026, kind: 'INVOICE_EXPENSE', number: `T-Y26-000${n}`, state: 'VERIFIED', at: AT, accepted_at: AT, ...over });
export const processedAnswer = (over = {}) => ({ ok: true, files: [copyOf(1), copyOf(2, { name: `${LONG}.pdf`, number: null, note: 'Synthetic note', original_changed: true }), copyOf(3, { state: 'PENDING', folder: '2025/21-Banking', year: 2025, kind: 'BANKING', number: null })],
  made: [{ copy_file_id: 'Synthetic-Copy-9', name: 'Synthetic profit and loss v1.pdf', folder: '2026/50-Corp-Reports', year: 2026, at: AT }], to_copy: 2, to_rename: 4, folder_id: 'Synthetic-Folder-2', share: { state: 'ADDING', code: 'E-SHARE' }, ...over });

// what the steps answer: the files that wait after a batch, the lines that a change moves in a filed year, the filed year without recorded lines
const LINES = [{ form: 'T2', line: '700', label: 'Tax', year: 2025, stated: 100000, calculated: 90000, difference: -10000 }, { form: 'GIFI', line: '8810', label: 'Office', year: 2025, stated: 25000, calculated: 35000, difference: 10000 }];
const form = (o) => new URLSearchParams({ csrf: 'c', company_id: CID, file_id: fileId(6), revision: 'r6', ...o });
export const said = async (action, fields, answer) => (await inboxPost(action, form(fields), CID, { call: async () => answer })).more;
export const MOVED = await said('change', { action: 'CHANGE', to_year: '2025', to_kind: 'BANKING', reason_code: 'WRONG_DATE' }, { ok: false, code: 'E-FIGURES-CHANGE', field: 'confirm', items: LINES });
export const LEFT = await said('decide', { decision: 'ACCEPT', all: 'true', seen: `${fileId(2)} r2` }, { ok: true, files: 1, waiting: [{ file_id: fileId(2), name: `${LONG}.pdf`, findings: FINDINGS }], filed: [{ fiscal_year: 2025, year_name: '2025', lines_recorded: true, lines: LINES }, { fiscal_year: 2024, year_name: '2024', lines_recorded: false, lines: [] }] });
// a request for a correction without a note, as it was sent
export const REFUSED = { action: '/app/inbox/decide', form: form({ file_id: fileId(12), revision: 'r12', decision: 'CORRECT', reason_code: '', reason: '' }), refusal: { ok: false, code: 'E-INPUT-MISSING', field: 'reason' }, says: 'Write a note in a few words.' };
