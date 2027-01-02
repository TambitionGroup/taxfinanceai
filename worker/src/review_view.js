// WP-03 increment F: the three WP-03 views of the R1a web application (FSD 1.0 Part B FU-11 item 0; FU-3 item 2,
// FU-21, FU-32 item 5; INT-015, EXC-005, NFR-021).
//   Confirmation             the records whose values wait for the user's confirmation (extraction_get, review
//                            NEEDS_CONFIRMATION), and one record: each value next to its image region, with the F-077
//                            box and button (extraction_confirm, bound to the value hash shown); the values of one
//                            document page can be confirmed together, after the user compared that page
//                            (REL-R1-USE-005). A correction is a new
//                            reading through the AI host, never an edit here. The page image is the record's Processed
//                            copy in Google Drive, shown by the user's own browser in Drive's preview frame; the
//                            region is drawn as a box on a page outline beside the value (build note D-40). The Worker
//                            never reads the copy.
//   Worklist and exceptions  the open and the dispositioned exceptions of the company with their state labels, overdue
//                            first (exception_list), and the number of readings that wait for confirmation.
//   Trace                    the workpapers (workpaper_list), the figures of one (workpaper_get) and the trace of one
//                            figure (figure_trace): the records it cites, the extracted value and statement line, the
//                            source with its SHA-256 and the link to its Processed copy with the page or line. A
//                            figure the user entered (ENTERED@1: no record carries it) is exported only once the user
//                            attests it here with a reason (figure_attest, F-157, bound to the value and currency
//                            shown; R1A2-REV-007).
// Every figure, value and name is untrusted input and HTML-escaped; region numbers are re-checked as numbers. Nothing
// here posts, pays or files; the only writes are the user's confirmation or rejection of a value and the user's
// attestation of an entered figure.
import { escapeHtml as e, UUID_RE, fileUrl } from './util.js';
import { makeFieldCheck, rule } from './field_check.js';
import { FIELD_RULES } from './field_rules.js';
import { SCRIPT_HEAD, icon, money, unknown, when, words } from './look.js';

// the Confirmation page frames the Drive preview of the record's copy, or the copy as this application opens it; every other page keeps the application's CSP
export const CONFIRM_FRAME_SRC = "'self' https://drive.google.com";
export const REJECT_REASON = 'The user found in the web view that the value does not match the document.';

// a Drive link to a Processed copy, or null when the identifier is not a Drive file identifier
export function driveLink(fileId, mode = 'view') {
  return mode === 'view' || mode === 'preview' ? fileUrl(String(fileId ?? ''), mode) : null;
}

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${e(v)}">`;
// What a refused tool of these views means for the user
export function reviewRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  const text = {
    'E-VALUE-CHANGED': 'the value changed after the page was shown; open the record again',
    'E-PAGE-NOT-SEEN': 'the value is on a later page of the document; go to that page, compare it there and tick the page box',
    'E-EXTRACT-SUPERSEDED': 'a newer reading replaced this record; open the newer record',
    'E-STATE-TRANSITION': 'the value was already confirmed or rejected',
    'E-TRACE-MISSING': 'the figure has no trace; the workpaper cannot be exported until it has one',
    'E-TRACE-AMOUNT': 'the figure is not the amount of the record it cites; it cannot be attested',
    'E-USER-ACTION-REQUIRED': 'only you can do this, in this web application',
    'E-FIELD-RULE': 'the reason is not valid',
    'E-NOT-FOUND': 'not found in this company',
    'E-INPUT-DECISIONS': 'choose the right reading of at least one value',
    'E-COMPANY-FROZEN': 'a reset, archive or deletion request holds the company',
    'E-COMPANY-ARCHIVED': 'the company is archived (read-only)',
  }[code];
  return text ?? unknown(code);
}

// ---------------------------------------------------------------------------------------------- locators and regions
export function locatorText(loc) {
  if (!loc || typeof loc !== 'object') return '';
  const parts = [];
  if (loc.member) parts.push(`file ${loc.member} in the archive`);
  if (loc.page) parts.push(`page ${loc.page}`);
  if (loc.line) parts.push(`line ${loc.line}`);
  if (loc.paragraph) parts.push(`paragraph ${loc.paragraph}`);
  if (loc.sheet) parts.push(`sheet ${loc.sheet}`);
  if (loc.cell) parts.push(`cell ${loc.cell}`);
  if (loc.row) parts.push(`row ${loc.row}`);
  if (loc.column) parts.push(`column ${loc.column}`);
  return parts.join(', ');
}

// the region of a page as fractions (K3 checked them: 0..1, inside the page, not empty); null when there is none
export function regionOf(loc) {
  const r = loc?.region;
  if (!r || typeof r !== 'object') return null;
  const n = ['x', 'y', 'w', 'h'].map((k) => (typeof r[k] === 'number' && Number.isFinite(r[k]) ? r[k] : NaN));
  const [x, y, w, h] = n;
  if (n.some((v) => !(v >= 0 && v <= 1)) || w === 0 || h === 0 || x + w > 1 || y + h > 1) return null;
  return { x, y, w, h };
}

