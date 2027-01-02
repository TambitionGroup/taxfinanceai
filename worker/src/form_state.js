// The form that a person sent and the system refused (next version, full pass; R-289, F-528). The page comes back with the same form: what was
// typed stands in it again, the reason of the refusal stands beside the field it belongs to, a closed part around it is open, and the
// field has the focus. One function does this for every page, on the finished page, so that no page can forget it. The forms of step 7
// (data-form) write their own messages and are left alone. Hidden fields keep the values of the page as it is now; a password or a field
// marked data-secret is never written back. Pure functions; the text comes translated and is escaped here.
import { escapeHtml as e } from './util.js';

const TAG = /<(\/?)([a-z][a-z0-9]*)((?:\s+[a-zA-Z][a-zA-Z0-9:_-]*(?:="[^"]*")?)*)\s*\/?>/g;
const ATTR = /\s+([a-zA-Z][a-zA-Z0-9:_-]*)(?:="([^"]*)")?/g;
const VOID = new Set(['area', 'base', 'br', 'col', 'hr', 'img', 'input', 'link', 'meta', 'source', 'wbr', 'path', 'circle', 'rect', 'line', 'use']);
const CONTROL = new Set(['input', 'select', 'textarea']);
const SILENT = new Set(['hidden', 'submit', 'button', 'reset', 'image']);
const ENTITY = { '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" };
const plain = (v) => String(v ?? '').replace(/&(?:amp|lt|gt|quot|#39);/g, (x) => ENTITY[x]);
const attrsOf = (raw) => Object.fromEntries([...raw.matchAll(ATTR)].map((m) => [m[1], m[2] === undefined ? '' : plain(m[2])]));

// Every form of the page with its controls: where each tag stands, and the details and the field box around each control
export function formsOf(body) {
  const forms = [];
  const apart = [];  // controls that stand outside their form and name it (form="id")
  const stack = [];
  let form = null;
  let open = null;  // the select or the text area whose end is looked for
  for (const m of body.matchAll(TAG)) {
    const [raw, end, name, rest] = m;
    if (open && !(end && name === open.tag)) {
      if (name === 'option' && !end) open.options.push({ at: m.index, raw, attrs: attrsOf(rest), text: m.index + raw.length });
      continue;
    }
    if (end) {
      if (open) { open.close = m.index; open = null; continue; }
      if (name === 'form') form = null;
      const i = stack.findLastIndex((x) => x.name === name);
      if (i >= 0) for (const x of stack.splice(i)) x.close = m.index;
      continue;
    }
    const attrs = attrsOf(rest);
    if (name === 'form') { form = { action: attrs.action ?? '', attrs, controls: [] }; forms.push(form); }
    if (CONTROL.has(name)) {
      const c = { tag: name, raw, at: m.index, after: m.index + raw.length, attrs, name: attrs.name ?? '', type: name === 'input' ? attrs.type ?? 'text' : name, options: [], around: [...stack] };
      if (name !== 'input') open = c;
      if (attrs.form) apart.push(c);
      else if (form) form.controls.push(c);
    } else if (!VOID.has(name) && !raw.endsWith('/>')) stack.push({ name, raw, at: m.index, attrs });
  }
  for (const c of apart) forms.find((f) => f.attrs.id === c.attrs.form)?.controls.push(c);
  return forms;
}
const shownOf = (f) => f.controls.filter((c) => c.name && !SILENT.has(c.type) && !('disabled' in c.attrs));
const valuesOf = (sent, name) => sent.getAll(name).map((v) => (typeof v === 'string' ? v : ''));

// The form of the page that was sent: the same address, the same record behind it, and the fields that were sent
const RECORD = /(^|_)id$|^(key|code|kind|section|purpose|n|no|all|form|part|role|what)$/;
function findForm(forms, action, sent) {
  let best = null;
  for (const f of forms) {
    if (f.action !== action || 'data-form' in f.attrs || !shownOf(f).length) continue;
    let score = 0;
    let other = false;
    for (const c of f.controls) {
      if (c.type === 'hidden') {
        if (c.name === 'csrf' || c.name === 'company_id') continue;
        const same = sent.has(c.name) && valuesOf(sent, c.name).includes(c.attrs.value ?? '');
        if (!same && RECORD.test(c.name)) other = true;
        score += same ? 2 : -1;
      } else if (['checkbox', 'radio'].includes(c.type)) {
        if (valuesOf(sent, c.name).includes(c.attrs.value ?? 'on')) score += 2;  // the box that was ticked, not only one of the same name
      } else if (c.name && sent.has(c.name)) score += 1;
    }
    for (const name of new Set(sent.keys())) if (RECORD.test(name) && name !== 'company_id' && !f.controls.some((c) => c.name === name)) score -= 1;
    if (!other && (!best || score > best.score)) best = { f, score };
  }
  return best?.f ?? null;
}

// Names under which the database speaks of a field that the form calls otherwise
const ALSO = { note: ['reason', 'text'], reason: ['note', 'reason_code'], body: ['text', 'note'], text: ['note', 'body'], year: ['to_year', 'fiscal_year'], fiscal_year: ['year'], kind: ['to_kind'], folder_id: ['link'], account_id: ['account'], day: ['date', 'own'], currency: ['own'],
  supplier: ['v_party'], customer: ['v_party'], opening_km: ['km:*'], kinds: ['kind', 'kind:*'], accounts: ['account:*'], includes: ['in:*'], areas: ['name:*', 'size:*'] };
// Codes that name no field, with the field they always mean
const OF_CODE = { 'E-REASON-MISSING': ['reason_code', 'reason', 'note'], 'E-INPUT-REASON': ['reason', 'note', 'reason_code'], 'E-INVOICE-REASON': ['reason', 'note', 'reason_code'], 'E-INPUT-FOLDER': ['link'], 'E-INPUT-DATE': ['day', 'date'], 'E-INPUT-AMOUNT': ['amount'], 'E-INPUT-TEXT': ['note', 'reason', 'text', 'body', 'name'],
  'E-NAME-EXISTS': ['name', 'legal_name'], 'E-RESET-NAME-MISMATCH': ['typed_name'], 'E-ACCOUNT-NUMBER-USED': ['number', 'account_number'], 'E-NUMBER-TAKEN': ['number'], 'E-INBOX-SAME': ['to_kind', 'to_year'], 'E-SIN': ['sin'], 'E-SIN-KEY': ['sin'], NOTHING: ['line'] };
// The field a refusal speaks of: the one it names, else the one its code always means, else the first one that the form itself needs and that is empty
function faultOf(form, sent, refusal) {
  const shown = shownOf(form);
  const filled = (c) => valuesOf(sent, c.name).some((v) => v.trim());
  // kind:* stands for a row of fields of one sort: the first one that was filled in, else the first one
  const has = (name) => { if (!name.endsWith('*')) return shown.find((c) => c.name === name); const row = shown.filter((c) => c.name.startsWith(name.slice(0, -1))); return row.find(filled) ?? row[0]; };
  const at = refusal?.field;
  const named = at ? [at, `v_${at}`, ...(ALSO[at] ?? [])] : [];
  for (const name of [...named, ...(OF_CODE[refusal?.code] ?? [])]) {
    const c = has(name);
    if (!c) continue;
    // the list of reasons is right when one was chosen: then the own words are missing
    if (c.name === 'reason_code' && sent.get('reason_code') && has('reason')) return has('reason');
    return c;
  }
  const code = String(refusal?.code ?? '');
  if (code && !/^E-(INPUT|FIELD)/.test(code)) return null;
  return shown.find((c) => 'required' in c.attrs && !filled(c)) ?? null;
}

// one attribute of a tag set or (null) taken away; the others stay as they are
const setAttr = (raw, name, value) => {
  const [, tag, rest, end] = raw.match(/^<([a-z][a-z0-9]*)([^]*?)\s*(\/?)>$/);
  const kept = [...rest.matchAll(ATTR)].filter((m) => m[1] !== name).map((m) => m[0]).join('');
  return `<${tag}${kept}${value === null ? '' : value === '' && name !== 'value' ? ` ${name}` : ` ${name}="${e(value)}"`}${end}>`;
};

// body: the finished page; sent: { action, form: what arrived (FormData), refusal: the answer of the database or { field }, says: the reason in the
// language of the page }. Nothing changes when the form does not stand on the page any more.
export function formState(body, { action, form: sent, refusal = null, says = '' }) {
  const forms = formsOf(body);
  const form = findForm(forms, action, sent);
  if (!form) return body;
  const edits = [];
  const put = (from, to, text) => edits.push({ from, to, text, n: edits.length });
  const fault = says ? faultOf(form, sent, refusal) : null;
  const id = fault ? fault.attrs.id || 'refused-field' : '';
  for (const c of shownOf(form)) {
    const given = valuesOf(sent, c.name);
    const keep = !('data-secret' in c.attrs) && !['password', 'file'].includes(c.type);
    let raw = c.raw;
    // a box with data-of stands only for what the page offered: one that the sent page did not show keeps its tick
    if (c.attrs['data-of'] && !valuesOf(sent, c.attrs['data-of']).includes(c.attrs.value ?? 'on')) raw = c.raw;
    else if (keep && ['checkbox', 'radio'].includes(c.type)) raw = setAttr(raw, 'checked', given.includes(c.attrs.value ?? 'on') ? '' : null);
    else if (keep && c.tag === 'input' && sent.has(c.name)) raw = setAttr(raw, 'value', given[shownOf(form).filter((x) => x.name === c.name).indexOf(c)] ?? given[0]);
    else if (keep && c.tag === 'textarea' && sent.has(c.name)) put(c.after, c.close, e(given[0] ?? ''));
    else if (keep && c.tag === 'select' && sent.has(c.name) && c.options.some((o) => given.includes(o.attrs.value ?? ''))) {
      for (const o of c.options) {
        const text = setAttr(o.raw, 'selected', given.includes(o.attrs.value ?? '') ? '' : null);
        if (text !== o.raw) put(o.at, o.at + o.raw.length, text);
      }
    }
    if (c === fault) {
      for (const [k, v] of [['id', id], ['aria-invalid', 'true'], ['aria-describedby', `m-${id}`], ['autofocus', '']]) raw = setAttr(raw, k, v);
    }
    if (raw !== c.raw) put(c.at, c.at + c.raw.length, raw);
  }
  if (fault) {
    const text = `<span class="msg wrong" id="m-${e(id)}" translate="no">${e(says)}</span>`;
    const box = fault.around.findLast((x) => /(^|\s)(field|share)(\s|$)/.test(x.attrs.class ?? ''));
    const label = fault.around.findLast((x) => x.name === 'label');
    const table = fault.type === 'checkbox' ? fault.around.slice(fault.around.findLastIndex((x) => x.name === 'form') + 1).findLast((x) => x.name === 'table') : null;  // the boxes of a list: the message stands above the list
    if (box) {
      put(box.at, box.at + box.raw.length, setAttr(box.raw, 'class', `${box.attrs.class} bad`));
      put(box.close, box.close, text);
    } else if (table) put(table.at, table.at, text);
    else {
      const at = label ? label.close + '</label>'.length : fault.tag === 'input' ? fault.at + fault.raw.length : fault.close + `</${fault.tag}>`.length;
      put(at, at, text);
    }
    for (const x of fault.around) if (x.name === 'details' && !('open' in x.attrs)) put(x.at, x.at + x.raw.length, setAttr(x.raw, 'open', ''));
  }
  let out = '';
  let at = 0;
  for (const x of edits.sort((a, b) => a.from - b.from || a.n - b.n)) { out += body.slice(at, x.from) + x.text; at = Math.max(at, x.to); }
  return out + body.slice(at);
}

// The reason alone, without the words in front of it ("Not done: ..."); in the language it was translated into
export const reasonIn = (text) => {
  const t = String(text ?? '').trim();
  const m = t.match(/^[^:：.。]{1,60}[:：]\s*([^]+)$/);
  const say = m ? m[1].trim() : t;
  return say ? say[0].toUpperCase() + say.slice(1) : '';
};
