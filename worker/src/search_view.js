// The search of the menu (OD-182; R-240): a word typed in either language leads straight to the page or the part of a page where the matter is dealt
// with. It searches the areas and functions of the program, not the documents, and it runs in the page itself: nothing typed is sent, stored or logged.
// The labels stand in the page in the language of the user; the further words that lead to each entry come with page.js (SEARCH_WORDS).
import { icon } from './look.js';
import { escapeHtml as e } from './util.js';

// [key, label, page of the company or whole address, words, who: '' everybody, 'cpa' not a client, 'admin' the administrator]
const PLACES = [
  ['home', 'Home', '/app/', 'start overview what waits 首页 主页 首頁 開始 开始 待办 待辦'],
  ['decisions', 'Decisions', 'decisions', 'confirm approve proposal 决定 決定 批准 确认 確認'],
  ['confirm', 'Confirmation', 'confirm', 'exceptions problems questions to do todo 确认 確認 问题 問題 例外 异常 異常 待办 待辦'],
  ['inbox', 'Inbox', 'inbox', 'files documents new received accept reject 收件箱 文件 单据 單據 新到'],
  ['upload', 'Upload files', 'inbox#upload', 'add document send photo scan pdf receipt 上传 上傳 加文件 发票 發票 照片 扫描 掃描'],
  ['wave', 'Import the year', 'import', 'whole year import wave csv earlier year fiscal 导入 導入 匯入 全年 资料 資料 往年', 'cpa'],
  ['processed', 'Processed files', 'processed', 'filed archive original find document 已处理 已處理 原件 归档 歸檔'],
  ['rename', 'Rename earlier files', 'processed?view=rename', 'file name number amount invoice 改名 重命名 文件名', 'cpa'],
  ['banking', 'Banking', 'banking', 'bank account card credit investment statement balance missing 银行 銀行 账户 帳戶 对账单 對帳單 信用卡 投资 投資 余额 餘額'],
  ['lines', 'Confirm bank lines', 'bookkeeping#confirm', 'statement lines transactions category 交易 流水 明细 明細 分类 分類 确认 確認'],
  ['sales', 'Sales and payments', 'sales', 'income invoice customer revenue receivable money in issue write bill 销售 銷售 收入 发票 發票 开票 開票 客户 客戶 应收 應收'],
  ['newinvoice', 'New invoice', 'sales?new=1', 'write make issue bill customer 新发票 新發票 开发票 開發票 开票 開票'],
  ['quotes', 'Quotes', 'sales?kind=quotes', 'quote estimate offer proposal customer 报价 報價 估价 估價'],
  ['payments', 'Payments received', 'payments', 'payment received paid deposit credit refund receipt bank customer 收款 付款 订金 訂金 余额 餘額 退款 收据 收據'],
  ['new-payment', 'Record a payment', 'payments?new=payment', 'payment received record enter cheque e-transfer cash 记录 記錄 收款 登记 登記'],
  ['bad-debt', 'Write off an invoice', 'payments?new=writeoff', 'write off bad debt uncollectable unpaid lost 核销 核銷 坏账 壞帳 壞賬'],
  ['plans', 'Recurring invoices', 'sales?kind=plans', 'recurring repeat monthly retainer subscription invoice 定期 每月 重复 重複 发票 發票'],
  ['madeinvoices', 'Invoices from files', 'invoices?side=INCOME', 'income invoice pdf csv inbox issued elsewhere wave 文件 发票 發票 收入'],
  ['purchases', 'Purchases', 'invoices?side=EXPENSE', 'expense invoice bill supplier vendor cost payable receipt 采购 採購 支出 费用 費用 发票 發票 供应商 供應商 应付 應付 收据 收據'],
  ['match', 'Match invoices', 'match', 'invoice receipt bank statement line payment confirm one press reconcile 核对 核對 发票 發票 对账单 對帳單 匹配 确认 確認'],
  ['noinvoice', 'Purchases without an invoice', 'match?view=none', 'no invoice missing receipt add later 无发票 無發票 补 補 收据 收據'],
  ['mail', 'Invoices from e-mail', 'inbox#mail', 'gmail outlook hotmail mailbox label folder email 邮件 郵件 邮箱 郵箱', 'cpa'],
  ['customers', 'Customers', 'records?kind=customers', 'customer client buyer address contact add csv 客户 客戶 顾客 顧客 地址'],
  ['suppliers', 'Suppliers', 'records?kind=suppliers', 'supplier vendor payee t4a address 供应商 供應商 收款人'],
  ['products', 'Products and services', 'records?kind=products', 'item price list service 产品 產品 服务 服務 商品 价格 價格'],
  ['taxes', 'Sales taxes', 'records?kind=taxes', 'gst hst pst tax rate percent 税率 稅率 销售税 銷售稅 消费税 消費稅'],
  ['look', 'Look and texts', 'records?kind=look', 'invoice layout logo colour template reminder mail text 发票样式 發票樣式 标志 標誌 颜色 顏色 模板 提醒 邮件 郵件'],
  ['rates', 'Exchange rates', 'rates', 'usd currency foreign bank of canada fx 汇率 匯率 外币 外幣 美元', 'cpa'],
  ['bookkeeping', 'Bookkeeping', 'bookkeeping', 'journal entries books account categories 记账 記帳 分录 分錄 科目'],
  ['payroll', 'Payroll', 'payroll', 'salary wages employee pay cpp ei remittance 工资 工資 薪资 薪資 员工 員工 雇员 雇員 源扣'],
  ['payslips', 'Pay slips', 'payroll#periods', 'pay stub pay period 工资单 工資單'],
  ['timesheets', 'Timesheets', 'payroll#files', 'hours worked 工时 工時 时间表 時間表 考勤'],
  ['t4', 'T4 slips', 'payroll#reports', 't4 t4a summary slip employee year 税单 稅單 年末'],
  ['costs', 'Office and vehicle', 'costs', 'home office rent utilities car 办公室 辦公室 家庭办公 家庭辦公 车辆 車輛 租金'],
  ['mileage', 'Mileage', 'costs#mileage', 'kilometre km vehicle log trips 里程 公里 行车 行車'],
  ['cra', 'CRA', 'cra', 'canada revenue agency letter notice of assessment noa reassessment 税务局 稅務局 通知 评税 評稅 信件'],
  ['gst', 'GST/HST', 'gst', 'hst return sales tax input tax credit itc 消费税 消費稅 销售税 銷售稅 退税 退稅'],
  ['slips', 'Tax slips received', 'slips', 't3 t5 t5008 t4 slip original 税单 稅單 收到'],
  ['cpa', 'CPA area', 'cpa', 'accountant workpapers year end 会计师 會計師 工作底稿 工作稿 年结 年結'],
  ['trial', 'Trial balance', 'cpa#papers', 'balances accounts 试算表 試算表 试算 試算'],
  ['papers', 'CPA working papers', 'cpa#papers', 'worksheets schedules lead sheet 底稿 工作稿 明细表 明細表'],
  ['t2', 'T2 draft', 'cpa#set', 'corporate tax return form schedule gifi 报税 報稅 公司税 公司稅 报税表 報稅表 草稿'],
  ['instalments', 'Tax instalments', 'cpa#instalments', 'prepay quarterly 分期 预缴 預繳'],
  ['compared', 'Comparison with the filed return', 'cpa#compared', 'last year filed difference 去年 已申报 已申報 核对 核對 比较 比較'],
  ['earlier', 'Papers of an earlier year', 'cpa#earlier', 'other software last year t2 worksheet import 往年 去年 导入 導入 已报税 已報稅'],
  ['reports', 'Company reports', 'reports', 'balance sheet income statement profit loss download release 公司报表 公司報表 资产负债表 資產負債表 损益表 損益表 利润 利潤 下载 下載'],
  ['r-profit', 'Profit and loss', 'reports?report=PROFIT_LOSS', 'report income statement costs revenue pnl 报表 報表 损益表 損益表 利润 利潤 收入 费用 費用'],
  ['r-balance', 'Balance sheet', 'reports?report=BALANCE_SHEET', 'report assets liabilities equity 报表 報表 资产负债表 資產負債表 资产 資產 负债 負債'],
  ['r-cash', 'Cash flow', 'reports?report=CASH_FLOW', 'report money in out operating investing financing 报表 報表 现金流 現金流'],
  ['r-tax', 'Sales tax', 'reports?report=SALES_TAX', 'report gst hst owed collected paid 报表 報表 销售税 銷售稅 消费税 消費稅'],
  ['r-wages', 'Wages and taxes', 'reports?report=PAYROLL', 'report payroll summary cpp ei gross net t4 报表 報表 工资 工資 薪资 薪資 税 稅'],
  ['r-benefits', 'Benefits and deductions', 'reports?report=PAYROLL_BENEFITS', 'report payroll employee 报表 報表 福利 扣款 员工 員工'],
  ['r-lines', 'Tax lines', 'reports?report=TAX_LINES', 'report gifi schedule 100 125 code 报表 報表 代码 代碼'],
  ['r-customers', 'Income by customer', 'reports?report=INCOME_BY_CUSTOMER', 'report sales revenue client 报表 報表 客户 客戶 收入'],
  ['r-owed', 'Aged receivables', 'reports?report=AR_AGING', 'report overdue unpaid invoices owed customers 报表 報表 账龄 帳齡 賬齡 应收 應收 欠款'],
  ['r-credits', 'Customer credits', 'reports?report=CUSTOMER_CREDITS', 'report deposit overpaid 报表 報表 客户 客戶 余额 餘額 订金 訂金'],
  ['r-suppliers', 'Purchases by supplier', 'reports?report=PURCHASES_BY_VENDOR', 'report vendor expenses costs bills 报表 報表 供应商 供應商 采购 採購'],
  ['r-owing', 'Aged payables', 'reports?report=AP_AGING', 'report overdue unpaid bills owed suppliers 报表 報表 账龄 帳齡 賬齡 应付 應付 欠款'],
  ['r-accounts', 'Account balances', 'reports?report=ACCOUNT_BALANCES', 'report opening closing debit credit 报表 報表 账户 帳戶 余额 餘額'],
  ['r-trial', 'Trial balance of the books', 'reports?report=TRIAL_BALANCE', 'report debit credit accounts 报表 報表 试算表 試算表'],
  ['r-moves', 'Account transactions', 'reports?report=GL_DETAIL', 'report general ledger detail entries 报表 報表 总账 總帳 明细账 明細帳 明細賬 分录 分錄'],
  ['inside', 'Internal reports', 'reports?part=inside', 'report months costs customers cash forecast outlook unusual entries owner chart 内部报表 內部報表 月份 现金 現金 客户 客戶 异常 異常 图表 圖表'],
  ['dividends', 'Dividends', 'dividends', 'dividend plan resolution shareholder retained earnings payout limits 股息 分红 分紅 股东 股東 决议 決議 计划 計劃'],
  ['ledger', 'Ledger and comparison', 'ledger', 'wave general ledger reconcile reconciliation 账本 帳本 总账 總帳 核对 核對 对账 對帳'],
  ['settings', 'Settings', 'settings', 'company profile address number business 设置 設定 公司资料 公司資料 地址'],
  ['documents', 'Company documents', 'settings#documents', 'incorporation articles certificate registration minute book 公司文件 注册 註冊 执照 執照 章程 证书 證書'],
  ['accounts', 'Bank accounts in the settings', 'settings', 'account number add bank 银行账户 銀行帳戶 账号 帳號'],
  ['registers', 'Registers', 'registers', 'shareholder dividend loan fixed assets prepaid 登记 登記 股东 股東 分红 分紅 股息 贷款 貸款 固定资产 固定資產'],
  ['calendar', 'Calendar', 'calendar', 'deadline due date reminder 日历 日曆 截止 期限 到期 提醒'],
  ['people', 'People', 'people', 'access cpa user add remove rights 人员 人員 权限 權限 会计师 會計師 用户 用戶'],
  ['change', 'Change CPA', 'people#change', 'another accountant hand over 更换 更換 会计师 會計師 移交'],
  ['messages', 'Messages', 'messages', 'question answer write letter chat 消息 訊息 留言 提问 提問 回答'],
  ['tasks', 'AI tasks', 'tasks', 'assistant claude steps instructions 任务 任務 步骤 步驟 指令', 'cpa'],
  ['leave', 'Download everything and leave', 'leave', 'export end access archive zip 全部下载 全部下載 离开 離開 导出 導出'],
  ['reset', 'Reset, archive or delete', 'reset', 'remove company clear 重置 归档 歸檔 删除 刪除 清空', 'cpa'],
  ['clients', 'Companies and clients', '/app/clients', 'add company client user limit 公司 客户 客戶 新公司 添加', 'cpa'],
  ['overview', 'Overview', '/app/overview', 'all companies year-end order 总览 總覽 概览 概覽 所有公司', 'cpa'],
  ['aiuse', 'AI use', '/app/ai-use', 'cost limit allowance own key 用量 费用 費用 额度 額度 密钥 密鑰', 'cpa'],
  ['status', 'Status', '/app/status', 'backup system connection log 状态 狀態 备份 備份 日志 日誌'],
  ['device', 'App and notifications', '/app/device', 'install phone push notice 安装 安裝 手机 手機 通知 推送'],
  ['admin', 'Administration', '/app/admin', 'platform accounts storage registration limits 管理 平台 存储 儲存', 'admin'],
];
export const searchLabels = () => [...PLACES.map((x) => x[1]), 'Search for an area', 'Nothing found. Try another word.', 'Search'];
export const SEARCH_WORDS = Object.fromEntries(PLACES.map(([k, label, , words]) => [k, `${label.toLowerCase()} ${words}`]));