// The image region beside a value: the page outline with the region marked (SVG attributes only, so the page needs no
// inline style under CSP default-src 'self'); A4 portrait proportions. R1A2-REV-010: the outline is a locator only,
// never the document; the document itself is the Processed copy in the frame or in Drive.
export function regionSvg(loc) {
  const r = regionOf(loc);
  if (!r) return '';
  const W = 100;
  const H = 141;
  const f = (v) => v.toFixed(1);
  return `<svg class="region" viewBox="0 0 ${W} ${H}" width="70" `
    + `height="99"><title>Locator only, not the document: the marked area of page ${e(loc.page)}</title><rect x="0.5" y="0.5" width="${W - 1}" height="${H - 1}" fill="none" stroke="#6fa3bd"/>`
    + `<rect x="${f(r.x * W)}" y="${f(r.y * H)}" width="${f(r.w * W)}" height="${f(r.h * H)}" fill="#ffb81c" `
    + 'fill-opacity="0.45" stroke="#ffb81c"/></svg>';
}

const pending = (v) => v.present && ['EXTRACTED', 'VALIDATED'].includes(v.state) && !v.usable;
// the page of a value when it is page two or later (R1A2-REV-010), else null
export function laterPage(loc) {
  const p = loc?.page;
  return Number.isInteger(p) && p > 1 ? p : null;
}

// OD-109: a bank or card statement read twice alike, in balance and continuing the account is used without the user's
// confirmation; else each reason why it waits, in the words of the page
export const WAITS = {
  READINGS_DIFFER: 'Two readings of this statement differ.',
  COPY_NOT_PROVEN: 'It is not proven that the reading came from the verified copy.',
  CHECK_FAILED: 'The balances, lines or dates of the statement do not agree.',
  VALUE_REJECTED: 'You rejected a value of this reading.',
  SOURCE_EXCEPTION_OPEN: 'A check of this document is still open on the page Confirmation.',
  LINE_INCOMPLETE: 'A line has no date or no amount.',
  AMOUNT_FORMAT: 'An amount has more decimals than its currency.',
  ACCOUNT_UNKNOWN: 'No account has these last four digits on these days. On the page Settings you say whether it is a new number of an account or another account.',
  ACCOUNT_AMBIGUOUS: 'Several accounts have these last four digits.',
  ACCOUNT_KIND_DIFFERS: 'The statement and the account are of different kinds: bank, credit card, loan or investment.',
  ACCOUNT_CURRENCY_DIFFERS: 'The statement and the account have different currencies.',
  PERIOD_OVERLAPS: 'Another statement of the account covers a part of the same period.',
  PREVIOUS_STATEMENT_MISSING: 'The statement before this one is not in yet.',
  OPENING_BALANCE_DIFFERS: 'The opening balance is not the closing balance of the statement before it.',
  CLOSING_BALANCE_DIFFERS: 'The closing balance is not the opening balance of the statement after it.',
};

// R-242: the papers with figures that are read twice like a statement; two readings that agree are enough for them
const PAPERS = new Set(['ASSESSMENT_NOTICE', 'TAX_RETURN', 'CPA_FINAL_STATEMENTS', 'INVESTMENT_STATEMENT']);
const PAPER_WAITS = { READINGS_DIFFER: 'Two readings of this document differ.', CHECK_FAILED: 'The figures or dates of the document do not agree.' };

export function acceptanceHtml(q, kind) {
  const paper = PAPERS.has(kind);
  if (!q) return paper ? '<p class="notice">Read once. Your AI assistant reads it a second time; when both readings agree, the values are used without your confirmation.</p>' : '';
  if (q.holds && paper) return '<p class="notice">Used without your confirmation: two readings agree. If a value is wrong, press Does not match.</p>';
  if (q.holds) {
    return '<p class="notice">Used without your confirmation: two readings agree, the balances add up and the statement continues the account. '
      + 'If a value is wrong, press Does not match.</p>';
  }
  if (q.accepted_at) return '<p class="notice warn">The automatic acceptance no longer holds: a value was rejected or a check is open on the page Confirmation.</p>';
  return `<p class="notice warn">${paper ? 'This document waits for you:' : 'This statement waits for you:'}</p><ul>${(q.reasons ?? []).map((x) => `<li>${e((paper ? PAPER_WAITS[x] : null) ?? WAITS[x] ?? words(x))}</li>`).join('')}</ul>`
    + ((q.differences ?? []).length && !paper ? `<p>The two readings differ at:</p><ul>${q.differences.map((d) => `<li translate="no">${e(keyText(d.key))}</li>`).join('')}</ul>` : '');
}

