// The only database access of the Worker: one statement per tool call, as tfai_app (W-05).
// `query(text, params)` resolves to the result rows; production uses the Neon HTTP driver.
import { neon } from '@neondatabase/serverless';

export function neonQuery(env) {
  const sql = neon(env.DATABASE_URL);
  return (text, params) => sql.query(text, params);
}

export function database(query) {
  return {
    async call(tool, cred, input) {
      const rows = await query('SELECT public.tfai_api_call($1, $2::jsonb, $3::jsonb) AS r',
        [tool, JSON.stringify(cred), JSON.stringify(input ?? {})]);
      return rows[0].r;
    },
    async tools() {
      return query('SELECT name, description, read_only FROM public.tfai_tool ORDER BY name', []);
    },
    async signin(subjectSha256, email) {
      const rows = await query('SELECT public.tfai_api_signin($1, $2, $3) AS r', ['GOOGLE', subjectSha256, email]);
      return rows[0].r;
    },
  };
}
