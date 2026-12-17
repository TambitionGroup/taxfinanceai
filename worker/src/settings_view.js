// R1a Settings web view (FSD 1.0 FU-11 item 0, FU-4, FU-28; SET-004, SET-005, SET-008, UI-017, NFR-017).
// The forms of screens S02 to S05 and field F-090 (S08) with the SET-008 lists. Every input carries the rule ID of
// its field (data-rule) and is checked on change and on submit in the browser by the same code and rule file as the
// Worker (field_check.js, sent as /app/assets/settings.js); K3 checks every rule again and decides. The view submits
// the whole content as a new settings version from the current one; a material change waits for the user's
// confirmation of the exact version (number and content hash shown with its impact list).
import { FIELD_RULES } from './field_rules.js';
import { makeFieldCheck, message } from './field_check.js';
import { escapeHtml, UUID_RE } from './util.js';

const R = (id) => FIELD_RULES.rules[id];

// The settings content's sections and their fields, keyed by rule ID (K3 tfai_settings_rule)
export const SECTIONS = [
  { key: 'profile', title: 'Company profile (S02)', fields: ['F-010', 'F-011', 'F-012', 'F-013', 'F-014', 'F-015',
    'F-016', 'F-017', 'F-018', 'F-019', 'F-020', 'F-021', 'F-022', 'F-023', 'F-024', 'F-025', 'F-026', 'F-027', 'F-028'] },
  { key: 'tax', title: 'Tax registration (S03)', fields: ['F-030', 'F-031', 'F-032', 'F-033', 'F-034', 'F-035', 'F-036',
    'F-037', 'F-038', 'F-039', 'F-040', 'F-041', 'F-042', 'F-043'] },
  { key: 'fiscal', title: 'Fiscal year (S04)', fields: ['F-050', 'F-051', 'F-055'] },
  { key: 'ledger', title: 'Designated ledger (S08)', fields: ['F-090', 'F-096', 'F-097', 'F-098'] },
  { key: 'notes', title: 'Note (not material)', fields: ['F-029'] },
];
export const PERIOD_FIELDS = ['F-052', 'F-053', 'F-054', 'F-056'];
export const ACCOUNT_FIELDS = ['F-060', 'F-061', 'F-062', 'F-063', 'F-064', 'F-065', 'F-066', 'F-067'];
const PROVENANCE = { ENTERED: 'entered', USER_CONFIRMED: 'confirmed by you', CPA_CONFIRMED: 'matches a CPA document',
  SOURCE_VERIFIED: 'matches a source' };

// One input element for a field path; its name is the path, data-rule the rule ID. Hidden inputs carry no user value.
function input(path, id, value) {
  const s = R(id);
  const attrs = `name="v:${escapeHtml(path)}" data-rule="${id}" id="${escapeHtml(path)}"`;
  const v = value === undefined || value === null ? '' : String(value);
  if (s.type === 'bool') {
    return `<select ${attrs}><option value=""></option>${['true', 'false'].map((x) => `<option value="${x}"`
      + `${v === x ? ' selected' : ''}>${x === 'true' ? 'Yes' : 'No'}</option>`).join('')}</select>`;
  }
  if (s.type === 'enum') {
    return `<select ${attrs}><option value=""></option>${s.values.map((x) => `<option value="${escapeHtml(x)}"`
      + `${v === x ? ' selected' : ''}>${escapeHtml(x)}</option>`).join('')}</select>`;
  }
  const type = s.type === 'date' ? 'date' : 'text';
  const mode = s.type === 'int' || s.type === 'amount' ? ' inputmode="decimal"' : '';
  const list = s.values && s.type === 'text' ? ` list="list-${id}"` : '';
  const dl = list ? `<datalist id="list-${id}">${s.values.map((x) => `<option value="${escapeHtml(x)}">`).join('')}</datalist>` : '';
  return `<input type="${type}" ${attrs} value="${escapeHtml(v)}"${mode}${list}>${dl}`;
}

function unresolvedBox(path, id, unresolved) {
  if (R(id).required === 'NO' || PERIOD_FIELDS.includes(id)) return '';
  return ` <label><input type="checkbox" name="u:${escapeHtml(path)}" data-rule="${id}" value="1"`
    + `${unresolved.includes(path) ? ' checked' : ''}> unresolved</label>`;
}

function row(path, id, value, unresolved, provenance) {
  const p = provenance?.[path]?.state;
  return `<tr><th><label for="${escapeHtml(path)}">${escapeHtml(R(id).field)}</label> <small>${id}</small></th>`
    + `<td>${input(path, id, value)}${unresolvedBox(path, id, unresolved)} <span class="msg" data-for="${escapeHtml(path)}">`
    + '</span></td>'
    + `<td>${p ? escapeHtml(PROVENANCE[p] ?? p) : ''}</td></tr>`;
}

// NFR-017: where any books-and-records location is outside Canada, the arrangement must be recorded (F-028)
export function recordsLocation(content) {
  const p = content?.profile ?? {};
  const items = ['F-024', 'F-025', 'F-026', 'F-027'].map((id) => [R(id).field, p[id] ?? 'UNRESOLVED']);
  const outside = items.some(([, v]) => v === 'OUTSIDE_CANADA');
  return { items, required: outside && !p['F-028'], arrangement: p['F-028'] ?? null };
}