// Two readings of a paper that differ stand side by side beside the document; a person says for each value which one is right (R-242)
const HEAD = { kind: (rec) => words(rec.kind), account_last4: (rec) => rec.account_last4 ?? '', currency: (rec) => rec.currency ?? '' };
const BOUND = { BOUND: 'Proven', UNBOUND: 'Not proven' };
function chooseHtml(rec, csrf, cid) {
  const list = rec.second_reading?.differences ?? [];
  if (!PAPERS.has(rec.kind) || rec.state !== 'ACTIVE' || rec.second_reading?.accepted_at || !list.length) return '';
  const first = (d) => (HEAD[d.key] ? HEAD[d.key](rec) : (rec.values ?? []).find((v) => v.key === d.key && v.present)?.value);
  const shown = (v, code) => (v === undefined || v === null || v === '' ? '<em>not present</em>' : `<strong${code ? '' : ' translate="no"'}>${e(code ? words(v) : v)}</strong>`);
  const pick = (d, i, take, name) => `<label><input type="radio" name="take_${i}" value="${take}"> ${name}</label>`;
  // a value of a later page is chosen only after the person went there, as with every other confirmation; what only the second reading has names the page on which the person found it
  const value = (d) => (rec.values ?? []).find((v) => v.key === d.key);
  const where = (d, i) => {
    const pg = laterPage(value(d)?.locator);
    if (pg) return `<br><label><input type="checkbox" name="seen_${i}" value="${pg}" data-if="take_${i}:*" data-need="Go to page ${pg} and compare the value there first."> I went to page ${pg} of the document and compared the value there</label>`;
    if (d.difference === 'ONLY_IN_SECOND' && !HEAD[d.key]) return `<br><label>Found on page <input type="text" name="page_${i}" inputmode="numeric" pattern="[0-9]{1,4}" size="4" autocomplete="off" data-if="take_${i}:SECOND" data-need="Enter the page on which you found the value."></label>`;
    return '';
  };
  const rows = list.slice(0, 200).map((d, i) => `<tr><td>${e(keyText(d.key))}${hidden(`key_${i}`, d.key)}${where(d, i)}</td><td>${shown(first(d))}<br>${pick(d, i, 'FIRST', 'First reading')}</td><td>${shown(d.second, d.key === 'kind')}<br>${pick(d, i, 'SECOND', 'Second reading')}</td></tr>`).join('');
  return `<section class="panel" id="choose"><h2>Two readings differ</h2><p>Compare each value with the document and choose the reading that is right. Both readings stay in the history.</p>`
    + `<form method="post" action="/app/extraction/choose">${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('record_id', rec.record_id)}<table><tr><th>Field</th><th>First reading</th><th>Second reading</th></tr>${rows}</table>`
    + `${list.length > 200 ? '<p>The first 200 differences are shown. The others follow after this choice.</p>' : ''}<p><button data-some="take_*" data-says="Choose the right reading of at least one value.">${icon('yes')}Use the chosen values</button></p></form></section>`;
}
export function chooseInput(form) {
  const rec = String(form.get('record_id') ?? '');
  const choices = [];
  for (let i = 0; i < 200; i += 1) {
    const [key, take] = [form.get(`key_${i}`), form.get(`take_${i}`)];
    if (!key || !['FIRST', 'SECOND'].includes(take)) continue;
    const [seen, page] = [form.get(`seen_${i}`), String(form.get(`page_${i}`) ?? '').trim()];
    if (take === 'SECOND' && form.has(`page_${i}`) && !/^[1-9][0-9]{0,3}$/.test(page)) return { refused: 'PAGE', field: `page_${i}` };
    choices.push({ key: String(key).slice(0, 200), take, ...(/^[1-9][0-9]{0,5}$/.test(String(seen ?? '')) ? { page_seen: Number(seen) } : {}), ...(page && take === 'SECOND' ? { page: Number(page) } : {}) });
  }
  if (!UUID_RE.test(rec)) return { refused: 'Malformed request.' };
  return choices.length ? { input: { record_id: rec, choices } } : { refused: 'NONE' };
}

// --------------------------------------------------------------------------------------------------- Confirmation
export function confirmListHtml(r, cid) {
  if (!r.ok) return { status: 409, body: `<p>${e(reviewRefusal(r))}</p>` };
  const rows = r.records.map((x) => `<tr><td><a href="/app/c/${e(cid)}/confirm/${e(x.record_id)}"${x.source_name ? ' translate="no"' : ''}>${e(x.source_name ?? words(x.kind))}</a></td>`
    + `<td>${e(words(x.kind))}</td><td class="num">${e(x.pending)}</td><td>${e(when(x.created_at))}</td><td>${e(words(String(x.method).replace(/^AI:/, 'AI: ')))}</td></tr>`).join('');
  return {
    status: 200,
    body: (rows ? '<table><tr><th>Document</th><th>Kind</th><th class="num">Values to confirm</th><th>Read</th><th>Read by</th></tr>'
      + `${rows}</table>` : '<p>No value waits for your confirmation.</p>')
      + '<p class="lead">A bank or card statement is used without your confirmation when two readings agree and its balances and dates hold; a notice of assessment, a tax return, the statements of a CPA and an investment statement when two readings agree. '
      + 'Every other value read by OCR or by an AI host is used only after you confirm it against the document.</p>',
  };
}

