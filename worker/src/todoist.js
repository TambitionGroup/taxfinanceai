// WP-11 (FU-61, FU-63; TAX-028): the daily run and the Todoist sync. K3 decides everything: which deadline has which task and
// what is to be changed (tfai_calendar_step, on the backup module's login). This file is the only one that uses the token of
// Todoist and the only one that talks to it.
//
// One run: BEGIN takes the lock and names the project and the associated tasks; the Worker reads the project; PLAN answers
// with the commands; the Worker sends them in one request; RESULT hands back what became of each. A run that has more to do
// reads again and goes on. An answer that did not arrive is reported as such, and the next run reads back what became of it.
//
// The token (Worker secret TODOIST_TOKEN) goes into the Authorization header only. app.js takes it out of the environment of
// every handler. It is in no statement, log, message, tool answer or page. Of a task that carries neither a key of
// TaxFinanceAI nor an association, nothing is handed to the database.
export const TODOIST_SECRET = 'TODOIST_TOKEN';
export const TODOIST = 'https://api.todoist.com';
export const TODOIST_TIMEOUT_MS = 20_000;
const STEP = 'SELECT tfai_bk.calendar_step($1::jsonb, $2, $3::jsonb) AS r';
const KEY = /^TFAI-DL-([0-9]{1,15})\b/m;
const ROUNDS = 5;
const PAGES = 5;  // of 200 entries for one list
const WINDOW_MS = 85 * 86_400_000;  // completions are read for three months at most in one request

class Failed extends Error {
  constructor(reason) { super(reason); this.reason = reason; }
}

function client(token, fetchImpl) {
  async function request(path, init, write) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), TODOIST_TIMEOUT_MS);
    try {
      let res;
      try {
        res = await fetchImpl(`${TODOIST}/api/v1/${path}`, { ...init, signal: ctl.signal, redirect: 'manual', headers: { ...init?.headers, authorization: `Bearer ${token}` } });
      } catch {
        throw new Failed(write ? 'UNKNOWN_OUTCOME' : 'NETWORK');  // a change may have arrived although no answer came
      }
      if (res.status === 401 || res.status === 403) throw new Failed('AUTH');
      if (res.status === 429) throw new Failed('RATE_LIMIT');
      if (res.status >= 300 && res.status < 500) throw new Failed('REFUSED');
      if (res.status !== 200) throw new Failed(write ? 'UNKNOWN_OUTCOME' : 'NETWORK');
      try {
        return await res.json();
      } catch {
        throw new Failed(write ? 'UNKNOWN_OUTCOME' : 'NETWORK');
      }
    } finally {
      clearTimeout(timer);
    }
  }
  async function list(path, query, name = 'results') {
    const out = [];
    let cursor = '';
    for (let i = 0; i < PAGES; i += 1) {
      const r = await request(`${path}?${new URLSearchParams({ ...query, limit: '200', ...(cursor ? { cursor } : {}) })}`, {}, false);
      if (!Array.isArray(r?.[name])) throw new Failed('NETWORK');
      out.push(...r[name]);
      cursor = r.next_cursor;
      if (!cursor) return out;
    }
    throw new Failed('NETWORK');  // a part of a list says nothing about what is missing
  }
  return {
    list,
    write: (commands) => request('sync', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ commands: JSON.stringify(commands) }).toString() }, true),
  };
}

const iso = (ms) => new Date(ms).toISOString().replace(/\.[0-9]+Z$/, 'Z');

// the tasks completed since then, in periods Todoist answers
async function completed(api, project, since, now) {
  const out = [];
  for (let from = Date.parse(since); from < now; from += WINDOW_MS) {
    out.push(...await api.list('tasks/completed/by_completion_date', { project_id: project, since: iso(from), until: iso(Math.min(from + WINDOW_MS, now + 60_000)) }, 'items'));
  }
  return out;
}