function impactHtml(impact) {
  if (!impact) return '';
  const li = (xs, f) => (xs?.length ? `<ul>${xs.map((x) => `<li>${f(x)}</li>`).join('')}</ul>` : '<p>None.</p>');
  return `<h4>Changed fields</h4>${li(impact.changed, escapeHtml)}`
    + `<h4>Periods</h4>${li(impact.periods, (x) => escapeHtml(`${x.start} to ${x.end} ${x.kind} ${x.status}: ${x.effect}`))}`
    + `<h4>Proposals</h4>${li(impact.proposals, (x) => escapeHtml(`${x.kind} ${x.proposal_id} ${x.status}: ${x.effect}`))}`
    + `<h4>Workpapers</h4>${li(impact.workpapers, (x) => escapeHtml(`${x.template_id} ${x.period_start} to ${x.period_end}: ${x.effect}`))}`
    + `<h4>Checklists and reports</h4>${li([...(impact.checklists ?? []), ...(impact.reports ?? [])],
      (x) => escapeHtml(`${x.checklist ?? x.report}: ${x.effect}`))}`;
}

const hidden = (k, v) => `<input type="hidden" name="${k}" value="${escapeHtml(v)}">`;

// The Settings page of one company
export async function settingsPage(call, cid, csrf, legalName) {
  const st = await call('settings_get', { company_id: cid });
  if (!st.ok) return { status: 404, body: `<p>${escapeHtml(st.code)}</p>` };
  const cur = st.pending ?? st.accepted;
  const content = cur?.content ?? {};
  const unresolved = cur?.unresolved ?? [];
  const prov = st.accepted?.provenance ?? {};
  let body = `<p><a href="/app/">Back</a></p><h2>${escapeHtml(legalName)}</h2>`;
  const loc = recordsLocation(st.accepted?.content);
  if (loc.required) body += '<p><strong>CRA records arrangement required.</strong> A books-and-records location is outside Canada.</p>';
  if (st.pending) {
    const p = st.pending;
    body += `<section><h3>Waiting for your confirmation: version ${escapeHtml(p.version_no)}</h3>`
      + `<p>Content SHA-256 <code>${escapeHtml(p.content_sha256)}</code></p>${impactHtml(p.impact)}`
      + (p.unresolved?.length ? `<h4>Unresolved</h4><ul>${p.unresolved.map((x) => `<li>${escapeHtml(x)}</li>`).join('')}</ul>` : '')
      + `<form method="post" action="/app/settings/confirm">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
      + `${hidden('version_no', p.version_no)}${hidden('content_sha256', p.content_sha256)}`
      + '<button>Confirm this version</button></form></section>';
  }
  if (st.accepted?.unresolved?.length) {
    body += `<h3>Unresolved in the accepted settings</h3><ul>${st.accepted.unresolved.map((x) => `<li>${escapeHtml(x)}</li>`).join('')}</ul>`;
  }
  body += `<form method="post" action="/app/settings/submit" id="settings" novalidate>${hidden('csrf', csrf)}`
    + `${hidden('company_id', cid)}${hidden('base_version_no', st.current_version_no ?? 0)}`;
  for (const sec of SECTIONS) {
    body += `<h3>${escapeHtml(sec.title)}</h3><table>`;
    for (const id of sec.fields) body += row(`${sec.key}/${id}`, id, content[sec.key]?.[id], unresolved, prov);
    body += '</table>';
    if (sec.key === 'fiscal') {
      const periods = [...(content.fiscal?.periods ?? []), {}];
      periods.forEach((per, i) => {
        body += `<h4>${i < periods.length - 1 ? `Period ${i + 1}` : 'Add a period'}</h4><table>`;
        for (const id of PERIOD_FIELDS) body += row(`fiscal/periods/${i}/${id}`, id, per[id], unresolved, prov);
        body += '</table>';
      });
    }
  }
  body += '<h3>Bank and card accounts (S05)</h3>';
  for (const a of [...(content.accounts ?? []), { account_id: 'new' }]) {
    body += `<h4>${a.account_id === 'new' ? 'Add an account' : escapeHtml(a['F-060'] ?? a.account_id)}</h4><table>`;
    for (const id of ACCOUNT_FIELDS) body += row(`accounts/${a.account_id}/${id}`, id, a[id], unresolved, prov);
    body += '</table>';
  }
  body += '<p><button>Submit as a new settings version</button></p></form>';
  body += await choicesHtml(call, cid, csrf, content);
  body += '<script type="module" src="/app/assets/settings.js"></script>';
  return { status: 200, body };
}

// SET-008: Skill activation (the delta hash shown is what the activation binds) and report choices
async function choicesHtml(call, cid, csrf, content) {
  let out = '<h3>Skill activation (S05)</h3>';
  const sk = await call('skill_list', { company_id: cid });
  const active = new Set(content.skills ?? []);
  for (const v of (sk.ok ? sk.skills : [])) {
    out += `<p>${escapeHtml(v.skill_key)} version ${escapeHtml(v.version_no)}: ${escapeHtml(v.status)}`
      + `${active.has(v.skill_version_id) ? ' (activated for this company)' : ''}</p>`;
    if (v.status === 'DRAFT') {
      const d = await call('skill_delta', { company_id: cid, skill_version_id: v.skill_version_id });
      if (d.ok) {
        out += `<form method="post" action="/app/settings/skill">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
          + `${hidden('skill_version_id', v.skill_version_id)}${hidden('delta_sha256', d.delta_sha256)}`
          + `<p>Change SHA-256 <code>${escapeHtml(d.delta_sha256)}</code> <button>Activate this version</button></p></form>`;
      }
    }
  }
  out += '<h3>Report choices (S05)</h3>';
  const tl = await call('workpaper_template_list', { company_id: cid });
  const chosen = new Set(content.reports ?? []);
  for (const t of (tl.ok ? tl.templates : [])) {
    out += `<form method="post" action="/app/settings/report">${hidden('csrf', csrf)}${hidden('company_id', cid)}`
      + `${hidden('template_id', t.template_id)}${hidden('template_sha256', t.sha256)}`
      + `<p>${escapeHtml(t.template_id)} version ${escapeHtml(t.version)}${chosen.has(t.template_id) ? ' (chosen)'
        : t.enabled ? ' <button>Choose this report</button>' : ' (not available)'}</p></form>`;
  }
  return out;
}