// REL-R1-USE-005: the values that wait, by document page (0: the reading names no page). One form per page confirms
// them together: it carries the identifier and the hash of every value shown, and K3 checks each of them again.
const PAGE_MAX = 2000;
const pageOf = (v) => (Number.isInteger(v.locator?.page) && v.locator.page > 0 ? v.locator.page : 0);

function pageForm(pg, list, rec, csrf, cid, view) {
  const n = list.length;
  if (n < 2 || n > PAGE_MAX) return '';
  const id = `${rec.record_id}-${pg}`;
  const where = pg ? `on page ${pg}` : 'of this reading';
  const seen = pg > 1
    ? `<label><input type="checkbox" name="page_seen" value="${e(pg)}" data-need="Go to page ${e(pg)} and compare the value there first." required> `
      + `I went to page ${e(pg)} of the document${view ? ` (<a href="${e(view)}" rel="noopener noreferrer" `
      + 'target="_blank">open it in Google Drive</a>)' : ''} and compared the values there</label><br>`
    : '';
  return `<form method="post" action="/app/extraction/confirm-page" class="confirm-page" id="page-${e(pg)}">`
    + `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('record_id', rec.record_id)}`
    + `${hidden('values', list.map((v) => `${v.value_id}:${v.value_sha256}`).join(' '))}${seen}`
    + `<label><input type="checkbox" name="confirm" value="true" data-rule="F-077" data-need="${e(rule('F-077').message)}" required> `
    + `I compared all ${e(n)} waiting values ${e(where)} with the document; every one matches</label> `
    + `<button>${icon('yes')}Confirm all ${e(n)} values ${e(where)}</button></form>`;
}

function valueRows(rec, csrf, cid, view) {
  const groups = new Map();
  for (const v of rec.values ?? []) groups.set(pageOf(v), [...(groups.get(pageOf(v)) ?? []), v]);
  return [...groups.keys()].sort((a, b) => a - b).map((pg) => {
    const list = groups.get(pg);
    const wait = list.filter(pending);
    return `<tr><th colspan="4">${pg ? `Page ${e(pg)}` : 'No page named'}: ${e(list.length)} ${list.length === 1 ? 'value' : 'values'}, `
      + `${e(wait.length)} to confirm</th></tr>${list.map((v) => valueRow(v, rec, csrf, cid, view)).join('')}`
      + (wait.length > 1 ? `<tr><td colspan="4">${pageForm(pg, wait, rec, csrf, cid, view)}</td></tr>` : '');
  }).join('');
}

function valueRow(v, rec, csrf, cid, view) {
  // R1A2-REV-010: the frame opens at page one; a value on a later page is confirmed only after the user went there
  const pg = laterPage(v.locator);
  const pageBox = pg
    ? `<p class="warn"><strong>This value is on page ${e(pg)}.</strong> The document frame opens at page 1: go to page `
      + `${e(pg)} in the frame${view ? ` or <a href="${e(view)}" rel="noopener noreferrer" target="_blank">in Google Drive</a>` : ''} `
      + 'and compare the value there.</p>'
      + `<label><input type="checkbox" name="page_seen" value="${e(pg)}" data-need="Go to page ${e(pg)} and compare the value there first." required> `
      + `I went to page ${e(pg)} of the document and compared the value there</label><br>`
    : '';
  const form = pending(v)
    ? `<form method="post" action="/app/extraction/confirm" class="confirm-value" id="v-${e(v.value_id)}">`
      + `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('record_id', rec.record_id)}`
      + `${hidden('value_id', v.value_id)}${hidden('value_sha256', v.value_sha256)}${pageBox}`
      + `<label><input type="checkbox" name="confirm" value="true" data-rule="F-077" data-need="${e(rule('F-077').message)}" required> `
      + 'This value matches the document</label> '
      + `<button name="decision" value="CONFIRM">${icon('yes')}Confirm</button> `
      + `<button class="quiet" name="decision" value="REJECT" data-free="confirm${pg ? ' page_seen' : ''}">${icon('no')}Does not match</button></form>`
    : '';
  // OD-109: a value used without the user's confirmation can still be rejected here
  const undo = !form && rec.second_reading?.holds && v.present && v.state === 'VALIDATED'
    ? `<form method="post" action="/app/extraction/confirm" id="v-${e(v.value_id)}">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
      + `${hidden('record_id', rec.record_id)}${hidden('value_id', v.value_id)}${hidden('value_sha256', v.value_sha256)}`
      + `<button class="quiet" name="decision" value="REJECT">${icon('no')}Does not match</button></form>`
    : '';
  const conf = v.confidence !== null && v.confidence !== undefined ? `confidence ${e(v.confidence)}`
    : e(v.confidence_reason ?? '');
  const state = form ? '' : `<strong>${e(words(v.state))}</strong>${v.usable ? ', usable' : ''}${v.rejected_reason ? `<br>${e(v.rejected_reason)}` : ''}`;
  return `<tr><td>${e(keyText(v.key))}</td><td><strong${v.present ? ' translate="no"' : ''}>${v.present ? e(v.value) : '<em>not present</em>'}</strong>`
    // UL-046: a long number is stored with its last four digits only, so the value differs from the page there
    + `${/\*{4}/.test(String(v.value ?? '')) ? '<br><small>**** stands for the digits before the last four; they are never stored. Compare the rest.</small>' : ''}</td>`
    + `<td>${regionSvg(v.locator)}${regionOf(v.locator) ? '<br>' : ''}${e(locatorText(v.locator))}`
    + `${regionOf(v.locator) ? '<br><small>Locator only, not the document</small>' : ''}${conf ? `<br><small>${conf}</small>` : ''}</td>`
    + `<td>${form}${state}${undo}</td></tr>`;
}

// names whose letters stand for something
const KEY_NAME = { rc_account: 'Corporation income tax account (RC)', gst_hst_account: 'GST/HST account (RT)', payroll_account: 'Payroll account (RP)', gst_effective_date: 'GST/HST registration in force from', gst_frequency: 'GST/HST reporting period', email: 'E-mail' };
export const keyLabels = () => Object.values(KEY_NAME);
// closing_balance -> Closing balance; line.2.amount -> Line 2: amount
export function keyText(key) {
  const t = String(key ?? '');
  if (Object.hasOwn(KEY_NAME, t)) return KEY_NAME[t];
  const m = t.match(/^line\.([0-9]+)\.(.+)$/);
  const w = (m ? m[2] : t).replace(/[_.]/g, ' ');
  return m ? `Line ${m[1]}: ${w}` : w.replace(/^./, (x) => x.toUpperCase());
}

export function confirmRecordHtml(r, csrf, cid) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(reviewRefusal(r))}</p>` };
  const rec = r.records?.[0];
  if (!rec) return { status: 404, body: `<p>${e(reviewRefusal({ code: 'E-NOT-FOUND' }))}</p>` };
  const preview = driveLink(rec.copy_file_id, 'preview');
  const view = driveLink(rec.copy_file_id, 'view');
  const doc = preview
    ? `<iframe src="${e(preview)}" title="The Processed copy of the document" width="640" height="820" `
      + 'sandbox="allow-scripts allow-same-origin allow-popups" referrerpolicy="no-referrer" loading="lazy"></iframe>'
      + `<p><a href="${e(view)}" rel="noopener noreferrer" target="_blank">Open the Processed copy in Google Drive</a></p>`
    : '<p>The Processed copy cannot be shown.</p>';
  const rows = valueRows(rec, csrf, cid, view);
  const lim = (rec.limitations ?? []).map((x) => `<span translate="no">${e(x)}</span>`).join(', ');
  const left = (rec.values ?? []).filter(pending).length;
  return {
    status: 200,
    body: `<p><strong${rec.source_name ? ' translate="no"' : ''}>${e(rec.source_name ?? words(rec.kind))}</strong>: ${left ? `${e(left)} ${left === 1 ? 'value waits' : 'values wait'} for your confirmation`
      : 'nothing waits for you here'}. `
      + `<a href="/app/c/${e(cid)}/confirm">All readings</a></p>`
      + (rec.state === 'SUPERSEDED' ? '' : acceptanceHtml(rec.second_reading, rec.kind))
      + (lim ? `<p class="notice warn"><span>Limitations of this reading</span>: ${lim}</p>` : '')
      + (rec.state === 'SUPERSEDED' ? '<p class="notice warn">A newer reading replaced this record; nothing here can be confirmed.</p>' : '')
      + `<div class="review"><div class="document">${doc}</div><div>${chooseHtml(rec, csrf, cid)}`
      + `<table><tr><th>Field</th><th>Value</th><th>Where on the page</th><th>Your decision</th></tr>${rows}</table>`
      + '<p class="lead">Compare each value with the document at the page and place its locator names. When every value of a page '
      + 'matches, the button under the page confirms them together; when one does not, reject that one first. A wrong value is '
      + 'read again through your AI assistant; it is never edited.</p>'
      + `<details><summary>Technical details</summary><dl><dt>Read by</dt><dd>${e(rec.method)} (${e(rec.method_version)})</dd>`
      + `<dt>Proof that the original was read</dt><dd>${BOUND[rec.binding] ?? e(words(rec.binding))}</dd><dt>State</dt><dd><span>${e(words(rec.state))}</span>: <span>${e(words(rec.review))}</span></dd>`
      + `<dt>Revision of the copy</dt><dd>${e(rec.copy_revision)}</dd></dl></details></div></div>`,
  };
}

