// W-01: stateless MCP over Streamable HTTP (JSON responses only). Methods: initialize, ping,
// tools/list, tools/call; notifications are accepted with 202.
import { callTool, listTools } from './tools.js';

const VERSIONS = ['2025-06-18', '2025-03-26'];
const SERVER = { name: 'taxfinanceai', version: '0.1.0' };
const INSTRUCTIONS = 'TaxFinanceAI tools. Every financial action stays a draft until the company Owner confirms it; '
  + 'nothing is paid, filed, posted to a ledger or delivered by these tools. Pass company_id with company tools. '
  + 'Before you start work for a company, read the active temporary requirements (requirement_list) and follow them; when the '
  + 'user states a new one, record it with requirement_add. The system logs its own events; add what else happened with '
  + 'log_add, and correct a wrong log entry yourself with log_correct.';

const json = (body, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
const rpcError = (id, code, message) => ({ jsonrpc: '2.0', id: id ?? null, error: { code, message } });

export async function handleMcp(request, ctx) {
  if (request.method !== 'POST') return new Response(null, { status: 405, headers: { allow: 'POST' } });
  let msg;
  try {
    msg = await request.json();
  } catch {
    return json(rpcError(null, -32700, 'Parse error'), 400);
  }
  if (!msg || typeof msg !== 'object' || Array.isArray(msg) || msg.jsonrpc !== '2.0' || typeof msg.method !== 'string') {
    return json(rpcError(msg?.id, -32600, 'Invalid Request'), 400);
  }
  if (msg.id === undefined) return new Response(null, { status: 202 });  // notification
  try {
    return json({ jsonrpc: '2.0', id: msg.id, result: await dispatch(msg, ctx) });
  } catch (e) {
    if (e && e.rpc) return json(rpcError(msg.id, e.rpc, e.message));
    console.error('mcp internal error', e && e.name);
    return json(rpcError(msg.id, -32603, 'Internal error'));
  }
}

async function dispatch(msg, ctx) {
  const p = msg.params ?? {};
  switch (msg.method) {
    case 'initialize': {
      const v = VERSIONS.includes(p.protocolVersion) ? p.protocolVersion : VERSIONS[0];
      return { protocolVersion: v, capabilities: { tools: { listChanged: false } }, serverInfo: SERVER,
        instructions: INSTRUCTIONS };
    }
    case 'ping':
      return {};
    case 'tools/list':
      return { tools: await listTools(ctx.db) };
    case 'tools/call': {
      if (typeof p.name !== 'string') throw Object.assign(new Error('Invalid params'), { rpc: -32602 });
      const r = await callTool(p.name, p.arguments, ctx);
      return { content: [{ type: 'text', text: JSON.stringify(r) }], structuredContent: r, isError: r.ok !== true };
    }
    default:
      throw Object.assign(new Error('Method not found'), { rpc: -32601 });
  }
}
