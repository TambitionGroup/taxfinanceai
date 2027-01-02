// What the pages of the program offer, and what they do in a real browser (tests/test_standard.py; criteria 5.37, 5.38 and 22.14). One call opens one group of all_pages.mjs:
// 1. every button, field, link and figure of every page, by its words and by where it leads, for the list of the standard;
// 2. the keyboard reaches each of them, and Enter on each link and button asks for the address that it names, or says what is missing (a form has a first button that is
//    hidden: Enter in a field then does what its main button does);
// 3. every page in three languages, three styles and three widths: nothing goes sideways, no text is cut off, covered or pale;
// 4. every field that the page script checks (field_script.js) is left empty and filled with something wrong: what is wrong stands beside it, in the language of the page.
// The functions between "in the page" and its end run in the browser and use nothing from outside. Synthetic values only.
import { writeFileSync } from 'node:fs';
import { ACCOUNT_STEPS, BANK_FILE_STEPS, BILL_STEPS, CHANGE_STEPS, DIVIDEND_STEPS, ENTRY_STEPS, INSIDE_STEPS, PAID_STEPS, SALE_STEPS, SETTLE_STEPS, YEAR_END_STEPS } from '../src/role_view.js';
import { FIELD_SAYS } from '../src/field_script.js';
import { textIn } from '../src/lang.js';
import { CID } from './trade_world.mjs';
import { GROUPS } from './all_pages.mjs';
import { browser, each, serve, sleep } from './chrome.mjs';

const PAGES = GROUPS[process.argv[3]];

