-- Exchange rates, third part: the tools, and the older functions that read or name a rate.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    IF d.currency <> v_func AND v_rate IS NULL THEN f := f || jsonb_build_object('code', 'RATE_MISSING', 'detail', d.currency || ' ' || d.issue_date); END IF;$a$,
$a$    IF d.currency <> v_func AND v_rate ->> 'rate' IS NULL THEN f := f || jsonb_build_object('code', CASE v_rate ->> 'state' WHEN 'FETCHING' THEN 'RATE_FETCHING' ELSE 'RATE_MISSING' END, 'detail', d.currency || ' ' || d.issue_date); END IF;$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)',
$a$    v_value := coalesce(CASE WHEN (p ->> 'sure')::boolean THEN$a$,
$a$    v_value := coalesce(CASE WHEN (p ->> 'sure')::boolean AND d #>> '{rate,from}' IS DISTINCT FROM 'OWN' THEN$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)',
$a$WHERE NOT (x ->> 'code' = 'RATE_MISSING' AND d ->> 'value' IS NOT NULL)$a$,
$a$WHERE NOT (x ->> 'code' IN ('RATE_MISSING', 'RATE_FETCHING') AND d ->> 'value' IS NOT NULL)$a$],
    ['public.tfai_gst_checks(uuid, date, date, jsonb)',
$a$'DUPLICATE', 'RATE_MISSING')$a$,
$a$'DUPLICATE', 'RATE_MISSING', 'RATE_FETCHING')$a$],
    ['public.tfai_invoice_code_text(text)',
$a$    ('RATE_MISSING', 'No exchange rate'), $a$,
$a$    ('RATE_MISSING', 'The exchange rate is missing'), ('RATE_FETCHING', 'The exchange rate is being fetched'), $a$],
    ['public.tfai_year_open(uuid, tfai_fiscal_period)',
$a$    UNION ALL SELECT 10, jsonb_build_object('code', 'RATE_MISSING', 'line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor) FROM public.tfai_year_rates(p_company, per) x WHERE x.value_minor IS NULL)$a$,
$a$    UNION ALL SELECT 10, jsonb_build_object('code', 'RATE_' || x.mark, 'line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor) FROM public.tfai_year_rates(p_company, per) x WHERE x.mark IS NOT NULL
    UNION ALL SELECT 11, jsonb_build_object('code', 'RATE_PROVISIONAL', 'document_id', v.document_id, 'side', v.side, 'text', concat_ws(' ', v.party, v.number), 'day', v.day, 'currency', v.currency, 'amount_minor', v.amount_minor)
      FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional')$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$ARRAY['The amount settled on the statement wins over a published rate. A line without a rate is listed; no rate is filled in.', $a$,
$a$ARRAY['An own rate of the day counts first, then the amount settled on the statement, then the rate of the Bank of Canada. A line without a rate is listed; no rate is filled in.', $a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$THEN 'Amount in CAD on the statement' WHEN$a$,
$a$THEN 'Amount in CAD on the statement' || coalesce('. Own rate ' || (x #>> '{x,own,rate}') || ': value ' || public.tfai_minor_decimal((x #>> '{x,own,value_minor}')::bigint, f) || ', exchange difference ' || public.tfai_minor_decimal((x #>> '{x,own,difference_minor}')::bigint, f), '') WHEN$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$(x #>> '{x,rate_date}')::date < (x ->> 'day')::date - 4 THEN '. Too old for this day: record the rate of the day' ELSE '' END$a$,
$a$(x #>> '{x,rate_date}')::date < (x ->> 'day')::date - 7 THEN '. Old rate: more than seven days before this day' ELSE '' END || coalesce('. It replaces the settled amount ' || public.tfai_minor_decimal((x #>> '{x,replaces_minor}')::bigint, f), '')$a$],
    ['public.tfai_report_foreign(uuid, integer, tfai_fiscal_period)',
$a$"rule": "OD-074 and OD-075: the rate of the transaction date, the last business day before it for weekends and holidays"}$a$,
$a$"rule": "OD-160: the own rate of the day, the amount on the statement, the rate of the Bank of Canada of the day or of the latest business day before it"}$a$],
    ['public.tfai_recon_rules_set_do(uuid, bigint, jsonb)',
$a$jsonb_array_length(ru -> 'fx_rates') > 100 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates'));$a$,
$a$jsonb_array_length(ru -> 'fx_rates') > 0 THEN  -- the rates come from the Bank of Canada; an own rate has its own tool (OD-160)
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates', 'use', 'fx_rate_set'));$a$],
    ['public.tfai_recon_rules_set_do(uuid, bigint, jsonb)',
$a$  cur := public.tfai_recon_rules_current(p_company);
$a$,
$a$  cur := public.tfai_recon_rules_current(p_company);
  v_fx := coalesce(cur.fx_rates, '[]');  -- rates typed in before stay readable, and a locked year goes on using them
$a$],
    ['public.tfai_recon_report_of_wp05(uuid, uuid, boolean)',
$a$    SELECT x INTO v_rule FROM jsonb_array_elements(coalesce(
             (SELECT q.fx_rates FROM public.tfai_recon_rules q WHERE q.company_id = p_company
               AND q.version_no = r.rules_version), '[]'::jsonb)) x
     WHERE x ->> 'currency' = acct.currency AND (x ->> 'rate_date')::date <= (r.month + interval '1 month - 1 day')::date
     ORDER BY (x ->> 'rate_date')::date DESC LIMIT 1;
    IF v_rule IS NOT NULL AND$a$,
$a$    v_rule := public.tfai_fx_lookup(p_company, acct.currency, (r.month + interval '1 month - 1 day')::date, 'LINE');
    IF v_rule ->> 'rate' IS NOT NULL AND$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'line_correct', 'adjustment_place_set', $a$,
$a$'line_correct', 'adjustment_place_set', 'fx_rate_set', 'fx_rate_list', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('FX_RATE_SET', 'EVENT', true, CASE WHEN d ? 'rate' THEN 'Own exchange rate recorded: ' || coalesce(d ->> 'currency', '') || ' ' || coalesce(d ->> 'day', '') || ' at ' || (d ->> 'rate') || '.' ELSE 'Own exchange rate withdrawn: ' || coalesce(d ->> 'currency', '') || ' ' || coalesce(d ->> 'day', '') || '.' END),
      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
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

CREATE FUNCTION public.tfai_tool_fx_rate_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('fx_rate_set', p);  -- a rate from an AI stays a proposal until a person confirms it
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_fx_rate_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_fx_rate_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_fx_rate_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('fx_rate_list', 'tfai_tool_fx_rate_list', true, 'DENY_FX_RATE_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,from,to}', '{"fiscal_year": {"type": "integer"}}', 'NO',
        'The exchange rates used in a fiscal year, or between two days (from, to): currency, day, rate, source and the time it was retrieved, with the marks old (more than seven days older) and provisional (the Bank of Canada has not published the day yet); the own rates with reason and person; the amounts that a new rate changed; when the last download worked. Dates as YYYY-MM-DD.'),
       ('fx_rate_set', 'tfai_tool_fx_rate_set', true, 'DENY_FX_RATE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{currency,day,rate,reason,source,withdraw}', '{"withdraw": {"type": "boolean"}}', 'NO',
        'Record an own exchange rate of the owner or the CPA for one currency and one day of this company, with its reason and its source; it wins over the amount on the statement and the rate of the Bank of Canada. rate: value of one unit in the currency of the company, as text. withdraw true: take the own rate of the day back. Needed only where the Bank of Canada publishes no rate, or where the settlement had another rate.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES ('fx_rate_set', 'tfai_decision_subject_fx_rate', 'NEXT-4');

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_fx_published(),
  public.tfai_fx_cover(text),
  public.tfai_fx_locked_at(uuid, date),
  public.tfai_fx_bank(text, date, timestamptz),
  public.tfai_fx_lookup(uuid, text, date, text),
  public.tfai_fx_value(bigint, text, text, text),
  public.tfai_fx_items(uuid, date, date, boolean),
  public.tfai_fx_recheck(uuid, date, date),
  public.tfai_fx_before(uuid, date, date, boolean),
  public.tfai_fx_after(uuid, date, date, boolean, jsonb, text),
  public.tfai_fx_needs(),
  public.tfai_fx_expected(),
  public.tfai_fx_plan(),
  public.tfai_fx_read(public.tfai_fx_request, integer, text),
  public.tfai_fx_step(jsonb, text, jsonb),
  public.tfai_fx_notice(),
  public.tfai_fx_rate_set_do(uuid, bigint, jsonb),
  public.tfai_fx_rate_list_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_fx_rate(uuid, jsonb),
  public.tfai_year_rates(uuid, public.tfai_fiscal_period),
  public.tfai_year_invoice_rates(uuid, public.tfai_fiscal_period),
  public.tfai_tool_fx_rate_set(jsonb),
  public.tfai_tool_fx_rate_list(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_fx_rate_set_do(uuid, bigint, jsonb),
  public.tfai_fx_rate_list_do(uuid, bigint, jsonb),
  public.tfai_tool_fx_rate_set(jsonb),
  public.tfai_tool_fx_rate_list(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_fx_step(jsonb, text, jsonb) TO tfai_bk_owner;
RESET ROLE;

-- the download has no user: it comes on the login of the Worker's own module (tfai_backup), as the daily run does
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE FUNCTION tfai_bk.fx_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_fx_step(p_binding, p_step, p)
$fn$;
REVOKE ALL ON FUNCTION tfai_bk.fx_step(jsonb, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.fx_step(jsonb, text, jsonb) TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 67;
UPDATE public.tfai_instance SET schema_head = 67;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
