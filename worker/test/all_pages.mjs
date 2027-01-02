// Every page of the program for the full pass (criteria 5.37, 5.38 and 22.14): those of step 7 and, block by block, all others. standard_run.mjs opens them in a real browser;
// tests/test_standard.py compares what they offer with the list of the standard; fields.test.mjs sends each of their forms. Synthetic values only.
import { bankingHtml } from '../src/area_view.js';
import { bookkeepingHtml } from '../src/bookkeeping_view.js';
import { inboxPage, kindFilesHtml, processedPage } from '../src/files_view.js';
import { formState } from '../src/form_state.js';
import { importHtml } from '../src/import_view.js';
import { ledgerHtml } from '../src/ledger_view.js';
import { confirmListHtml, confirmRecordHtml, exceptionsHtml } from '../src/review_view.js';
import { todosHtml } from '../src/todo_view.js';
import * as bank from './bank_world.mjs';
import { CID } from './trade_world.mjs';
import * as files from './files_world.mjs';
import * as looked from './review_world.mjs';
import { PAGES as STEP7 } from './step7_all.mjs';

const inbox = (status, list, q = {}, more = {}) => () => inboxPage(status, list, 'c', CID, q, { years: files.YEARS, ...more }).body;
const processed = (over, q = {}, more = {}) => () => processedPage(files.processedAnswer(over), 'c', CID, q, more).body;
const Y = { year: 2026, name: '2026', start: '2026-01-01', end: '2026-12-31' };
// the Inbox: every state of a file, one folder and one state of it, a run that goes on, the set-up in its four states, the files of a user in the storage of the platform, and what the page says after a step
const FILES = {
  'inbox with every state': inbox(files.statusAnswer(), files.listAnswer(files.FILES, { mail: files.MAIL, system: files.SYSTEM })),
  'inbox one folder': inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(0, 3), { counts: { WAITING: 5, ACCEPTED: 0, REJECTED: 0, CORRECTION: 0, REMOVED: 0, TO_COPY: 0 }, total: 420 }), { folder: '2026/24-Invoice-Expense', state: 'WAITING' }, { y: Y, all: false }),
  'inbox being read': inbox(files.statusAnswer(files.RUNNING), files.listAnswer(files.FILES.slice(4, 6), { mail: { label: 'Synthetic label', looked_at: null, saved: 0, code: 'E-MAIL-LABEL', open: [] } })),
  'inbox not set up': inbox(files.setUp(), files.listAnswer([], { folders: [], folder_id: null })),
  'inbox set-up asks': inbox(files.setUp(files.CHOICES), files.listAnswer([], { folders: [], folder_id: null })),
  'inbox set-up stopped': inbox(files.setUp({ state: 'NO_TOP_FOLDER' }), files.listAnswer([], { folders: [], folder_id: null })),
  'inbox being set up': inbox(files.setUp(null, { setup: { state: 'RUNNING' } }), files.listAnswer([], { folders: [], folder_id: null })),
  'inbox of the platform': inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(0, 3).map((f) => ({ ...f, file_id: `pf_${f.file_id}` })), { uploads: files.UPLOADS, folder_id: 'pi_1' }), {}, { store: 'READY', y: Y, all: false }),
  'inbox of a new user': inbox(files.statusAnswer({ request: null, reports: [] }), files.listAnswer([], { folders: [], folder_id: 'pi_1' }), {}, { store: 'READY', years: [], client: true }),
  'inbox without storage': inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(4, 6)), {}, { store: 'ENDED' }),
  'inbox after a batch': (lang) => files.LEFT + inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(1, 2)))(lang),
  'inbox figures change': (lang) => files.MOVED + inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(5, 6)))(lang),
  'inbox refused': (lang) => formState(inbox(files.statusAnswer(), files.listAnswer(files.FILES.slice(11, 13)))(lang), files.REFUSED),
  'files of one kind': () => kindFilesHtml(files.statusAnswer(), files.listAnswer(files.FILES.slice(0, 6)), 'c', CID, { back: 'invoices', title: 'New invoices in the Inbox', says: 'Only an accepted invoice is copied to the folder Processed under its standard name and counts in the reports.', none: 'No new invoice.', done: true, keep: { side: 'EXPENSE' }, years: files.YEARS }),
  'processed files': processed(), 'processed one folder': processed({ to_copy: 0, to_rename: 0, share: { state: 'SHARED' } }, { folder: '2026/24-Invoice-Expense' }, { y: Y, all: false }), 'processed nothing': processed({ files: [], made: [], to_copy: 0, to_rename: 0, share: null }),
};
// Banking, the lines of the statements, Import the year, Ledger and comparison with the reconciliation, Confirmation with the to-dos and the exceptions, and one reading beside its document
const area = (over = {}) => ({ csrf: 'c', cid: CID, client: false, store: '', own: true, inbox: 'Synthetic-Folder-1', years: files.YEARS, y: bank.Y, all: false, ...over });
const banking = (r, over) => () => bankingHtml(r, area(over)).body;
const stated = (r, more = {}) => (lang) => bookkeepingHtml(r, 'c', CID, { ...looked.NOTHING }, { y: bank.Y, years: [{ ...bank.Y, filed: false }], docs: looked.PAPERS, lang, ...more }).body;
const wave = (r, years = []) => () => importHtml(r, 'c', CID, { y: bank.Y, years }).body;
const ledger = (r, rec, more = {}) => () => ledgerHtml(r, rec, 'c', CID, { y: bank.Y, ...more }).body;
const asks = ({ list = bank.LIST, todos = bank.TODOS, open = bank.PROBLEMS, known = bank.KNOWN, work = bank.WORK, n = { confirm: 2, decisions: 1 }, cpa = true }) => () => confirmListHtml(list, CID).body + todosHtml(todos, 'c', CID, cpa) + exceptionsHtml(open, known, n, work, CID, cpa).body;
const reading = (r) => () => confirmRecordHtml(r, 'c', CID).body;
const BANK = {
  'banking': banking(bank.bankingAnswer()), 'banking nothing': banking(bank.bankingAnswer({ accounts: [], files: [] })), 'banking of the platform': banking(bank.bankingAnswer(), { store: 'READY', own: false, client: true }),
  'statements nothing to confirm': stated(looked.EMPTY), 'statement that somebody else corrected': (lang) => bookkeepingHtml(looked.BESIDE, 'c', CID, { ...looked.NOTHING, statement: looked.STATEMENT }, { y: bank.Y, years: [], lang, typed: { was: { 1: 0, 2: 0 }, own: [1] } }).body, 'import the year': wave(bank.importAnswer()), 'import a filed year': wave(bank.importAnswer({ reports: [], not_known: [], early_open: null, reading: { files: 0 } }), bank.FILED), 'import nothing': wave(bank.importAnswer({ files: [], reports: [], not_known: [], early: [], early_open: null, locked: true, reading: { files: 1 } })),
  'import a report read by AI': wave(bank.READING), 'import the first lines of a report': wave(bank.READING_FIRST), 'import a stopped report': wave(bank.TRIAL), 'import a report of cells': wave(bank.CELLS),
  'ledger and comparison': ledger(bank.PAPERS, bank.ranAnswer()), 'ledger before the reconciliation': ledger(bank.PAPERS, bank.recAnswer(bank.WAITS)), 'ledger interim view': ledger(bank.PAPERS, bank.recAnswer(bank.INTERIM), { asked: { interim: true } }), 'ledger not reconciled': ledger({ ok: true, reports: [], not_imported: [] }, bank.recAnswer()),
  'ledger earlier report': ledger(bank.PAPERS, bank.ranAnswer(bank.EARLIER), { asked: { run_id: bank.EARLIER.run.run_id, group: 'DIFFERS' } }), 'ledger of a client': ledger(bank.PAPERS, { ok: true, held: true }, { client: true }), 'ledger one report': ledger(bank.PAPER), 'ledger one day': ledger(bank.DAY),
  'confirmation': asks({}), 'confirmation nothing': asks({ list: { ok: true, records: [] }, todos: bank.NO_TODO, open: bank.NONE, known: bank.NONE, work: {}, n: {} }), 'confirmation of a client': asks({ cpa: false }),
  'reading to confirm': reading(bank.RECORD), 'reading accepted': reading(bank.ACCEPTED), 'reading to choose': reading(bank.CHOOSE), 'reading replaced': reading(bank.REPLACED),
};
// one group is one call of standard_run.mjs, so that no call takes too long
export const GROUPS = { step7: STEP7, files: FILES, bank: BANK };
export const PAGES = Object.assign({}, ...Object.values(GROUPS));
