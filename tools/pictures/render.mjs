// Draws the scenes of autumn_town.mjs with Chromium and writes worker/src/town_pictures.js (WebP, base64).
// node tools/pictures/render.mjs   (needs the playwright package)
import { createRequire } from 'node:module';
import { writeFileSync } from 'node:fs';
import { H, SCENES, W } from './autumn_town.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: W, height: H } });
let out = '// The pictures of the look "Autumn town" (OD-083): drawn for this product by tools/pictures/autumn_town.mjs, rendered by\n'
  + '// tools/pictures/render.mjs. WebP, base64. Do not edit by hand.\nexport const TOWN = {\n';
for (const [name, draw] of Object.entries(SCENES)) {
  await page.setContent(`<body style="margin:0">${draw()}</body>`);
  const png = (await page.screenshot()).toString('base64');
  const webp = await page.evaluate(async (b) => {
    const i = new Image();
    i.src = `data:image/png;base64,${b}`;
    await i.decode();
    const c = document.createElement('canvas');
    c.width = i.width; c.height = i.height;
    c.getContext('2d').drawImage(i, 0, 0);
    return c.toDataURL('image/webp', 0.78).split(',')[1];
  }, png);
  console.log(name, Math.round((webp.length * 3) / 4096), 'KiB');
  out += `  ${name}:\n    '${webp}',\n`;
}
writeFileSync(new URL('../../worker/src/town_pictures.js', import.meta.url), `${out}};\n`);
await browser.close();
