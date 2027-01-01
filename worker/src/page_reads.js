// What each page asks the database, in one request (TFAI-NVR-002: R-030, moved to step 3). Every page names its reads here; K3 runs
// them one after another in one call (tfai_web_page), each with the checks of a single call, and answers the companies of the user,
// the fiscal years of the company with what waits in each, and the results. Pure functions; no company data is kept.
//   year: how a read takes the chosen fiscal year. FY: its number and last day; LIST: the same, but every year when "All" is chosen;
//   PAY: the same two under the names of the payroll; FOLDER: the year folder of the Inbox, every folder when "All" is chosen
//   ref: a parameter taken from an earlier answer; without that value the read is left out
import { invoiceQuery } from './invoice_view.js';
import { reviewQuery } from './invoice_review_view.js';
import { matchQuery } from './match_view.js';
import { importQuery } from './import_view.js';
import { bookkeepingRead } from './bookkeeping_view.js';
import { filesQuery, processedQuery } from './files_view.js';
import { ledgerQuery } from './ledger_view.js';
import { recQuery } from './rec_view.js';
import { registerQuery } from './register_view.js';
import { checkQuery } from './check_view.js';
import { tasksReads } from './task_view.js';
import { tradeReads } from './trade_view.js';
import { saleReads } from './sale_view.js';
import { settleReads } from './settle_view.js';
import { billReads } from './bill_view.js';
import { entryReads } from './entry_view.js';
import { accountsReads } from './accounts_view.js';
import { compareReads } from './compare_view.js';
import { changeReads } from './change_view.js';
import { reportReads } from './report_view.js';
import { dividendReads } from './dividend_view.js';

const R = (name, tool, input = {}, year = '', ref = null) => ({ name, tool, input, ...(year ? { year } : {}), ...(ref ? { ref } : {}) });
// what waits for the user in one company, for the menu of every page
const WAITING = [R('conf', 'extraction_get', { review: 'NEEDS_CONFIRMATION' }), R('exc', 'exception_list', { status: 'OPEN' }), R('dec', 'decision_list'), R('todo', 'todo_list')];
const INTAKE = R('intake', 'intake_status');
const exceptions = () => [R('disp', 'exception_list', { status: 'DISPOSITIONED' }), R('worklist', 'worklist')];
const cpa = (url) => [R('papers', 'workpaper_list'), R('tax', 'tax_worksheets', {}, 'FY'), R('outputs', 'output_list', {}, 'FY'), R('check', 'check_list', checkQuery('cra', url), 'FY'), R('lock', 'year_lock_list', {}, 'FY'),
  R('set', 'paper_list', {}, 'FY'), R('compare', 'tax_compare', {}, 'FY'), R('review', 'year_review', {}, 'FY'), R('letters', 'letter_list', {}, 'FY')];

