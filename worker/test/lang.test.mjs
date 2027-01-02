// OD-072, OD-110: the web views in English or Simplified Chinese, one at a time, and the Kai typeface of the Chinese.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { LANGS, formsScript, langOf, localize, makeTranslator } from '../src/lang.js';
import { ZH, ZH_FORMS } from '../src/zh.js';
import { SIMPLIFIED, ZHT } from '../src/zht.js';
import { KAIT_CHARS, KAI_CHARS } from '../src/kai_fonts.js';
import { FIELD_RULES } from '../src/field_rules.js';
import { LOOKS, frame } from '../src/look.js';
import { costLabels, costRefusal } from '../src/costs_view.js';
import { gstLabels, gstRefusal } from '../src/gst_view.js';
import { registerLabels, registerRefusal } from '../src/register_view.js';
import { cpaLabels, cpaRefusal } from '../src/cpa_view.js';
import { taskLabels, taskRefusal } from '../src/task_view.js';
import { logLabels } from '../src/log_view.js';
import { calendarLabels, calendarRefusal } from '../src/calendar_view.js';
import { invoiceLabels, invoiceRefusal } from '../src/invoice_view.js';
import { ratesLabels, ratesRefusal } from '../src/rates_view.js';
import { payrollLabels, payrollRefusal } from '../src/payroll_view.js';
import { ledgerLabels } from '../src/ledger_view.js';
import { recLabels } from '../src/rec_view.js';
import { settingsCheck } from '../src/settings_check.js';
import { readFileSync, readdirSync } from 'node:fs';
import { untranslated } from './chinese.mjs';

test('the language is the button pressed, else the first language of the browser, else English', () => {
  assert.deepEqual([langOf('zh', 'en'), langOf('en', 'zh-CN'), langOf('', 'zh-CN,en;q=0.8'), langOf('', 'en-CA,zh;q=0.5'), langOf('constructor', ''), langOf(null, null)],
    ['zh', 'en', 'zh', 'en', 'en', 'en']);
  assert.deepEqual([langOf('zht', 'en'), langOf('', 'zh-TW,en;q=0.5'), langOf('', 'zh-Hant-CA'), langOf('', 'zh-HK'), langOf('', 'zh-Hans-CN'), langOf('en', 'zh-TW')], ['zht', 'zht', 'zht', 'zht', 'zh', 'en']);
});

test('an entry keeps the data of its text, and a text without an entry stays whole', () => {
  const t = makeTranslator({ 'Version {n1}: {w1}.': '第 {n1} 版：{w1}。', saved: '已保存', lost: '丢失', '{n1} of {n2} done': '{n2} 中 {n1}', 'Hello {v1}': '您好 {v1}' });
  assert.equal(t('Version 3: saved.'), '第 3 版：已保存。');
  assert.equal(t('Version 3: saved, lost.'), '第 3 版：已保存、丢失。');
  assert.equal(t('Version 3: unknown.'), null, 'never half of each language');
  assert.equal(t('2 of 1,150.00 done'), '1,150.00 中 2');
  assert.equal(t('Hello $& {n1}'), '您好 $& {n1}', 'data is never read as a pattern');
  // a reason of the database stands in a longer sentence without its own full stop
  const s = makeTranslator({ 'Not changed: {w1}.': '未更改：{w1}。', 'Choose an account.': '请选择账户。', 'At most {n1} files.': '最多 {n1} 个文件。' });
  assert.deepEqual([s('Not changed: Choose an account.'), s('Not changed: At most 20 files.'), s('Not changed: Choose a day.'), s('Choose an account')], ['未更改：请选择账户。', '未更改：最多 20 个文件。', null, null]);
});

