// Step 6 (OD-168; R-212, R-213, R-222): the box that takes files on the website for the companies whose files lie in the platform's Drive. The person
// names the fiscal year and the kind; several files go one after the other; a phone offers its camera at the same button. Each file is checked three
// times: here before it is sent, by the database before an address for it exists, and by the server after it arrived (size and fingerprint as
// Google reports them). The browser sends the bytes straight to Google with an address that takes exactly this one file, or, when
// the administrator chose so, through the server, which keeps nothing.
import { escapeHtml as e } from './util.js';
import { SCRIPT_HEAD, icon, unknown, when } from './look.js';
import { textIn } from './lang.js';
import { KIND_TEXT } from './inbox_view.js';
import { DRIVE_ORIGIN } from './drive.js';

export const UPLOAD_KINDS = { ...KIND_TEXT, CONTRACT: 'Contracts', OTHER: 'Other papers' };
export const UPLOAD_TYPES = ['pdf', 'jpg', 'jpeg', 'png', 'csv', 'ofx', 'qbo', 'qfx', 'txt', 'xlsx', 'xls', 'docx', 'doc'];
export const UPLOAD_MB = 20;
// the page with the box may send to Google, no other page may
export const UPLOAD_CSP = `default-src 'self'; connect-src 'self' ${DRIVE_ORIGIN}; frame-ancestors 'none'; form-action 'self'; base-uri 'none'`;

const CODES = {
  'E-UPLOAD-TYPE': 'this type is not accepted. Accepted are PDF, JPG, PNG, Excel, Word, CSV, OFX, QBO, QFX and text files', 'E-UPLOAD-EMPTY': 'the file is empty', 'E-UPLOAD-EXPIRED': 'the time for sending has passed. Choose the file again',
  'E-UPLOAD-DIFFERENT': 'what arrived is not the file that was chosen. Please choose the file again', 'E-YEAR-LOCKED': 'the fiscal year is closed and takes no further file', 'E-STORE-ENDED': 'the storage of the platform is not available. The administrator has been notified; please try again later',
  'E-STORE-KEY': 'the storage of the platform is not available. The administrator has been notified; please try again later', 'E-STORE-BUSY': 'the storage does not answer at present. Please try again in a few minutes', 'E-STORE-DRIVE': 'the storage did not accept the file. Please try again in a few minutes',
  'E-STORE-REFUSED': 'the storage did not accept the file. Please contact the administrator', 'E-STORE-OWN-DRIVE': 'the files of this company lie in the Google Drive of its owner; put the file into the Inbox folder there', 'E-FILE-MISSING': 'the file is not available at present. The administrator has been notified',
  'E-STORE-NOT-THERE': 'the file did not arrive. Please choose it again', 'E-STORE-PLACE': 'the file did not arrive at its place and was not accepted. Please choose it again', 'E-STORE-TRASHED': 'the file did not arrive. Please choose it again', 'E-STORE-META': 'the file did not arrive completely. Please choose it again', 'E-INPUT': 'choose the fiscal year and the kind of the files', 'E-WEB-SESSION': 'you are signed out. Sign in again and choose the file once more',
  'E-WEB-FORM': 'this page is too old. Load it again and choose the file once more', 'E-CLIENT-LIMIT': 'the hours of use of this month are used up',
};
export const uploadLabels = () => [...Object.values(UPLOAD_KINDS), ...Object.values(CODES), ...Object.values(SAY), ...Object.values(STORE), uploadRefusal({ code: 'E-UPLOAD-SIZE', number: 34, max: 20 }), uploadRefusal({ code: 'E-UPLOAD-STORAGE', use: 490, max: 500, number: 12 }), ...['OTHER', ''].map((use) => uploadRefusal({ code: 'E-UPLOAD-DUPLICATE', name: 'a.pdf', use, next: '2026-01-31' })), ...lostLabels()];
// one refusal as a sentence, with the numbers that belong to it
export function uploadRefusal(r) {
  const code = String(r?.code ?? 'E-UNAVAILABLE');
  if (code === 'E-UPLOAD-SIZE') return `the file has ${r.number} MB; at most ${r.max ?? UPLOAD_MB} MB are accepted`;
  if (code === 'E-UPLOAD-STORAGE') return `the storage of this account is full: ${r.use} MB of ${r.max} MB are used and this file needs ${r.number} MB. Ask the administrator for more`;
  if (code === 'E-UPLOAD-DUPLICATE') return UPLOAD_KINDS[r.use] && r.next ? `the same file is there already under the name ${r.name}, kind ${UPLOAD_KINDS[r.use]}, received on ${r.next}` : 'the same file is there already';
  return CODES[code] ?? unknown(code);
}

