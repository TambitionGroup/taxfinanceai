// The files of the bank in the formats OFX, QBO and QFX on the page Bank lines (TFAI-DEC-NEXT-007; R-268; F-507, F-509): a file that waits for an answer or was stopped,
// with its figures and the steps a person has, and the list of the files that were taken over. The database reads and compares; nothing of a stopped file is stored.
import { UUID_RE, escapeHtml as e } from './util.js';
import { icon, unknown, when } from './look.js';
import { data, get, hidden, minor } from './invoice_view.js';
import { BANK_FILE_STEPS } from './role_view.js';
import { formTools, kept, link } from './trade_view.js';
import { sumsHtml } from './paper_view.js';
import { settleRefusal } from './settle_view.js';
import { reasonField } from './entry_form.js';
import { driveFile } from './files_view.js';

const WHY = { ACCOUNT_NONE: 'No account of the company has the number that stands in the file. Choose the account to which the file belongs.', ACCOUNT_SEVERAL: 'Several accounts fit this file. Choose the right one.', CARD_BALANCE: 'The file does not say on which side the balance of the card stands.',
  FORMAT: 'The content is not a statement in the format OFX, QBO or QFX.', INVESTMENT: 'The file is of an investment account. Upload the statement of this account as PDF.', SEVERAL_ACCOUNTS: 'The file holds several accounts. Download one file for each account.', TOO_MANY: 'The file holds more than 5,000 lines. Download a shorter period.',
  NO_CURRENCY: 'The file names no currency.', NO_BALANCE: 'The file has no closing balance, so its lines cannot be checked. Download it again, or use the statement as CSV or PDF.', LINE: 'A line of the file cannot be read.', EMPTY: 'The file holds no line.',
  INSIDE: 'A statement that is here already covers these days and does not show these lines.', AROUND: 'The file has new lines before and after a statement that is here already. Download the days before it and the days after it as two files.',
  SAME_DAY: 'The file has new lines of one day only, and a statement that is here already covers this day. Download a file that reaches beyond this day.', YEAR_CLOSED: 'The fiscal year of these days is closed.', BALANCE_DAY: 'The closing balance of the file is not the one of its last line. Download the file up to the present day.',
  BALANCE: 'The closing balance does not follow from the lines of the file.', NEXT_BALANCE: 'The statement that follows does not begin with the closing balance of this file.', REFUSED: 'The file could not be taken over.' };
const FROM = { SETTINGS: 'Opening balance of the settings', STATEMENT: 'Closing balance of the statement before it', FILE: 'Opening balance' };
const DONE = { TAKEN: 'The file is taken over. Its lines wait for the confirmation.', REPEATED: 'Every line of the file is here already. Nothing was added.', SET_ASIDE: 'The file is set aside. None of its lines counts.' };
// what no second attempt can change: the content of the file itself
const CONTENT = new Set(['FORMAT', 'INVESTMENT', 'SEVERAL_ACCOUNTS', 'TOO_MANY', 'NO_CURRENCY', 'NO_BALANCE', 'LINE']);
export const bankFileLabels = () => [WHY, FROM, DONE].flatMap((x) => Object.values(x));
export const bankFileRefusal = (r) => (r?.code === 'E-NOT-FOUND' ? 'this file is not there' : settleRefusal(r));