// The POST's input to extraction_confirm, or a refusal: the decision, and for CONFIRM the ticked F-077 box
export function confirmInput(form, valid) {
  const decision = String(form.get('decision') ?? '');
  const ids = ['record_id', 'value_id'].map((k) => String(form.get(k) ?? ''));
  const sha = String(form.get('value_sha256') ?? '');
  if (!['CONFIRM', 'REJECT'].includes(decision) || !ids.every((x) => UUID_RE.test(x)) || !/^[0-9a-f]{64}$/.test(sha)) {
    return { refused: 'Malformed request.' };
  }
  if (decision === 'CONFIRM' && !valid('F-077', form.get('confirm') === 'true')) return { refused: 'F-077' };
  const d = { value_id: ids[1], decision, value_sha256: sha };
  // R1A2-REV-010: the page the user says they compared the value on; K3 checks it against the value's page
  const seen = form.get('page_seen');
  if (seen !== null && seen !== undefined) {
    if (!/^[1-9][0-9]{0,5}$/.test(String(seen))) return { refused: 'Malformed request.' };
    if (decision === 'CONFIRM') d.page_seen = Number(seen);
  }
  if (decision === 'REJECT') d.reason = REJECT_REASON;
  return { input: { record_id: ids[0], decisions: [d] } };
}

