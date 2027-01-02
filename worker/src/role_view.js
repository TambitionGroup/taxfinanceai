// What a person may do in the web application (Owner order of 2026-12-25; TFAI-NVR-002: OD-120, OD-164, OD-167). Every page is the
// same for all; what the person cannot do is grey. This only draws the page: the database refuses every such step as well.
// the steps of a quote, an invoice (and its credit note) and a recurring invoice, as the page Sales and payments gives them (R-253, R-254, R-256, R-257)
export const SALE_STEPS = { invoices: ['save', 'issue', 'sent', 'remind', 'credit', 'correct', 'copy', 'delete', 'paper'], quotes: ['save', 'open', 'sent', 'accept', 'decline', 'convert', 'copy', 'delete', 'paper'], plans: ['save', 'start', 'pause', 'resume', 'end', 'copy', 'delete'] };
// the steps of a payment, a use of credit, a refund, a write-off, a bank line and a statement of account (R-258 to R-261). A user of a CPA records payments and
// uses a credit; paying back and writing off are for the owner and the CPA
export const SETTLE_STEPS = { payment: ['record', 'check', 'change', 'void', 'back', 'prove', 'paper'], credit: ['record', 'check', 'change', 'void'], refund: ['record', 'check', 'change', 'void', 'back', 'prove'], writeoff: ['record', 'check', 'void'], line: ['aside'], statement: ['paper'] };
// the same for payments to suppliers and for bills (R-262). None of it stands in ALLOWED: who may not confirm bank lines reads these pages and sees their buttons grey
export const PAID_STEPS = { payment: ['record', 'check', 'change', 'void', 'back', 'prove'], credit: ['record', 'check', 'change', 'void'], refund: ['record', 'check', 'change', 'void', 'back', 'prove'], line: ['aside'] };
export const BILL_STEPS = { hand: ['record', 'check', 'change', 'void', 'join'], paper: ['book', 'check', 'change', 'join', 'apart'], all: ['book'] };
// the same for a transaction that a person enters, for a bank line that waits and for many at once (R-263, R-264)
const ENTERED = ['record', 'check', 'change', 'void', 'prove', 'back'];
export const ENTRY_STEPS = { in: ENTERED, out: ENTERED, move: ENTERED, private: ENTERED, journal: ENTERED, line: ['transfer', 'double', 'back', 'prove', 'owed'], many: ['change'] };
// the same for the accounts of the books and for a file of the bank that could not be taken over by itself (R-267, R-268)
export const ACCOUNT_STEPS = ['add', 'check', 'change', 'archive', 'restore'];
export const BANK_FILE_STEPS = ['again', 'account', 'owed', 'credit', 'aside'];
// the same for the year-end entries and for what was confirmed and has no entry yet (R-266, R-275)
export const YEAR_END_STEPS = ['book', 'undo', 'rest'];
// the same for the change from the earlier books to own books (R-269)
export const CHANGE_STEPS = ['start', 'accounts', 'papers', 'again', 'cpa', 'new', 'take', 'undo'];
// the same for the internal reports (R-272) and for a dividend (R-273), whose plan only the person who holds the company accepts
export const INSIDE_STEPS = ['make', 'change', 'release', 'withdraw'];
export const DIVIDEND_STEPS = ['propose', 'accept', 'declare', 'check', 'withdraw', 'paper'];
const ALLOWED = new Set(['/app/language', '/app/look', '/app/signout', '/app/ask', '/app/todo/answer', '/app/inbox/recheck', '/app/costs/area', '/app/lines/answer', '/app/upload/begin',
  '/app/messages/add', '/app/leave/begin', '/app/leave/confirm', '/app/people/change', '/app/people/stay',
  // step 7 (section 16 of the design): a user of a CPA keeps customers, products and the look of the papers, not suppliers and taxes
  ...['customers', 'products'].flatMap((k) => ['save', 'archive', 'restore', 'delete', 'take', 'file', 'filetake'].map((x) => `/app/records/${k}/${x}`)), ...['save', 'logo', 'logoremove'].map((x) => `/app/records/look/${x}`),
  ...Object.entries(SALE_STEPS).flatMap(([k, xs]) => xs.map((x) => `/app/sales/${k}/${x}`)),
  ...Object.entries(SETTLE_STEPS).filter(([k]) => !['refund', 'writeoff'].includes(k)).flatMap(([k, xs]) => xs.map((x) => `/app/payments/${k}/${x}`))]);
