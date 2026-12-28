// Build worker/src/app_icons.js: the icon of the installed application (Owner order of 2026-12-25). An original drawing of this product:
// five spired towers that rise like the bars of a chart, gold on deep blue, rays behind them, and the name in the serif of the pages. It
// shows no logo, symbol or building of any church. Run it again after a change of the drawing (needs Playwright with Chromium):
//
//     node tools/build_app_icons.mjs [folder for the PNG files]
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { FONTS } from '../worker/src/fonts.js';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const tower = (x, w, top, spire, base) => {  // a tower: the shaft with an edge, two setbacks, the spire and its point
  const l = x - w / 2;
  const n = Math.max(2, Math.floor((base - top - 34) / 46));
  const windows = Array.from({ length: n }, (_, i) => {
    const y = top + 30 + i * ((base - top - 44) / n);
    const h = (base - top - 44) / n - 14;
    return `<path d="M${x - w * 0.15} ${y + h}v${-h + w * 0.2}q${w * 0.02} ${-w * 0.16} ${w * 0.15} ${-w * 0.24}q${w * 0.13} ${w * 0.08} ${w * 0.15} ${w * 0.24}v${h - w * 0.2}z" fill="#062c44"/>`;
  }).join('');
  return `<rect x="${l}" y="${top}" width="${w}" height="${base - top}" fill="url(#g)"/><rect x="${l}" y="${top}" width="${w * 0.16}" height="${base - top}" fill="#fff" opacity=".28"/>`
    + `<rect x="${l - 4}" y="${top - 6}" width="${w + 8}" height="10" fill="#f9e7b8"/><rect x="${x - w * 0.34}" y="${top - 24}" width="${w * 0.68}" height="19" fill="url(#g)"/>`
    + `<path d="M${x - w * 0.36} ${top - 23}L${x} ${spire}L${x + w * 0.36} ${top - 23}z" fill="url(#s)"/><circle cx="${x}" cy="${spire - 2}" r="${w * 0.085}" fill="#fff3cf"/>${windows}`;
};
const rays = Array.from({ length: 37 }, (_, i) => {
  const a = Math.PI + (i * Math.PI) / 36;
  const [c, s] = [Math.cos(a), Math.sin(a)];
  const r = i % 2 ? 205 : 235;
  return `M${(256 + 70 * c).toFixed(1)} ${(330 + 70 * s).toFixed(1)}L${(256 + r * c).toFixed(1)} ${(330 + r * s).toFixed(1)}`;
}).join('');
// scale: the drawing inside the ground; a maskable icon keeps everything in the middle four fifths
// even colour along each row and column keeps the files small
const svg = (scale) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs>
<linearGradient id="b" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stop-color="#062c44"/><stop offset=".6" stop-color="#0f5579"/><stop offset="1" stop-color="#073450"/></linearGradient>
<linearGradient id="g" x1="0" x2="1"><stop offset="0" stop-color="#fbe9ba"/><stop offset=".45" stop-color="#e9c46f"/><stop offset="1" stop-color="#b9842f"/></linearGradient>
<linearGradient id="s" x1="0" x2="1"><stop offset="0" stop-color="#fff0c8"/><stop offset=".5" stop-color="#dfb35a"/><stop offset="1" stop-color="#a87423"/></linearGradient></defs>
<rect width="512" height="512" fill="url(#b)"/><g transform="translate(256 256) scale(${scale}) translate(-256 -256)">
<path d="${rays}" stroke="#f3d283" stroke-width="2.4" stroke-linecap="round" opacity=".42"/>
${tower(108, 50, 268, 196, 372)}${tower(404, 50, 268, 196, 372)}${tower(178, 56, 214, 128, 372)}${tower(334, 56, 214, 128, 372)}${tower(256, 72, 168, 40, 372)}
<rect x="66" y="368" width="380" height="9" rx="1.5" fill="#fbe9ba"/><rect x="50" y="380" width="412" height="7" rx="1.5" fill="#dfb35a"/>
<text x="256" y="454" text-anchor="middle" textLength="424" lengthAdjust="spacingAndGlyphs" font-family="G" font-size="80" fill="#fdf3d7">TaxFinanceAI</text></g></svg>`;

// The arched top (next version, R-042; picture approved by the Owner on 2026-12-26): a half circle over straight sides, framed in
// gold. Where a system cuts the icon to its own shape (maskable, apple-touch) the arch stands on a full ground instead of on nothing.
const ARCH = 'M0 512V256A256 256 0 0 1 512 256V512Z';
const RIM = 'M10 502V256A246 246 0 0 1 502 256V502Z';
const arched = (fill) => {
  const whole = svg(0.9);
  const defs = whole.slice(0, whole.indexOf('</defs>'));
  const ground = whole.slice(whole.indexOf('<rect width="512"'), whole.indexOf('<g transform'));
  const drawing = whole.slice(whole.indexOf('<g transform'), whole.lastIndexOf('</svg>'));
  return `${defs}<clipPath id="a"><path d="${ARCH}"/></clipPath></defs>${fill ? ground : ''}<g transform="translate(256 256) scale(${fill || 1}) translate(-256 -256)">`
    + `<g clip-path="url(#a)">${ground}<g transform="translate(0 22)">${drawing}</g></g><path d="${RIM}" fill="none" stroke="#e9c46f" stroke-width="9"/></g></svg>`;
};

const out = process.argv[2];
if (out) mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
const icons = {};
// fill: the size of the arch on a full ground; 0 = the arch alone; null = the badge
for (const [name, size, fill] of [['icon-192', 192, 0], ['icon-512', 512, 0], ['icon-maskable-512', 512, 0.68], ['apple-touch-icon', 180, 0.9], ['badge-96', 96, null]]) {
  const page = await browser.newPage({ viewport: { width: size, height: size }, deviceScaleFactor: 1 });
  // the badge is the small one-colour sign Android shows in the status bar: white on nothing
  const body = fill !== null ? arched(fill) : '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96"><path fill="#fff" d="M6 84V54l9-16 9 16v30zM72 84V54l9-16 9 16v30zM27 84V40l8-18 8 18v44zM53 84V40l8-18 8 18v44zM40 84V28l8-24 8 24v56zM4 86h88v6H4z"/></svg>';
  await page.setContent(`<style>@font-face{font-family:G;src:url(data:font/woff2;base64,${FONTS['garamond-500']})}body{margin:0;background:transparent}svg{display:block;width:${size}px;height:${size}px}</style>${body}`);
  await page.evaluate(() => document.fonts.load('80px G').then(() => document.fonts.ready));
  const png = await page.screenshot({ omitBackground: true, type: 'png' });
  icons[name] = png.toString('base64');
  if (out) writeFileSync(`${out}/${name}.png`, png);
  await page.close();
}
await browser.close();
writeFileSync(new URL('../worker/src/app_icons.js', import.meta.url), '// The icon of the installed application, made by tools/build_app_icons.mjs: an original drawing of this product. PNG, base64.\nexport const ICONS_PNG = {\n'
  + `${Object.entries(icons).map(([k, v]) => `  '${k}': '${v}',`).join('\n')}\n};\n`);