// the entries this user may open: a page that belongs to a company only when one is shown
export const placesOf = (ctx) => PLACES.filter(([, , to, , who]) => (to.startsWith('/') || ctx.company) && !(who === 'cpa' && ctx.client) && !(who === 'admin' && !ctx.admin))
  .map(([k, label, to]) => [k, label, to.startsWith('/') ? `${to}${ctx.company && ['home', 'status', 'clients'].includes(k) && !ctx.company.archived ? `?company=${ctx.company.id}` : ''}` : `/app/c/${ctx.company.id}/${to}`]);
export const searchHtml = (ctx) => `<div class="find" role="search">${icon('search')}<input type="search" data-find autocomplete="off" maxlength="60" aria-label="Search for an area" placeholder="Search" aria-keyshortcuts="/ Control+K">`
  + `<ul data-places hidden>${placesOf(ctx).map(([k, label, to]) => `<li hidden><a href="${e(to)}" data-k="${k}">${e(label)}</a></li>`).join('')}<li data-none hidden>Nothing found. Try another word.</li></ul></div>`;

// runs in the browser, inside page.js
export function bindSearch(doc, win, words) {
  const box = doc.querySelector('[data-find]');
  const list = doc.querySelector('[data-places]');
  if (!box || !list) return;
  const none = list.querySelector('[data-none]');
  const all = [...list.querySelectorAll('a[data-k]')];
  const flat = (t) => t.normalize('NFKC').toLowerCase().trim();
  const close = () => { list.hidden = true; };
  const find = () => {
    const typed = flat(box.value).split(/\s+/).filter(Boolean);
    const rank = (a) => {
      const label = flat(a.textContent);
      const text = `${label} ${words[a.dataset.k] ?? ''}`;
      if (!typed.every((w) => text.includes(w))) return 0;
      return label.startsWith(typed[0]) ? 3 : typed.every((w) => label.includes(w)) ? 2 : 1;
    };
    const hits = typed.length ? all.map((a, i) => [rank(a), i, a]).filter((x) => x[0]).sort((x, y) => y[0] - x[0] || x[1] - y[1]).slice(0, 9) : [];
    for (const a of all) a.parentElement.hidden = true;
    for (const [, , a] of hits) { a.parentElement.hidden = false; list.insertBefore(a.parentElement, none); }
    none.hidden = !typed.length || hits.length > 0;
    list.hidden = !typed.length;
    return hits.map((x) => x[2]);
  };
  const shown = () => (list.hidden ? [] : [...list.querySelectorAll('li:not([hidden]) a')]);
  const open = () => { const way = doc.getElementById('find-open'); if (way) way.checked = true; box.focus(); box.select(); };
  box.addEventListener('input', find);
  box.addEventListener('focus', find);
  box.addEventListener('keydown', (ev) => {
    if (ev.isComposing) return;  // Enter ends the choice of a Chinese word and opens nothing
    if (ev.key === 'Enter') { ev.preventDefault(); find()[0]?.click(); }
    if (ev.key === 'ArrowDown' && shown()[0]) { ev.preventDefault(); shown()[0].focus(); }
    if (ev.key === 'Escape') { box.value = ''; close(); }
  });
  list.addEventListener('keydown', (ev) => {
    const at = shown().indexOf(doc.activeElement);
    if (ev.key === 'ArrowDown') { ev.preventDefault(); shown()[at + 1]?.focus(); }
    if (ev.key === 'ArrowUp') { ev.preventDefault(); (shown()[at - 1] ?? box).focus(); }
    if (ev.key === 'Escape') { box.focus(); box.value = ''; close(); }
  });
  doc.getElementById('find-open')?.addEventListener('change', (ev) => { if (ev.target.checked) box.focus(); });
  doc.addEventListener('click', (ev) => { if (!ev.target.closest?.('.find')) close(); });
  doc.addEventListener('keydown', (ev) => {
    const typing = ev.target.matches?.('input, textarea, select');
    if ((ev.key === '/' && !typing && !ev.ctrlKey && !ev.metaKey && !ev.altKey) || (ev.key.toLowerCase() === 'k' && (ev.ctrlKey || ev.metaKey) && !ev.altKey && !ev.shiftKey)) { ev.preventDefault(); open(); }
  });
  win.addEventListener('pageshow', () => { box.value = ''; close(); });
}
