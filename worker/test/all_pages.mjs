// Every page of the program for the full pass (criteria 5.37, 5.38 and 22.14): those of step 7 and, block by block, all others. standard_run.mjs opens them in a real browser;
// tests/test_standard.py compares what they offer with the list of the standard; fields.test.mjs sends each of their forms. Synthetic values only.
import { inboxPage, kindFilesHtml, processedPage } from '../src/files_view.js';
import { formState } from '../src/form_state.js';
import { CID } from './trade_world.mjs';
import * as files from './files_world.mjs';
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
  'files of one kind': () => kindFilesHtml(files.statusAnswer(), files.listAnswer(files.FILES.slice(0, 6)), 'c', CID, { back: 'invoices', title: 'New invoices in the Inbox', says: 'Accept each invoice, or ask for a correction.', none: 'No new invoice.', done: true, keep: { side: 'EXPENSE' }, years: files.YEARS }),
  'processed files': processed(), 'processed one folder': processed({ to_copy: 0, to_rename: 0, share: { state: 'SHARED' } }, { folder: '2026/24-Invoice-Expense' }, { y: Y, all: false }), 'processed nothing': processed({ files: [], made: [], to_copy: 0, to_rename: 0, share: null }),
};
// one group is one call of standard_run.mjs, so that no call takes too long
export const GROUPS = { step7: STEP7, files: FILES };
export const PAGES = Object.assign({}, ...Object.values(GROUPS));