test('a page in Chinese keeps names, codes, hidden values and scripts, and gains no markup', () => {
  const html = '<title>Home</title><h1 translate="no">Home</h1><p>Home</p><code>Home</code><input type="hidden" name="Home" value="Home"><input placeholder="Your question">'
    + '<p translate="no">Home <b>Home</b></p><p>Accepted, &lt;img src=x&gt;.</p><a title="Home">Leave it for now</a><script>Home</script><p>F-010: &lt;b&gt;</p>';
  assert.equal(localize(html, 'en'), html);
  assert.equal(localize(html, 'zh'), '<title>首页</title><h1 translate="no">Home</h1><p>首页</p><code>Home</code><input type="hidden" name="Home" value="Home"><input placeholder="您的问题">'
    + '<p translate="no">Home <b>Home</b></p><p>Accepted, &lt;img src=x&gt;.</p><a title="首页">先放一放</a><script>Home</script><p>F-010：&lt;b&gt;</p>');
  assert.equal(localize('<optgroup label="Costs"><option translate="no">Costs</option></optgroup>', 'zh'), `<optgroup label="${ZH.Costs}"><option translate="no">Costs</option></optgroup>`, 'the name of a group of choices');
  const v = localize('<p>Activated: x</p><p>The set-up was not completed. Set up the company again (reference &lt;script&gt;&amp;).</p>', 'zh');
  assert.ok(v.includes('&lt;script&gt;&amp;') && !v.includes('<script>'), v);
});

// 21.5: Traditional Chinese has its own texts; tools/build_zht.py makes them, and this names what it was not run for
test('the Traditional pages have every text and no Simplified character', () => {
  const left = [];
  const simple = new Set(SIMPLIFIED);
  assert.ok(simple.size > 300, String(simple.size));
  for (const zh of new Set([...Object.values(ZH), ...Object.values(ZH_FORMS)])) if ([...(ZHT[zh] ?? zh)].some((c) => simple.has(c))) left.push(zh);
  assert.deepEqual(left, [], 'run tools/build_zht.py, then tools/build_kai_font.py');
  assert.equal(localize('<p>Settings</p><p translate="no">公司设置</p>', 'zht'), '<p>公司設定</p><p translate="no">公司设置</p>', 'data stay as they are');
  assert.ok(formsScript('zht') !== formsScript('zh'));
});

test('every entry names the same holes in both languages', () => {
  const holes = (s) => (s.match(/\{[vndcw][0-9]\}/g) ?? []).sort().join();
  for (const [zh, t] of Object.entries(ZHT)) assert.equal(holes(t), holes(zh), zh);
  for (const [en, zh] of Object.entries(ZH)) assert.equal(holes(zh), holes(en), en);
});

test('every Chinese character of the pages is in the typeface (else run tools/build_kai_font.py)', () => {
  const have = new Set(KAI_CHARS);
  const text = Object.values(ZH).join('');
  const more = new Set(KAIT_CHARS);
  assert.deepEqual([...new Set(Object.values(ZHT).join('') + Object.values(LANGS).flat().join(''))].filter((c) => /[\u3001-\u303f\u4e00-\u9fff\uff00-\uffef]/.test(c) && !have.has(c) && !more.has(c)), []);
  assert.deepEqual([...new Set(text)].filter((c) => /[\u3001-\u303f\u4e00-\u9fff\uff00-\uffef]/.test(c) && !have.has(c)), []);
});

test('every message of the forms has its Chinese in the browser too', () => {
  const t = makeTranslator(ZH_FORMS);
  const left = Object.entries(FIELD_RULES.rules).flatMap(([id, r]) => [r.message, `${id}: ${r.message}`]).filter((m) => m && t(m) === null);
  assert.deepEqual(left, []);
  const bad = { 'company/F-010': '', 'company/F-013': '12345', 'company/F-020': 'M5V', 'company/F-016': '2999-01-01', 'tax/F-014': 'RC1', 'fiscal/F-050': '02', 'fiscal/F-051': '31' };
  const r = settingsCheck(bad, { known: [] });
  for (const s of Object.values(r.state)) if (s?.text) assert.notEqual(t(s.text), null, s.text);
  new Function(`return () => { ${formsScript()} }`);  // it parses
});

test('every title of a report has its Chinese', () => {
  const t = makeTranslator(ZH);
  const dir = new URL('../../banking/sql/', import.meta.url);
  const titles = new Set(readdirSync(dir).filter((f) => !f.includes('reverse')).flatMap((f) => [...readFileSync(new URL(f, dir), 'utf8').matchAll(/\('[A-Z0-9_]+', '[0-9]*', '([^']+)', '(?:[0-9]{2}-|\/)/g)].map((x) => x[1])));
  assert.ok(titles.size > 30, String(titles.size));
  assert.deepEqual([...titles].filter((x) => t(x) === null), []);
});

