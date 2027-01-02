// The reminder to a client by e-mail (Owner order of 2026-12-25). The agent sends it from the Owner's own account; its words are written
// here, in the client's language. An e-mail is read by others too: it names the company and the number of to-dos, no file, party or amount.
const TEXT = {
  en: (n, co, link) => ({ subject: `TaxFinanceAI: ${n} open ${n === 1 ? 'to-do' : 'to-dos'} for ${co}`,
    body: `Hello,\n\nYour CPA is waiting for your answer to ${n} ${n === 1 ? 'to-do' : 'to-dos'} for ${co}.\n\nPlease sign in with this Google account to view and answer ${n === 1 ? 'it' : 'them'}:\n${link}\n\n`
      + 'This message was sent automatically by TaxFinanceAI.' }),
  zht: (n, co, link) => ({ subject: `TaxFinanceAI：${co} 有 ${n} 項待辦`,
    body: `您好：\n\n${co} 有 ${n} 項待辦等待您處理。\n\n請使用此 Google 帳號登入，查看並回覆：\n${link}\n\n本郵件由 TaxFinanceAI 自動發送。` }),
  zh: (n, co, link) => ({ subject: `TaxFinanceAI：${co} 有 ${n} 项待办`,
    body: `您好：\n\n${co} 有 ${n} 项待办等待您处理。\n\n请使用此 Google 账号登录，查看并回复：\n${link}\n\n本邮件由 TaxFinanceAI 自动发送。` }),
};
export const reminder = ({ language, todos, company }, link) => (TEXT[language] ?? TEXT.en)(Number(todos), String(company ?? '').replace(/[\r\n]+/g, ' '), link);
