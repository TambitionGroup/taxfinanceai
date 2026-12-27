-- Exchange rates, second part: where the older functions get their rate from.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- amounts of open years that a typed rate valued until now: they stand in the list of changes as soon as the Bank's rate is there (OD-160)
INSERT INTO public.tfai_fx_change (company_id, kind, item_id, day, currency, amount_minor, old_minor, old_rate, cause, changed_at)
SELECT t.company_id, 'LINE', t.id, t.posted_on, t.currency, t.amount_minor, (q.x ->> 'value_minor')::bigint, q.x ->> 'rate', 'VERSION', public.tfai_clock()
  FROM public.tfai_company c CROSS JOIN LATERAL public.tfai_recon_rules_current(c.id) ru
  JOIN public.tfai_txn_line t ON t.company_id = c.id AND t.duplicate_of_id IS NULL AND t.currency <> coalesce((public.tfai_profile_current(c.id)).fields ->> 'functional_currency', 'CAD')
 CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(c.id, t.id, coalesce((public.tfai_profile_current(c.id)).fields ->> 'functional_currency', 'CAD'), ru.fx_rates) AS x) q
 WHERE jsonb_array_length(ru.fx_rates) > 0 AND q.x ->> 'basis' = 'RATE_RULE' AND public.tfai_year_locked(c.id, t.posted_on) IS NULL;
INSERT INTO public.tfai_fx_change (company_id, kind, item_id, day, currency, amount_minor, old_minor, old_rate, cause, changed_at)
SELECT c.id, s.side, (d ->> 'id')::uuid, (d ->> 'issue')::date, d ->> 'cur', (d ->> 'total')::bigint, (d ->> 'value')::bigint, d #>> '{rate,rate}', 'VERSION', public.tfai_clock()
  FROM public.tfai_company c JOIN public.tfai_fiscal_period f ON f.company_id = c.id AND f.status <> 'WITHDRAWN' AND public.tfai_year_locked(c.id, f.end_date) IS NULL
 CROSS JOIN (VALUES ('EXPENSE'), ('INCOME')) s (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(c.id, s.side, f.id)).result -> 'documents') d
 WHERE d #>> '{rate,rate}' IS NOT NULL AND d ->> 'value' IS NOT NULL AND d ->> 'id' ~ '^[0-9a-f-]{36}$'
ON CONFLICT DO NOTHING;

