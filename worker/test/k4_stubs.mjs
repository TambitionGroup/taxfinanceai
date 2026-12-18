// Stand-ins for the Google Apps Script services K4 uses (agent/k4/backup.js), for Node tests only. They follow the
// documented Apps Script behaviour where K4 depends on it: byte arrays are arrays of signed bytes (-128..127), Drive
// iterators include items in the trash, trashing a folder trashes what it holds, the Advanced Drive service returns
// Drive's own sha256Checksum, a one-off trigger stays listed until it is deleted. The K2 calls of UrlFetchApp go
// through a synchronous bridge to the real Worker (k4_k2_thread.mjs). Synthetic data only.
import { createHash, createHmac, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { Worker } from 'node:worker_threads';

export const signed = (buf) => Array.from(buf, (b) => (b > 127 ? b - 256 : b));
export const unsigned = (arr) => {
  if (!Array.isArray(arr)) throw new TypeError('expected a byte array');
  return Buffer.from(arr.map((b) => {
    if (!Number.isInteger(b) || b < -128 || b > 127) throw new TypeError(`not a signed byte: ${b}`);
    return b < 0 ? b + 256 : b;
  }));
};
const sha256hex = (buf) => createHash('sha256').update(buf).digest('hex');

// ------------------------------------------------------------------------------------------ Drive
export class FakeDrive {
  constructor() {
    this.items = new Map();
    this.seq = 0;
    this.trashLog = [];
    this.checksumPending = new Set();  // files whose Drive checksum is not computed yet
    this.trashFault = null;  // (id, name) => true makes Drive refuse to trash that folder (a simulated service error)
    this.root = this.#add({ kind: 'folder', name: 'My Drive', parent: null });
  }

  #add(o) {
    const id = `fake-${++this.seq}`;
    this.items.set(id, { id, trashed: false, ...o });
    return id;
  }

  trashedOrAncestor(id) {
    for (let it = this.items.get(id); it; it = this.items.get(it.parent)) if (it.trashed) return true;
    return false;
  }

  children(parentId, kind) {
    return [...this.items.values()].filter((i) => i.parent === parentId && i.kind === kind);
  }

  mkdir(parentId, name) {
    return this.#add({ kind: 'folder', name, parent: parentId });
  }

  mkfile(parentId, name, buf) {
    return this.#add({ kind: 'file', name, parent: parentId, bytes: Buffer.from(buf) });
  }

  folderWrap(id) {
    const d = this;
    const it = () => { const x = d.items.get(id); if (!x || x.kind !== 'folder') throw new Error('No item with the given ID could be found'); return x; };
    return {
      getId: () => id,
      getName: () => it().name,
      isTrashed: () => d.trashedOrAncestor(id),
      setTrashed: (b) => {
        if (d.trashFault?.(id, it().name)) throw new Error('Service error: Drive (simulated)');
        it().trashed = !!b;
        d.trashLog.push({ id, kind: 'folder', name: it().name, trashed: !!b });
      },
      createFolder: (name) => d.folderWrap(d.mkdir(id, String(name))),
      createFile: (blob) => {
        if (!blob || typeof blob.getBytes !== 'function') throw new TypeError('createFile(blob) expects a Blob');
        const fid = d.mkfile(id, blob.getName(), unsigned(blob.getBytes()));
        d.checksumPending.add(fid);
        return d.fileWrap(fid);
      },
      getFoldersByName: (name) => iterator(d.children(id, 'folder').filter((f) => f.name === name).map((f) => d.folderWrap(f.id))),
      getFiles: () => iterator(d.children(id, 'file').map((f) => d.fileWrap(f.id))),
    };
  }

  fileWrap(id) {
    const d = this;
    const it = () => { const x = d.items.get(id); if (!x || x.kind !== 'file') throw new Error('No item with the given ID could be found'); return x; };
    return {
      getId: () => id,
      getName: () => it().name,
      getSize: () => it().bytes.length,
      isTrashed: () => d.trashedOrAncestor(id),
      setTrashed: (b) => { it().trashed = !!b; d.trashLog.push({ id, kind: 'file', name: it().name, trashed: !!b }); },
      getBlob: () => makeBlob(signed(it().bytes), 'application/octet-stream', it().name),
    };
  }

  // test helpers
  path(...names) {
    let cur = this.root;
    for (const n of names) {
      const next = [...this.items.values()].find((i) => i.parent === cur && i.name === n && !i.trashed);
      if (!next) return null;
      cur = next.id;
    }
    return cur;
  }

  list(folderId, { trashed = false } = {}) {
    return [...this.items.values()].filter((i) => i.parent === folderId && (trashed || !this.trashedOrAncestor(i.id)))
      .map((i) => i.name).sort();
  }

  read(folderId, name) {
    const f = [...this.items.values()].find((i) => i.parent === folderId && i.name === name && !i.trashed);
    return f ? f.bytes : null;
  }

  replace(folderId, name, buf) {
    const f = [...this.items.values()].find((i) => i.parent === folderId && i.name === name && !i.trashed);
    f.bytes = Buffer.from(buf);
  }

  services() {
    const d = this;
    const DriveApp = {
      getRootFolder: () => d.folderWrap(d.root),
      getFolderById: (id) => d.folderWrap(id),
      getFileById: (id) => d.fileWrap(id),
    };
    const Drive = {
      Files: {
        get: (id, opts) => {
          const x = d.items.get(id);
          if (!x) throw new Error('File not found');
          if (!opts || opts.fields !== 'sha256Checksum') throw new Error(`unexpected fields ${JSON.stringify(opts)}`);
          if (d.checksumPending.has(id)) { d.checksumPending.delete(id); return {}; }  // not computed yet, once
          return x.kind === 'file' ? { sha256Checksum: sha256hex(x.bytes) } : {};
        },
      },
    };
    return { DriveApp, Drive };
  }
}