// The form's values as a settings content; the current content gives the SET-008 lists (kept by their own tools).
// The "add" rows: a new account gets a fresh id; an add row left empty adds nothing, with its unresolved marks.
export function contentFromForm(form, current) {
  const content = {};
  const marks = [];
  const fresh = crypto.randomUUID();
  const periods = {};
  const accounts = {};
  for (const [name, raw] of form.entries()) {
    const value = String(raw);
    const kind = name.slice(0, 2);
    if (kind !== 'v:' && kind !== 'u:') continue;
    const parts = name.slice(2).split('/');
    if (parts[0] === 'accounts') {
      if (parts[1] === 'new') parts[1] = fresh;
      else if (!UUID_RE.test(parts[1] ?? '')) continue;
    }
    const path = parts.join('/');
    if (kind === 'u:') {
      marks.push(path);
      continue;
    }
    const id = parts[parts.length - 1];
    const s = R(id);
    if (!s || value === '') continue;
    const typed = s.type === 'bool' ? value === 'true' : s.type === 'int' && /^[0-9]{1,9}$/.test(value) ? Number(value) : value;
    if (parts[0] === 'fiscal' && parts[1] === 'periods') (periods[parts[2]] ??= {})[id] = typed;
    else if (parts[0] === 'accounts') (accounts[parts[1]] ??= { account_id: parts[1] })[id] = typed;
    else if (SECTIONS.some((x) => x.key === parts[0])) (content[parts[0]] ??= {})[id] = typed;
  }
  const rows = Object.keys(periods).sort((a, b) => a - b).map((k) => periods[k]);
  if (rows.length) (content.fiscal ??= {}).periods = rows;
  if (Object.keys(accounts).length) content.accounts = Object.values(accounts);
  if (current?.skills?.length) content.skills = current.skills;
  if (current?.reports?.length) content.reports = current.reports;
  const unresolved = marks.filter((m) => {
    const parts = m.split('/');
    if (parts[0] === 'accounts') return parts[1] in accounts;
    return parts[0] !== 'fiscal' || parts[1] !== 'periods';  // period fields are never left unresolved in the view
  });
  return { content, unresolved };
}

// A refusal in words: the rule's own message and the field (FU-27 item 3)
export function refusalText(r) {
  if (r.rule) return `${message(r.rule)} (${r.field ?? ''})`;
  return `${r.code}${r.field ? ` (${r.field})` : ''}`;
}

// The browser part: the same check code and rule file, bound to every input that names a rule
function bindSettingsForm(FC) {
  const form = document.getElementById('settings');
  if (!form) return;
  const typed = (el) => {
    const s = FC.rule(el.dataset.rule);
    if (s.type === 'bool') return el.value === 'true';
    return el.value;
  };
  const check = (el) => {
    if (el.type === 'checkbox' || el.type === 'hidden') return true;
    const msg = form.querySelector(`.msg[data-for="${CSS.escape(el.id)}"]`);
    const ok = el.value === '' || FC.valid(el.dataset.rule, typed(el));
    if (msg) msg.textContent = ok ? '' : FC.message(el.dataset.rule);
    el.setAttribute('aria-invalid', ok ? 'false' : 'true');
    return ok;
  };
  form.addEventListener('change', (e) => { if (e.target.dataset?.rule) check(e.target); });
  form.addEventListener('submit', (e) => {
    let ok = true;
    for (const el of form.querySelectorAll('[data-rule]')) ok = check(el) && ok;
    if (!ok) e.preventDefault();
  });
}

export function settingsScript() {
  return `const FC = (${makeFieldCheck.toString()})(${JSON.stringify(FIELD_RULES)});\n`
    + `(${bindSettingsForm.toString()})(FC);\n`;
}
