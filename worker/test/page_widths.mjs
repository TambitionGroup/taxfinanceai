// Writes one page to be opened in a real browser: the page Decisions with a long decision, in windows of 1,440, 1,100, 390 and 360 pixels (criterion 5.24).
// Every window is measured there, and the result stands in the element "result" (tests/test_page_widths.py). Synthetic values only.
import { decisionsHtml } from '../src/decision_view.js';
import { localize } from '../src/lang.js';
import { frame, lookAsset } from '../src/look.js';

const CID = '00000000-0000-4000-8000-0000000000aa';
const long = 'The synthetic supplier sent a corrected document for the same purchase, and the amount on the bank line fits the corrected one. '.repeat(5);
const decision = (n) => ({ decision_id: `00000000-0000-4000-8000-00000000000${n}`, decision_sha256: 'ab'.repeat(32), tool: 'line_answer', proposed_at: '2027-01-05T15:00:00Z', proposed_via: 'MCP', subject_current: 'CURRENT',
  input: { answers: Array.from({ length: 20 }, (_, i) => ({ line_id: `L-${n}-${i}`, answer: 'BUSINESS', reason: long })), reason: long }, preview: { lines: 20 }, subject: { lines: 20 },
  about: [{ document: `Synthetic-Statement-With-A-Very-Long-File-Name-${'0123456789'.repeat(9)}.pdf`, amount_minor: 1234567, currency: 'CAD', date: '2026-12-31' }] });
const css = await lookAsset('/app/assets/look.css').text();
const windows = [];
for (const lang of ['en', 'zh', 'zht']) {
  const page = localize(frame('Decisions', decisionsHtml({ ok: true, decisions: [decision(1), decision(2)] }, CID, 'c').body, { csrf: 'c', lang, view: 'decisions', here: '/app/', look: '1', company: { id: CID, name: 'CO-A Synthetic', code: 'COA' } }), lang)
    .replace(/<link rel="stylesheet"[^>]*>/, () => `<style>${css}</style>`).replace(/<script[^>]*src=[^>]*><\/script>/g, '')
    .replaceAll('/app/assets/icon-192.png', 'data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==');  // a picture that is there takes its place
  for (const width of [1440, 1100, 390, 360]) windows.push({ lang, width, page: width < 700 ? page.replace('</head>', '<style>html{scrollbar-width:none}</style></head>') : page });  // a phone draws its scroll bar over the page
}
const attr = (t) => t.replaceAll('&', '&amp;').replaceAll('"', '&quot;');

function measure() {
  const out = [...document.querySelectorAll('iframe')].map((f) => {
    const doc = f.contentDocument;
    const box = (x) => { const r = x.getBoundingClientRect(); return { left: r.left, right: r.right, top: r.top, bottom: r.bottom, width: r.width }; };
    const card = doc.querySelector('.decision');
    const proof = box(card.querySelector('.proof'));
    const act = box(card.querySelector('.act'));
    const chars = Math.max(...[...doc.querySelectorAll('.body p')].map((p) => {
      const one = doc.createElement('span');
      one.textContent = '0'.repeat(10);
      p.append(one);
      const w = one.getBoundingClientRect().width / 10;
      one.remove();
      return p.getBoundingClientRect().width / w;
    }));
    const root = doc.documentElement;
    const sideways = root.scrollWidth - root.clientWidth;
    const over = sideways > 0 ? [...doc.body.querySelectorAll('*')].filter((x) => x.getBoundingClientRect().right > root.clientWidth + 1).slice(0, 8).map((x) => `${x.tagName}.${x.className?.baseVal ?? x.className} ${Math.round(x.getBoundingClientRect().right)}`) : [];
    const name = doc.querySelector('.top .brand');
    const named = name.scrollWidth <= name.clientWidth;  // the name of the product is not cut
    f.contentWindow.scrollTo(0, card.getBoundingClientRect().top + card.getBoundingClientRect().height - 900);  // the end of the evidence
    const late = box(card.querySelector('.act button'));
    return { lang: f.dataset.lang, width: Number(f.width), sideways, over, named, chars, proof, act, late, tall: card.getBoundingClientRect().height };
  });
  document.getElementById('result').textContent = JSON.stringify(out);
}
process.stdout.write(`<!doctype html><meta charset="utf-8"><pre id="result"></pre>${windows.map((w) => `<iframe width="${w.width}" height="900" data-lang="${w.lang}" srcdoc="${attr(w.page)}"></iframe>`).join('')}`
  + `<script>addEventListener('load', ${measure.toString()})</script>`);