// ---- in the page
// words: the text that the program itself says; what comes from the data is "…", a number is "#"
function collect() {
  const root = document.querySelector('main .body');
  const words = (el) => {
    if (!el) return '';
    if (el.closest('[translate="no"]')) return '…';
    const c = el.cloneNode(true);
    for (const x of c.querySelectorAll('svg,.vh,.msg,kbd,select,input,textarea')) x.remove();
    for (const x of c.querySelectorAll('[translate="no"]')) x.textContent = ' … ';
    return c.textContent.replace(/\d[\d,.:-]*/g, '#').replace(/\s+/g, ' ').trim();
  };
  const label = (el) => words(el) || el.getAttribute('aria-label') || el.getAttribute('title') || '';
  const field = (el) => {
    const named = [...el.labels ?? []].find((x) => !x.classList.contains('button'));  // a label drawn as a button only leads to the field
    const near = named?.querySelector('span,b') && el.type !== 'checkbox' && el.type !== 'radio' ? named.querySelector('span,b') : named;
    return words(near) || el.getAttribute('aria-label') || el.getAttribute('placeholder') || words(el.closest('fieldset')?.querySelector('legend')) || '';
  };
  const out = { buttons: [], fields: [], links: [], figures: [] };
  for (const el of root.querySelectorAll('button,input[type="submit"]')) {
    const form = el.type === 'submit' ? el.form : null;
    out.buttons.push({ says: label(el), to: form ? el.getAttribute('formaction') ?? form.getAttribute('action') ?? '' : '', method: form ? (el.getAttribute('formmethod') ?? form.getAttribute('method') ?? 'get').toLowerCase() : 'script',
      gives: el.name ? `${el.name}=${el.value}` : '', asks: form && (form.getAttribute('method') ?? 'get').toLowerCase() === 'get' ? [...new Set([...form.elements].map((x) => x.name).filter(Boolean))] : [] });
  }
  for (const el of root.querySelectorAll('input:not([type="hidden"]):not([type="submit"]),select,textarea')) out.fields.push({ name: el.name, says: field(el), to: el.form?.getAttribute('action') ?? '', check: el.dataset.check ?? '', type: el.type });
  for (const el of root.querySelectorAll('a[href]')) out.links.push({ says: label(el), to: el.getAttribute('href') });
  for (const table of root.querySelectorAll('table')) {
    const heads = [...(table.tHead?.rows ?? [...table.rows].filter((r) => r.querySelector('th') && !r.querySelector('td')))].at(-1);
    for (const tr of table.rows) for (const td of tr.cells) {
      if (!/^\(?-?[\d,]+\.\d\d\)?$/.test(td.textContent.trim())) continue;
      const a = td.querySelector('a[href]');
      out.figures.push({ column: words(heads?.cells[td.cellIndex]) || '-', to: a?.getAttribute('href') ?? '' });
    }
  }
  return out;
}
// marks what a person can reach and what a person can press; the parts that are shut are opened first
function mark() {
  const root = document.querySelector('main .body');
  for (const d of root.querySelectorAll('details')) d.open = true;
  const shown = (el) => el.checkVisibility({ visibilityProperty: true }) && el.getBoundingClientRect().width > 0 && !el.matches(':disabled');
  const all = [...root.querySelectorAll('a[href],button,input:not([type="hidden"]),select,textarea,summary')].filter(shown);
  const radio = new Set();
  const reach = all.filter((el) => {
    if (el.tabIndex < 0) return false;
    if (el.type !== 'radio') return true;
    const k = `${el.form?.getAttribute('action')}|${el.name}`;
    const on = [...(el.form ?? document).querySelectorAll(`input[type="radio"][name="${CSS.escape(el.name)}"]`)].find((x) => x.checked);
    if (radio.has(k) || (on && on !== el)) return false;
    radio.add(k);
    return true;
  });
  reach.forEach((el, i) => { el.dataset.reach = i; });
  const once = new Set();
  const press = all.filter((el) => {
    if (!el.matches('a[href],button,input[type="submit"],summary')) return false;
    const to = el.matches('a') ? el.getAttribute('href') : `${el.getAttribute('formaction') ?? el.form?.getAttribute('action')}|${el.name}|${el.value}`;
    const k = `${el.tagName}|${el.closest('[translate="no"]') ? '' : el.textContent.replace(/[\d,.:-]+/g, '#')}|${to.replace(/[0-9a-f]{8}-[0-9a-f-]{27}|\d+/g, '#')}`;
    if (once.has(k)) return false;
    once.add(k);
    return true;
  });
  press.forEach((el, i) => { el.dataset.press = i; });
  root.tabIndex = -1;
  root.focus();
  return { reach: reach.length, unreachable: all.filter((el) => el.tabIndex < 0 && !(el.closest('[aria-hidden="true"]') && reach.some((x) => x.type === 'submit' && x.form === el.form))).map((el) => el.outerHTML.slice(0, 160)), press: press.map((el) => {
    const form = el.type === 'submit' ? el.form : null;
    return { tag: el.tagName, says: el.textContent.replace(/\s+/g, ' ').trim().slice(0, 60) || el.getAttribute('aria-label') || '', gives: el.name ?? '', href: el.matches('a') ? el.href : '', own: el.matches('a') ? el.origin === window.location.origin : true, rel: el.rel ?? '',
      target: el.getAttribute('target') ?? '', action: form ? new URL(el.getAttribute('formaction') ?? form.getAttribute('action') ?? window.location.href, window.location.href).href : '', method: form ? (el.getAttribute('formmethod') ?? form.getAttribute('method') ?? 'get').toUpperCase() : '' };
  }) };
}
function ready(i) {
  window.dispatchEvent(new Event('pageshow'));  // the page that stays after a press is ready for the next one
  const el = document.querySelector(`[data-press="${i}"]`);
  if (!el) return null;
  for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) if (!(el.matches('summary') && el.parentElement === d)) d.open = true;
  el.focus();
  let html = 0;  // a line that moves changes the page, not its length
  for (const x of document.querySelector('main').innerHTML) html = (html * 31 + x.codePointAt(0)) | 0;
  return { on: document.activeElement === el, html, open: el.matches('summary') ? el.parentElement.open : null, hash: window.location.hash };
}
function after(i) {
  const el = document.querySelector(`[data-press="${i}"]`);
  const a = document.activeElement;
  const box = a?.closest('.field,.share');
  const says = (el) => (el?.getAttribute('aria-describedby') ?? '').split(' ').map((id) => id && document.getElementById(id)).find((x) => x && x.classList.contains('msg'))?.textContent;
  let html = 0;
  for (const x of document.querySelector('main').innerHTML) html = (html * 31 + x.codePointAt(0)) | 0;
  return { html, open: el?.matches('summary') ? el.parentElement.open : null, hash: window.location.hash, name: a?.name ?? '', wrong: Boolean(a?.matches?.(':invalid,[aria-invalid="true"]')), says: says(a) || box?.querySelector('.msg')?.textContent || (a?.validationMessage ? `(browser) ${a.validationMessage}` : '') };
}
// what a person does when a field is asked for: the n-th try at the field that has the cursor
function fill(n) {
  const el = document.activeElement;
  if (!el?.matches('input,select,textarea')) return false;
  if (el.type === 'checkbox' || el.type === 'radio') el.checked = true;
  else if (el.type === 'file') { const d = new DataTransfer(); d.items.add(new File(['Name\nSynthetic Birch\n'], 'synthetic.csv', { type: el.accept.includes('pdf') ? 'application/pdf' : 'text/csv' })); el.files = d.files; }
  else if (el.tagName === 'SELECT') el.value = [...el.options].filter((o) => o.value && !o.disabled)[n % 3]?.value ?? '';
  else if (el.type === 'date') el.value = '2026-07-06';
  else el.value = [el.inputMode === 'decimal' || el.inputMode === 'numeric' ? '1' : 'Synthetic paper', '1.00', '2026-07-06', '8810', 'name@synthetic.invalid', '2026'][n % 6];
  el.dispatchEvent(new Event('input', { bubbles: true }));
  return true;
}
// every field of the forms that page.js checks: empty where an entry is needed, then an entry of the wrong form. What is then said, and where
async function faults(generic) {
  const out = [];
  const beside = (el) => {
    const msg = (el.getAttribute('aria-describedby') ?? '').split(' ').map((id) => id && document.getElementById(id)).find((x) => x && x.classList.contains('msg'));
    if (!msg?.textContent.trim()) return { says: '', near: false };
    const [a, b] = [el.getBoundingClientRect(), msg.getBoundingClientRect()];
    return { says: msg.textContent, near: b.width > 0 && Math.max(b.top - a.bottom, a.top - b.bottom) < 90 && Math.max(b.left - a.right, a.left - b.right) < 40 };
  };
  const change = (el) => { el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); };
  for (const d of document.querySelectorAll('main .body details')) d.open = true;
  for (const form of document.querySelectorAll('main .body form')) {
    if (form.noValidate || form.dataset.form !== undefined) continue;
    for (const el of [...form.elements]) {
      if (!el.matches('input:not([type="hidden"]):not([type="submit"]),select,textarea') || el.matches(':disabled') || !el.checkVisibility({ visibilityProperty: true })) continue;
      const [name, value] = (el.dataset.if ?? '').split(':');
      const other = name ? form.elements[name] : null;
      const was = other?.value;
      if (other) { other.value = value; change(other); }
      const old = el.value;
      const tries = [];
      if (el.required) tries.push(['empty', () => { if (el.type === 'checkbox') el.checked = false; else if (el.type === 'radio') for (const x of form.querySelectorAll(`input[type="radio"][name="${CSS.escape(el.name)}"]`)) x.checked = false; else el.value = ''; return el.validity.valueMissing; }]);
      const wrong = el.type === 'email' || el.type === 'url' || el.pattern ? '\u00a7 !' : '';
      if (wrong) tries.push(['wrong', () => { el.value = wrong; return true; }]);
      for (const [what, make] of tries) {
        if (!make()) continue;  // a list without an empty entry always has one that is chosen
        change(el);
        const ok = el.checkValidity();
        await new Promise((go) => { setTimeout(go, 0); });  // the page puts its messages into the language of the reader in a moment of its own
        const got = ok ? { says: '', near: false } : beside(el);
        out.push({ name: el.name || el.id, what, refused: !ok, ...got, generic: got.says === generic });
        el.value = el.type === 'file' ? '' : old;
      }
      if (other) { other.value = was; change(other); }
      // the faults stay for the picture of the whole page
      if (tries.length) { if (el.type !== 'file' && el.type !== 'checkbox' && el.type !== 'radio') el.value = wrong || ''; if (!el.validity.valid) el.checkValidity(); }
    }
  }
  return out;
}
const look = (n) => new Promise((go) => {
  const sheet = document.querySelector('link[rel="stylesheet"]');
  const to = `/app/assets/look${n === '1' ? '' : `-${n}`}.css`;
  if (sheet.getAttribute('href') === to) { go(true); return; }
  sheet.onload = () => { document.fonts.ready.then(() => go(true)); };
  sheet.setAttribute('href', to);
});
// what a reader cannot see: a page that goes sideways, text that is cut off, text that lies under other text or under a field, text that is pale
function seen() {
  const main = document.querySelector('main');
  const out = { sideways: document.documentElement.scrollWidth - document.documentElement.clientWidth, cut: [], over: [], pale: [] };
  const says = (t) => t.replace(/\s+/g, ' ').trim().slice(0, 50);
  const where = (el) => `${el.tagName.toLowerCase()}${el.className && typeof el.className === 'string' ? `.${el.className.trim().replace(/\s+/g, '.')}` : ''}`;
  const style = new Map();
  const of = (el) => { if (!style.has(el)) style.set(el, getComputedStyle(el)); return style.get(el); };
  const floats = (el) => { for (let x = el; x && x !== main; x = x.parentElement) if (/fixed|sticky/.test(of(x).position)) return true; return false; };
  const vh = (el) => Boolean(el.closest('.vh,.working,[hidden],noscript')) || (el.closest('.lab')?.getBoundingClientRect().width ?? 9) < 2;  // the word beside a figure gives way to the head of its column
  // a text, not a hidden frame or an empty part, that goes on outside the box
  const outside = (el) => {
    const box = el.getBoundingClientRect();
    const walk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let t = walk.nextNode(); t; t = walk.nextNode()) {
      if (!t.data.trim() || vh(t.parentElement) || !t.parentElement.checkVisibility({ visibilityProperty: true })) continue;
      const range = document.createRange();
      range.selectNodeContents(t);
      if ([...range.getClientRects()].some((r) => r.width > 0 && (r.right > box.right + 1 || r.left < box.left - 1 || r.bottom > box.bottom + 1 || r.top < box.top - 1))) return true;
    }
    return false;
  };
  for (const el of main.querySelectorAll('*')) {
    const s = of(el);
    if (!/hidden|clip/.test(`${s.overflowX}${s.overflowY}`) || s.display === 'inline' || vh(el) || el.closest('svg') || !el.textContent.trim() || !el.checkVisibility()) continue;
    if (el.clientWidth <= 1) { out.cut.push(`${where(el)} hidden: ${says(el.textContent)}`); continue; }
    if ((el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1) && outside(el)) out.cut.push(`${where(el)}: ${says(el.textContent)}`);
  }
  // the part of the page in which an element shows: a wide table scrolls inside its own frame
  const room = (el) => { let r = { left: -1e9, right: 1e9, top: -1e9, bottom: 1e9 }; for (let x = el.parentElement; x && x !== main; x = x.parentElement) if (/auto|scroll|hidden|clip/.test(`${of(x).overflowX}${of(x).overflowY}`) && of(x).display !== 'inline') { const b = x.getBoundingClientRect(); r = { left: Math.max(r.left, b.left), right: Math.min(r.right, b.right), top: Math.max(r.top, b.top), bottom: Math.min(r.bottom, b.bottom) }; } return r; };
  const boxes = [];
  const walk = document.createTreeWalker(main, NodeFilter.SHOW_TEXT);
  const rgb = (v) => { const m = v.match(/[\d.]+/g)?.map(Number) ?? [0, 0, 0, 0]; const k = v.startsWith('color(') ? 255 : 1; return [m[0] * k, m[1] * k, m[2] * k, m[3] ?? 1]; };
  const light = ([r, g, b]) => { const f = (x) => { const c = x / 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
  const on = (top, below) => [0, 1, 2].map((i) => top[i] * top[3] + below[i] * (1 - top[3])).concat(1);
  const pales = new Set();
  for (let t = walk.nextNode(); t; t = walk.nextNode()) {
    const el = t.parentElement;
    if (!t.data.trim() || vh(el) || el.closest('option,title,desc,script,style') || !el.checkVisibility({ visibilityProperty: true, opacityProperty: true })) continue;
    const range = document.createRange();
    range.selectNodeContents(t);
    const b = room(el);
    const stays = !floats(el);
    for (const r of range.getClientRects()) {
      const k = { left: Math.max(r.left, b.left), right: Math.min(r.right, b.right), top: r.top + r.height * 0.28, bottom: r.bottom - r.height * 0.28, el, text: t.data };
      if (stays && k.right - k.left > 2 && r.top < b.bottom && r.bottom > b.top) boxes.push(k);
    }
    // the colour of the text against what lies behind it; a picture behind it cannot be counted
    const layers = [];
    let picture = false;
    for (let x = el; x; x = x.parentElement) {
      const s = of(x);
      const c = rgb(s.backgroundColor);
      if (c[3] > 0) layers.push(c);
      if (c[3] >= 1) break;
      if (s.backgroundImage !== 'none') { picture = true; break; }
    }
    if (picture || el.closest(':disabled,[aria-disabled="true"],svg')) continue;
    const back = layers.reverse().reduce((a, c) => on(c, a), [255, 255, 255, 1]);
    const text = on(rgb(of(el).color), back);
    const [hi, lo] = [light(text), light(back)].sort((x, y) => y - x);
    const ratio = (hi + 0.05) / (lo + 0.05);
    const k = `${where(el)} ${ratio.toFixed(2)}`;
    if (ratio < 4.5 && !pales.has(k)) { pales.add(k); out.pale.push(`${k}: ${says(t.data)}`); }
  }
  for (const el of main.querySelectorAll('input:not([type="hidden"]),select,textarea,button,img,iframe')) {
    if (vh(el) || floats(el) || !el.checkVisibility({ visibilityProperty: true, opacityProperty: true })) continue;
    const r = el.getBoundingClientRect();
    const b = room(el);
    const k = { left: Math.max(r.left, b.left) + 1, right: Math.min(r.right, b.right) - 1, top: Math.max(r.top, b.top) + 1, bottom: Math.min(r.bottom, b.bottom) - 1, el, text: el.name || el.textContent };
    if (k.right > k.left && k.bottom > k.top) boxes.push(k);
  }
  boxes.sort((a, b) => a.top - b.top);
  for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length && boxes[j].top < boxes[i].bottom; j++) {
    const [a, b] = [boxes[i], boxes[j]];
    if (Math.min(a.right, b.right) - Math.max(a.left, b.left) < 2 || Math.min(a.bottom, b.bottom) - b.top < 1 || (a.el === b.el && a.text === b.text) || a.el.contains(b.el) || b.el.contains(a.el)) continue;
    out.over.push(`${where(a.el)} "${says(a.text)}" and ${where(b.el)} "${says(b.text)}"`);
  }
  return { ...out, cut: out.cut.slice(0, 5), over: out.over.slice(0, 5), pale: out.pale.slice(0, 8) };
}
// ---- end of "in the page"

