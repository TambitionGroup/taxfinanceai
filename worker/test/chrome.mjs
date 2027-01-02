// A real browser for the tests of the pages. Chrome runs without a window and is driven through its DevTools protocol: it opens the pages at a server of this machine, which
// gives them the head fields, the style sheets and the scripts of the Worker, and it takes real keys. What a press asks for is noted and answered with "nothing new", so that
// the page stays. The browser reaches this machine alone. No package is needed. Synthetic values only.
import { spawn, spawnSync } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { formsScript, localize } from '../src/lang.js';
import { frame, lookAsset, pageScript } from '../src/look.js';
import { deviceAsset } from '../src/device_view.js';
import { formScript } from '../src/form_script.js';
import { homeScript } from '../src/home_view.js';
import { uploadScript } from '../src/upload_view.js';
import { CID } from './trade_world.mjs';

export const sleep = (ms) => new Promise((go) => { setTimeout(go, ms); });
const NAMES = ['google-chrome', 'google-chrome-stable', 'chromium'];
const RULE = "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'";  // the same as HEADERS of web.js (worker.test.mjs holds that one)
const SCRIPT = { page: pageScript, form: formScript, home: homeScript, upload: uploadScript, zh: () => formsScript('zh'), zht: () => formsScript('zht') };
const asset = (path, lang) => {
  const script = SCRIPT[path.match(/^\/app\/assets\/([a-z]+)\.js$/)?.[1]];
  return script ? new Response(script(), { headers: { 'content-type': 'text/javascript; charset=utf-8' } }) : lookAsset(path) ?? deviceAsset(path, lang);
};
// one page as the Worker sends it: body(lang) is what its view makes
export const wholePage = (body, { lang = 'en', look = '1', here = '/app/', title = 'Synthetic page' } = {}) => localize(frame(title, body(lang), { csrf: 'c', lang, view: 'invoices', part: 'INCOME', here, look,
  company: { id: CID, name: 'CO-A Synthetic', code: 'COA' } }), lang);

// pages: { name: (lang) => body }, papers: { name: a whole document }, framed: { kind: the document that stands in the frame of a page }. asked: what the browser asked for
// besides pages and assets; answer(request): what a POST gets instead of "no answer now": { status, json }, or null
export async function serve(pages, papers = {}, framed = {}, answer = null) {
  const asked = [];
  const server = createServer(async (req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const q = Object.fromEntries(url.searchParams);
    if (req.method === 'GET' && url.pathname === '/page' && pages[q.name]) {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'content-security-policy': RULE, 'cache-control': 'no-store' });
      return res.end(wholePage(pages[q.name], { ...q, here: `${url.pathname}${url.search}` }));
    }
    if (req.method === 'GET' && url.pathname === '/paper' && papers[q.name]) {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
      return res.end(papers[q.name]);
    }
    if (req.method === 'GET' && url.pathname.includes('/paper/') && framed[q.kind]) {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
      return res.end(framed[q.kind]);
    }
    const got = req.method === 'GET' ? asset(url.pathname, q.lang) : null;
    if (got) {
      res.writeHead(200, { ...Object.fromEntries(got.headers), 'cache-control': 'max-age=3600' });
      return res.end(Buffer.from(await got.arrayBuffer()));
    }
    const parts = [];
    for await (const x of req) parts.push(x);
    if (url.pathname !== '/favicon.ico') asked.push({ method: req.method, path: url.pathname, query: url.search, by: req.headers['sec-fetch-dest'] ?? '', body: Buffer.concat(parts).toString('utf8') });
    const gives = req.method === 'GET' ? null : answer?.(asked.at(-1));
    if (gives) { res.writeHead(gives.status ?? 200, { 'content-type': 'application/json', 'cache-control': 'no-store' }); return res.end(JSON.stringify(gives.json)); }
    res.writeHead(req.headers['sec-fetch-dest'] === 'empty' ? 503 : 204, { 'cache-control': 'no-store' });  // a script of the page hears that there is no answer now, and the page keeps what it has
    return res.end();
  });
  await new Promise((go) => { server.listen(0, '127.0.0.1', go); });
  return { asked, at: `http://127.0.0.1:${server.address().port}`, close: () => { server.closeAllConnections(); server.close(); } };
}

const KEYS = { Tab: { key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 }, Enter: { key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, text: '\r' }, Space: { key: ' ', code: 'Space', windowsVirtualKeyCode: 32, text: ' ' } };

