// In-memory KV and R2 bindings, a recording fetch for Google, and a guard that fails any other request.
import { createHash } from 'node:crypto';

export class FakeKV {
  constructor() { this.m = new Map(); }
  async get(key, opts) {
    const e = this.m.get(key);
    if (!e || (e.exp && e.exp <= Date.now())) return null;
    const type = typeof opts === 'string' ? opts : opts?.type;
    return type === 'json' ? JSON.parse(e.v) : e.v;
  }
  async put(key, value, opts = {}) {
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

export class FakeR2 {
  constructor() { this.m = new Map(); this.puts = []; }
  obj(key) {
    const b = this.m.get(key);
    return b && { key, size: b.byteLength, arrayBuffer: async () => b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
  }
  async get(key) { return this.obj(key) ?? null; }
  async head(key) { return this.obj(key) ?? null; }
  async put(key, bytes, opts = {}) {
    const b = new Uint8Array(bytes);
    if (opts.sha256 && createHash('sha256').update(b).digest('hex') !== opts.sha256) throw new Error('R2 sha256 mismatch');
    this.m.set(key, b);
    this.puts.push(key);
  }
  async delete(key) { this.m.delete(key); }
  // what a client PUT to the presigned URL would store
  clientPut(key, bytes) { this.m.set(key, new Uint8Array(bytes)); }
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