const whyOf = (f) => (f.reason === 'CURRENCY' ? `The file is in ${f.figures.currency}, the account in ${f.figures.account_currency}.` : WHY[f.reason] ?? unknown(f.reason));
// the figures that made it stop
function figuresHtml(f) {
  const g = f.figures ?? {};
  const m = (n) => minor(n, f.currency);
  const sums = (rows) => `<dl class="sums">${sumsHtml(rows)}</dl>`;
  if (f.reason === 'BALANCE') return sums([[FROM[g.opening_from] ?? FROM.FILE, m(g.opening)], ['New lines of the file', m(g.sum)], ['Calculated closing balance', m(g.computed)], ['Closing balance of the file', m(g.closing)], ['Amount of the difference', m(g.difference), 'total']]);
  if (f.reason === 'NEXT_BALANCE') return sums([['Closing balance of the file', m(g.closing)], [`Opening balance on ${g.next_day}`, m(g.next)], ['Amount of the difference', m(g.difference), 'total']]);
  if (f.reason === 'CARD_BALANCE') return sums([['Balance of the file', m(g.balance)]]);
  if (f.reason === 'INSIDE') return `<table><tr><th>Date</th><th>Text</th><th class="num">Amount</th></tr>${(g.rows ?? []).map((x) => `<tr><td>${e(x.day)}</td><td>${data(x.says ?? '')}</td><td class="num" translate="no">${m(x.minor)}</td></tr>`).join('')}</table>${Number(g.count) > (g.rows ?? []).length ? `<p class="hint">${e(g.count)} lines in total.</p>` : ''}`;
  if (f.reason === 'AROUND') return `<p><span>Statement from ${e(g.between_from)} to ${e(g.between_to)}</span></p>`;
  if (g.day) return `<p><span>Day</span> <span translate="no">${e(g.day)}</span></p>`;
  if (g.line) return `<p><span>Line ${e(g.line)}</span></p>`;
  if (g.code) return `<p>${e(unknown(g.code))}</p>`;
  return '';
}
const aboutOf = (f) => [f.account ?? (f.last4 ? `**** ${f.last4}` : ''), f.currency].filter(Boolean).map(data).join(' ') + (f.from ? ` <span>${e(f.from)} to ${e(f.to)}</span>` : '') + (Number(f.count) ? ` <span>${Number(f.count) === 1 ? '1 line' : `${Number(f.count)} lines`}</span>` : '');
const nameOf = (r, f) => { const x = r.originals?.[f.source_id]; return x ? driveFile(x.file_id, x.name) : data(f.name ?? ''); };