// an address without the company, the ids, the days and the numbers: the page and what it is asked for
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g;
function plainAddress(to) {
  if (!to) return '';
  if (to.startsWith('#')) return to.replace(UUID, '<id>').replace(/\d+/g, '<n>');
  if (!to.startsWith('/')) return to.replace(/^(\w+:)(\/\/[^/]*)?.*$/, '$1$2');
  const url = new URL(to, 'http://127.0.0.1');
  const q = [...url.searchParams].map(([k, v]) => `${k}=${/^[A-Za-z][A-Za-z_]{0,23}$/.test(v) ? v : '<…>'}`);
  return `${url.pathname.replaceAll(CID, '<company>').replace(UUID, '<id>').replace(/\/\d+/g, '/<n>')}${q.length ? `?${[...new Set(q)].join('&')}` : ''}${url.hash.replace(UUID, '<id>').replace(/\d+/g, '<n>')}`;
}
const fieldName = (x) => x.replace(UUID, '<id>').replace(/\d+/g, '<n>');

// every step that the Worker takes from these pages: what no page shows as a button is found missing as well
const steps = (at, by) => (Array.isArray(by) ? by.map((x) => `/app/${at}/${x}`) : Object.entries(by).flatMap(([k, xs]) => xs.map((x) => `/app/${at}/${k}/${x}`)));
const KEEP = ['save', 'archive', 'restore', 'delete'];
const TAKEN = [...new Set([...steps('records', { customers: [...KEEP, 'take', 'file', 'filetake'], suppliers: [...KEEP, 'take', 'file', 'filetake'], products: [...KEEP, 'file', 'filetake'], taxes: KEEP, look: ['save', 'logo', 'logoremove'] }),
  ...steps('sales', SALE_STEPS), ...steps('payments', SETTLE_STEPS), ...steps('paid', PAID_STEPS), ...steps('bills', BILL_STEPS), ...steps('entries', ENTRY_STEPS), ...steps('accounts', ACCOUNT_STEPS), ...steps('bankfiles', BANK_FILE_STEPS),
  ...steps('yearend', YEAR_END_STEPS), ...steps('change', CHANGE_STEPS), ...steps('inside', INSIDE_STEPS), ...steps('dividends', DIVIDEND_STEPS), ...steps('match', ['start', 'confirm', 'join', 'undo']), ...steps('review', ['decide', 'list', 'series']),
  ...steps('decision', ['confirm', 'decline', 'together']), ...steps('outlook', ['connect', 'disconnect']), '/app/processed/rename', '/app/reports/make', '/app/reports/release',
  ...steps('inbox', ['decide', 'change', 'recheck', 'folder', 'process']), ...steps('intake', ['request', 'cancel', 'setup']), ...steps('upload', ['begin', 'finish', 'send']),
  ...steps('lines', ['confirm', 'answer', 'correct']), ...steps('ledger', ['mark', 'reconcile', 'account', 'explain']), ...steps('import', ['start', 'confirm', 'early']), ...steps('extraction', ['confirm', 'confirm-page', 'choose']), ...steps('todo', ['answer', 'add'])])];

