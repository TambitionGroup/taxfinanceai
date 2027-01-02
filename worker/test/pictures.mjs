// Pictures of what step 7 prints and shows, to be looked at one by one (next version, step 7; R-278, R-279; criterion 5.36; tests/pictures.py). A real browser draws them:
//   node pictures.mjs papers <specifications.json> <folder>   each page of each paper, on white sheets of letter size, as agent/k4/desk.js gives it to the converter
//   node pictures.mjs pages <folder>                          every page of the app on a wide screen and on a phone, some in the other two styles, and the charts in full size
// The last line says what was measured. Chinese characters of a paper are drawn with the typeface of the app: a runner may have none, and every Chinese character is as wide
// as another, so that the lines break where they break with any typeface. Synthetic values only.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Utilities, loadScript, printed } from './k4_stubs.mjs';
import { saleFile } from '../src/sale_view.js';
import { browser, serve } from './chrome.mjs';
import { CID, id } from './trade_world.mjs';
import * as sold from './sale_world.mjs';
import { LISTS, PAGES } from './step7_all.mjs';

const [mode, ...given] = process.argv.slice(2);
const out = given.at(-1);
mkdirSync(out, { recursive: true });
const x = (t) => String(t).replaceAll('&', '&amp;').replaceAll('<', '&lt;');
const papers = {};
const framed = {};
const site = await serve(PAGES, papers, framed);
const chrome = await browser();
const tab = await chrome.tab();
const files = [];

// several pictures on one sheet, each with its name above it: [{ name, data, width, height }] in the size they are shown
async function sheet(name, shots, { across, quality = 62, ground = '#8a8f96', gap = 16 }) {
  const wide = Math.max(...shots.map((s) => s.width + 2 * (s.edge ?? 0))) * Math.min(across, shots.length) + gap * (Math.min(across, shots.length) + 1);
  papers.sheet = `<html><head><meta charset="utf-8"><style>body{margin:0;background:${ground};font:13px Arial,sans-serif;color:#fff}main{display:flex;flex-wrap:wrap;gap:${gap}px;padding:${gap}px;align-items:flex-start}`
    + `figure{margin:0}figcaption{height:18px;overflow:hidden;white-space:nowrap}img{display:block}</style></head><body><main>${shots.map((s) => `<figure style="width:${s.width + 2 * (s.edge ?? 0)}px"><figcaption>${x(s.name)}</figcaption>`
      + `<img width="${s.width}" height="${s.height}" style="padding:${s.edge ?? 0}px;background:#fff" src="data:image/jpeg;base64,${s.data}"></figure>`).join('')}</main></body></html>`;
  await tab.size(wide, 800);
  await tab.go(`${site.at}/paper?name=sheet`);
  const height = await tab.run(() => Math.ceil(document.querySelector('main').getBoundingClientRect().height));
  writeFileSync(join(out, `${name}.jpg`), Buffer.from(await tab.picture({ width: wide, height, quality }), 'base64'));
  files.push({ file: `${name}.jpg`, shows: shots.map((s) => s.name) });
}
const two = (n) => String(n).padStart(2, '0');