// REL-R1-USE-005: the POST of one page: every value the page showed, confirmed together (K3 takes all or none)
export function confirmPageInput(form, valid) {
  const rec = String(form.get('record_id') ?? '');
  const list = String(form.get('values') ?? '').split(' ').map((x) => x.split(':'));
  const seen = form.get('page_seen');
  if (!UUID_RE.test(rec) || list.length > PAGE_MAX || new Set(list.map((x) => x[0])).size !== list.length
      || !list.every((x) => x.length === 2 && UUID_RE.test(x[0]) && /^[0-9a-f]{64}$/.test(x[1]))
      || (seen !== null && seen !== undefined && !/^[1-9][0-9]{0,5}$/.test(String(seen)))) {
    return { refused: 'Malformed request.' };
  }
  if (!valid('F-077', form.get('confirm') === 'true')) return { refused: 'F-077' };
  return { input: { record_id: rec, decisions: list.map(([id, sha]) => ({ value_id: id, decision: 'CONFIRM',
    value_sha256: sha, ...(seen ? { page_seen: Number(seen) } : {}) })) } };
}

// ------------------------------------------------------------------------------------- Worklist and exceptions
const STATUS_TEXT = {
  OPEN: 'Open',
  DISPOSITIONED: 'Recorded as a defect of the document. It stays open.',
};
const CHECK_CODES = new Set(['BALANCE_MISMATCH', 'CONTINUITY_GAP', 'BALANCE_FAILED']);

const RISK_ROSE = new Set(['HIGH', 'CRITICAL']);

function exceptionRows(list, disposed) {
  return list.map((x) => `<tr><td>${e(words(x.code))}${CHECK_CODES.has(x.code) ? '<br><small>A check of the statement: it is cleared only by a statement that agrees</small>' : ''}</td><td${RISK_ROSE.has(x.risk) ? ' class="rose"' : ''}>${e(words(x.risk))}</td>`
    + `<td>${e(words(x.subject_type))}${x.subject_label ? `: ${e(x.subject_label)}` : ''}</td>`
    + `<td>${e(when(x.raised_at))}</td><td>${e(x.next_review_on ?? '')}${x.overdue ? ' <strong class="rose">(overdue)</strong>' : ''}</td>`
    + `${disposed ? `<td>${e(STATUS_TEXT[x.status] ?? x.status)}</td><td>${e(x.disposition ? `${words(x.disposition.disposition)}: ${x.disposition.note ?? ''}` : '')}</td>`
      : ''}</tr>`).join('');
}

const EXC_HEAD = '<th>What is wrong</th><th>Risk</th><th>About</th><th>Raised</th><th>Next review</th>';

