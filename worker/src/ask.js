// The question bar of the Home page (FSD 1.0 FU-81; OD-110). A question is answered by fixed rules from the same records
// the page shows. No AI model is asked (Owner decision of 2026-12-24): a question no rule covers is handed to the user's
// own AI assistant, as words to copy. The question is not stored and not logged.
import { accountsHtml, documentsHtml, goneOf, handover, missingHtml, plural, problemRows, turn } from './home_view.js';
import { pathText, valuesOf } from './settings_view.js';
import { icon, when } from './look.js';
import { escapeHtml as e } from './util.js';

export const CHIPS = [['waiting', 'What waits for me?'], ['missing', 'Which documents are missing?'], ['balances', 'How much is in the bank?'],
  ['documents', 'What arrived last?'], ['problems', 'What is wrong?'], ['add', 'How do I add a document?'], ['safe', 'Do you pay or file anything?'],
  ['backup', 'Is there a backup?']];

// the words of a question, English and Chinese, that lead to a rule; the first rule that fits answers
const RULES = [
  // spending, tax and advice need the ledger or a judgement: never guessed here
  [null, /\b(tax|t2|hst|gst|owe|deduct|dividend|salary|payroll|profit|revenue|spen[dt]|expense|why|should|compare)/i],
  [null, /税|分红|工资|薪|利润|收入|花了|花到|支出|费用|为什么|应该|建议|比较/],
  ['backup', /\bback(ed)?[ -]?up|备份/i],
  ['safe', /\b(pay|paid|post|file) (anything|something|for me)|付款|报税吗|过账|安全/i],
  ['add', /\b(add|upload|send|put|bring)\b.*\b(document|file|statement|invoice|receipt)|(怎么|如何|怎样).*(加|上传|放|交).*(文件|对账单|发票|收据)?/i],
  ['company', /\b(new|add|another|create)\b.*\bcompany|(新|加|再).*公司/i],
  ['missing', /\b(miss|lack|gap|not arrived|still need)|缺|少了|没到|没收到|还差/i],
  ['balances', /\b(balance|bank|account|cash|money|how much)|余额|银行|账户|多少钱|现金/i],
  ['documents', /\b(latest|last|new|recent|arrived|received)\b|最近|最新|新到|收到/i],
  ['problems', /\b(wrong|problem|error|exception|mismatch)|问题|不对|错|异常/i],
  ['fields', /\bsettings?\b|设置|资料/i],
  ['waiting', /\b(wait|to do|todo|next|now|today)|等我|待办|要做|下一步|今天/i],
];
const MONTH = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const CJK_MONTH = ['一', '二', '三', '四', '五', '六', '七', '八', '九', '十', '十一', '十二'];

// a month named in the question, 1 to 12, when it asks about a document of that month
export function monthOf(q) {
  if (!/statement|document|receiv|arriv|miss|对账单|文件|收到|到了|缺/i.test(q)) return null;
  const en = q.toLowerCase().match(/\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b/);
  if (en) return MONTH.indexOf(en[1]) + 1;
  const num = q.match(/([0-9]{1,2})\s*月/);
  if (num) return Number(num[1]) >= 1 && Number(num[1]) <= 12 ? Number(num[1]) : null;
  const zh = q.match(/(十[一二]|[一二三四五六七八九十])月/);
  return zh ? CJK_MONTH.indexOf(zh[1]) + 1 : null;
}

export function ruleOf(q) {
  if (monthOf(q)) return 'month';
  return (RULES.find(([, re]) => re.test(q)) ?? [null])[0];
}

const STATE = { RECEIVED: 'received', MISSING: 'missing', NOT_DUE: 'not due yet', DUPLICATE: 'received twice, to check', OVERLAP: 'overlaps another one, to check' };