const SAY = { wait: 'Waiting', check: 'Being checked', send: 'Being sent', store: 'Being stored', done: 'Stored', bad: 'Not stored', lost: 'The connection was lost. The file is sent again', read: 'the file cannot be read on this device. Please choose it again', net: 'the connection was lost. Please choose the file again',
  type: CODES['E-UPLOAD-TYPE'], empty: CODES['E-UPLOAD-EMPTY'], size: `at most ${UPLOAD_MB} MB are accepted for one file` };
const STORE = {
  WAITING: 'The storage of the platform is not connected yet, so files cannot be uploaded at present. The administrator connects it.',
  ENDED: 'The storage of the platform is not available at present: files cannot be uploaded or opened. The administrator has been notified. Nothing is lost.' };
// the line on every page of a company whose files cannot be reached
export const storeNotice = (state) => (STORE[state] ? `<p class="notice ${state === 'ENDED' ? 'bad' : 'warn'}" role="status">${STORE[state]}</p>` : '');

// years: the fiscal years of the company; y: the one of the switch
export function uploadHtml(csrf, cid, { years = [], y, kind = '' } = {}) {
  const list = [...new Set(years.map((x) => Number(x.year)).filter(Boolean))].sort((a, b) => b - a);
  const year = list.length ? `<select id="up-year" name="year" required>${y ? '' : '<option value="">Choose</option>'}${list.map((n) => `<option value="${n}"${n === Number(y?.year) ? ' selected' : ''}>${n}</option>`).join('')}</select>`
    : '<input type="text" id="up-year" name="year" pattern="(19|20)[0-9]{2}" maxlength="4" inputmode="numeric" required autocomplete="off">';
  return `<section class="panel upload" id="upload"><h2>Upload files</h2><form method="post" action="/app/upload/begin" data-upload data-max="${UPLOAD_MB}" data-types="${UPLOAD_TYPES.join(' ')}"><input type="hidden" name="csrf" value="${e(csrf)}"><input type="hidden" name="company_id" value="${e(cid)}">`
    + `<div class="fields"><div class="field"><label for="up-year">Fiscal year</label>${year}<span class="hint">The year in which the fiscal year starts</span></div>`
    + `<div class="field"><label for="up-kind">Kind</label><select id="up-kind" name="kind" required><option value="">Choose</option>${Object.entries(UPLOAD_KINDS).map(([k, t]) => `<option value="${k}"${k === kind ? ' selected' : ''}>${t}</option>`).join('')}</select></div>`
    + `<div class="field"><label for="up-files">Files to upload</label><input type="file" id="up-files" required multiple accept="${UPLOAD_TYPES.map((t) => `.${t}`).join(',')},image/jpeg,image/png,application/pdf"><span class="hint">PDF, JPG, PNG, Excel, Word, CSV, OFX, QBO, QFX or text, at most ${UPLOAD_MB} MB each. A phone can take a picture here.</span></div></div>`
    + `<p class="row"><button data-start disabled>${icon('send')}Upload</button> <a class="button quiet" href="/app/c/${e(cid)}/inbox" data-again hidden>${icon('refresh')}Show the files</a></p><ul class="uploads" aria-live="polite"></ul>`
    + `${Object.entries(SAY).map(([k, t]) => `<span data-say="${k}" hidden>${t}</span>`).join('')}</form><noscript><p class="notice warn">Files can be uploaded only when the browser allows scripts for this site.</p></noscript>`
    + '<script type="module" src="/app/assets/upload.js"></script></section>';
}

