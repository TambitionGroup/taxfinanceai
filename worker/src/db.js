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
    deploy_epoch: Number(env.DEPLOY_EPOCH ?? 0) };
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
    async health() {
      const rows = await query('SELECT public.tfai_health($1::jsonb) AS r', [b]);
      return rows[0].r;
    },
  };
}