// what K3 needs to know of a task, or null when it is none of ours
export function taskOf(t, known) {
  const m = KEY.exec(String(t?.description ?? ''));
  if (!m && !known.has(String(t?.id))) return null;
  return { id: String(t.id), section: t.section_id ? String(t.section_id) : null, key: m ? m[1] : null, due: t.due?.date ? String(t.due.date).slice(0, 10) : null, done: t.completed_at ?? null, added: t.added_at ?? null };
}

// One sync. step(name, p) -> K3's answer; -> { end, reason } or { busy } or { refused }
export async function syncTodoist({ step, token, by, fetchImpl, now = () => Date.now() }) {
  const run = await step('BEGIN', { by, token: Boolean(token) });
  if (run?.ok !== true) return run?.code === 'BUSY' ? { busy: true } : { refused: run?.code ?? 'E-UNAVAILABLE' };
  if (run.end) return { end: run.end, reason: run.reason };
  const api = client(token, fetchImpl);
  const known = new Set((run.tasks ?? []).map(String));
  let project = null;
  let done = [];
  try {
    const projects = (await api.list('projects', {})).filter((p) => !p.is_archived && !p.is_deleted);
    project = projects.find((p) => String(p.id) === run.project_id) ?? projects.find((p) => p.name === run.project_name) ?? null;
    project = project && String(project.id);
    if (project) done = await completed(api, project, run.done_since, now());
    for (let round = 1; ; round += 1) {
      const sections = project ? await api.list('sections', { project_id: project }) : [];
      const open = project ? await api.list('tasks', { project_id: project }) : [];
      const active = new Set(open.map((t) => String(t.id)));
      const tasks = [...open.map((t) => ({ ...t, completed_at: null })), ...done.filter((t) => !active.has(String(t.id)))].map((t) => taskOf(t, known)).filter(Boolean);
      const plan = await step('PLAN', { run: run.run, project_id: project, sections: sections.filter((s) => !s.is_archived && !s.is_deleted).map((s) => ({ id: String(s.id), name: String(s.name) })), tasks });
      if (plan?.ok !== true) return plan?.code === 'BUSY' ? { busy: true } : { refused: plan?.code ?? 'E-UNAVAILABLE' };
      if (plan.end) return { end: plan.end, reason: plan.reason };
      const answer = await api.write(plan.commands);
      if (!answer?.sync_status) throw new Failed('UNKNOWN_OUTCOME');
      const ids = Object.fromEntries(Object.entries(answer.temp_id_mapping ?? {}).map(([k, v]) => [k, String(v)]));
      const status = Object.fromEntries(plan.commands.map((c) => [c.uuid, answer.sync_status[c.uuid] === 'ok' ? 'ok' : 'refused']));
      project ??= ids.project ?? null;
      Object.entries(ids).filter(([k]) => k.startsWith('task-')).forEach(([, v]) => known.add(v));
      const r = await step('RESULT', { run: run.run, status, ids, more: plan.more === true && round < ROUNDS });
      if (r?.ok !== true) return { refused: r?.code ?? 'E-UNAVAILABLE' };
      if (r.end) return { end: r.end, reason: r.reason };
    }
  } catch (e) {
    if (!(e instanceof Failed)) throw e;
    const r = await step('FAILED', { run: run.run, reason: e.reason });
    return { end: r?.end ?? 'SYNC_FAILED', reason: r?.reason ?? e.reason };
  }
}

// deps: { query (the tfai_backup login) or null, binding, token, fetchImpl, now } -> { tick(), sync(by) }; neither throws
export function calendarJob({ query, binding, token, fetchImpl, now }) {
  const step = async (name, p = {}) => (await query(STEP, [JSON.stringify(binding), name, JSON.stringify(p)]))[0].r;
  const safe = (f) => async (...a) => {
    if (!query) return { refused: 'E-UNAVAILABLE' };
    try {
      return await f(...a);
    } catch {
      return { refused: 'E-UNAVAILABLE' };
    }
  };
  return {
    tick: safe(async () => step('TICK')),
    sync: safe(async (by) => syncTodoist({ step, token, by, fetchImpl, now })),
  };
}
