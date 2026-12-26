// R-036: the words of trial and construction never appear in a text of the pages, in either language. The texts of
// the pages are the entries of the text register (src/zh.js): the test files of the views fail on a sentence without one.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ZH, ZH_FORMS } from '../src/zh.js';

const FORBIDDEN = /\b(test|tests|tested|testing|demo|sample|temporary|placeholder|dummy|coming soon|not implemented|todo|beta|debug)\b|测试|临时|示例|演示|占位|待开发|调试|暂定|測試|臨時|示例|演示/i;

test('no text of the pages holds a word of trial or construction', () => {
  const texts = [ZH, ZH_FORMS].flatMap((r) => Object.entries(r).flat(2)).filter((t) => typeof t === 'string');
  assert.ok(texts.length > 1000, 'the register was read');
  assert.deepEqual(texts.filter((t) => FORBIDDEN.test(t)), []);
});
