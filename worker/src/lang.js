// The language of the web views (OD-072, OD-077): English, Simplified or Traditional Chinese, one at a time. Every page is built in
// English; when the user chose Chinese, the finished page is translated once, here, on its way out, from the dictionary
// zh.js; zht.js holds the Traditional text of each Simplified one. Only whole texts of the dictionary change: a text node, or a title, aria-label, placeholder or label attribute. Data
// (names, documents, amounts, codes) has no entry and stays as it is; an element marked translate="no" is never read.
// A translated text is escaped again, so a dictionary entry can never add markup. Data in the database, tool names and
// logs stay English (OD-072).
import { ZH, ZH_FORMS } from './zh.js';
import { ZHT } from './zht.js';
import { escapeHtml } from './util.js';

export const LANGS = { en: ['English', 'en'], zh: ['简体', 'zh-Hans'], zht: ['繁體', 'zh-Hant'] };
// The user's choice; without one, the first language the browser asks for
export function langOf(choice, accept) {
  if (Object.hasOwn(LANGS, String(choice ?? ''))) return String(choice);
  const first = String(accept ?? '').match(/^\s*zh\b(?:-([a-z]+))?/i);
  return !first ? 'en' : /^(?:hant|tw|hk|mo)$/i.test(first[1] ?? '') ? 'zht' : 'zh';
}

// One text through a dictionary. A key is a whole text with holes: {v1} any data, {n1} a number, {d1} a date or time and
// {c1} a code are kept as they are; {w1} is a text (or a list of texts) with an entry of its own. The translation names
// the same holes in any order. A text whose {w} has no entry stays wholly English, never half of each. Self-contained:
// the page script of the forms runs the same code (formsScript).
export function makeTranslator(entries) {
  const HOLE = /\{([vndcw][0-9])\}/;
  const KIND = { v: '(.+?)', w: '(.+?)', n: '(-?[0-9](?:[0-9,.]*[0-9])?)', d: '([0-9]{4}(?:-[0-9]{2}){1,2}(?: [0-9]{2}:[0-9]{2})?)', c: '([A-Z]+[0-9]*-[A-Z0-9-]*[A-Z0-9])' };
  const exact = new Map();
  const patterns = [];
  for (const [en, zh] of Object.entries(entries)) {
    if (!HOLE.test(en)) {
      exact.set(en, zh);
      continue;
    }
    const parts = en.split(HOLE);  // literal, hole, literal, hole, literal ...
    const re = parts.map((x, i) => (i % 2 ? KIND[x[0]] : x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))).join('');
    patterns.push({ re: new RegExp(`^${re}$`, 's'), names: parts.filter((_, i) => i % 2), zh, first: parts[0],
      weight: parts.filter((_, i) => i % 2 === 0).join('').length });
  }
  patterns.sort((a, b) => b.weight - a.weight);  // the most exact entry first
  function text(t, depth) {
    if (exact.has(t)) return exact.get(t);
    if (t.length > 1500 || depth > 3) return null;
    for (const p of patterns) {
      const m = t.startsWith(p.first) ? t.match(p.re) : null;
      if (!m) continue;
      const by = {};
      p.names.forEach((n, i) => { by[n] = n[0] === 'w' ? list(m[i + 1], depth + 1) : m[i + 1]; });
      if (Object.values(by).includes(null)) continue;
      return p.zh.replace(/\{([vndcw][0-9])\}/g, (_, n) => by[n]);
    }
    return null;
  }
  // a place for words: one text, or several with commas between them; a bare code or number stays. A sentence stands there without its full stop
  function list(t, depth) {
    const whole = /^[A-Z0-9_.:-]+$/.test(t) && !exact.has(t) ? t : text(t, depth) ?? (/[.:]$/.test(t) ? null : text(`${t}.`, depth)?.replace(/。$/, '') ?? null);
    if (whole !== null || !t.includes(', ')) return whole;
    const parts = t.split(', ').map((x) => list(x, depth));
    return parts.includes(null) ? null : parts.join('、');
  }
  return (t) => text(t, 0);
}