// The answer to one question. c: the company; d, list: what the Home page read; x: { exceptions }
export function answer(key, text, { c, d, list, x }) {
  const cid = e(c.company_id);
  const at = `/app/c/${cid}`;
  const go = (href, label, ic) => `<div class="row"><a class="button quiet" href="${href}">${icon(ic)}${label}</a></div>`;
  const k = key === 'free' ? ruleOf(text) : key;
  if (k === 'waiting') {
    const mine = list.filter((m) => m.mine !== false);
    return mine.length ? turn(`${mine.length} ${plural(mine.length, 'thing waits', 'things wait')} for you.`,
      `<ol>${mine.map((m) => `<li><a href="/app/?company=${cid}&amp;on=${e(m.key)}">${e(m.title)}</a></li>`).join('')}</ol>`) : turn('Nothing waits for you.');
  }
  if (k === 'month') {
    const n = String(monthOf(text)).padStart(2, '0');
    const month = d.years.flatMap((y) => y.rows.flatMap((r) => r.months.map((m) => m.month))).filter((m) => m.slice(5) === n).sort().pop();
    const rows = month ? d.years.flatMap((y) => y.rows).map((r) => [r, r.months.find((m) => m.month === month)?.state]).filter(([, s]) => STATE[s]) : [];
    return rows.length ? turn(`The documents of ${month}:`, `<ul class="gone">${rows.map(([r, s]) => `<li><b${r.data ? ' translate="no"' : ''}>${e(r.name)}</b> <span>${STATE[s]}</span></li>`).join('')}</ul>`)
      : turn('No document is expected for that month.');
  }
  if (k === 'missing') {
    return d.years.some((y) => goneOf(y).length) ? turn('These documents have not arrived.', `${missingHtml(d.years)}${go(`${at}/inbox`, 'Open the Inbox page', 'inbox')}`)
      : turn('No document is missing.');
  }
  if (k === 'balances') {
    return d.accounts.length ? turn('The closing balances of the last statements:', `${accountsHtml(d.accounts)}<p>These are the balances printed on the statements, not the balances of today.</p>`)
      : turn('No account yet. Accounts are registered from the statements.');
  }
  if (k === 'documents') return d.docs.latest.length ? turn('The latest documents:', documentsHtml(d.docs)) : turn('No document yet.');
  if (k === 'problems') {
    const xs = x.exceptions?.exceptions ?? [];
    return xs.length ? turn(`${xs.length} ${plural(xs.length, 'problem is', 'problems are')} open.`, `${problemRows(xs)}${go(`${at}/confirm`, 'Open the page Confirmation', 'confirm')}`)
      : turn('No problem is open.');
  }
  if (k === 'fields') {
    const cur = d.st.pending ?? d.st.accepted;
    const missing = cur?.unresolved ?? [];
    return turn(!cur ? 'This company has no settings yet.' : missing.length ? 'These fields of the settings are empty:' : 'The settings are complete.',
      `${missing.length ? `<ul>${missing.map((p) => `<li>${e(pathText(p, valuesOf(cur.content)))}</li>`).join('')}</ul>` : ''}${go(`${at}/settings`, 'Open all settings', 'settings')}`);
  }
  if (k === 'backup') {
    return d.night_backup ? turn(`The last backup was made ${e(when(d.night_backup.completed_at))}.`, go('/app/status', 'Open the Status page', 'status'))
      : turn('No backup yet.', '<p>One is made every night once there is something to keep.</p>');
  }
  if (k === 'add') {
    return turn('Put it into the Inbox folder of this company in Google Drive.', '<p>A PDF or a picture is fine. The CPA reviews each file; an accepted file is copied to the folder Processed and read.</p>'
      + go(`${at}/inbox`, 'Open the Inbox page', 'inbox'));
  }
  if (k === 'company') {
    return d.client ? turn('The CPA adds a company.') : turn('Add it on the page Clients.', go('/app/clients', 'Open the page Clients', 'clients'));
  }
  if (k === 'safe') {
    return turn('Never.', '<p>I read, compare and propose. I never pay, never post to your ledger and never file a return. Nothing counts before you confirm it.</p>');
  }
  if (d.client) return turn('This question cannot be answered from the records shown here.', '<p>Please ask your CPA.</p>');
  return turn('This question cannot be answered from the records shown here.', `<p>Your AI assistant can look into your records and answer it. Give it these words:</p>${handover(`${c.legal_name} (TaxFinanceAI): ${text}`, true)}`);
}
