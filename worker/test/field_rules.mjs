// Criterion 22.15 (R-277): the runner of tests/test_field_rules.py. The real Worker (createWorker, worker/src/app.js) as tfai_app on an isolated synthetic test database. For each case it opens the
// page as a person does, takes the form that stands there with everything a browser would send of it, changes the named fields and presses the button. It writes what came back: the page, its state
// and every tool call with its answer, and for the sentences of the case what the word lists of the Worker say. Every outbound request fails. Synthetic data only.
//   node --import ./test/register.mjs test/field_rules.mjs <file with the cases>
import { readFileSync, writeFileSync } from 'node:fs';
import pg from 'pg';
import { createWorker } from '../src/app.js';
import { textIn } from '../src/lang.js';
import { FakeKV, guardNetwork } from './fakes.mjs';

guardNetwork();
const { dsn, binding: B, out, cases, says } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const ORIGIN = 'https://tfai.test';
const pool = new pg.Pool({ connectionString: dsn, max: 2 });
let calls = [];
let asks = false;
const query = () => async (text, params) => {
  const { rows } = await pool.query(text, params);
  if (/\btfai_web_call\(/.test(text)) calls.push({ tool: params[2], input: typeof params[3] === 'string' ? JSON.parse(params[3]) : params[3], answer: Object.values(rows[0] ?? {})[0] });
  // a form that only asks (a report with its choices) is answered by the reads of the page
  if (asks && /\btfai_web_page\(/.test(text)) for (const x of Object.values(rows[0] ?? {})[0]?.results ?? []) calls.push({ tool: x.tool, input: x.input, answer: x.result });
  return rows;
};
const worker = createWorker({ query, fetch: async (url) => { throw new Error(`unexpected outbound request ${url}`); } });
const env = { OAUTH_KV: new FakeKV(), PUBLIC_ORIGIN: ORIGIN, GOOGLE_CLIENT_ID: 'tfai-test.apps.example', GOOGLE_CLIENT_SECRET: 'google-secret', INSTANCE_UID: B.instance_uid, CONTRACT_DIGEST: B.contract_digest,
  SCHEMA_HEAD_MIN: String(B.schema_head), SCHEMA_HEAD_MAX: String(B.schema_head), DEPLOY_EPOCH: String(B.deploy_epoch), DATA_CLASS: B.data_class };
const ctx = { waitUntil() {}, passThroughOnException() {} };
const back = (v) => v.replaceAll('&quot;', '"').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
const attr = (attrs, n) => { const m = attrs.match(new RegExp(`(?<![\\w-])${n}="([^"]*)"`)); return m ? back(m[1]) : undefined; };
// what a browser sends of a form: texts, chosen options, marked boxes
function sent(html) {
  const f = [];
  for (const [, box, list, inner, area, text] of html.matchAll(/<input\b([^>]*)>|<select\b([^>]*)>([^]*?)<\/select>|<textarea\b([^>]*)>([^]*?)<\/textarea>/g)) {
    const attrs = box ?? list ?? area;
    const name = attr(attrs, 'name');
    const type = attr(attrs, 'type');
    if (!name || /\bdisabled\b/.test(attrs) || type === 'file' || type === 'submit' || (/^(checkbox|radio)$/.test(type ?? '') && !/\bchecked\b/.test(attrs))) continue;
    if (inner === undefined) { f.push([name, text === undefined ? attr(attrs, 'value') ?? (type === 'checkbox' ? 'on' : '') : back(text)]); continue; }
    const options = [...inner.matchAll(/<option\b([^>]*)>([^<]*)/g)].map(([, a, t]) => [attr(a, 'value') ?? back(t), /\bselected\b/.test(a)]);
    const chosen = options.filter((o) => o[1]);
    for (const [v] of chosen.length ? chosen : /\bmultiple\b/.test(attrs) ? [] : options.slice(0, 1)) f.push([name, v]);
  }
  return f;
}
const open = (path, token, lang, init = {}) => worker.fetch(new Request(path.startsWith('http') ? path : `${ORIGIN}${path}`, { redirect: 'manual', ...init,
  headers: { ...(init.method === 'POST' ? { origin: ORIGIN, 'sec-fetch-site': 'same-origin' } : {}), cookie: `__Host-tfai_s=${token}; __Host-tfai_g=${lang}; __Host-tfai_y=${year}` } }), env, ctx);
// the choice of the year, as the first page with "year=2026" leaves it in the browser; the clock of this machine may stand in another year
let year = '';

async function press(c, lang) {
  year = `${c.path.split('/')[3]}:2026`;
  const first = await open(c.path, c.token, lang);
  const html = await first.text();
  if (first.status !== 200) return { fault: `the page answers ${first.status}`, page: html };
  const forms = [...html.matchAll(/<form\b([^>]*)>([^]*?)<\/form>/g)].filter(([, a, inner]) => (c.action ? attr(a, 'action') === c.action || inner.includes(`formaction="${c.action}"`) : attr(a, 'method') === 'get')
    && (!c.holds || Object.entries(c.holds).every(([k, v]) => sent(inner).some((x) => x[0] === k && x[1] === v))) && (!c.has || new RegExp(` name="${c.has}"`).test(inner)));
  if (!forms.length) return { fault: `no form ${c.action ?? c.has} on the page`, page: html };
  const [, attrs, inner] = forms[0];
  let fields = sent(inner);
  const missing = Object.keys(c.set).filter((k) => c.set[k] !== null && !(c.add ?? []).includes(k) && !new RegExp(` name="${k.replaceAll('.', '\\.')}"`).test(inner));
  if (missing.length) return { fault: `the form has no field ${missing.join(', ')}; it has ${[...new Set([...inner.matchAll(/ name="([^"]*)"/g)].map((m) => m[1]))].join(', ')}`, page: html };
  for (const [k, v] of Object.entries(c.set)) {
    const at = fields.findIndex((x) => x[0] === k);
    fields = fields.filter((x) => x[0] !== k);
    const values = v === null ? [] : Array.isArray(v) ? v : [v];
    fields.splice(at < 0 ? fields.length : at, 0, ...values.map((x) => [k, x]));
  }
  calls = [];
  let res;
  if (attr(attrs, 'method') === 'get') {
    const u = new URL(attr(attrs, 'action') ?? c.path, `${ORIGIN}${c.path}`);
    u.search = new URLSearchParams(fields).toString();
    asks = true;
    res = await open(u.href, c.token, lang);
    asks = false;
  } else {
    const multi = attr(attrs, 'enctype') === 'multipart/form-data';
    const body = multi ? new FormData() : new URLSearchParams();
    for (const [k, v] of fields) body.append(k, v);
    for (const [k, f] of Object.entries(c.files ?? {})) body.append(k, new File([Buffer.from(f.base64, 'base64')], f.name, { type: f.type }));
    res = await open(c.action, c.token, lang, { method: 'POST', body });
  }
  const answer = { status: res.status, location: res.headers.get('location'), calls: [...calls], sent: fields };
  // after a success the Worker may send the browser on to the page of the record
  const text = await res.text();
  answer.page = res.status >= 300 && res.status < 400 && answer.location ? await (await open(answer.location, c.token, lang)).text() : text;
  return answer;
}

const answers = [];
try {
  for (const c of cases) {
    const got = {};
    for (const lang of c.langs ?? ['en']) {
      try { got[lang] = await press(c, lang); } catch (e) { got[lang] = { fault: String(e?.stack ?? e).slice(0, 1500), page: '' }; }
    }
    answers.push({ name: c.name, got });
  }
} finally {
  await pool.end();
}
writeFileSync(out, JSON.stringify({ answers, says: Object.fromEntries((says ?? []).map((s) => [s, { en: s, zh: textIn(s, 'zh'), zht: textIn(s, 'zht') }])) }));