// what was announced and never arrived: it counts nowhere until it is sent again
const LOST = ['Not complete', 'These files did not arrive completely and do not count. Choose the same file again above; what is missing is sent.'];
const lostLabels = () => LOST;
export function lostHtml(list) {
  return list?.length ? `<section class="panel" id="lost"><h2>${LOST[0]}</h2><p>${LOST[1]}</p><table class="wide"><tr><th>File</th><th>Fiscal year</th><th>Kind</th><th>Started</th><th>By</th></tr>${
    list.map((u) => `<tr><td translate="no">${e(u.name)}</td><td translate="no">${e(u.year)}</td><td>${UPLOAD_KINDS[u.kind] ?? ''}</td><td>${e(when(u.at))}</td><td translate="no">${e(u.by ?? '')}</td></tr>`).join('')}</table></section>` : '';
}

function uploadPage(document, window) {
  const form = document.querySelector('[data-upload]');
  if (!form) return;
  const $ = (q) => form.querySelector(q);
  const say = (k) => ($(`[data-say="${k}"]`) || {}).textContent || '';
  const [start, list, files, again] = [$('[data-start]'), $('.uploads'), $('#up-files'), $('[data-again]')];
  const max = Number(form.dataset.max) * 1048576;
  const types = form.dataset.types.split(' ');
  let busy = false;
  const off = form.elements.kind.disabled;  // who may not upload sees the box grey, and it stays grey
  start.disabled = off;
  window.addEventListener('beforeunload', (ev) => { if (busy) ev.preventDefault(); });
  const post = async (path, fields, body) => {
    const data = new window.FormData();
    for (const [k, v] of Object.entries({ csrf: form.elements.csrf.value, company_id: form.elements.company_id.value, ...fields })) data.append(k, v);
    if (body) data.append('file', body);
    const res = await window.fetch(path, { method: 'POST', body: data, headers: { accept: 'application/json' } });
    if (!/^application\/json/.test(res.headers.get('content-type') || '')) throw new Error('no answer');
    return res.json();
  };
  const row = (file) => {
    const li = document.createElement('li');
    const [name, state, bar] = [document.createElement('b'), document.createElement('span'), document.createElement('progress')];
    name.textContent = file.name;
    name.setAttribute('translate', 'no');
    bar.hidden = true;
    li.append(name, state, bar);
    list.append(li);
    return (k, text) => {
      li.className = k === 'done' ? 'ok' : k === 'bad' ? 'bad' : '';
      state.textContent = say(k) + (text ? `: ${text}` : '');
      bar.hidden = k !== 'send';
    };
  };
  const one = async (file, show, year, kind) => {
    show('check');
    if (!types.includes((file.name.split('.').pop() || '').toLowerCase())) return show('bad', say('type'));
    if (!file.size) return show('bad', say('empty'));
    if (file.size > max) return show('bad', say('size'));
    let sum;
    try {
      sum = [...new Uint8Array(await window.crypto.subtle.digest('SHA-256', await file.arrayBuffer()))].map((b) => b.toString(16).padStart(2, '0')).join('');
    } catch {
      return show('bad', say('read'));  // moved, renamed or locked since it was chosen
    }
    let id = '';
    for (let n = 1; ; n += 1) {
      try {
        // after a lost answer the server may have the whole file: it is asked first, so that the same file is not taken for a second one
        let r = id ? await post('/app/upload/finish', { upload_id: id }) : null;
        if (!r?.ok || r.state === 'OPEN') r = await post('/app/upload/begin', { year, kind, name: file.name, size: String(file.size), sha256: sum });
        if (r.ok && r.state === 'OPEN') {
          id = r.upload_id;
          if (r.way === 'SERVER') {
            show('send');
            r = await post('/app/upload/send', { upload_id: id }, file);
          } else {
            // Google may have the whole file although its answer did not arrive: the server looks, so the end is asked in every case
            show('send');
            const sent = await window.fetch(r.url, { method: 'PUT', body: file, credentials: 'omit', referrerPolicy: 'no-referrer' }).then((x) => x.ok, () => false);
            show('store');
            r = await post('/app/upload/finish', { upload_id: id });
            if (!sent && r.ok && r.state === 'OPEN') throw new Error('lost');
          }
        }
        if (!r.ok) return show('bad', r.text);
        if (r.state === 'RECEIVED') {
          show('done');
          return true;
        }
        if (r.state !== 'OPEN') return show('bad', r.text);
        throw new Error('lost');
      } catch {
        if (n >= 3) return show('bad', say('net'));
        show('lost');
        await new Promise((go) => { window.setTimeout(go, n * 2000); });
      }
    }
  };
  // the year, the kind and the files are asked for by the browser; page.js says beside the field what is missing (field_script.js)
  form.addEventListener('submit', async (ev) => {
    if (ev.defaultPrevented) return;  // there is no connection
    ev.preventDefault();
    if (busy) return;
    const year = form.elements.year.value.trim();
    const kind = form.elements.kind.value;
    const chosen = [...files.files];
    busy = true;
    start.disabled = true;
    const rows = chosen.map((f) => [f, row(f)]);
    for (const [, show] of rows) show('wait');
    let good = 0;
    for (const [f, show] of rows) if (await one(f, show, year, kind)) good += 1;
    busy = false;
    start.disabled = off;
    files.value = '';
    again.hidden = false;
    if (good === rows.length) window.setTimeout(() => { if (!files.files.length) window.location.assign(`${again.href}?year=${encodeURIComponent(year)}`); }, 1500);
  });
}
// what stops an upload before it reaches the database, as the script of the box reads it: signed out, an old page, the hours of the month
export const uploadStop = (code, lang) => new Response(JSON.stringify({ ok: false, code, text: textIn(uploadRefusal({ code }), lang) }), { status: 200, headers: { 'content-type': 'application/json', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' } });
export const uploadScript = () => `${SCRIPT_HEAD}(${uploadPage.toString()})(document, window);\n`;

const FIELDS = { year: /^[0-9]{4}$/, size: /^[0-9]{1,12}$/ };
// The three steps of the script -> { status, body } in JSON, or null. deps: { call, store, origin, lang }
// begin: the database takes the announcement, then the store gives the address; finish: the database says whose upload it is, then the store looks at the file
export async function uploadPost(step, form, cid, { call, store, origin, lang }) {
  const say = (r) => ({ ok: r.ok === true, ...(r.upload_id ? { upload_id: r.upload_id } : {}), ...(r.state ? { state: r.state } : {}), ...(r.way ? { way: r.way } : {}), ...(r.url ? { url: r.url } : {}),
    ...(r.ok !== true || r.code ? { text: textIn(uploadRefusal(r), lang) } : {}) });
  const field = (k) => String(form.get(k) ?? '').trim();
  const own = async (work) => {
    try {
      return await work();
    } catch (x) {
      return { ok: false, code: x?.code ?? 'E-UNAVAILABLE' };
    }
  };
  if (step === 'begin') {
    if (!FIELDS.year.test(field('year')) || !FIELDS.size.test(field('size'))) return say({ code: 'E-INPUT' });
    const r = await call('upload_begin', { company_id: cid, year: Number(field('year')), kind: field('kind'), name: field('name'), size: Number(field('size')), sha256: field('sha256') });
    if (!r.ok || r.way === 'SERVER') return say(r);
    return say({ ...r, ...await own(async () => ({ ok: true, ...await store.begin(cid, r.upload_id, origin) })) });
  }
  if (step !== 'finish' && step !== 'send') return null;
  const r = await call('upload_finish', { company_id: cid, upload_id: field('upload_id') });  // it belongs to this person
  if (!r.ok || r.state !== 'OPEN') return say(r);
  const file = form.get('file');
  const bytes = step === 'send' && typeof file?.arrayBuffer === 'function' && file.size <= UPLOAD_MB * 1048576 ? new Uint8Array(await file.arrayBuffer()) : null;
  if (step === 'send' && !bytes) return say({ code: 'E-UPLOAD-DIFFERENT' });
  return say({ ...r, ...await own(async () => ({ ok: true, ...await (bytes ? store.send(cid, r.upload_id, bytes) : store.finish(cid, r.upload_id)) })) });
}