function iterator(list) {
  let i = 0;
  return { hasNext: () => i < list.length, next: () => { if (i >= list.length) throw new Error('no more'); return list[i++]; } };
}

// ------------------------------------------------------------------------------------------ Docs
// DocumentApp for the Daily Log (WP-09a increment D3): one document per id, its body a list of paragraphs. As in Apps
// Script, Body.getText() joins the paragraphs with "\n", appendParagraph adds one at the end, and saveAndClose()
// applies the pending changes and closes the handle (a closed handle refuses further use). openById of an unknown id
// throws, as for a missing document or one the account cannot read.
export class FakeDocs {
  constructor() {
    this.docs = new Map();
    this.opened = 0;
  }

  create(id, paragraphs = ['']) {
    this.docs.set(id, [...paragraphs]);
  }

  paragraphs(id) {
    return [...(this.docs.get(id) ?? [])];
  }

  services() {
    const d = this;
    const DocumentApp = {
      openById: (id) => {
        if (!d.docs.has(id)) throw new Error('Document is missing (perhaps it was deleted, or you don\'t have read access?)');
        d.opened += 1;
        const pending = d.paragraphs(id);
        let closed = false;
        const live = () => { if (closed) throw new Error('Document is closed, its contents cannot be updated.'); };
        return {
          getBody: () => {
            live();
            return {
              getText: () => { live(); return pending.join('\n'); },
              appendParagraph: (text) => { live(); pending.push(String(text)); return {}; },
            };
          },
          saveAndClose: () => { live(); d.docs.set(id, [...pending]); closed = true; },
        };
      },
    };
    return { DocumentApp };
  }
}

// ------------------------------------------------------------------------------------------ Utilities
function makeBlob(bytes, contentType, name) {
  let data = Array.isArray(bytes) ? unsigned(bytes) : Buffer.from(String(bytes ?? ''), 'utf8');
  let nm = name ?? null;
  const blob = {
    getBytes: () => signed(data),
    getDataAsString: (charset) => {
      if (charset !== undefined && charset !== 'UTF-8') throw new Error(`charset ${charset}`);
      return data.toString('utf8');
    },
    setDataFromString: (s, charset) => {
      if (charset !== 'UTF-8') throw new Error(`charset ${charset}`);
      data = Buffer.from(String(s), 'utf8');
      return blob;
    },
    getName: () => nm,
    setName: (n) => { nm = n; return blob; },
    getContentType: () => contentType ?? null,
  };
  return blob;
}

export const Utilities = {
  DigestAlgorithm: { SHA_256: 'SHA_256' },
  computeDigest: (alg, value) => {
    if (alg !== 'SHA_256') throw new Error(`algorithm ${alg}`);
    return signed(createHash('sha256').update(unsigned(value)).digest());
  },
  computeHmacSha256Signature: (value, key) => signed(createHmac('sha256', unsigned(key)).update(unsigned(value)).digest()),
  base64Decode: (s) => {
    if (!/^[A-Za-z0-9+/]*={0,2}$/.test(s) || s.length % 4) throw new Error('Invalid argument: base64 string');
    return signed(Buffer.from(s, 'base64'));
  },
  base64DecodeWebSafe: (s) => {
    if (!/^[A-Za-z0-9_-]*={0,2}$/.test(s) || s.length % 4) throw new Error('Invalid argument: base64 string');
    return signed(Buffer.from(s, 'base64url'));
  },
  newBlob: (data, contentType, name) => makeBlob(data, contentType, name),
  getUuid: () => randomUUID(),
};