// counts: the readings, exceptions and decisions that wait; wl: the worklist (settings fields still missing)
export function exceptionsHtml(open, disp, counts, wl, cid, owner = true) {
  const bad = [open, disp].find((r) => !r.ok);
  if (bad) return { status: 409, body: `<p>${e(reviewRefusal(bad))}</p>` };
  const todo = [];
  const item = (n, one, many, view) => { if (n) todo.push(`<li><a href="/app/c/${e(cid)}/${view}">${e(n)} ${n === 1 ? one : many}</a></li>`); };
  item(wl?.settings?.pending_version_no ? 1 : 0, 'settings version waits for your confirmation', '', 'settings');
  item(counts?.confirm, 'reading waits for your confirmation', 'readings wait for your confirmation', 'confirm');
  item(counts?.decisions, 'decision waits for you', 'decisions wait for you', 'decisions');
  item(wl?.settings?.unresolved?.length, 'settings field is missing', 'settings fields are missing', 'settings');
  const asks = (t) => t.state === 'WAITING_OPERATOR' || t.state === 'TIMED_OUT' || t.unknown_operations > 0;
  item((wl?.work_tasks ?? []).filter(asks).length, 'AI task waits for you', 'AI tasks wait for you', 'tasks');
  return {
    status: 200,
    body: (owner ? `<h2>Waits for you</h2>${todo.length ? `<ul>${todo.join('')}</ul>` : '<p>Nothing waits for you.</p>'}` : '')
      + `<h2>Open exceptions</h2>${open.exceptions.length ? `<table><tr>${EXC_HEAD}</tr>${exceptionRows(open.exceptions)}</table>`
        : '<p>No open exception.</p>'}`
      + (disp.exceptions.length ? '<h2>Recorded as a defect of the document</h2><table><tr>'
        + `${EXC_HEAD}<th>State</th><th>Your note</th></tr>${exceptionRows(disp.exceptions, true)}</table>` : '')
      + '<p class="lead">A high or critical exception blocks only the results that depend on it.</p>',
  };
}

// ---------------------------------------------------------------------------------------------------------- Trace
export function workpapersHtml(r, cid) {
  if (!r.ok) return { status: 409, body: `<p>${e(reviewRefusal(r))}</p>` };
  const rows = r.workpapers.map((w) => `<tr><td><a href="/app/c/${e(cid)}/wp/${e(w.workpaper_id)}" translate="no">${e(w.title)}</a></td>`
    + `<td>${e(w.period_start)} to ${e(w.period_end)}</td><td>${e(words(w.label))}${w.stale ? ', out of date' : ''}</td></tr>`).join('');
  return { status: 200, body: rows ? `<table><tr><th>Working paper</th><th>Period</th><th>State</th></tr>${rows}</table>`
    : '<p>No working paper yet.</p>' };
}

// R-219: the user of a CPA reads the name of a working paper, and its figures only in a report that the CPA released
export const heldPaper = (cid) => ({ status: 200, body: `<p class="notice">Not released by the CPA yet</p><p><a class="button quiet" href="/app/c/${e(cid)}/reports">${icon('file')}Company reports</a></p>` });