test('the frame has the three language buttons, each in its own language, and one language at a time', () => {
  for (const lang of ['en', 'zh', 'zht']) {
    const html = localize(frame('Settings', '<p>Home</p>', { csrf: 'c', lang, view: 'settings', here: '/app/', look: '1' }), lang);
    assert.ok(html.includes(`<html lang="${LANGS[lang][1]}">`));
    assert.deepEqual([...html.matchAll(/name="lang" value="(\w+)" lang="[\w-]+" aria-pressed="(\w+)"/g)].map((m) => m.slice(1)), [['en', String(lang === 'en')], ['zh', String(lang === 'zh')], ['zht', String(lang === 'zht')]]);
    assert.ok(html.includes('English') && html.includes('简体') && html.includes('繁體'));
    assert.deepEqual([html.includes('首页</p>'), html.includes('首頁</p>')], [lang === 'zh', lang === 'zht']);
    assert.deepEqual([html.includes('/app/assets/zh.js'), html.includes('/app/assets/zht.js')], [lang === 'zh', lang === 'zht']);
    for (const l of Object.values(LOOKS)) assert.equal(html.includes(l.name), lang === 'en', l.name);
  }
});

test('every label of every view has its Chinese', async () => {
  const t = makeTranslator(ZH);
  let n = 0;
  for (const f of readdirSync(new URL('../src/', import.meta.url)).filter((x) => /^(web|look|lang|.*_view)\.js$/.test(x))) {
    for (const [name, of] of Object.entries(await import(`../src/${f}`)).filter(([k]) => k.endsWith('Labels'))) {
      assert.deepEqual(of().filter((x) => typeof x === 'string' && t(x) === null), [], `${f} ${name}`);
      n += 1;
    }
  }
  assert.ok(n >= 19, String(n));
});

test('every label and every refusal of the Payroll pages has its Chinese, with its details', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(payrollLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-SIN' }, { code: 'E-INPUT-MISSING', field: 'rate' }, { code: 'E-INPUT-NUMBER', field: 'vacation_percent', min: 4, max: 100 }, { code: 'E-PAYROLL-FINAL', employees: ['E001', 'E002'] },
    { code: 'E-PAYROLL-HOLIDAY-BASE', employee: 'E001', holiday: 'Family Day' }, { code: 'E-PAYROLL-OPENING', employee: 'E001', final_until: '2027-01-22' }, { code: 'E-TIMESHEET', findings: [{ code: 'DOUBLE_DAY', date: '2027-01-04' }, { code: 'NO_HOURS' }] }]) {
    const zh = t(`Not done: ${payrollRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh), `${payrollRefusal(r)} -> ${zh}`);
  }
  assert.equal(t('124th edition, effective January 1, 2027: not confirmed'), '第 124 版，2027 年 1 月 1 日生效：未确认');
});

test('every label and every refusal of the page of the exchange rates has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(ratesLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-INPUT', field: 'rate' }, { code: 'E-INPUT-TEXT', field: 'source' }, { code: 'E-NOT-FOUND', field: 'day' }, { code: 'E-YEAR-LOCKED' }]) assert.ok(t(`Not done: ${ratesRefusal(r)}.`), r.code);
});

test('every label and every refusal of the Invoices page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(invoiceLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-INVOICE-ACCOUNT', field: 'other_account' }, { code: 'E-INPUT-NUMBER', field: 'percent' }, { code: 'E-STATE-TRANSITION' }, { code: 'E-OUTPUT-YEAR' }]) {
    const zh = t(`Not done: ${invoiceRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh), `${invoiceRefusal(r)} -> ${zh}`);
  }
});

test('every label of the page Ledger and comparison has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual([...ledgerLabels(), ...recLabels()].filter((x) => t(x) === null), []);
});

test('every label and every refusal of the page Office and vehicle has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(costLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-INPUT-NUMBER', field: 'areas', row: 2 }, { code: 'E-OFFICE-UNIT', field: 'areas', row: 1 }, { code: 'E-MILEAGE', field: 'source_id' }, { code: 'E-COST-NOTHING', field: 'months' }, { code: 'E-OUTPUT-YEAR' }]) {
    const zh = t(`Not done: ${costRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh.replace(/Claude|ChatGPT/g, '')), `${costRefusal(r)} -> ${zh}`);
  }
});

test('every label and every refusal of the GST/HST page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(gstLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-GST-LINE-USED', field: 'line_id', row: 2 }, { code: 'E-GST-NO-DRAFT', field: 'period_end', row: 1 }, { code: 'E-GST-EXCLUDED', field: 'not_excluded' }, { code: 'E-INPUT-AMOUNT', field: 'amount' }, { code: 'E-GST-SETTINGS' }]) {
    const zh = t(`Not done: ${gstRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh.replace(/Claude|ChatGPT/g, '')), `${gstRefusal(r)} -> ${zh}`);
  }
});

