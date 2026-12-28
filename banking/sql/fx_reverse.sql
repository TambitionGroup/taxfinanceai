-- Reverse of fx_base.sql, fx_run.sql and fx_out.sql: the other direction of the same pairs, then the functions and tables.
-- An own rate that a person entered, and a published rate that valued an amount, are history: with one row of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_fx_own) OR EXISTS (SELECT 1 FROM public.tfai_fx_rate) OR EXISTS (SELECT 1 FROM public.tfai_user_decision d WHERE d.tool = 'fx_rate_set') THEN
    RAISE EXCEPTION 'E-FX-HISTORY: exchange rates are recorded; the migration of the exchange rates is not reversed';
  END IF;
END
$guard$;
RESET ROLE;

DELETE FROM public.tfai_user_decision_tool WHERE tool = ANY ('{fx_rate_list,fx_rate_set}');
DELETE FROM public.tfai_tool WHERE name = ANY ('{fx_rate_list,fx_rate_set}');


GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    IF d.currency <> v_func AND v_rate ->> 'rate' IS NULL THEN f := f || jsonb_build_object('code', CASE v_rate ->> 'state' WHEN 'FETCHING' THEN 'RATE_FETCHING' ELSE 'RATE_MISSING' END, 'detail', d.currency || ' ' || d.issue_date); END IF;$a$,
$a$    IF d.currency <> v_func AND v_rate IS NULL THEN f := f || jsonb_build_object('code', 'RATE_MISSING', 'detail', d.currency || ' ' || d.issue_date); END IF;$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)',
$a$WHERE NOT (x ->> 'code' IN ('RATE_MISSING', 'RATE_FETCHING') AND d ->> 'value' IS NOT NULL)$a$,
$a$WHERE NOT (x ->> 'code' = 'RATE_MISSING' AND d ->> 'value' IS NOT NULL)$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)',
$a$    v_value := coalesce(CASE WHEN (p ->> 'sure')::boolean AND d #>> '{rate,from}' IS DISTINCT FROM 'OWN' THEN$a$,
$a$    v_value := coalesce(CASE WHEN (p ->> 'sure')::boolean THEN$a$],
    ['public.tfai_gst_checks(uuid, date, date, jsonb)',
$a$'DUPLICATE', 'RATE_MISSING', 'RATE_FETCHING')$a$,
$a$'DUPLICATE', 'RATE_MISSING')$a$],
    ['public.tfai_invoice_code_text(text)',
$a$    ('RATE_MISSING', 'The exchange rate is missing'), ('RATE_FETCHING', 'The exchange rate is being fetched'), $a$,
$a$    ('RATE_MISSING', 'No exchange rate'), $a$],
    ['public.tfai_year_open(uuid, tfai_fiscal_period)',
$a$    UNION ALL SELECT 10, jsonb_build_object('code', 'RATE_' || x.mark, 'line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor) FROM public.tfai_year_rates(p_company, per) x WHERE x.mark IS NOT NULL
    UNION ALL SELECT 11, jsonb_build_object('code', 'RATE_PROVISIONAL', 'document_id', v.document_id, 'side', v.side, 'text', concat_ws(' ', v.party, v.number), 'day', v.day, 'currency', v.currency, 'amount_minor', v.amount_minor)
      FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional')$a$,
$a$    UNION ALL SELECT 10, jsonb_build_object('code', 'RATE_MISSING', 'line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor) FROM public.tfai_year_rates(p_company, per) x WHERE x.value_minor IS NULL)$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$"rule": "OD-160: the own rate of the day, the amount on the statement, the rate of the Bank of Canada of the day or of the latest business day before it"}$a$,
$a$"rule": "OD-074 and OD-075: the rate of the transaction date, the last business day before it for weekends and holidays"}$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$(x #>> '{x,rate_date}')::date < (x ->> 'day')::date - 7 THEN '. Old rate: more than seven days before this day' ELSE '' END || coalesce('. It replaces the settled amount ' || public.tfai_minor_decimal((x #>> '{x,replaces_minor}')::bigint, f), '')$a$,
$a$(x #>> '{x,rate_date}')::date < (x ->> 'day')::date - 4 THEN '. Too old for this day: record the rate of the day' ELSE '' END$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$THEN 'Amount in CAD on the statement' || coalesce('. Own rate ' || (x #>> '{x,own,rate}') || ': value ' || public.tfai_minor_decimal((x #>> '{x,own,value_minor}')::bigint, f) || ', exchange difference ' || public.tfai_minor_decimal((x #>> '{x,own,difference_minor}')::bigint, f), '') WHEN$a$,
$a$THEN 'Amount in CAD on the statement' WHEN$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$ARRAY['An own rate of the day counts first, then the amount settled on the statement, then the rate of the Bank of Canada. A line without a rate is listed; no rate is filled in.', $a$,
$a$ARRAY['The amount settled on the statement wins over a published rate. A line without a rate is listed; no rate is filled in.', $a$],
    ['public.tfai_recon_rules_set_do(uuid, bigint, jsonb)',
$a$  cur := public.tfai_recon_rules_current(p_company);
  v_fx := coalesce(cur.fx_rates, '[]');  -- rates typed in before stay readable, and a locked year goes on using them
$a$,
$a$  cur := public.tfai_recon_rules_current(p_company);
$a$],
    ['public.tfai_recon_rules_set_do(uuid, bigint, jsonb)',
$a$jsonb_array_length(ru -> 'fx_rates') > 0 THEN  -- the rates come from the Bank of Canada; an own rate has its own tool (OD-160)
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates', 'use', 'fx_rate_set'));$a$,
$a$jsonb_array_length(ru -> 'fx_rates') > 100 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates'));$a$],
    ['public.tfai_recon_report_of_wp05(uuid, uuid, boolean)',
$a$    v_rule := public.tfai_fx_lookup(p_company, acct.currency, (r.month + interval '1 month - 1 day')::date, 'LINE');
    IF v_rule ->> 'rate' IS NOT NULL AND$a$,
$a$    SELECT x INTO v_rule FROM jsonb_array_elements(coalesce(
             (SELECT q.fx_rates FROM public.tfai_recon_rules q WHERE q.company_id = p_company
               AND q.version_no = r.rules_version), '[]'::jsonb)) x
     WHERE x ->> 'currency' = acct.currency AND (x ->> 'rate_date')::date <= (r.month + interval '1 month - 1 day')::date
     ORDER BY (x ->> 'rate_date')::date DESC LIMIT 1;
    IF v_rule IS NOT NULL AND$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'line_correct', 'adjustment_place_set', 'fx_rate_set', 'fx_rate_list', $a$,
$a$'line_correct', 'adjustment_place_set', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('FX_RATE_SET', 'EVENT', true, CASE WHEN d ? 'rate' THEN 'Own exchange rate recorded: ' || coalesce(d ->> 'currency', '') || ' ' || coalesce(d ->> 'day', '') || ' at ' || (d ->> 'rate') || '.' ELSE 'Own exchange rate withdrawn: ' || coalesce(d ->> 'currency', '') || ' ' || coalesce(d ->> 'day', '') || '.' END),
      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_recon_fx(p_company uuid, p_line uuid, p_func text, p_rates jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_txn_line;
  x public.tfai_line_fx;
  m text[];
  v_exp int;
  v_fexp int;
  v_rule jsonb;
  v_other bigint;
BEGIN
  SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_line;
  SELECT * INTO x FROM public.tfai_line_fx WHERE company_id = p_company AND line_id = p_line
   ORDER BY version_no DESC LIMIT 1;
  IF l.currency = p_func THEN
    IF x.txn_currency IS NOT NULL THEN
      RETURN jsonb_build_object('basis', 'STATEMENT_SETTLEMENT', 'value_minor', l.amount_minor, 'txn_currency',
                                x.txn_currency, 'txn_minor', x.txn_minor, 'source', 'RECORDED', 'version_no', x.version_no);
    END IF;
    m := regexp_match(l.description, '(?:^|[^A-Z])([A-Z]{3}) ?([0-9]{1,9})(?:\.([0-9]{1,4}))?(?![0-9.])');
    IF m IS NOT NULL AND m[1] <> l.currency THEN
      SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = m[1];
      IF v_exp IS NOT NULL AND coalesce(length(m[3]), 0) = v_exp AND (m[2] || coalesce(m[3], ''))::bigint > 0 THEN
        RETURN jsonb_build_object('basis', 'STATEMENT_SETTLEMENT', 'value_minor', l.amount_minor, 'txn_currency', m[1],
                                  'txn_minor', (m[2] || coalesce(m[3], ''))::bigint, 'source', 'STATEMENT_TEXT');
      END IF;
    END IF;
    RETURN NULL;
  END IF;
  IF x.functional_minor IS NOT NULL THEN
    RETURN jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', x.functional_minor, 'txn_currency', l.currency,
                              'txn_minor', l.amount_minor, 'source', 'RECORDED', 'version_no', x.version_no);
  END IF;
  SELECT o.amount_minor INTO v_other
    FROM public.tfai_event_member a
    JOIN public.tfai_economic_event ev ON ev.company_id = a.company_id AND ev.id = a.event_id
    JOIN public.tfai_event_member b ON b.company_id = a.company_id AND b.event_id = a.event_id
                                   AND b.member_type = 'TXN_LINE' AND b.member_id <> a.member_id
    JOIN public.tfai_txn_line o ON o.company_id = b.company_id AND o.id = b.member_id
   WHERE a.company_id = p_company AND a.member_type = 'TXN_LINE' AND a.member_id = p_line
     AND ev.kind IN ('TRANSFER', 'CARD_SETTLEMENT') AND o.currency = p_func
   ORDER BY o.posted_on, o.id LIMIT 1;
  IF v_other IS NOT NULL THEN
    RETURN jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', v_other, 'txn_currency', l.currency,
                              'txn_minor', l.amount_minor, 'source', 'TRANSFER_LINE');
  END IF;
  SELECT r INTO v_rule FROM jsonb_array_elements(coalesce(p_rates, '[]')) r
   WHERE r ->> 'currency' = l.currency AND (r ->> 'rate_date')::date <= l.posted_on
   ORDER BY (r ->> 'rate_date')::date DESC LIMIT 1;
  IF v_rule IS NOT NULL THEN
    SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = l.currency;
    SELECT exponent INTO v_fexp FROM public.tfai_currency WHERE code = p_func;
    RETURN jsonb_build_object('basis', 'RATE_RULE',
      'value_minor', round(l.amount_minor * (v_rule ->> 'rate')::numeric * power(10::numeric, v_fexp - v_exp))::bigint,
      'txn_currency', l.currency, 'txn_minor', l.amount_minor, 'rate', v_rule ->> 'rate',
      'rate_date', v_rule ->> 'rate_date', 'source', v_rule ->> 'source');
  END IF;
  RETURN jsonb_build_object('basis', 'NONE', 'value_minor', NULL, 'txn_currency', l.currency, 'txn_minor', l.amount_minor);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_invoice_rate(p_company uuid, p_currency text, p_date date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT x FROM jsonb_array_elements((public.tfai_recon_rules_current(p_company)).fx_rates) x
   WHERE x ->> 'currency' = p_currency AND (x ->> 'rate_date')::date BETWEEN p_date - 7 AND p_date
   ORDER BY (x ->> 'rate_date')::date DESC LIMIT 1
$fn$;

DROP FUNCTION public.tfai_year_rates(uuid, public.tfai_fiscal_period);

CREATE FUNCTION public.tfai_year_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (line_id uuid, account_id uuid, day date, currency text, amount_minor bigint, value_minor bigint, rate_date date)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH c AS MATERIALIZED (SELECT coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') AS func, (public.tfai_recon_rules_current(p_company)).fx_rates AS rates)
  SELECT t.id, t.account_id, t.posted_on, t.currency, t.amount_minor, (q.x ->> 'value_minor')::bigint, (q.x ->> 'rate_date')::date
    FROM c JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.posted_on BETWEEN per.start_date AND per.end_date AND t.duplicate_of_id IS NULL AND t.currency <> c.func
   CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, t.id, c.func, c.rates) AS x) q
$fn$;

REVOKE ALL ON FUNCTION public.tfai_year_rates(uuid, public.tfai_fiscal_period) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.tfai_year_old_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor, 'value_minor', x.value_minor, 'rate_date', x.rate_date) ORDER BY x.day, x.line_id), '[]'::jsonb)
    FROM public.tfai_year_rates(p_company, per) x WHERE x.rate_date < x.day - 7
$fn$;

DROP FUNCTION
  public.tfai_tool_fx_rate_list(jsonb),
  public.tfai_tool_fx_rate_set(jsonb),
  public.tfai_year_invoice_rates(uuid, public.tfai_fiscal_period),
  public.tfai_decision_subject_fx_rate(uuid, jsonb),
  public.tfai_fx_rate_list_do(uuid, bigint, jsonb),
  public.tfai_fx_rate_set_do(uuid, bigint, jsonb),
  public.tfai_fx_notice(),
  public.tfai_fx_step(jsonb, text, jsonb),
  public.tfai_fx_read(public.tfai_fx_request, integer, text),
  public.tfai_fx_plan(),
  public.tfai_fx_expected(),
  public.tfai_fx_needs(),
  public.tfai_fx_after(uuid, date, date, boolean, jsonb, text),
  public.tfai_fx_before(uuid, date, date, boolean),
  public.tfai_fx_recheck(uuid, date, date),
  public.tfai_fx_items(uuid, date, date, boolean),
  public.tfai_fx_value(bigint, text, text, text),
  public.tfai_fx_lookup(uuid, text, date, text),
  public.tfai_fx_bank(text, date, timestamptz),
  public.tfai_fx_locked_at(uuid, date),
  public.tfai_fx_cover(text),
  public.tfai_fx_published();

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

SET LOCAL ROLE tfai_bk_owner;
DROP FUNCTION tfai_bk.fx_step(jsonb, text, jsonb);
RESET ROLE;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_fx_request,tfai_fx_rate,tfai_fx_own,tfai_fx_change}');
DROP TABLE public.tfai_fx_change, public.tfai_fx_own, public.tfai_fx_rate, public.tfai_fx_request;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 66;
UPDATE public.tfai_instance SET schema_head = 66;
