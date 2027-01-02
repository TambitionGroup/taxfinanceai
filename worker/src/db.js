// The only database access of the Worker: one statement per action, as tfai_app (W-05). H-2 §9 H-01: every
// statement carries this build's binding (instance uid, tool-catalogue digest, schema head range, deployment
// epoch); the database answers E-BINDING-MISMATCH before anything else when it does not match.
// `query(text, params)` resolves to the result rows; production uses the Neon HTTP driver, whose requests go through
// the egress allowlist (WP00-REV-002): only this installation's database origin is admitted for them.
import { neon, neonConfig } from '@neondatabase/serverless';
import { admitDatabase, egressFetch } from './egress.js';
import { hex } from './util.js';

neonConfig.fetchFunction = egressFetch;

export function neonQuery(env) {
  admitDatabase(env.DATABASE_URL);
  const sql = neon(env.DATABASE_URL);
  return (text, params) => sql.query(text, params);
}

export function bindingOf(env) {
  return { instance_uid: String(env.INSTANCE_UID ?? ''), contract_digest: String(env.CONTRACT_DIGEST ?? ''),
    schema_head_min: Number(env.SCHEMA_HEAD_MIN ?? 0), schema_head_max: Number(env.SCHEMA_HEAD_MAX ?? 0),
    deploy_epoch: Number(env.DEPLOY_EPOCH ?? 0), data_class: String(env.DATA_CLASS ?? '') };
}

// REV-024 H2I-B07: the Worker's proof of the verified OAuth grant of one MCP call: HMAC-SHA256 with the channel key
// (Worker secret TFAI_CHANNEL_KEY; the same key is recorded in the database by the Operator) over the instance, the
// client id, the user, the connection, the tool, a timestamp and a single-use nonce. The database attributes a call to
// an MCP client only with a valid, fresh, unused proof.
export async function grantProof(keyHex, instanceUid, cred, tool, now = Date.now()) {
  const key = String(keyHex ?? '');
  if (!/^[0-9a-f]{64}$/i.test(key)) return {};  // no key: the database refuses the call (E-CHANNEL)
  const ts = Math.floor(now / 1000);
  const nonce = hex(crypto.getRandomValues(new Uint8Array(16)));
  const clientId = String(cred?.client_id ?? '');
  const msg = ['TFAI-MCP-1', String(instanceUid ?? ''), clientId, String(cred?.user_id ?? ''),
    String(cred?.connection_id ?? '').toLowerCase(), String(tool), String(ts), nonce].join('|');
  const k = await crypto.subtle.importKey('raw', Uint8Array.from(key.match(/../g).map((h) => parseInt(h, 16))),
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = hex(await crypto.subtle.sign('HMAC', k, new TextEncoder().encode(msg)));
  return { client_id: clientId, ts, nonce, mac };
}

export function database(query, binding, channelKey) {
  const b = JSON.stringify(binding ?? {});
  return {
    async call(tool, cred, input) {
      const proof = await grantProof(channelKey, binding?.instance_uid, cred, tool);
      const rows = await query('SELECT public.tfai_api_call_bound($1::jsonb, $2, $3::jsonb, $4::jsonb, $5::jsonb) AS r',
        [b, tool, JSON.stringify(cred), JSON.stringify(input ?? {}), JSON.stringify(proof)]);
      return rows[0].r;
    },
    async tools() {
      const rows = await query('SELECT public.tfai_api_tools_bound($1::jsonb) AS r', [b]);
      const r = rows[0].r;
      if (!r.ok) throw Object.assign(new Error(r.code), { rpc: -32000 });
      return r.tools;
    },
    async signin(subjectSha256, email) {
      const rows = await query('SELECT public.tfai_api_signin_bound($1::jsonb, $2, $3, $4) AS r',
        [b, 'GOOGLE', subjectSha256, email]);
      return rows[0].r;
    },
    async reserveRegistration() {
      const rows = await query('SELECT public.tfai_dcr_reserve($1::jsonb) AS r', [b]);
      return rows[0].r;
    },
    // H-2 §13 web approval application (D-06): login state, nonce and PKCE verifier, then the server-side session
    async webLoginBegin(stateSha256, browserSha256, nonce, verifier) {
      const rows = await query('SELECT public.tfai_web_login_begin($1::jsonb, $2, $3, $4, $5) AS r',
        [b, stateSha256, browserSha256, nonce, verifier]);
      return rows[0].r;
    },
    async webLoginTake(stateSha256, browserSha256) {
      const rows = await query('SELECT public.tfai_web_login_take($1::jsonb, $2, $3) AS r', [b, stateSha256, browserSha256]);
      return rows[0].r;
    },
    async webSessionOpen(subjectSha256, tokenSha256, csrfSha256, email = '') {
      const rows = await query('SELECT public.tfai_web_session_open($1::jsonb, $2, $3, $4, $5) AS r',
        [b, subjectSha256, tokenSha256, csrfSha256, email]);
      return rows[0].r;
    },
    async webSessionGet(tokenSha256) {
      const rows = await query('SELECT public.tfai_web_session_get($1::jsonb, $2) AS r', [b, tokenSha256]);
      return rows[0].r;
    },
    // REV-022 H2I-B06: the web application's calls carry only the session token; the database takes the identity
    // from the live session and re-checks it in the transaction of the call
    async webCall(tokenSha256, tool, input) {
      const rows = await query('SELECT public.tfai_web_call($1::jsonb, $2, $3, $4::jsonb) AS r',
        [b, tokenSha256, tool, JSON.stringify(input ?? {})]);
      return rows[0].r;
    },
    // everything one page needs, in one request: the companies of the user, the fiscal years and the reads of the page, each
    // with the checks of a single call
    async webPage(tokenSha256, request) {
      const rows = await query('SELECT public.tfai_web_page($1::jsonb, $2, $3::jsonb) AS r', [b, tokenSha256, JSON.stringify(request)]);
      return rows[0].r;
    },
    // step 6 (OD-170): registration without a CPA, reached only from a sign-in while the administrator has it switched on, and the terms of the platform
    // step 6: a tool used by the AI that the server calls, inside the run the database opened for it
    async aiCall(run, tool, input) {
      const rows = await query('SELECT public.tfai_ai_call_tool($1::jsonb, $2::jsonb, $3, $4::jsonb) AS r', [b, JSON.stringify(run), tool, JSON.stringify(input)]);
      return rows[0].r;
    },
    async webRegisterForm(tokenSha256) {
      const rows = await query('SELECT public.tfai_web_register_form($1::jsonb, $2) AS r', [b, tokenSha256]);
      return rows[0].r;
    },
    async webRegister(tokenSha256, sessionSha256, csrfSha256, input) {
      const rows = await query('SELECT public.tfai_web_register($1::jsonb, $2, $3, $4, $5::jsonb) AS r', [b, tokenSha256, sessionSha256, csrfSha256, JSON.stringify(input)]);
      return rows[0].r;
    },
    async webTerms() {
      const rows = await query('SELECT public.tfai_web_terms($1::jsonb) AS r', [b]);
      return rows[0].r;
    },
    async webSessionClose(tokenSha256) {
      const rows = await query('SELECT public.tfai_web_session_close($1::jsonb, $2) AS r', [b, tokenSha256]);
      return rows[0].r;
    },
    async health() {
      const rows = await query('SELECT public.tfai_health($1::jsonb) AS r', [b]);
      return rows[0].r;
    },
  };
}
