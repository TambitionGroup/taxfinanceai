// The only database access of the Worker: one statement per action, as tfai_app (W-05). H-2 §9 H-01: every
// statement carries this build's binding (instance uid, tool-catalogue digest, schema head range, deployment
// epoch); the database answers E-BINDING-MISMATCH before anything else when it does not match.
// `query(text, params)` resolves to the result rows; production uses the Neon HTTP driver.
import { neon } from '@neondatabase/serverless';

export function neonQuery(env) {
  const sql = neon(env.DATABASE_URL);
  return (text, params) => sql.query(text, params);
}

export function bindingOf(env) {
  return { instance_uid: String(env.INSTANCE_UID ?? ''), contract_digest: String(env.CONTRACT_DIGEST ?? ''),
    schema_head_min: Number(env.SCHEMA_HEAD_MIN ?? 0), schema_head_max: Number(env.SCHEMA_HEAD_MAX ?? 0),
    deploy_epoch: Number(env.DEPLOY_EPOCH ?? 0), data_class: String(env.DATA_CLASS ?? '') };
}

export function database(query, binding) {
  const b = JSON.stringify(binding ?? {});
  return {
    async call(tool, cred, input) {
      const rows = await query('SELECT public.tfai_api_call_bound($1::jsonb, $2, $3::jsonb, $4::jsonb) AS r',
        [b, tool, JSON.stringify(cred), JSON.stringify(input ?? {})]);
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
    async webSessionOpen(subjectSha256, tokenSha256, csrfSha256) {
      const rows = await query('SELECT public.tfai_web_session_open($1::jsonb, $2, $3, $4) AS r',
        [b, subjectSha256, tokenSha256, csrfSha256]);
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
