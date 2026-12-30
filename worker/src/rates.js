// The exchange rates of the Bank of Canada (TFAI-NVR-002, OD-160; R-187 to R-192). K3 decides which currencies and days are missing and
// whether an answer may be stored (tfai_fx_step, on the backup module's login); this file carries the question to the Bank and the answer back.
//
// The question holds currencies and dates only: no company, no person, no amount. The service (Valet) is open and needs no key. The answer goes
// to the database as it came, as a text; K3 reads it and takes it as a whole or not at all.
export const BANK = 'https://www.bankofcanada.ca';
export const RATES_TIMEOUT_MS = 20_000;
export const RATES_MAX_BYTES = 2_000_000;
const STEP = 'SELECT tfai_bk.fx_step($1::jsonb, $2, $3::jsonb) AS r';
const ROUNDS = 12;  // one run fetches at most twelve periods; the next run goes on

export const ratesUrl = ({ currencies, from, to }) => `${BANK}/valet/observations/${currencies.map((c) => `FX${c}CAD`).join(',')}/json?start_date=${from}&end_date=${to}`;
const asked = (q) => Array.isArray(q?.currencies) && q.currencies.length > 0 && q.currencies.every((c) => /^[A-Z]{3}$/.test(c)) && [q.from, q.to].every((d) => /^\d{4}-\d{2}-\d{2}$/.test(d));

// the answer of the Bank: { status, body } or { error }
async function ask(q, fetchImpl) {
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), RATES_TIMEOUT_MS);
  try {
    const res = await fetchImpl(ratesUrl(q), { signal: ctl.signal, redirect: 'manual', headers: { accept: 'application/json' } });
    if (res.status !== 200) return { status: res.status || 302, body: '' };
    if (Number(res.headers.get('content-length') ?? 0) > RATES_MAX_BYTES) return { error: 'TOO_LARGE' };
    const body = await res.text();
    return body.length > RATES_MAX_BYTES ? { error: 'TOO_LARGE' } : { status: 200, body: body.replaceAll('\u0000', '') };
  } catch {
    return { error: ctl.signal.aborted ? 'TIMEOUT' : 'NETWORK' };
  } finally {
    clearTimeout(timer);
  }
}

// deps: { query (the tfai_backup login) or null, binding, fetchImpl }. Never throws. -> the last state: NOTHING, WAIT, BUSY, MORE or UNAVAILABLE
export async function fetchRates({ query, binding, fetchImpl }) {
  if (!query) return 'UNAVAILABLE';
  const step = async (name, p = {}) => (await query(STEP, [JSON.stringify(binding), name, JSON.stringify(p)]))[0].r;
  try {
    for (let i = 0; i < ROUNDS; i += 1) {
      const q = await step('CLAIM');
      if (q?.ok !== true) return 'UNAVAILABLE';
      if (q.state !== 'ASK') return q.state;
      const answer = asked(q) ? await ask(q, fetchImpl) : { error: 'NETWORK' };
      const r = await step('RECORD', { request_id: q.request_id, ...answer });
      // an answer that is at fault for one currency holds no other one up: the database says whether there is more to ask (WAIT when the service itself failed)
      if (!['RECORDED', 'FAILED'].includes(r?.state)) return r?.state ?? 'UNAVAILABLE';
    }
    return 'MORE';
  } catch {
    return 'UNAVAILABLE';
  }
}