const [languages, styles, widths, places] = [['en', 'zh', 'zht'], ['1', '2', '3'], [1440, 1100, 390], 4];
const items = new Map();
const put = (kind, name, does, page, more = {}) => {
  const k = `${kind}|${name}|${does}`;
  if (!items.has(k)) items.set(k, { kind, name, does, pages: [], ...more });
  if (!items.get(k).pages.includes(page)) items.get(k).pages.push(page);
};
const out = { pages: Object.keys(PAGES), steps: TAKEN, presses: [], keyboard: [], looks: [], errors: [], windows: 0, faults: [] };

async function offered(t, name) {
  const got = await t.run(collect);
  put('PAGE', name, '', name);
  for (const x of got.buttons) put('BUTTON', `${x.says}${x.gives ? ` [${fieldName(x.gives)}]` : ''}`, x.method === 'script' ? '(script)' : `${x.method.toUpperCase()} ${plainAddress(x.to)}${x.asks.length ? ` (${x.asks.map(fieldName).join(', ')})` : ''}`, name);
  for (const x of got.fields) put('FIELD', `${fieldName(x.name)}: ${x.says}`, plainAddress(x.to), name, { check: x.check, type: x.type });
  for (const x of got.links) put('LINK', x.says, plainAddress(x.to), name);
  for (const x of got.figures) put('FIGURE', `${name}: ${x.column}`, plainAddress(x.to) || '(no link)', name);
}
const same = (asked, want, method) => asked.find((x) => x.method === method && (method === 'POST' ? want.pathname === x.path : want.pathname === x.path && (!want.search || want.search === x.query || want.forms)));
async function pressed(t, site, name, x, i) {
  const now = await t.run(ready, i);
  if (!now?.on) return { page: name, says: x.says, tag: x.tag, got: 'the cursor does not reach it' };
  const want = x.href || x.action ? new URL(x.href || x.action) : null;
  const base = { page: name, says: x.says, tag: x.tag, want: want ? `${x.method || 'GET'} ${plainAddress(`${want.pathname}${want.search}${want.hash}`)}` : '' };
  if (x.tag === 'A' && !x.own) return { ...base, want: plainAddress(x.href), got: 'outside', safe: x.target === '_blank' ? /noopener|noreferrer/.test(x.rel) : want.protocol === 'mailto:' };
  const turns = [];
  for (let n = 0; n < 14; n++) {
    site.asked.length = 0;
    await t.key('Enter');
    let hit = null;
    const method = x.method || 'GET';
    const answers = want && !(x.tag === 'A' && want.hash && want.pathname === '/page');
    const wait = async (time) => { for (let ms = 0; ms < time && !hit; ms += 10) { await sleep(10); hit = answers ? same(site.asked, { pathname: want.pathname, search: x.tag === 'A' ? want.search : '', forms: x.tag !== 'A' }, method) : null; } };
    await wait(!answers ? 60 : x.tag === 'A' ? 5000 : 600);  // a link always asks for its address, on a busy machine after a while
    if (answers && !hit && x.tag !== 'A') { const then = await t.run(after, i); if (!then.wrong && (then.html === now.html || x.gives !== 'add')) await wait(4400); }
    if (hit) return { ...base, got: `${hit.method} ${plainAddress(`${hit.path}${x.tag === 'A' ? `${hit.query}${want.hash}` : want.search}`)}`, ...(turns.length ? { turns } : {}) };
    const then = await t.run(after, i);
    if (x.tag === 'SUMMARY') return { ...base, got: then.open === !now.open ? 'opens and shuts' : 'nothing' };
    if (x.tag === 'A' && want.hash) return { ...base, got: then.hash === want.hash ? 'the place on this page' : `nothing (${then.hash})` };
    const left = site.asked.filter((a) => a.by === 'document');  // what the page asks for by itself, such as the picture of the paper, is not the answer to the press
    if (!x.method) return { ...base, got: then.html !== now.html || left.length ? 'changes the page' : 'nothing' };
    if (!then.wrong && !left.length && then.html !== now.html) return { ...base, got: 'changes the page', gives: x.gives };
    if (!then.wrong) return { ...base, got: left.length ? `another address: ${left.map((a) => `${a.method} ${plainAddress(a.path)}`).join(', ')}` : 'nothing', ...(turns.length ? { turns } : {}) };
    turns.push(`${fieldName(then.name)}: ${then.says}`);
    const again = turns.filter((z) => z.startsWith(`${fieldName(then.name)}:`)).length - 1;
    if (!await t.run(fill, again)) return { ...base, got: 'a field that cannot be filled', turns };
    site.asked.length = 0;
    await t.run(ready, i);
  }
  return { ...base, got: 'always a fault', turns };
}