export async function browser() {
  const name = NAMES.find((x) => spawnSync('which', [x]).status === 0);
  if (!name) throw new Error('no browser on this machine');
  const home = mkdtempSync(join(tmpdir(), 'tfai-browser-'));
  const child = spawn(name, ['--headless=new', '--no-sandbox', '--disable-gpu', '--hide-scrollbars', '--no-first-run', '--no-default-browser-check', '--disable-background-networking', '--disable-component-update', '--disable-sync',
    '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1', '--remote-allow-origins=*', '--remote-debugging-port=0', `--user-data-dir=${home}`, 'about:blank'], { stdio: 'ignore' });
  const file = join(home, 'DevToolsActivePort');
  let door = [];
  for (let i = 0; i < 300 && door.length < 2; i++) { await sleep(100); door = existsSync(file) ? readFileSync(file, 'utf8').trim().split('\n') : []; }
  if (door.length < 2) { child.kill('SIGKILL'); throw new Error('the browser did not open'); }
  const line = new WebSocket(`ws://127.0.0.1:${door[0]}${door[1]}`);
  await new Promise((go, no) => { line.onopen = go; line.onerror = () => no(new Error('the browser does not answer')); });
  const waits = new Map();
  const heard = new Set();
  let n = 0;
  line.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    if (m.id) { const w = waits.get(m.id); waits.delete(m.id); if (m.error) w?.no(new Error(`${w.method}: ${m.error.message}`)); else w?.go(m.result); return; }
    for (const f of heard) f(m);
  };
  const send = (method, params = {}, sessionId = undefined) => new Promise((go, no) => { n += 1; waits.set(n, { go, no, method }); line.send(JSON.stringify({ id: n, method, params, sessionId })); });

  async function tab() {
    const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    const s = (method, params) => send(method, params, sessionId);
    const errors = [];
    heard.add((m) => {
      if (m.sessionId !== sessionId) return;
      if (m.method === 'Page.javascriptDialogOpening') s('Page.handleJavaScriptDialog', { accept: true });
      if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    });
    await Promise.all([s('Page.enable'), s('Runtime.enable'), s('Emulation.setFocusEmulationEnabled', { enabled: true })]);
    const run = async (fn, ...args) => {
      const r = await s('Runtime.evaluate', { expression: `(${fn.toString()})(...${JSON.stringify(args)})`, awaitPromise: true, returnByValue: true });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
      return r.result.value;
    };
    return {
      id: targetId, errors, run,
      size: (width, height, scale = 1) => s('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: scale, mobile: false }),
      go: async (url) => {
        const loaded = new Promise((go) => { const f = (m) => { if (m.sessionId === sessionId && m.method === 'Page.loadEventFired') { heard.delete(f); go(); } }; heard.add(f); });
        const r = await s('Page.navigate', { url });
        if (r.errorText) throw new Error(`${url}: ${r.errorText}`);
        await loaded;
        await run(() => document.fonts.ready.then(() => true));
      },
      key: async (x) => { await s('Input.dispatchKeyEvent', { type: 'keyDown', ...KEYS[x] }); await s('Input.dispatchKeyEvent', { type: 'keyUp', ...KEYS[x], text: undefined }); },
      // as the page is laid out for paper, and the page as Chrome prints it: PDF in base64, in the size that the page names
      media: (media) => s('Emulation.setEmulatedMedia', { media }),
      print: async () => (await s('Page.printToPDF', { preferCSSPageSize: true, printBackground: true })).data,
      // a picture of the whole page, or of a part of it, as JPEG in base64
      picture: async ({ width, height, scale = 1, quality = 60, x = 0, y = 0 }) => (await s('Page.captureScreenshot', { format: 'jpeg', quality, captureBeyondViewport: true, clip: { x, y, width, height, scale } })).data,
    };
  }
  // a press on a link that opens a window of its own leaves an empty one behind
  const tidy = async (keep) => { for (const t of (await send('Target.getTargets')).targetInfos) if (t.type === 'page' && !keep.includes(t.targetId)) await send('Target.closeTarget', { targetId: t.targetId }).catch(() => {}); };
  return { tab, tidy, close: async () => { await send('Browser.close').catch(() => {}); line.close(); child.kill('SIGKILL'); await sleep(200); rmSync(home, { recursive: true, force: true, maxRetries: 5 }); } };
}

// work(item, place) for each item, in so many places at once
export async function each(items, places, work) {
  const left = [...items];
  await Promise.all(Array.from({ length: places }, async (_, place) => { while (left.length) await work(left.shift(), place); }));
}
