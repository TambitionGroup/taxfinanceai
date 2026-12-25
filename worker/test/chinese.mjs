// OD-110: every page a Node test makes is put into Chinese as well, and each English text of it that has no entry in
// src/zh.js fails the test file with that text. So a new sentence of a view cannot stay English for a user who reads
// Chinese. Data is not a sentence: codes, identifiers, amounts, and the names the synthetic fixtures use.
import { localize } from '../src/lang.js';

const DATA = [/^[^A-Za-z]*$/, /^&?[a-z]+;?$/, /synthetic/i, /^[A-Z0-9][A-Z0-9_.:-]*$/, /^-?[0-9.,]+ [A-Z]{3}$/, /\.(pdf|csv|xlsx|docx|html|txt)$/i, /^rev-\w+$/,
  /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/, /^[0-9a-f]{64}$/, /^TFAI-Backups\//, /^tfai_[a-z0-9_]+$/,
  /^TaxFinanceAI$/, /^https:\/\//, /^Google Drive (&rsaquo;|\u203a) TaxFinanceAI/];
// Chinese text that still holds an English word at its start before a Chinese colon, or two English words in small letters
const HALF = /[\u4e00-\u9fff].*\b[a-z]{3,} [a-z]{3,}\b|\b[a-z]{3,} [a-z]{3,}\b.*[\u4e00-\u9fff]|^\s*[A-Z][a-z]{2,}\uff1a/s;
export function untranslated(html) {
  const left = new Set();
  const zh = localize(html, 'zh', (t) => { if (!DATA.some((re) => re.test(t))) left.add(t); });
  // a general entry such as 'Use {v1}' can take a sentence that has no entry of its own and leave half of it in English
  const seen = zh.replace(/<(script|style)\b.*?<\/\1>/gs, '').replace(/<(\w+)[^>]*translate="no"[^>]*>.*?<\/\1>/gs, '');
  for (const t of seen.split(/<[^>]*>/)) if (HALF.test(t) && !/synthetic/i.test(t)) left.add(t.trim());
  return [...left];
}

const left = new Set();
const Original = globalThis.Response;
globalThis.Response = class Response extends Original {
  constructor(body, init) {
    super(body, init);
    if (typeof body === 'string' && body.startsWith('<!doctype html><html lang="en">')) for (const t of untranslated(body)) left.add(t);
  }
};
process.on('exit', () => {
  if (!left.size) return;
  console.log(`No Chinese entry in worker/src/zh.js for:\n${[...left].map((t) => `  ${t}`).join('\n')}`);
  process.exitCode = 1;
});