test('every label and every refusal of the Calendar page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(calendarLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-CALENDAR-STATE', field: 'deadline_id' }, { code: 'E-SETTINGS-NOT-ACCEPTED', field: 'settings' }, { code: 'E-INPUT', field: 'remind_days' }, { code: 'E-INPUT-TEXT', field: 'reason' }]) {
    const zh = t(`Not done: ${calendarRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh.replace(/Claude|ChatGPT/g, '')), `${calendarRefusal(r)} -> ${zh}`);
  }
});

test('every label and every refusal of the Registers page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(registerLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-REGISTER-RULE', rule: 'PAIR', field: 'taken_day', row: 1 }, { code: 'E-REGISTER-RULE', rule: 'ACCOUNT_USED', field: 'account', row: 2 }, { code: 'E-REGISTER-FIELD', field: 'name', row: 1 }, { code: 'E-INPUT', field: 'boxes', box: '99', row: 1 }, { code: 'E-INPUT-AMOUNT', field: 'cost', row: 3 },
    { code: 'E-INPUT-TEXT', field: 'reason', row: 1 }, { code: 'E-NOT-FOUND', field: 'source_id', row: 1 }, { code: 'NOTHING' }, { code: 'E-OUTPUT-YEAR' }]) {
    const zh = t(`Not done: ${registerRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh), `${registerRefusal(r)} -> ${zh}`);
  }
});

test('every label and every refusal of the CPA page has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(cpaLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-PACKAGE-YEAR' }, { code: 'E-PACKAGE-EMPTY' }, { code: 'E-OUTPUT-YEAR', field: 'fiscal_year' }, { code: 'E-COMPANY-ARCHIVED' }]) {
    const zh = t(`Not done: ${cpaRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh), `${cpaRefusal(r)} -> ${zh}`);
  }
  for (const r of [{ code: 'E-REGISTER-RULE', rule: 'NOT_A_YEAR_END', field: 'year_end', row: 1 }, { code: 'E-REGISTER-RULE', rule: 'ABOVE_LIMIT', field: 'limit', row: 1 }, { code: 'E-REGISTER-RULE', rule: 'CODE_FORM', field: 'code', row: 1 }]) assert.ok(t(`Not done: ${registerRefusal(r)}.`), registerRefusal(r));
});

test('every label and every refusal of the page AI tasks has its Chinese', () => {
  const t = makeTranslator(ZH);
  assert.deepEqual(taskLabels().filter((x) => t(x) === null), []);
  assert.deepEqual(logLabels().filter((x) => t(x) === null), []);
  for (const r of [{ code: 'E-TASK-STALE', reason: 'VERSION' }, { code: 'E-TASK-STALE', reason: 'TIMED_OUT' }, { code: 'E-BUDGET', reason: 'RETRIES' }, { code: 'E-INPUT-TEXT', field: 'evidence' }, { code: 'E-SKILL-TEST' }, { code: 'E-VER-STALE' }, { code: 'E-COMPANY-ARCHIVED' }]) {
    const zh = t(`Not done: ${taskRefusal(r)}.`);
    assert.ok(zh && !/[a-z]{3}/.test(zh), `${taskRefusal(r)} -> ${zh}`);
  }
});

// Each view module names its words with a function that ends in "Labels"; a new module is found here by itself
test('every label of every view module has its Chinese', async () => {
  const t = makeTranslator(ZH);
  const left = [];
  let n = 0;
  for (const f of readdirSync(new URL('../src/', import.meta.url)).filter((x) => /^(lang|look|.*_view)\.js$/.test(x))) {
    for (const [name, labels] of Object.entries(await import(`../src/${f}`)).filter(([k]) => k.endsWith('Labels'))) {
      const all = labels().filter((x) => typeof x === 'string');
      n += all.length;
      left.push(...all.filter((x) => t(x) === null).map((x) => `${f} ${name}: ${x}`));
    }
  }
  assert.ok(n > 500, `${n} labels`);
  assert.deepEqual(left, []);
});