export function workpaperHtml(r, cid) {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(reviewRefusal(r))}</p>` };
  if (r.held) return heldPaper(cid);
  const rows = (r.lines ?? []).map((l) => `<tr><td>${e(l.line_no)}</td><td>${e(words(l.category))}</td><td translate="no">${e(l.description)}</td>`
    + `<td class="num"><a href="/app/c/${e(cid)}/trace/${e(l.line_id)}">${e(money(l.amount_minor, l.currency))}</a></td>`
    + `<td>${e(words(l.source_type ?? ''))}${l.is_assumption ? ' (assumption)' : ''}</td></tr>`).join('');
  return {
    status: 200,
    body: `<h2 translate="no">${e(r.title)}</h2><p>${e(r.period_start)} to ${e(r.period_end)}, ${e(words(r.label))}${r.stale ? ', out of date' : ''}. `
      + `<a href="/app/c/${e(cid)}/cpa#papers">All workpapers</a></p>`
      + (rows ? '<table><tr><th>Line</th><th>Category</th><th>Description</th><th class="num">Amount</th>'
        + `<th>Comes from</th></tr>${rows}</table>` : '<p>No line.</p>')
      + '<p class="lead">Each amount opens its trace.</p>',
  };
}

function linkHtml(k) {
  const parts = [`<strong>${e(words(k.kind))}</strong>`];
  if (k.amount_minor !== undefined) parts.push(`amount ${e(money(k.amount_minor, k.currency))}`);
  const tech = [k.id ? `record <code>${e(k.id)}</code>` : ''];
  const v = k.value;
  if (v) {
    parts.push(`value ${e(keyText(v.key))} = ${e(v.value)} (${e(words(v.state))}, read by ${e(v.method)}), ${e(locatorText(v.locator))}`);
  }
  const s = k.statement_line;
  if (s) parts.push(`statement line ${e(s.line_no)}, source row ${e(s.source_row ?? '')}, posted ${e(s.posted_on ?? '')}`);
  const src = k.source;
  if (src) {
    const link = driveLink(src.copy?.copy_file_id);
    const where = v ? locatorText(v.locator) : s ? `row ${s.source_row ?? ''}` : '';
    tech.push(`source SHA-256 <code>${e(src.sha256)}</code>`, src.copy ? `Processed copy revision ${e(src.copy.copy_head_revision)}` : '');
    parts.push(`source document (${e(src.media_type)})` + (link ? `: <a href="${e(link)}" rel="noopener noreferrer" target="_blank">open the source${where
        ? ` at ${e(where)}` : ''}</a>` : ''));
  }
  return `<li>${parts.join('<br>')}<details><summary>Technical details</summary><p>${tech.filter(Boolean).join('<br>')}</p></details></li>`;
}

// R1A2-REV-007: how the figure was obtained, in words, and for an entered figure the user's attestation or its form
function originHtml(t, o, csrf, cid) {
  if (t.formula === 'COPY@1') return '<p>The figure is the amount of the record it cites; it is recomputed from that record.</p>';
  if (t.formula === 'NEGATED@1') {
    return '<p>The figure is the amount of the record it cites with its sign reversed (an outflow shown as a positive '
      + 'amount); it is recomputed from that record.</p>';
  }
  if (t.formula === 'UNVERIFIED@1') {
    return '<p><strong>The figure differs from the record it cites.</strong> It is never exported and cannot be attested; '
      + 'ask your AI assistant to write a superseding line that cites the right record.</p>';
  }
  const a = t.attestation;
  if (a && a.valid) {
    return `<p>The figure was entered, not copied from a record, and you attested it on ${e(when(a.attested_at))}: `
      + `${e(a.reason)}</p>`;
  }
  if (o.current === false) return '<p>The figure was entered and is superseded; it needs no attestation.</p>';
  return '<p><strong>The figure was entered, not copied from a record: no record recomputes it.</strong> The workpaper '
    + 'is exported only after you attest it. Check the figure against the cited records below first.</p>'
    + `<form method="post" action="/app/trace/attest" class="attest-figure">`
    + `${hidden('csrf', csrf)}${hidden('company_id', cid)}${hidden('line_id', t.output_id)}${hidden('trace_id', t.trace_id)}`
    + `${hidden('value_minor', t.value_minor)}${hidden('currency', t.currency)}`
    + `<label for="attest-reason">Why this figure (${e(money(t.value_minor, t.currency))}) is right `
    + '</label><br>'
    + '<input type="text" name="reason" id="attest-reason" maxlength="500" size="80" data-rule="F-157" required> '
    + '<span class="msg" data-for="attest-reason"></span> <button>Attest this figure</button></form>'
    + '<script type="module" src="/app/assets/attest.js"></script>';
}

export function traceHtml(r, cid, csrf = '') {
  if (!r.ok) return { status: r.code === 'E-NOT-FOUND' ? 404 : 409, body: `<p>${e(reviewRefusal(r))}</p>` };
  if (r.held) return heldPaper(cid);
  const t = r.trace ?? {};
  const o = r.output ?? {};
  const rule = t.rule_ref ? e(JSON.stringify(t.rule_ref)) : 'none';
  return {
    status: 200,
    body: `<h2>${e(money(t.value_minor, t.currency))}</h2><p>Workpaper line ${e(o.line_no)}${o.current === false ? ' (superseded)' : ''}. `
      + `<a href="/app/c/${e(cid)}/wp/${e(o.workpaper_id)}">Open the workpaper</a></p>`
      + originHtml(t, o, csrf, cid)
      + `<h2>Cited records</h2><ul>${(r.links ?? []).map(linkHtml).join('')}</ul>`
      + `<details><summary>Technical details</summary><p>Figure ${e(t.figure)} = ${e(t.value_minor)} ${e(t.currency)} (minor units), `
      + `computed ${e(t.formula)}; rule or rate: ${rule}.</p></details>`,
  };
}

// The POST's input to figure_attest, or a refusal (F-157 checked here and again by K3)
export function attestInput(form, valid) {
  const ids = ['line_id', 'trace_id'].map((k) => String(form.get(k) ?? ''));
  const minor = String(form.get('value_minor') ?? '');
  const currency = String(form.get('currency') ?? '');
  if (!ids.every((x) => UUID_RE.test(x)) || !/^-?[0-9]{1,16}$/.test(minor) || !/^[A-Z]{3}$/.test(currency)) {
    return { refused: 'Malformed request.' };
  }
  const reason = String(form.get('reason') ?? '').trim();
  if (!valid('F-157', reason)) return { refused: 'F-157' };
  return { input: { line_id: ids[0], trace_id: ids[1], value_minor: Number(minor), currency, reason } };
}

// The browser part of the attestation form: the same check code and rule file as K3 (F-157)
function bindAttestForms(FC) {
  for (const form of document.querySelectorAll('form.attest-figure')) {
    const box = form.querySelector('input[data-rule="F-157"]');
    const check = () => {
      const ok = FC.valid(box.dataset.rule, box.value.trim());
      const msg = form.querySelector(`.msg[data-for="${CSS.escape(box.id)}"]`);
      if (msg) msg.textContent = ok ? '' : FC.message(box.dataset.rule);
      box.setAttribute('aria-invalid', ok ? 'false' : 'true');
      return ok;
    };
    box.addEventListener('input', check);
    form.addEventListener('submit', (ev) => { if (!check()) ev.preventDefault(); });
  }
}

export function attestScript() {
  return `${SCRIPT_HEAD}const FC = (${makeFieldCheck.toString()})(${JSON.stringify(FIELD_RULES)});\n`
    + `(${bindAttestForms.toString()})(FC);\n`;
}