const OF = {
  home: (url) => [R('settings', 'settings_get'), R('proposals', 'proposal_list', { status: 'PENDING_APPROVAL' }), INTAKE, R('worklist', 'worklist', {}, 'FY'), R('payroll', 'payroll_status', {}, 'PAY'),
    R('costs', 'cost_list', {}, 'FY'), R('tax', 'tax_worksheets', {}, 'FY'), R('outputs', 'output_list', {}, 'FY'), R('notices', 'cra_notice_list'),
    // the first reading and the first proposal, unless the user looks at another matter
    ...(['readings', null].includes(url.searchParams.get('on')) ? [R('record', 'extraction_get', {}, '', { record_id: ['conf', 'records', '0', 'record_id'] })] : []),
    ...(['proposals', null].includes(url.searchParams.get('on')) ? [R('proposal', 'proposal_get', {}, '', { proposal_id: ['proposals', 'proposals', '0', 'proposal_id'] })] : [])],
  status: () => [R('settings', 'settings_get'), R('log', 'log_list', { limit: 100 }), R('backups', 'backup_status')],
  clients: () => [R('clients', 'client_list'), R('offers', 'holder_offer_list')],
  overview: () => [R('overview', 'work_overview')],
  aiuse: () => [R('costs', 'ai_costs')],
  banking: () => [R('banking', 'area_banking', {}, 'LIST'), INTAKE],
  cra: () => [R('notices', 'cra_notice_list'), R('files', 'area_files', { area: 'CRA' }, 'LIST'), INTAKE],
  slips: () => [R('files', 'area_files', { area: 'SLIPS' }, 'LIST'), INTAKE],
  reports: (url) => reportReads(url).map((x) => R(...x)),
  dividends: (url) => dividendReads(url).map((x) => R(...x)),
  messages: () => [R('messages', 'message_list')],
  people: () => [R('people', 'person_list'), R('offers', 'holder_offer_list'), R('access', 'platform_access_list'), R('change', 'cpa_change_get')],
  leave: () => [R('leave', 'leave_get')],
  device: () => [],
  admin: () => [R('platform', 'platform_settings'), R('cpas', 'cpa_list'), R('access', 'platform_access_list')],
  proposal: (url, id) => [R('proposal', 'proposal_get', { proposal_id: id })],
  settings: () => [R('settings', 'settings_get'), R('mail', 'mail_connection_get'), R('fill', 'settings_fill'), R('skills', 'skill_list'), R('templates', 'workpaper_template_list'), R('documents', 'area_files', { area: 'COMPANY' }), INTAKE],
  reset: () => [R('reset', 'reset_status')],
  inbox: (url) => [INTAKE, R('files', 'inbox_list', filesQuery(url), 'FOLDER')],
  processed: (url) => [R('files', 'processed_list', processedQuery(url), 'FOLDER')],
  ledger: (url) => { const q = ledgerQuery(url); return [R('papers', 'ledger_papers', q, 'FY'), ...(q.content ? [R('rec', 'reconcile_list', recQuery(url), 'FY')] : [])]; },
  confirm: exceptions,
  exceptions,
  record: (url, id) => [R('record', 'extraction_get', { record_id: id })],
  decisions: () => [],
  payroll: (url) => [R('payroll', 'payroll_status', {}, 'PAY'), INTAKE, R('files', 'inbox_list', { kind: 'TIMESHEET' }, 'FOLDER'), R('check', 'check_list', checkQuery('payroll', url), 'FY')],
  period: (url, id) => [R('payroll', 'payroll_status', { period_id: id })],
  invoices: (url) => [R('documents', 'invoice_documents', {}, 'LIST'), R('invoices', 'invoice_list', { side: invoiceQuery(url).side, details: true }, 'FY'), INTAKE, R('files', 'inbox_list', { kind: 'INVOICE' }, 'FOLDER'),
    R('check', 'check_list', checkQuery('invoices', url), 'FY'), R('bills', 'bill_list', invoiceQuery(url).side === 'EXPENSE' ? { view: 'TOPAY' } : { side: 'INCOME' })],
  costs: () => [R('costs', 'cost_list', {}, 'FY'), R('areas', 'office_area_list')],
  rates: () => [R('rates', 'fx_rate_list', {}, 'FY')],
  wave: (url) => [R('wave', 'year_import_list', importQuery(url), 'FY')],
  book: (url) => { const b = bookkeepingRead(url); return [R('book', 'line_confirm_list', b.input, b.year), ...(b.year ? [R('docs', 'invoice_documents', {}, 'FY')] : [])]; },
  review: (url) => [R('review', 'invoice_documents', reviewQuery(url), 'FY')],
  match: (url) => [R('match', 'invoice_press', matchQuery(url), 'FY'), INTAKE],
  records: (url) => tradeReads(url).map((x) => R(...x)),
  sales: (url) => saleReads(url).map((x) => R(...x)),
  payments: (url) => settleReads(url).map((x) => R(...x)),
  bills: (url) => billReads(url).map((x) => R(...x)),
  entries: (url) => entryReads(url).map((x) => R(...x)),
  accounts: (url) => accountsReads(url).map((x) => R(...x)),
  compare: (url) => compareReads(url).map((x) => R(...x)),
  change: () => changeReads().map((x) => R(...x)),
  gst: () => [R('gst', 'gst_list', { details: true }, 'FY')],
  calendar: () => [R('calendar', 'calendar_list', { details: true, all: true })],
  registers: (url) => [R('registers', 'register_list', registerQuery(url).input, 'FY')],
  tasks: (url) => tasksReads(url).map((x) => R(...x)),
  cpa: (url) => [...cpa(url), R('earlier', 'area_files', { area: 'CPA' }, 'FY'), INTAKE], workpapers: (url) => [...cpa(url), R('earlier', 'area_files', { area: 'CPA' }, 'FY'), INTAKE],
  wp: (url, id) => [R('paper', 'workpaper_get', { workpaper_id: id })],
  figure: (url, id) => [R('trace', 'figure_trace', { line_id: id })],  // the page "trace"
};
// v: { name, cid, id }, the page of an address
export function pageRequest(v, url) {
  const company = v.cid ?? url.searchParams.get('company') ?? '';
  const name = v.name === 'trace' ? 'figure' : v.name;
  return {
    ...(company ? { company } : {}), ...(['home', 'status', 'device'].includes(v.name) ? { or_first: true } : {}),
    ...(v.name === 'reset' || (v.name === 'home' && url.searchParams.get('archived') === '1') ? { archived: true } : {}),
    reads: [...WAITING, ...(Object.hasOwn(OF, name) ? OF[name](url, v.id) : [])],
  };
}

const keyOf = (tool, input) => `${tool} ${JSON.stringify(Object.entries(input ?? {}).sort(([a], [b]) => (a < b ? -1 : 1)))}`;
// The answer of one page: got(name) is the answer of a read, call(tool, input) an answer that is there already, else a call of its own
export function pageAnswer(a, call) {
  const by = new Map((a.results ?? []).map((x) => [x.name, x.result]));
  const same = new Map((a.results ?? []).map((x) => [keyOf(x.tool, x.input), x.result]));
  return { ...a, got: (name) => by.get(name), call: async (tool, input) => same.get(keyOf(tool, input)) ?? call(tool, input) };
}
// what waits: the numbers of the menu and of the Home page
export function waitingOf(got) {
  const [conf, exc, dec, todo] = ['conf', 'exc', 'dec', 'todo'].map((k) => got(k) ?? {});
  const open = todo.open ?? [];
  return { confirm: conf.records?.length ?? 0, exceptions: exc.exceptions?.length ?? 0, decisions: dec.decisions?.length ?? 0, inbox: todo.inbox ?? 0, areas: todo.areas ?? 0, lines: todo.lines ?? 0,
    todo: open.filter((t) => t.state === 'OPEN').length, answered: open.filter((t) => t.state === 'ANSWERED').length, conf, exc, dec, todos: todo };
}