async function thePapers() {
  const desk = loadScript(['backup.js', 'intake.js', 'desk.js'].map((f) => fileURLToPath(new URL(`../../agent/k4/${f}`, import.meta.url))), { Utilities });
  const inside = (spec) => JSON.parse(JSON.stringify(spec));
  const said = [];
  const shots = { tall: [], wide: [] };
  for (const o of JSON.parse(readFileSync(given[0], 'utf8'))) {
    const spec = inside(o.spec);
    desk.dkPdf_(o.logo ? { ...spec, logo_data: o.logo } : spec, desk.dkTotals_(inside(o.spec)), o.name);
    const html = printed.at(-1);
    const [, way, margin] = html.match(/@page\{size:letter (portrait|landscape);margin:([0-9.]+)cm\}/);
    const edge = Number(margin) / 2.54 * 96;
    const [W, H] = way === 'portrait' ? [816, 1056] : [1056, 816];
    const box = { width: Math.floor(W - 2 * edge), height: Math.floor(H - 2 * edge) };
    // the paper stays hidden until its typefaces are there, and they bear a name of this paper alone: a browser keeps the words that it drew without them
    const faces = ['kai', 'kait'].map((f) => ({ name: `Paper ${f} ${said.length}`, file: `/app/assets/${f}-400.woff2` }));
    papers.one = html.replace('<head>', `<head><style id="hold">body{display:none}</style><style>${faces.map((f) => `@font-face{font-family:'${f.name}';src:url(${f.file}) format('woff2')}`).join('')}</style>`)
      .replaceAll('font-family:Arial,sans-serif', `font-family:Arial,${faces.map((f) => `'${f.name}'`).join(',')},sans-serif`);
    await tab.size(box.width, box.height);
    await tab.media('print');
    await tab.go(`${site.at}/paper?name=one`);
    await tab.run(async (names) => {
      for (const n of names) for (const how of ['', 'bold ']) await document.fonts.load(`${how}12px '${n}'`, '\u65e5\u865f');
      await document.fonts.ready;
      document.getElementById('hold').remove();
    }, faces.map((f) => f.name));
    const seen = await tab.run(() => {
      const all = document.documentElement;
      const pages = [...document.querySelectorAll('.pg')].map((p) => p.getBoundingClientRect()).map((b) => ({ top: b.top + window.scrollY, height: b.height }));
      const out = [...document.querySelectorAll('td, th, p, h1, h2, span, img')].filter((n) => n.getBoundingClientRect().right > window.innerWidth + 1 || n.scrollWidth > n.clientWidth + 1 && n.clientWidth > 0);
      return { pages, height: all.scrollHeight, wider: all.scrollWidth - window.innerWidth, out: [...new Set(out.map((n) => n.textContent.slice(0, 60)))].slice(0, 5), broken: [...document.images].filter((i) => !i.naturalWidth).length };
    });
    const parts = seen.pages.length ? seen.pages : Array.from({ length: Math.max(1, Math.ceil(seen.height / box.height)) }, (_, i) => ({ top: i * box.height, height: Math.min(box.height, seen.height - i * box.height) }));
    const paper = { name: o.name, report: o.report, way, sheets: 0, pages: seen.pages.length, wider: seen.wider, out: seen.out, broken: seen.broken, high: parts.filter((p) => p.height > box.height).map((p) => Math.round(p.height - box.height)) };
    said.push(paper);
    for (const [i, p] of parts.entries()) {
      if (parts.length > 6 && i > 1 && i < parts.length - 2) continue;  // a long list: its first two and its last two pages
      await tab.run((n) => document.querySelectorAll('.pg').forEach((q, m) => { q.style.visibility = m === n ? '' : 'hidden'; }), i);
      const k = way === 'portrait' ? 0.94 : 1.1;
      const body = await tab.picture({ x: 0, y: p.top, width: box.width, height: Math.max(box.height, Math.ceil(p.height)), scale: k, quality: 80 });
      (way === 'portrait' ? shots.tall : shots.wide).push({ edge: Math.round(edge * k), name: `${o.name}${parts.length > 1 ? `, page ${i + 1} of ${parts.length}` : ''}`, data: body, width: Math.round(box.width * k), height: Math.round(Math.max(box.height, Math.ceil(p.height)) * k) });
    }
    await tab.run(() => document.querySelectorAll('.pg').forEach((q) => { q.style.visibility = ''; }));
    paper.sheets = Buffer.from(await tab.print(), 'base64').toString('latin1').match(/\/Type\s*\/Page(?![a-zA-Z])/g)?.length ?? 0;
  }
  await tab.media('');
  for (let i = 0; i < shots.tall.length; i += 2) await sheet(`paper-${two(i / 2 + 1)}`, shots.tall.slice(i, i + 2), { across: 2 });
  for (const [i, s] of shots.wide.entries()) await sheet(`paper-wide-${two(i + 1)}`, [s], { across: 1 });
  return said;
}

async function thePages() {
  for (const kind of Object.keys(LISTS)) framed[kind] = (await saleFile(new URL(`https://app.invalid/app/x?kind=${kind}`), CID, id(5), async () => sold.shownAnswer(LISTS[kind][0]))).html;
  const said = [];
  const shoot = async (name, { lang, look, width, scale, most }) => {
    await tab.size(width, 1000);
    await tab.go(`${site.at}/page?name=${encodeURIComponent(name)}&lang=${lang}&look=${look}`);
    const tall = () => tab.run(() => Math.ceil(document.documentElement.scrollHeight));
    await tab.size(width, Math.min(most, await tall()));  // the window is as high as the picture: what sticks to its edge stands at the edge of the picture
    const height = Math.min(most, await tall());
    said.push({ name, lang, look, width });
    return { name: `${name}, ${lang}${look === '1' ? '' : `, style ${look}`}`, data: await tab.picture({ width, height, scale, quality: 75 }), width: Math.round(width * scale), height: Math.round(height * scale) };
  };
  const names = Object.keys(PAGES);
  const many = async (label, list, n, how, over = {}) => {
    for (let i = 0; i < list.length; i += n) {
      const shots = [];
      for (const name of list.slice(i, i + n)) shots.push(await shoot(name, { lang: 'en', look: '1', ...how, ...over }));
      await sheet(`${label}-${two(i / n + 1)}`, shots, { across: how.across });
    }
  };
  await many('wide', names, 4, { width: 1440, scale: 0.53, most: 1300, across: 2 });
  await many('phone', names, 5, { lang: 'zh', width: 390, scale: 0.77, most: 1700, across: 5 });
  const charts = names.filter((n) => n.startsWith('inside ') || n === 'dividends');
  await many('chart', charts, 1, { width: 1100, scale: 1, most: 1500, across: 1 });
  const some = names.filter((_, i) => i % 13 === 4);
  for (const look of ['2', '3']) await many(`style-${look}`, some, 4, { lang: 'zht', width: 1440, scale: 0.53, most: 1300, across: 2 }, { look });
  return said;
}

const said = mode === 'papers' ? await thePapers() : await thePages();
await chrome.close();
site.close();
console.log(JSON.stringify({ said, files, errors: tab.errors }));