function openHtml(ctx, r, f) {
  const mine = ctx.typed?.source === f.source_id ? ctx.typed : null;
  const form = (action, body, more = '') => `<form method="post" action="/app/bankfiles/${action}"${more}>${ctx.head}${hidden('source_id', f.source_id)}${hidden('version_no', f.version_no)}${body}</form>`;
  const steps = [];
  if (f.accounts) {
    const t = formTools(mine?.form === 'account' ? mine : null, {}, `file-${f.source_id}-`);
    const on = t.was('account');
    steps.push(f.accounts.length ? form('account', `<div class="fields">${t.wrap('account', 'Account', `<select ${t.attrs('account')}><option value="">Choose the account of the money</option>${f.accounts.map((a) => `<option value="${e(a.id)}" translate="no"${a.id === on ? ' selected' : ''}>${e([a.name, a.last4 && `**** ${a.last4}`, a.currency].filter(Boolean).join(' '))}</option>`).join('')}</select>`)}</div><div class="row"><button>${icon('yes')}Take the file over</button></div>`, ' novalidate')
      : `<p>The company has no account of this kind in this currency. Add it in the settings; then read the file again.</p><p class="row">${link(`/app/c/${e(ctx.cid)}/settings`, 'Open the settings', 'settings')}</p>`);
  }
  if (f.reason === 'CARD_BALANCE') steps.push(`<p>Is this amount owed to the bank, or does the bank owe it to the company?</p><div class="row acts">${form('owed', `<button>${icon('yes')}The company owes it</button>`)}${form('credit', `<button class="quiet">${icon('yes')}The bank owes it</button>`)}</div>`);
  else if (!CONTENT.has(f.reason) && !f.accounts?.length) steps.push(form('again', `<div class="row"><button class="quiet">${icon('refresh')}Read the file again</button></div>`));
  const t = formTools(mine?.form === 'aside' ? mine : null, {}, `aside-${f.source_id}-`);
  steps.push(`<details class="part"${mine?.form === 'aside' ? ' open' : ''}><summary>Set the file aside</summary><p>None of its lines counts, and it leaves this list. It can be read again later.</p>${form('aside', `<div class="fields">${reasonField(t, t.was('reason'))}</div><div class="row"><button class="quiet">${icon('no')}Set the file aside</button></div>`, ' data-form novalidate')}</details>`);
  return `<section class="notice warn same" id="file-${e(f.source_id)}"><h3>${nameOf(r, f)}</h3><p>${aboutOf(f)}</p><p><strong>${e(whyOf(f))}</strong></p>${figuresHtml(f)}${steps.join('')}</section>`;
}
function doneHtml(ctx, r, f) {
  const g = f.figures ?? {};
  const [fresh, old] = [Number(g.new ?? 0), Number(g.repeated ?? 0)];
  const says = f.state === 'SET_ASIDE' ? `<span class="state">Set aside</span> ${data(f.note ?? '')}` : f.state === 'REPEATED' ? '<span>Every line was here already.</span>'
    : `<span>${fresh === 1 ? '1 new line.' : `${fresh} new lines.`}</span>${old ? ` <span>${old === 1 ? '1 line was here already.' : `${old} lines were here already.`}</span>` : ''}`;
  const more = f.state === 'SET_ASIDE' ? `<form method="post" action="/app/bankfiles/again">${ctx.head}${hidden('source_id', f.source_id)}${hidden('version_no', f.version_no)}<button class="quiet">${icon('refresh')}Read the file again</button></form>` : f.statement_id ? `<a href="${ctx.at}?statement=${e(f.statement_id)}">Open the statement</a>` : '';
  return `<li><div>${nameOf(r, f)} ${aboutOf(f)}<br>${says} <small>${e(when(f.at))}</small></div>${more}</li>`;
}
// ctx: { cid, at (the page), head (the hidden fields of a form), typed }; r: line_confirm_list
export function filesHtml(ctx, r) {
  const files = r.files ?? [];
  const open = files.filter((f) => ['WAITING', 'STOPPED'].includes(f.state));
  const done = files.filter((f) => !['WAITING', 'STOPPED'].includes(f.state));
  return (open.length ? `<section id="files"><h2>Files of the bank that need an answer</h2><p>None of their lines is stored.</p>${open.map((f) => openHtml(ctx, r, f)).join('')}</section><script type="module" src="/app/assets/form.js"></script>` : '')
    + (done.length ? `<details class="part" id="files-taken"><summary>${done.length === 1 ? 'One file of the bank was read' : `${done.length} files of the bank were read`}</summary><ul class="files">${done.map((f) => doneHtml(ctx, r, f)).join('')}</ul></details>` : '');
}

// deps.call: one tool of K3. The answer names what is shown on the page that follows
export async function bankFilePost(action, form, cid, { call }) {
  if (!BANK_FILE_STEPS.includes(action)) return null;
  const source = get(form, 'source_id');
  if (!UUID_RE.test(source)) return { ok: false, text: `Nothing was done: ${bankFileRefusal({ code: 'E-NOT-FOUND' })}.` };
  const account = get(form, 'account');
  const r = await call('bank_files_do', { company_id: cid, action: action.toUpperCase(), source_id: source, ...(/^[0-9]{1,6}$/.test(get(form, 'version_no')) ? { version_no: Number(get(form, 'version_no')) } : {}), ...(action === 'account' && UUID_RE.test(account) ? { account_id: account } : {}), ...(action === 'aside' ? { reason: get(form, 'reason') } : {}) });
  if (r.ok) return DONE[r.outcome] ? { ok: true, text: DONE[r.outcome] } : { ok: false, text: 'The file is not taken over. The reason stands beside it.' };
  return { ok: false, text: `Nothing was done: ${bankFileRefusal(r)}.`, typed: { source, form: action, values: kept(form), faults: r.faults ?? [] } };
}
