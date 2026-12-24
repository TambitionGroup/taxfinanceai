// OD-082: the text of the web views is readable. Every text colour of the style sheet against every ground it stands on
// has a contrast of at least 4.5 to 1, and the edge of an input field at least 3 to 1 (WCAG 2.2, 1.4.3 and 1.4.11).
import test from 'node:test';
import assert from 'node:assert/strict';
import { LOOKS, frame, lookAsset, lookOf } from '../src/look.js';

const sheets = {};
for (const look of Object.keys(LOOKS)) {
  const css = await lookAsset(`/app/assets/look${look === '1' ? '' : `-${look}`}.css`).text();
  sheets[look] = { css, root: Object.fromEntries([...css.match(/:root\{([^}]*)\}/)[1].matchAll(/--([a-z0-9]+):(#[0-9a-f]{6}|\d+ \d+ \d+)/g)].map((m) => [m[1], m[2]])) };
}
const lum = (hex) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((x) => (x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const contrast = (a, b) => {
  const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
};

for (const [look, { css, root }] of Object.entries(sheets)) {
  test(`look ${look}: text is readable on every ground (OD-082, OD-083)`, () => {
    for (const ground of ['ground', 'deep', 'raise', 'ok']) {
      for (const text of ['text', 'soft', 'link', 'gold', 'green', 'rose']) {
        const c = contrast(root[text], root[ground]);
        assert.ok(c >= 4.5, `${text} on ${ground}: ${c.toFixed(2)}`);
      }
    }
    for (const ground of ['ground', 'deep', 'raise']) assert.ok(contrast(root.edge, root[ground]) >= 3, `field edge on ${ground}`);
    for (const fill of ['act', 'act2', 'red']) assert.ok(contrast('#ffffff', root[fill]) >= 4.5, `white on ${fill}`);
  });

  test(`look ${look}: the colours are all defined, and no picture or type comes from another host`, () => {
    for (const [, name] of css.matchAll(/var\(--([a-z0-9]+)/g)) assert.ok(root[name], name);
    for (const [, url] of css.matchAll(/url\(([^)]+)\)/g)) {
      assert.ok(url.startsWith('/app/assets/'), url);
      assert.equal(lookAsset(url.split('?')[0])?.status, 200, url);
    }
  });
}

test('the style button names the three looks, marks the one in use and keeps the page (OD-083)', () => {
  const html = frame('Settings', '<p>x</p>', { csrf: 'c', look: '3', here: '/app/settings?company_id=x' });
  assert.ok(html.includes('href="/app/assets/look-3.css"') && html.includes('action="/app/look?back=%2Fapp%2Fsettings%3Fcompany_id%3Dx"'));
  assert.deepEqual([...html.matchAll(/name="look" value="(\d)" aria-pressed="(\w+)"/g)].map((m) => m.slice(1)), [['1', 'false'], ['2', 'false'], ['3', 'true']]);
  for (const bad of [undefined, null, '', '4', 'constructor', '3"><']) assert.equal(lookOf(bad), '1');
  assert.ok(frame('Sign in', '', {}).includes('href="/app/assets/look.css"'));
});

test('every page of a signed-in user has the menu with an icon beside each word', () => {
  const html = frame('Settings', '<p>x</p>', { csrf: 'c', view: 'settings', company: { id: 'i', name: 'Synthetic <Co>' }, counts: { confirm: 2 } });
  const items = [...html.matchAll(/<(?:a|button) class="nav"[^]*?<\/(?:a|button)>/g)].map((m) => m[0]);
  assert.ok(items.length >= 9, html);
  for (const i of items) assert.ok(i.includes('<svg class="i"'), i);
  assert.ok(html.includes('Synthetic &lt;Co&gt;') && !html.includes('<Co>'));
});
