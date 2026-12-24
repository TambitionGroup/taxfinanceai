// OD-082: the text of the web views is readable. Every text colour of the style sheet against every ground it stands on
// has a contrast of at least 4.5 to 1, and the edge of an input field at least 3 to 1 (WCAG 2.2, 1.4.3 and 1.4.11).
import test from 'node:test';
import assert from 'node:assert/strict';
import { frame, lookAsset } from '../src/look.js';

const css = await lookAsset('/app/assets/look.css').text();
const root = Object.fromEntries([...css.match(/:root\{([^}]*)\}/)[1].matchAll(/--([a-z0-9]+):(#[0-9a-f]{6})/g)].map((m) => [m[1], m[2]]));
const lum = (hex) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((x) => (x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const contrast = (a, b) => {
  const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
};

test('text is readable on every ground (OD-082)', () => {
  for (const ground of ['ground', 'deep', 'raise']) {
    for (const text of ['text', 'soft', 'link', 'gold', 'green', 'rose']) {
      const c = contrast(root[text], root[ground]);
      assert.ok(c >= 4.5, `${text} on ${ground}: ${c.toFixed(2)}`);
    }
    assert.ok(contrast('#6fa3bd', root[ground]) >= 3, `field edge on ${ground}`);
  }
  for (const fill of ['act', 'act2', 'red']) assert.ok(contrast('#ffffff', root[fill]) >= 4.5, `white on ${fill}`);
});

test('the colours of the style sheet are all defined, and no picture or type comes from another host', () => {
  for (const [, name] of css.matchAll(/var\(--([a-z0-9]+)/g)) assert.ok(root[name], name);
  for (const [, url] of css.matchAll(/url\(([^)]+)\)/g)) {
    assert.ok(url.startsWith('/app/assets/'), url);
    assert.equal(lookAsset(url)?.status, 200, url);
  }
});

test('every page of a signed-in user has the menu with an icon beside each word', () => {
  const html = frame('Settings', '<p>x</p>', { csrf: 'c', view: 'settings', company: { id: 'i', name: 'Synthetic <Co>' }, counts: { confirm: 2 } });
  const items = [...html.matchAll(/<(?:a|button) class="nav"[^]*?<\/(?:a|button)>/g)].map((m) => m[0]);
  assert.ok(items.length >= 9, html);
  for (const i of items) assert.ok(i.includes('<svg class="i"'), i);
  assert.ok(html.includes('Synthetic &lt;Co&gt;') && !html.includes('<Co>'));
});
