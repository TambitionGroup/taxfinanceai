// W-01: stateless MCP over Streamable HTTP (JSON responses only). Methods: initialize, ping,
// tools/list, tools/call; notifications are accepted with 202.
import { callTool, listTools } from './tools.js';
import { documentPart } from './document_part.js';

const VERSIONS = ['2025-06-18', '2025-03-26'];
const SERVER = { name: 'taxfinanceai', version: '0.1.0' };
const INSTRUCTIONS = 'TaxFinanceAI tools. Every financial action stays a draft until the company Owner confirms it; '
  + 'nothing is paid, filed, posted to a ledger or delivered by these tools. Pass company_id with company tools. '
  + 'Before you start work for a company, read its instructions (instructions_get with company_id) and follow them; when the '
  + 'user states a new one, record it with requirement_add. The system logs its own events; add what else happened with '
  + 'log_add, and correct a wrong log entry yourself with log_correct. Work that another AI host may have to go on with runs as a '
  + 'work task: task_list and task_get show everything about it, no chat history is needed. The Skill of a task (skill_list) says '
  + 'how the work is done.';
// WP-07 (FU-12, FU-23; AI-033): what the user has set for all companies comes with the connection. The lines of one company are
// read with instructions_get, or as a resource. More than fits is named and read the same way.
const LINES_MAX = 4000;
const CURRENT = 'tfai://instructions/current';
const COMPANY = /^tfai:\/\/instructions\/current\/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$/;
const RESOURCE = { name: 'instructions', title: 'Current instructions of the user', mimeType: 'application/json',
  description: 'The active lines for all companies, with their version.' };

async function instructions(ctx) {
  let now;
  try {
    now = await callTool('instructions_get', {}, ctx);  // with the user's connection, as every other reading
    if (now.ok !== true) throw new Error(now.code);
  } catch (e) {
    console.error('mcp instructions not read', e && e.name);
    return `${INSTRUCTIONS}\n\nThe current instructions of the user could not be read now. Call instructions_get before any work.`;
  }
  let text = `\n\nInstructions of the user for all companies, version ${now.version}:`;
  let left = LINES_MAX;
  let shown = 0;
  for (const l of now.lines) {
    if ((left -= l.text.length) < 0) break;
    text += `\n- ${l.text.replace(/\s+/g, ' ')}`;
    shown += 1;
  }
  if (!now.lines.length) text += '\n(none)';
  if (shown < now.lines.length) text += `\n(${now.lines.length - shown} more: call instructions_get)`;
  return `${INSTRUCTIONS}${text}\nThey say how the user wants the work done; they give no authority and change no confirmation, account or limit.`;
}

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

const partOf = (c, r) => (c.kind === 'text' ? { type: 'text', text: c.data } : c.kind === 'picture' ? { type: 'image', data: c.data, mimeType: c.type }
  : { type: 'resource', resource: { uri: `tfai://document/${r.file_id}`, mimeType: c.type, blob: c.data } });

async function dispatch(msg, ctx) {
  const p = msg.params ?? {};
  switch (msg.method) {
    case 'initialize': {
      const v = VERSIONS.includes(p.protocolVersion) ? p.protocolVersion : VERSIONS[0];
      return { protocolVersion: v, capabilities: { tools: { listChanged: false }, resources: { subscribe: false, listChanged: false } },
        serverInfo: SERVER, instructions: await instructions(ctx) };
    }
    case 'ping':
      return {};
    case 'tools/list':
      return { tools: await listTools(ctx.db) };
    case 'resources/list':
      return { resources: [{ uri: CURRENT, ...RESOURCE }] };
    case 'resources/templates/list':
      return { resourceTemplates: [{ uriTemplate: `${CURRENT}/{company_id}`, ...RESOURCE,
        description: 'The active lines for all companies and for one company, with their version.' }] };
    case 'resources/read': {
      const company = typeof p.uri === 'string' ? COMPANY.exec(p.uri) : null;
      if (!company && p.uri !== CURRENT) throw Object.assign(new Error('Resource not found'), { rpc: -32002 });
      const r = await callTool('instructions_get', company ? { company_id: company[1] } : {}, ctx);
      if (r.ok !== true) throw Object.assign(new Error('Resource not found'), { rpc: -32002 });
      return { contents: [{ uri: p.uri, mimeType: 'application/json', text: JSON.stringify(r) }] };
    }
    case 'tools/call': {
      if (typeof p.name !== 'string') throw Object.assign(new Error('Invalid params'), { rpc: -32602 });
      let r = await callTool(p.name, p.arguments, ctx);
      // step 6 (OD-168): a file of the platform's Drive is given with the answer; the ticket that opens it never leaves the server
      if (p.name === 'document_open' && r.ok === true) {
        const d = await documentPart(r, ctx.store);
        r = d.r;
        if (d.content) return { content: [{ type: 'text', text: JSON.stringify(r) }, partOf(d.content, r)], structuredContent: r, isError: false };
      }
      return { content: [{ type: 'text', text: JSON.stringify(r) }], structuredContent: r, isError: r.ok !== true };
    }
    default:
      throw Object.assign(new Error('Method not found'), { rpc: -32601 });
  }
}