export const clientMay = (path) => ALLOWED.has(path);
// what only the person who holds the company does
const HOLDER = new Set(['/app/reset/request', '/app/reset/preview', '/app/reset/confirm', '/app/reset/cancel', '/app/intake/setup', '/app/inbox/folder',
  ...['add', 'user', 'offer', 'withdraw', 'allow', 'close', 'mark'].map((x) => `/app/people/${x}`), '/app/reports/release', '/app/dividends/accept']);
// what the CPA of an own company does, once the company has one: the owner sees it
const CPA = new Set(['/app/inbox/decide', '/app/extraction/confirm', '/app/extraction/confirm-page', '/app/extraction/choose', '/app/import/start', '/app/import/confirm', '/app/trace/attest', '/app/ledger/mark', '/app/ledger/reconcile', '/app/ledger/explain', '/app/ledger/account', '/app/cpa/package', '/app/cpa/archive',
  ...['make', 'choose', 'free', 'firm', 'letter', 'codes', 'entry', 'place', 'withdraw', 'review', 'reason'].map((x) => `/app/cpa/${x}`), '/app/costs/decide',
  ...['start', 'confirm', 'join', 'undo'].map((x) => `/app/match/${x}`), '/app/processed/rename']);
// a suspended account reads and exports
const SUSPENDED = new Set(['/app/language', '/app/look', '/app/ai', '/app/signout', '/app/ask', '/app/registers/report', '/app/reports/make', '/app/inside/make', '/app/leave/begin']);

// the administrator in a company that its CPA opened for a time (R-019, R-200): reading, nothing else
const READER = new Set(['/app/language', '/app/look', '/app/signout']);

const CONTROL = /<(button|select|textarea|input)\b(?![^>]*\bdisabled\b)(?![^>]*\btype="hidden")/g;
const SCRIPTS = /<script type="module" src="\/app\/assets\/(?:settings|reset|confirm|attest)\.js"><\/script>/g;
const HINT = { CLIENT: 'Grey buttons and fields are for the CPA.', HOLDER: 'Grey buttons and fields are for the person who holds this company.', CPA: 'Grey buttons and fields are for the CPA of this company.',
  READER: 'You read this company with the permission of its CPA. Grey buttons and fields are not for you.',
  SUSPENDED: 'This account is suspended: it can read and export. Please contact the administrator.' };
export const roleLabels = () => Object.values(HINT);

// The page with the controls of every form disabled that may(action, form) does not give to the person: { html, grey }
function greyed(html, may) {
  let grey = false;
  const out = html.replace(/<form\b[^>]*>[^]*?<\/form>/g, (form) => {
    const action = form.match(/^<form\b[^>]*\baction="([^"?#]*)/)?.[1];
    if (!action || !/^<form\b[^>]*\bmethod="post"/.test(form) || may(action, form)) return form;
    grey = true;
    return form.replace(CONTROL, '<$1 disabled');
  });
  return { html: out, grey };
}
// a part of a page with every control grey
export const greyFields = (html) => html.replace(CONTROL, '<$1 disabled');
const hint = (k) => `<p class="hint grey">${HINT[k]}</p>`;

// The finished page of a client: the controls of every form that is not the client's are disabled
export function forClient(html) {
  const r = greyed(html, clientMay);
  return r.html.replace(SCRIPTS, '') + (r.grey ? hint('CLIENT') : '');
}

// The finished page of an owner or a CPA. rights: { holder, cpaDoes, suspended, reader } of this person in the company shown
export function forRights(html, { holder = true, cpaDoes = false, suspended = false, reader = false } = {}) {
  let out = html;
  const said = [];
  const step = (on, k, may) => {
    if (!on) return;
    const r = greyed(out, may);
    if (r.grey) { out = r.html.replace(SCRIPTS, ''); said.push(hint(k)); }
  };
  if (reader) {
    step(true, 'READER', (a) => READER.has(a));
    return out + said.join('');
  }
  step(suspended, 'SUSPENDED', (a) => SUSPENDED.has(a));
  step(!holder, 'HOLDER', (a) => !HOLDER.has(a));
  // a closed year is opened again by whoever closed it or by the owner, so that form stays
  step(cpaDoes, 'CPA', (a, form) => !(CPA.has(a) || (a === '/app/papers/lock' && /name="act" value="LOCK"/.test(form))));
  return out + said.join('');
}