// ------------------------------------------------------------------------------------------ the rest
export function properties(init = {}) {
  const m = new Map(Object.entries(init));
  return {
    getProperty: (k) => (m.has(k) ? m.get(k) : null),
    setProperty: (k, v) => { m.set(k, String(v)); },
    deleteProperty: (k) => { m.delete(k); },
    all: () => Object.fromEntries(m),
  };
}

export function scriptApp() {
  const triggers = [];
  let n = 0;
  const builder = (handler) => ({
    timeBased: () => ({
      everyDays: (days) => ({ atHour: (hour) => ({ create: () => add({ handler, kind: 'daily', days, hour }) }) }),
      after: (ms) => ({ create: () => add({ handler, kind: 'once', ms }) }),
    }),
  });
  const wrap = (t) => ({ getHandlerFunction: () => t.handler, getUniqueId: () => t.id });
  function add(t) { t.id = `trigger-${++n}`; triggers.push(t); return wrap(t); }
  return {
    triggers,
    ScriptApp: {
      newTrigger: (h) => builder(h),
      getProjectTriggers: () => triggers.map(wrap),
      deleteTrigger: (w) => { const i = triggers.findIndex((t) => t.id === w.getUniqueId()); if (i >= 0) triggers.splice(i, 1); },
    },
  };
}

export function lockService() {
  const state = { held: false, external: false };
  return {
    state,
    LockService: {
      getScriptLock: () => ({
        tryLock: () => { if (state.held || state.external) return false; state.held = true; return true; },
        releaseLock: () => { state.held = false; },
      }),
    },
  };
}

// ------------------------------------------------------------------------------------------ the K2 bridge
// K4 is synchronous (Apps Script); the Worker is asynchronous. The Worker and its database run in a worker thread;
// UrlFetchApp.fetch posts the request and waits on shared memory for the answer.
export class K2Bridge {
  constructor(workerData) {
    this.sab = new SharedArrayBuffer(8 + 32 * 1024 * 1024);
    this.ctl = new Int32Array(this.sab, 0, 2);
    this.thread = new Worker(new URL('./k4_k2_thread.mjs', import.meta.url), { workerData: { ...workerData, sab: this.sab } });
    this.thread.unref();
  }

  request(req) {
    Atomics.store(this.ctl, 0, 0);
    this.thread.postMessage(req);
    const r = Atomics.wait(this.ctl, 0, 0, 120000);
    if (r === 'timed-out') throw new Error('K2 bridge timed out');
    const len = Atomics.load(this.ctl, 1);
    const out = JSON.parse(Buffer.from(new Uint8Array(this.sab, 8, len)).toString('utf8'));
    if (out.error) throw new Error(`K2 bridge: ${out.error}`);
    return out;
  }

  async close() {
    await this.thread.terminate();
  }
}

// UrlFetchApp over the bridge. ``fault(tool, phase)`` may throw to lose a request ('before') or its answer ('after').
export function urlFetchApp(bridge, hooks = {}) {
  const calls = [];
  const UrlFetchApp = {
    fetch: (url, opts) => {
      if (!opts || opts.method !== 'post' || opts.muteHttpExceptions !== true || opts.followRedirects !== false) {
        throw new Error(`unexpected fetch options ${JSON.stringify(opts)}`);
      }
      const body = unsigned(opts.payload);
      const tool = new URL(url).pathname.split('/').pop();
      calls.push({ url, tool, headers: { ...opts.headers }, body: body.toString('utf8') });
      hooks.onCall?.(tool);
      hooks.fault?.(tool, 'before');
      const res = bridge.request({ url, method: 'POST', headers: { ...opts.headers, 'content-type': opts.contentType },
        body: body.toString('base64') });
      hooks.fault?.(tool, 'after');
      return {
        getResponseCode: () => res.status,
        getContentText: () => res.text,
        getHeaders: () => res.headers,
      };
    },
  };
  return { UrlFetchApp, calls };
}

// ------------------------------------------------------------------------------------------ the script
// The script's clock: the real time plus an offset that a test moves forward to make a run's time budget run out
// (K3 still checks every request's timestamp against its own clock, within five minutes).
export class FakeClock {
  constructor() { this.offset = 0; }

  now() { return Date.now() + this.offset; }

  dateClass() {
    const clock = this;
    return class FakeDate extends Date {
      constructor(...a) { super(...(a.length ? a : [clock.now()])); }

      static now() { return clock.now(); }
    };
  }
}

export function loadScript(path, globals) {
  const ctx = vm.createContext({ ...globals });
  vm.runInContext(readFileSync(path, 'utf8'), ctx, { filename: 'backup.js' });
  return ctx;
}