// the same dictionary in Traditional Chinese; a text that reads the same in both stands only once
const traditional = (entries) => Object.fromEntries(Object.entries(entries).map(([en, zh]) => [en, ZHT[zh] ?? zh]));
const made = {};
const TRANSLATE = (t, lang) => (made[lang] ??= makeTranslator(lang === 'zht' ? traditional(ZH) : ZH))(t);
const CHINESE = new Set(['zh', 'zht']);
// one text that is not part of a page (a reminder, a notification)
export const textIn = (t, lang) => (CHINESE.has(lang) ? TRANSLATE(t, lang) ?? t : t);
const ENTITY = { '&rsaquo;': '\u203a', '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" };
const VOID = new Set(['area', 'base', 'br', 'col', 'hr', 'img', 'input', 'link', 'meta', 'source', 'wbr']);
const RAW = new Set(['script', 'style', 'code', 'pre', 'textarea']);  // what stands in a text area is somebody's text

// Step 6 (OD-168): the pages of a company whose files lie in the platform's Drive. The person has no Google Drive there, so the texts of the
// program name the storage of the platform and the page Inbox instead. Data of the company are not touched (translate="no").
const INSTEAD = { 'Put them into the Inbox folder of this company in Google Drive. Then press the button to read the Inbox again.': 'Upload them on the page Inbox.', 'Put them into the Inbox folder of this company in Google Drive.': 'Upload them on the page Inbox.', 'Put it into the Inbox folder of this company in Google Drive.': 'Upload it on the page Inbox.',
  'open it in Google Drive': 'open it', 'in Google Drive': 'in a window of its own', 'Open the original in Google Drive': 'Open the original', 'Open the Processed copy in Google Drive': 'Open the Processed copy', 'Google Drive folder': 'Storage folder',
  'No automation agent is bound to this company, so nothing can be written to Google Drive.': 'The storage of this company is not ready, so nothing can be written to it at present.',
  'The folders of the company in Google Drive are not known yet. Run the Inbox once.': 'The storage of this company is not ready, so nothing can be written to it at present.' };
export const storeLabels = () => Object.values(INSTEAD);
const STORAGE = { en: [/Google Drive/g, "the platform's storage"], zh: [/ ?Google Drive ?/g, '平台存储'], zht: [/ ?Google Drive ?/g, '平台儲存空間'] };
const swapped = (text, lang) => text.replace(...STORAGE[lang]);

// One escaped text of the page in Chinese, escaped; unchanged without an entry
function one(raw, lang, stored) {
  const m = raw.match(/^(\s*)([^]*?)(\s*)$/);
  if (!m[2]) return raw;
  if (stored) {
    const t = INSTEAD[m[2]] ?? m[2];
    if (!CHINESE.has(lang)) return m[1] + swapped(t, 'en') + m[3];
    return swapped(one(t, lang), lang);
  }
  const plain = m[2].replace(/&(?:amp|lt|gt|quot|#39|rsaquo);/g, (x) => ENTITY[x]).replace(/\s+/g, ' ');
  const zh = TRANSLATE(plain, lang);
  // Chinese sentences stand without a space between them
  return zh === null ? raw : escapeHtml(zh);
}

// The whole page in the user's language. seen(text) is told each text that has no entry (the tests list them).
export function localize(html, lang, seen, stored = false) {
  if (!CHINESE.has(lang) && !stored) return html;
  let skip = null;  // { name, depth } inside an element whose text is not read
  return html.split(/(<[^>]*>)/).map((part) => {
    if (!part) return part;
    if (part[0] !== '<') {
      if (skip) return part;
      const out = one(part, lang, stored);
      if (seen && out === part && /\S/.test(part)) seen(part.trim());
      return out;
    }
    const tag = part.match(/^<(\/?)([a-z][a-z0-9]*)/i);
    if (!tag) return part;
    const name = tag[2].toLowerCase();
    if (skip) {
      if (name === skip.name && !part.endsWith('/>')) skip.depth += tag[1] ? -1 : 1;
      if (skip.depth === 0) skip = null;
      return part;
    }
    if (tag[1]) return part;
    if ((RAW.has(name) || / translate="no"/.test(part)) && !VOID.has(name) && !part.endsWith('/>')) skip = { name, depth: 1 };
    if (/ translate="no"/.test(part)) return part;
    return part.replace(/ (title|aria-label|placeholder|label)="([^"]*)"/g, (_, a, v) => {
      const out = one(v, lang, stored);
      if (seen && out === v && v) seen(v);
      return ` ${a}="${out}"`;
    });
  }).join('');
}

// The page scripts write their messages in English at the field; this one puts each into Chinese before it is drawn
function bindFormTexts(translate) {
  const fix = (el) => {
    const zh = translate((el.textContent || '').trim());
    if (zh !== null && zh !== el.textContent) el.textContent = zh;
  };
  const watch = new MutationObserver((list) => {
    for (const m of list) {
      const el = m.target.nodeType === 1 ? m.target : m.target.parentElement;
      if (el && el.closest('.msg, #settings-count')) fix(el);
    }
  });
  watch.observe(document.body, { subtree: true, childList: true, characterData: true });
}
export function formsScript(lang = 'zh') {
  return `const __name = (f) => f;\n(${bindFormTexts.toString()})((${makeTranslator.toString()})(${JSON.stringify(lang === 'zht' ? traditional(ZH_FORMS) : ZH_FORMS)}));\n`;
}