const b = await browser();
const sites = await Promise.all(Array.from({ length: places }, () => serve(PAGES)));
const tabs = await Promise.all(Array.from({ length: places }, () => b.tab()));
const address = (place, name, lang) => `${sites[place].at}/page?name=${encodeURIComponent(name)}&lang=${lang}&look=1`;
const safely = (work) => async (x, place) => { try { await work(x, place); } catch (e) { out.errors.push({ page: [x].flat().join(' '), errors: [String(e.stack ?? e).slice(0, 600)] }); } };
await each(Object.keys(PAGES), places, safely(async (name, place) => {
  const [t, site] = [tabs[place], sites[place]];
  await t.size(1440, 900);
  await t.go(address(place, name, 'en'));
  await offered(t, name);
  const marks = await t.run(mark);
  const reached = new Set();
  for (let n = 0; n < marks.reach * 5 + 60 && reached.size < marks.reach; n++) {  // a day has four stops of its own
    await t.key('Tab');
    const i = await t.run(() => document.activeElement?.dataset?.reach ?? '');
    if (i !== '') reached.add(i);
  }
  const missing = await t.run((got) => [...document.querySelectorAll('[data-reach]')].filter((x) => !got.includes(x.dataset.reach)).map((x) => x.outerHTML.slice(0, 160)), [...reached]);
  out.keyboard.push({ page: name, all: marks.reach, missing: [...missing, ...marks.unreachable] });
  for (const [i, x] of marks.press.entries()) {
    const got = await pressed(t, site, name, x, i);
    out.presses.push(got);
    // the next press finds the page as it was; and a browser may leave out a second request to an address while the first one to it is still ending, so a link to the same address starts anew
    if (got.turns || got.got === 'changes the page' || (x.href && x.href === marks.press[i + 1]?.href)) { await t.go(address(place, name, 'en')); await t.run(mark); }
  }
  if (t.errors.length) out.errors.push({ page: name, errors: t.errors.splice(0) });
}));
await each(Object.keys(PAGES).flatMap((name) => languages.map((lang) => [name, lang])), places, safely(async ([name, lang], place) => {
  const t = tabs[place];
  await t.size(1440, 900);
  await t.go(address(place, name, lang));
  await t.run(() => { for (const d of document.querySelectorAll('main .body details')) d.open = true; });
  for (const n of styles) {
    await t.run(look, n);
    for (const width of widths) {
      await t.size(width, width < 700 ? 844 : 900);
      const got = await t.run(seen);
      out.windows += 1;
      if (got.sideways > 0 || got.cut.length || got.over.length || got.pale.length) out.looks.push({ page: name, lang, look: n, width, ...got });
    }
  }
  // what is wrong stands beside each field, and the messages themselves go over nothing
  await t.run(look, '1');
  const got = await t.run(faults, textIn(FIELD_SAYS.wrong, lang));
  out.faults.push(...got.map((x) => ({ page: name, lang, ...x, name: fieldName(x.name) })));
  if (got.length) for (const width of [1440, 390]) {
    await t.size(width, width < 700 ? 844 : 900);
    const shown = await t.run(seen);
    if (shown.sideways > 0 || shown.cut.length || shown.over.length || shown.pale.length) out.looks.push({ page: `${name} with faults`, lang, look: '1', width, ...shown });
  }
}));
await b.close();
for (const s of sites) s.close();
writeFileSync(process.argv[2], JSON.stringify({ ...out, items: [...items.values()] }));
