// In-memory KV binding, a recording fetch for Google, and a guard that fails any other request.

export class FakeKV {
  constructor() { this.m = new Map(); this.failPut = false; }
  async get(key, opts) {
    const e = this.m.get(key);
    if (!e || (e.exp && e.exp <= Date.now())) return null;
    const type = typeof opts === 'string' ? opts : opts?.type;
    return type === 'json' ? JSON.parse(e.v) : e.v;
  }
  async put(key, value, opts = {}) {
    if (this.failPut) throw new Error('injected KV failure');
    this.m.set(key, { v: String(value), exp: opts.expirationTtl ? Date.now() + opts.expirationTtl * 1000 : 0,
      metadata: opts.metadata ?? null });
  }
  async delete(key) { this.m.delete(key); }
  async list({ prefix = '', limit = 1000, cursor } = {}) {
    const keys = [...this.m.keys()].filter((k) => k.startsWith(prefix)).sort();
    const start = cursor ? Number(cursor) : 0;
    const page = keys.slice(start, start + limit);
    const done = start + limit >= keys.length;
    return { keys: page.map((name) => ({ name, metadata: this.m.get(name).metadata })), list_complete: done,
      cursor: done ? undefined : String(start + limit) };
  }
}

export function guardNetwork() {
  globalThis.fetch = async (input) => {
    throw new Error(`outbound request blocked in tests: ${typeof input === 'string' ? input : input.url}`);
  };
}

export function idToken(claims) {
  const enc = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  return `${enc({ alg: 'none' })}.${enc(claims)}.sig`;
}