-- The value of a statement line in the company's currency (OD-160). p_rates is no longer read; it stays for the functions that pass it.
-- A line in the company's currency keeps the amount of the statement; an own rate of its day stands beside it as "own", with the difference.
CREATE OR REPLACE FUNCTION public.tfai_recon_fx(p_company uuid, p_line uuid, p_func text, p_rates jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  l public.tfai_txn_line;
  x public.tfai_line_fx;
  m text[];
  v_exp int;
  v_other bigint;
  v_cur text;
  v_txn bigint;
  v_said text;
  r jsonb;
  v_seen jsonb;  -- what the papers say about the settlement
BEGIN
  SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_line;
  SELECT * INTO x FROM public.tfai_line_fx WHERE company_id = p_company AND line_id = p_line ORDER BY version_no DESC LIMIT 1;
  IF l.currency = p_func THEN
    IF x.txn_currency IS NOT NULL THEN
      v_cur := x.txn_currency;
      v_txn := x.txn_minor;
      v_said := 'RECORDED';
    ELSE
      m := regexp_match(l.description, '(?:^|[^A-Z])([A-Z]{3}) ?([0-9]{1,9})(?:\.([0-9]{1,4}))?(?![0-9.])');
      IF m IS NULL OR m[1] = l.currency THEN RETURN NULL; END IF;
      SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = m[1];
      IF v_exp IS NULL OR coalesce(length(m[3]), 0) <> v_exp OR (m[2] || coalesce(m[3], ''))::bigint = 0 THEN RETURN NULL; END IF;
      v_cur := m[1];
      v_txn := (m[2] || coalesce(m[3], ''))::bigint;
      v_said := 'STATEMENT_TEXT';
    END IF;
    v_seen := jsonb_strip_nulls(jsonb_build_object('basis', 'STATEMENT_SETTLEMENT', 'value_minor', l.amount_minor, 'txn_currency', v_cur, 'txn_minor', v_txn, 'source', v_said, 'version_no', x.version_no));
    IF EXISTS (SELECT 1 FROM public.tfai_fx_own o WHERE o.company_id = p_company AND o.currency = v_cur AND o.day = l.posted_on) THEN
      r := public.tfai_fx_lookup(p_company, v_cur, l.posted_on, 'LINE');
      IF r ->> 'from' = 'OWN' THEN
        v_other := public.tfai_fx_value(v_txn, r ->> 'rate', v_cur, p_func);
        v_seen := v_seen || jsonb_build_object('own', jsonb_build_object('rate', r ->> 'rate', 'rate_date', r ->> 'rate_date', 'value_minor', v_other, 'difference_minor', l.amount_minor - v_other));
      END IF;
    END IF;
    RETURN v_seen;
  END IF;
  IF x.functional_minor IS NOT NULL THEN
    v_seen := jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', x.functional_minor, 'txn_currency', l.currency, 'txn_minor', l.amount_minor, 'source', 'RECORDED', 'version_no', x.version_no);
  ELSE
    SELECT o.amount_minor INTO v_other
      FROM public.tfai_event_member a
      JOIN public.tfai_economic_event ev ON ev.company_id = a.company_id AND ev.id = a.event_id
      JOIN public.tfai_event_member b ON b.company_id = a.company_id AND b.event_id = a.event_id AND b.member_type = 'TXN_LINE' AND b.member_id <> a.member_id
      JOIN public.tfai_txn_line o ON o.company_id = b.company_id AND o.id = b.member_id
     WHERE a.company_id = p_company AND a.member_type = 'TXN_LINE' AND a.member_id = p_line AND ev.kind IN ('TRANSFER', 'CARD_SETTLEMENT') AND o.currency = p_func
     ORDER BY o.posted_on, o.id LIMIT 1;
    IF v_other IS NOT NULL THEN
      v_seen := jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', v_other, 'txn_currency', l.currency, 'txn_minor', l.amount_minor, 'source', 'TRANSFER_LINE');
    END IF;
  END IF;
  r := public.tfai_fx_lookup(p_company, l.currency, l.posted_on, 'LINE');
  IF v_seen IS NOT NULL AND r ->> 'from' IS DISTINCT FROM 'OWN' THEN RETURN v_seen; END IF;
  IF r ->> 'rate' IS NOT NULL THEN
    RETURN jsonb_strip_nulls(jsonb_build_object('basis', 'RATE_RULE', 'value_minor', public.tfai_fx_value(l.amount_minor, r ->> 'rate', l.currency, p_func), 'txn_currency', l.currency, 'txn_minor', l.amount_minor,
      'rate', r ->> 'rate', 'rate_date', r ->> 'rate_date', 'source', r ->> 'source', 'from', r ->> 'from', 'replaces_minor', (v_seen ->> 'value_minor')::bigint));
  END IF;
  RETURN jsonb_build_object('basis', 'NONE', 'value_minor', NULL, 'txn_currency', l.currency, 'txn_minor', l.amount_minor, 'state', r ->> 'state');
END
$fn$;

-- the rate of an invoice: the whole answer, also when there is no rate (state FETCHING or MISSING)
CREATE OR REPLACE FUNCTION public.tfai_invoice_rate(p_company uuid, p_currency text, p_date date) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_fx_lookup(p_company, p_currency, p_date, 'INVOICE')
$fn$;

DROP FUNCTION public.tfai_year_rates(uuid, public.tfai_fiscal_period);
CREATE FUNCTION public.tfai_year_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (line_id uuid, account_id uuid, day date, currency text, amount_minor bigint, value_minor bigint, rate_date date, mark text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH c AS MATERIALIZED (SELECT coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') AS func)
  SELECT t.id, t.account_id, t.posted_on, t.currency, t.amount_minor, (q.x ->> 'value_minor')::bigint, (q.x ->> 'rate_date')::date,
         CASE WHEN q.x ->> 'basis' = 'NONE' THEN coalesce(q.x ->> 'state', 'MISSING') WHEN q.x ->> 'from' = 'BANK' AND public.tfai_fx_lookup(p_company, t.currency, t.posted_on, 'LINE') ? 'provisional' THEN 'PROVISIONAL' END
    FROM c JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.posted_on BETWEEN per.start_date AND per.end_date AND t.duplicate_of_id IS NULL AND t.currency <> c.func
   CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, t.id, c.func, '[]') AS x) q
$fn$;

-- the invoices of the last check of a year whose value stands on a rate, not on a settled amount
CREATE FUNCTION public.tfai_year_invoice_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (side text, document_id uuid, party text, number text, day date, currency text, amount_minor bigint, value_minor bigint, rate jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.side, (d ->> 'id')::uuid, d ->> 'party', d ->> 'number', (d ->> 'issue')::date, d ->> 'cur', (d ->> 'total')::bigint, (d ->> 'value')::bigint, d -> 'rate'
    FROM (VALUES ('EXPENSE'), ('INCOME')) s (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, s.side, per.id)).result -> 'documents') d
   WHERE d ->> 'foreign' = 'true' AND d ->> 'id' ~ '^[0-9a-f-]{36}$' AND (d ->> 'payment' NOT IN ('PAID', 'PARTLY_PAID') OR d #>> '{rate,from}' = 'OWN') AND d ->> 'payment' <> 'NOT_NEEDED'
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_year_old_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(q.x ORDER BY q.day, q.id), '[]'::jsonb) FROM (
    SELECT x.day, x.line_id AS id, jsonb_build_object('line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor, 'value_minor', x.value_minor, 'rate_date', x.rate_date) AS x
      FROM public.tfai_year_rates(p_company, per) x WHERE x.rate_date < x.day - 7
    UNION ALL
    SELECT v.day, v.document_id, jsonb_strip_nulls(jsonb_build_object('document_id', v.document_id, 'side', v.side, 'text', concat_ws(' ', v.party, v.number), 'day', v.day, 'currency', v.currency, 'amount_minor', v.amount_minor, 'value_minor', v.value_minor, 'rate_date', v.rate ->> 'rate_date'))
      FROM public.tfai_year_invoice_rates(p_company, per) v WHERE (v.rate ->> 'rate_date')::date < v.day - 7) q
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
