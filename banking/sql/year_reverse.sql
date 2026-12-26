-- Reverse of year_base.sql, year_state.sql, year_out.sql and year_move.sql. Every year takes the name of the year in which it ends again, with its reports, folders and returns; nothing is deleted.
-- Refused while a person has marked a year as reviewed, or while two sent years would come under one number.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_year_review) OR EXISTS (SELECT 1 FROM public.tfai_user_decision d WHERE d.tool = 'year_review_set')
     OR EXISTS (SELECT 1 FROM public.tfai_client_delivery d JOIN public.tfai_fiscal_period f ON f.company_id = d.company_id AND f.id = d.period_id GROUP BY d.company_id, extract(year FROM f.end_date) HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'E-YEAR-HISTORY: reviews of a fiscal year, or two sent years that end in one calendar year, exist; the migration of the fiscal years is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
GRANT UPDATE (content) ON public.tfai_register_entry TO tfai_svc;
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
UPDATE public.tfai_register_entry SET content = (content || jsonb_build_object('year', left(content ->> 'year_end', 4)::int)) - 'year_end' WHERE kind = 'RETURN' AND content ? 'year_end';
UPDATE public.tfai_user_decision d SET state = 'DECLINED', decided_by_id = d.proposed_by_id, decided_at = now(), reason = 'The fiscal year is named by the year in which it ends again. Please propose this again.'
 WHERE d.state = 'PENDING' AND d.input ? 'fiscal_year' AND EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = d.company_id AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date)::int <> public.tfai_fiscal_year_no(f));
-- the number of a year is the year in which it ends: tfai_year_relabel goes the way back with it
CREATE OR REPLACE FUNCTION public.tfai_fiscal_year_no(f public.tfai_fiscal_period) RETURNS int LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT extract(year FROM f.end_date)::int $fn$;
DO $names$
DECLARE c record;
BEGIN
  FOR c IN SELECT x.id FROM public.tfai_company x WHERE EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = x.id) ORDER BY x.id LOOP
    PERFORM public.tfai_year_relabel(c.id, (SELECT coalesce(jsonb_agg(jsonb_build_object('was', extract(year FROM y.a)::int::text, 'now', extract(year FROM y.b)::int::text) ORDER BY y.a DESC), '[]'::jsonb)
      FROM public.tfai_calendar_years(c.id, public.tfai_today() - 400, public.tfai_today() + 1200) y WHERE NOT y.recorded));
  END LOOP;
END
$names$;
-- two reports that were told apart by the identity of their year are told apart by its last day again
UPDATE public.tfai_output o SET variant = concat_ws(' ', nullif(o.variant, ''), 'to ' || f.end_date) FROM public.tfai_fiscal_period f
 WHERE f.company_id = o.company_id AND f.id = o.period_id
   AND EXISTS (SELECT 1 FROM public.tfai_output x WHERE x.company_id = o.company_id AND x.report = o.report AND x.fiscal_year = o.fiscal_year AND x.variant = o.variant AND x.period_id IS DISTINCT FROM o.period_id);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
REVOKE UPDATE (content) ON public.tfai_register_entry FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'NEXT-3-YEAR';
DELETE FROM public.tfai_tool WHERE name = ANY ('{year_review,year_review_set}');
UPDATE public.tfai_tool SET params = array_remove(params, 'period_end') WHERE name = ANY ('{output_list,payroll_status,check_list,ledger_papers}');
UPDATE public.tfai_tool SET description = replace(description, 'fiscal_year is the year in which the fiscal year begins;', 'fiscal_year is the year in which the fiscal year ends;') WHERE name = 'output_request';
UPDATE public.tfai_tool SET description = replace(description, 'when two fiscal years begin in one calendar year.', 'only when two fiscal years end in one calendar year.') WHERE name = 'output_request';
UPDATE public.tfai_tool SET description = replace(description, '(year = the year in which it begins, period_end when two begin in one calendar year; without both the present one)', '(year = the year in which it ends; without it the present one)') WHERE name = 'payroll_status';
UPDATE public.tfai_tool SET description = replace(description, 'The last result of a check (what, fiscal_year or period_end)', 'The last result of a check (what, fiscal_year)') WHERE name = 'check_list';
ALTER TABLE public.tfai_client_delivery DROP CONSTRAINT tfai_client_delivery_pkey, ADD PRIMARY KEY (company_id, fiscal_year);
DROP INDEX public.tfai_output_one;
DROP TRIGGER tfai_fiscal_period_name ON public.tfai_fiscal_period;
DROP TRIGGER tfai_year_lock ON public.tfai_fiscal_period;
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_year_lock_row() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_year_lock BEFORE UPDATE ON public.tfai_fiscal_period FOR EACH ROW WHEN (NEW.end_date <> OLD.end_date OR NEW.status = 'WITHDRAWN') EXECUTE FUNCTION public.tfai_year_lock_row('');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_year_lock_row() FROM tfai_migrator;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_refusal_detail(text)',
$a$'until', 'final_until', 'year', 'fiscal_year', 'period_end', 'allowed'$a$,
$a$'until', 'final_until', 'year', 'allowed'$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('YEAR_REVIEWED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ' reviewed.'),
      ('YEAR_REVIEW_WITHDRAWN', 'EVENT', true, 'The review of fiscal year ' || coalesce(d ->> 'year', '') || ' was taken back: ' || coalesce(d ->> 'reason', '') || '.'),
      ('ADJUSTMENT_PLACE_SET', 'EVENT', true,$a$,
$a$      ('ADJUSTMENT_PLACE_SET', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'line_correct', 'adjustment_place_set', 'year_review', 'year_review_set') THEN$a$,
$a$'line_correct', 'adjustment_place_set') THEN$a$],
    ['public.tfai_output_json(public.tfai_output)',
$a$'fiscal_year', o.fiscal_year, 'year_name', nullif(o.year_name, ''),
    'period_end', (SELECT f.end_date FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND f.id = o.period_id), 'out_of_date', CASE WHEN public.tfai_output_outdated(o) THEN true END, 'version', o.version_no,$a$,
$a$'fiscal_year', o.fiscal_year, 'version', o.version_no,$a$],
    ['public.tfai_output_json(public.tfai_output)',
$a$ STABLE
$a$,
$a$ IMMUTABLE
$a$],
    ['public.tfai_year_lock_row()',
$a$coalesce((SELECT public.tfai_fiscal_year_no(f) FROM public.tfai_fiscal_period f WHERE f.company_id = c AND f.status <> 'WITHDRAWN' AND f.end_date = v_end), extract(year FROM v_end)::int)$a$,
$a$extract(year FROM v_end)::int$a$],
    ['public.tfai_year_lock_list_do(uuid, bigint, jsonb)',
$a$| ARRAY['fiscal_year', 'period_end']$a$,
$a$ 'fiscal_year'$a$],
    ['public.tfai_year_lock_json(uuid, tfai_fiscal_period)',
$a$public.tfai_fiscal_year_no(per), 'year_name', per.year_name$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_year_lock_json(uuid, tfai_fiscal_period)',
$a$CASE WHEN e.content ? 'year_end' THEN e.content ->> 'year_end' = per.end_date::text ELSE e.content ->> 'year' = public.tfai_fiscal_year_no(per)::text END$a$,
$a$e.content ->> 'year' = extract(year FROM per.end_date)::text$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$, period_id) $a$,
$a$, fiscal_year) $a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$p_company, per.id, (v_ask$a$,
$a$p_company, (v_ask$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$company_id, period_id, fiscal_year,$a$,
$a$company_id, fiscal_year,$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$, v_ask || jsonb_build_object$a$,
$a$, v_ask || CASE WHEN p ? 'period_end' THEN jsonb_build_object('period_end', p -> 'period_end') ELSE '{}'::jsonb END || jsonb_build_object$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per), 'period_end', per.end_date$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_year_check_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_tax_worksheets_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_tax_worksheets_do(uuid, bigint, jsonb)',
$a$?| ARRAY['fiscal_year', 'period_end'] $a$,
$a$? 'fiscal_year' $a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$CASE WHEN r.type IN ('T2', 'GST_HST') AND x.content ? 'year_end' THEN x.content ->> 'year_end' = per.end_date::text ELSE (x.content ->> 'year')::int = r.year END$a$,
$a$(x.content ->> 'year')::int = r.year$a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$GST_HST', public.tfai_fiscal_year_no(per), per$a$,
$a$GST_HST', extract(year FROM per.end_date)::int, per$a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$T2', public.tfai_fiscal_year_no(per), per$a$,
$a$T2', extract(year FROM per.end_date)::int, per$a$],
    ['public.tfai_tax_gains(uuid, tfai_fiscal_period)',
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$,
$a$tfai_register_now(p_company, 'ASSET'$a$],
    ['public.tfai_tax_calc(uuid, tfai_fiscal_period)',
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$,
$a$tfai_register_now(p_company, 'ASSET'$a$],
    ['public.tfai_report_assets(uuid, integer, tfai_fiscal_period)',
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$,
$a$tfai_register_now(p_company, 'ASSET'$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$      IF v_kind = 'RETURN' THEN c := public.tfai_register_return_year(p_company, c, x -> 'values', n); END IF;
      -- one$a$,
$a$      -- one$a$],
    ['public.tfai_register_problems(uuid, tfai_fiscal_period)',
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$,
$a$tfai_register_now(p_company, 'ASSET'$a$],
    ['public.tfai_register_name(text, jsonb)',
$a$coalesce(' to ' || (c ->> 'year_end'), ' ' || (c ->> 'year')$a$,
$a$' ' || (c ->> 'year'$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f),$a$,
$a$ extract(year FROM f.end_date)::int,$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$CROSS JOIN LATERAL public.tfai_register_at(p_company, k.kind, CASE WHEN k.kind NOT IN ('CRA', 'RETURN', 'TAX_LINE') THEN per.end_date END) e)$a$,
$a$CROSS JOIN LATERAL public.tfai_register_now(p_company, k.kind) e)$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$jsonb_agg(public.tfai_register_json(p_company, e, per) || CASE WHEN EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no) THEN '{"later": true}'::jsonb ELSE '{}'::jsonb END ORDER BY k.n, e.id)$a$,
$a$jsonb_agg(public.tfai_register_json(p_company, e, per) ORDER BY k.n, e.id)$a$],
    ['public.tfai_register_key(text, jsonb)',
$a$) || '|' || coalesce(c ->> 'year_end', c ->> 'year'$a$,
$a$) || '|' || (c ->> 'year'$a$],
    ['public.tfai_register_fields()',
$a$RETURN', 6, 'year_end', 'DATE', false), ('RETURN', 30, 'note$a$,
$a$RETURN', 30, 'note$a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$TAX_LINE') OR (p_kind = 'RETURN' AND c ? 'year_end')) AND $a$,
$a$TAX_LINE') AND $a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$NOT_A_YEAR_END', (p_kind$a$,
$a$NOT_A_YEAR_END', p_kind$a$],
    ['public.tfai_register_account_gaps(uuid, tfai_fiscal_period)',
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$,
$a$tfai_register_now(p_company, 'ASSET'$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$.a) = v_year AND (v_last IS NULL OR y.b = v_last);$a$,
$a$.b) = v_year;$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$FROM y.a)::int$a$,
$a$FROM y.b)::int$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$v_one), v_last, v_today$a$,
$a$v_one), v_today$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$ p ? 'period_end' THEN
    v_last := (public.tfai_output_period(p_company, jsonb_strip_nulls(jsonb_build_object('fiscal_year', p -> 'year', 'period_end', p -> 'period_end')))).end_date;
  END IF;
  IF p ? 'period_id$a$,
$a$ p ? 'period_id$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$v_year int;
  v_last date;
  v_day$a$,
$a$v_year int;
  v_day$a$],
    ['public.tfai_payroll_period_open_do(uuid, bigint, jsonb)',
$a$name'), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$,
$a$name'));
   $a$],
    ['public.tfai_payroll_fiscal_year(uuid, date)',
$a$FROM y.a)::int$a$,
$a$FROM y.b)::int$a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$tfai_period_summary_spec(t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$,
$a$tfai_period_summary_spec(t));
   $a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$(l, t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$,
$a$(l, t));
   $a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$'', v_spec, per.id$a$,
$a$v_variant, v_spec$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$public.tfai_output_line(x) = coalesce(per.id::text, v_year::text) AND x.variant = ''$a$,
$a$x.fiscal_year = v_year AND x.variant = v_variant$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$k.basis WHEN 'NONE' THEN 0 WHEN 'FISCAL' THEN public.tfai_fiscal_year_no(per)$a$,
$a$WHEN k.basis = 'NONE' THEN 0$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$p_company, p);
  ELSIF$a$,
$a$p_company, p);
    IF p ? 'period_end' THEN v_variant := 'to ' || (p ->> 'period_end'); END IF;
  ELSIF$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$v_sha text;
  o $a$,
$a$v_sha text;
  v_variant text := '';
  o $a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$v_ends IS NULL AND v_year IS NOT NULL THEN$a$,
$a$v_ends IS NULL THEN$a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$(v_year IS NULL OR public.tfai_fiscal_year_no(f) = v_year)$a$,
$a$extract(year FROM f.end_date) = (p ->> 'fiscal_year')::int$a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$END IF;
  v_year := (p ->> 'fiscal_year')::int;  -- the year in which the fiscal year begins (R-162); the last day alone names it too
  SELECT jsonb_agg$a$,
$a$END IF;
  SELECT jsonb_agg$a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$;
  v_year int;
BEGIN
  IF (p ? 'fiscal_year' OR v_end IS NULL) AND $a$,
$a$;
BEGIN
  IF $a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$::int)
                    AND (per.id IS NULL OR o.period_id = per.id OR (o.period_id IS NULL AND o.fiscal_year = public.tfai_fiscal_year_no(per))) AND ($a$,
$a$::int) AND ($a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$}';
  END IF;
  IF p ? 'period_end' THEN per := public.tfai_output_period(p_company, p - 'report'); END IF$a$,
$a$}';
  END IF$a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
  PERFORM$a$,
$a$
BEGIN
  PERFORM$a$],
    ['public.tfai_office_area_use(tfai_office_area, bigint)',
$a$tfai_office_area_spec(a),
    (SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = a.company_id AND f.status <> 'WITHDRAWN' AND f.start_date = a.valid_from AND f.end_date = a.valid_to));
  PERFORM$a$,
$a$tfai_office_area_spec(a));
  PERFORM$a$],
    ['public.tfai_office_area_set_do(uuid, bigint, jsonb)',
$a$a.valid_from):$a$,
$a$a.valid_to):$a$],
    ['public.tfai_office_area_set_do(uuid, bigint, jsonb)',
$a$| ARRAY['fiscal_year', 'period_end']$a$,
$a$ 'fiscal_year'$a$],
    ['public.tfai_office_area_list_do(uuid, bigint, jsonb)',
$a$fiscal_year')
     AND (nullif(p ->> 'period_end', '') IS NULL OR a.valid_to::text = p ->> 'period_end')));
END$a$,
$a$fiscal_year')));
END$a$],
    ['public.tfai_mail_folders(uuid)',
$a$      -- the folder of a day is that of its fiscal year; years is for a version of the agent that does not know periods
                            'periods', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', y.a, 'to', y.b, 'path', coalesce((SELECT min(d.path) FROM d WHERE d.year = extract(year FROM y.a)::int::text),
                                          extract(year FROM y.a)::int || '/' || coalesce((SELECT split_part(d.path, '/', 2) FROM d ORDER BY d.year DESC, d.path LIMIT 1), 'invoice-expense'))) ORDER BY y.a), '[]'::jsonb)
                                          FROM public.tfai_calendar_years(p_company, public.tfai_today() - 1200, public.tfai_today() + 400) y),
                            'name'$a$,
$a$      'name'$a$],
    ['public.tfai_line_correct_do(uuid, bigint, jsonb)',
$a$coalesce((SELECT public.tfai_fiscal_year_no(f) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date = v_end), extract(year FROM v_end)::int)$a$,
$a$extract(year FROM v_end)::int$a$],
    ['public.tfai_ledger_papers(uuid)',
$a$x.start_date FROM$a$,
$a$x.end_date FROM$a$],
    ['public.tfai_ledger_papers(uuid)',
$a$f.start_date):$a$,
$a$f.end_date):$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$(z.fiscal_year = v_year AND (v_per IS NULL OR z.period_id = v_per))$a$,
$a$z.fiscal_year = v_year$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$SELECT public.tfai_fiscal_year_no(f) FROM$a$,
$a$SELECT extract(year FROM f.end_date)::int FROM$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$fiscal_year')::int;
  END IF;
  IF p ? 'period_end' THEN
    SELECT f.id, public.tfai_fiscal_year_no(f) INTO v_per, v_year FROM public.tfai_output_period(p_company, p - 'after_line') f;
  END $a$,
$a$fiscal_year')::int;
  END $a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$v_year int;
  v_per uuid;
  v_at$a$,
$a$v_year int;
  v_at$a$],
    ['public.tfai_invoice_store(uuid, bigint, text, tfai_fiscal_period)',
$a$public.tfai_fiscal_year_no(per$a$,
$a$extract(year FROM per.end_date$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$fiscal_year, '', v_spec, per.id); END IF;
     $a$,
$a$fiscal_year, '', v_spec); END IF;
     $a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$fiscal_year, '', v_spec, per.id); END IF;
    IF$a$,
$a$fiscal_year, '', v_spec); END IF;
    IF$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f),$a$,
$a$ extract(year FROM f.end_date)::int,$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(f)$a$,
$a$extract(year FROM f.end_date)::int$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$?| ARRAY['fiscal_year', 'period_end'] $a$,
$a$? 'fiscal_year' $a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_intake_run_start_do(uuid, bigint, jsonb)',
$a$per.year_name$a$,
$a$to_char(per.end_date, 'YYYY')$a$],
    ['public.tfai_home_waits(uuid)',
$a$public.tfai_fiscal_year_no(f) AS y, f.year_name AS name, f.end_date AS e$a$,
$a$extract(year FROM f.end_date)::int AS y$a$],
    ['public.tfai_home_waits(uuid)',
$a$x.y, 'year_name', x.name, 'period_end', x.e, 'problems$a$,
$a$x.y, 'problems$a$],
    ['public.tfai_gst_prepare_do(uuid, bigint, jsonb)',
$a$v_spec, per.id); END$a$,
$a$v_spec); END$a$],
    ['public.tfai_gst_prepare_do(uuid, bigint, jsonb)',
$a$q.due), per.id);
  v_spec$a$,
$a$q.due));
  v_spec$a$],
    ['public.tfai_gst_periods(uuid)',
$a$public.tfai_fiscal_year_no(p)$a$,
$a$extract(year FROM p.end_date)::int$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f),$a$,
$a$ extract(year FROM f.end_date)::int,$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$THEN
    PERFORM public.tfai_year_relabel(p_company);  -- names, labels and folders follow the days
    IF public$a$,
$a$THEN
    IF public$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$id = r.id;
      IF v_was <> v_start THEN PERFORM public.tfai_fiscal_period_moved(p_company, r.id, v_was, v_start); END IF;
      IF$a$,
$a$id = r.id;
      IF$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$   SET start_date = v_start, end_date$a$,
$a$   SET end_date$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$FINALIZED' OR v_moves ? v_start::text THEN
      v_was := r.start_date;
      UPDATE$a$,
$a$FINALIZED' THEN
      UPDATE$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$status <> 'WITHDRAWN' AND CASE WHEN v_moves ? v_start::text THEN id::text = v_moves->>v_start::text ELSE start_date = v_start END$a$,
$a$start_date = v_start AND status <> 'WITHDRAWN'$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$start_date LOOP
    -- R-181: a listed year with the same last day is this year with a corrected first day; everything recorded for it stays with it
    SELECT min((x->>'F-052')::date) INTO v_start FROM jsonb_array_elements(p_content->'fiscal'->'periods') x WHERE x->>'F-053' = r.end_date::text AND x->>'F-052' IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period q WHERE q.company_id = p_company AND q.status <> 'WITHDRAWN' AND q.start_date = (x->>'F-052')::date);
    IF v_start IS NOT NULL THEN
      v_moves := v_moves || jsonb_build_object(v_start::text, r.id);
      IF v_start > r.start_date THEN  -- it gives its days free first, so that no two years overlap for a moment
        UPDATE public.tfai_fiscal_period SET start_date = v_start, updated_at = now() WHERE company_id = p_company AND id = r.id;
        PERFORM public.tfai_fiscal_period_moved(p_company, r.id, r.start_date, v_start);
      END IF;
      CONTINUE;
    END IF;
    UPDATE$a$,
$a$start_date LOOP
    UPDATE$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$= '{}';
  v_moves jsonb := '{}';  -- the corrected first day -> the year it belongs to
  v_was date;
  v_out$a$,
$a$= '{}';
  v_out$a$],
    ['public.tfai_fiscal_period_json(tfai_fiscal_period)',
$a$.label, 'year', public.tfai_fiscal_year_no(r), 'name', r.year_name, 'start$a$,
$a$.label, 'start$a$],
    ['public.tfai_fiscal_period_guard()',
$a$created_at)
     OR (NEW.start_date <> OLD.start_date AND OLD.status <> 'OPEN')  -- the first day of an open year can be corrected; the year stays the same one (R-181)
     OR (OLD.status IN ('FINALIZED', 'WITHDRAWN') AND to_jsonb(NEW) - 'year_name' IS DISTINCT FROM to_jsonb(OLD) - 'year_name$a$,
$a$start_date, OLD.created_at)
     OR OLD.status IN ('FINALIZED', 'WITHDRAWN$a$],
    ['public.tfai_fiscal_period_guard()',
$a$created_at) $a$,
$a$start_date, NEW.created_at)
        $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$p_main WHEN f.moved THEN f.folder_id END));  -- with a folder_id the agent gives this folder the name and the place
  $a$,
$a$p_main END));
  $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$v_parent AND NOT f.moved
     $a$,
$a$v_parent
     $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$WHEN f.moved AND f.tried_at > public.tfai_clock() - interval '10 minutes';
    CONTINUE WHEN f.id IS $a$,
$a$WHEN f.id IS $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$year_name, ''$a$,
$a$fiscal_year, 0$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$p.start_date DESC LIMIT 3) y
                              UNION ALL SELECT g.path FROM public.tfai_drive_folder g WHERE g.company_id = c.cid AND g.moved$a$,
$a$1 DESC LIMIT 3) y$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$ p.year_name $a$,
$a$ DISTINCT extract(year FROM p.end_date)::int $a$],
    ['public.tfai_decision_subject_year_lock(uuid, jsonb)',
$a$(p ->> 'fiscal_year' IS NULL OR public.tfai_fiscal_year_no(f)::text = p ->> 'fiscal_year')$a$,
$a$extract(year FROM f.end_date)::text = p ->> 'fiscal_year'$a$],
    ['public.tfai_decision_subject_year_files(uuid, jsonb)',
$a$period_id = f.id))
    FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (p ->> 'fiscal_year' IS NULL OR public.tfai_fiscal_year_no(f)::text = p ->> 'fiscal_year')
     AND (p ->> 'period_end' IS NULL OR f.end_date::text = p ->> 'period_end') ORDER BY f.end_date DESC LIMIT 1))
$a$,
$a$fiscal_year::text = p ->> 'fiscal_year')) $a$],
    ['public.tfai_decision_subject_year_files(uuid, jsonb)',
$a$
  SELECT jsonb_build_object('year', (SELECT jsonb_build_object('from', f.start_date, 'to', f.end_date, $a$,
$a$ SELECT jsonb_build_object($a$],
    ['public.tfai_cpa_step(uuid[])',
$a$zip, z.members), per.id);
          $a$,
$a$zip, z.members));
          $a$],
    ['public.tfai_cpa_step(uuid[])',
$a$END, z.members), per.id);
          $a$,
$a$END, z.members));
          $a$],
    ['public.tfai_cpa_step(uuid[])',
$a$, per), per.id);
   $a$,
$a$, per));
   $a$],
    ['public.tfai_cpa_step(uuid[])',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$(o.period_id = per.id OR (o.period_id IS NULL AND o.fiscal_year IN (SELECT y FROM public.tfai_tax_calendar_years(per) y)))$a$,
$a$o.fiscal_year = v_year$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$, public.tfai_year_stage(p_company$a$,
$a$, public.tfai_year_state(p_company$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$FINALIZED' AND public.tfai_year_stage(p_company, per) <> 'CLOSED' THEN PERFORM$a$,
$a$FINALIZED' THEN PERFORM$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$public.tfai_fiscal_year_no(per)$a$,
$a$extract(year FROM per.end_date)::int$a$],
    ['public.tfai_cpa_none_declare_do(uuid, bigint, jsonb)',
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$,
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ ' || CASE WHEN k.basis = 'CALENDAR' THEN y::text ELSE per.year_name END)) || $a$,
$a$ ' || y)) || $a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ WHEN k.basis$a$,
$a$ WHEN v_several AND k.basis$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ p_company AND x.report = k.report AND x.period_id = per.id AND x.state IN ('REQUESTED', 'WRITTEN'))$a$,
$a$ p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN'))$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ p_company AND x.report = k.report AND x.period_id = per.id AND x.state IN ('REQUESTED', 'WRITTEN') $a$,
$a$ p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN') $a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$public.tfai_fiscal_year_no(per$a$,
$a$extract(year FROM per.end_date)::int;
  v_several boolean := (SELECT count(*) > 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date) = extract(year FROM per.end_date)$a$],
    ['public.tfai_cpa_adjustment_withdraw_do(uuid, bigint, jsonb)',
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$,
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$,
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(per),$a$,
$a$ extract(year FROM per.end_date)::int,$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f),$a$,
$a$ extract(year FROM f.end_date)::int,$a$],
    ['public.tfai_client_job_next(uuid[])',
$a$(SELECT o.year_name FROM public.tfai_output o WHERE o.company_id = q.cid AND o.id = q.output_id)$a$,
$a$q.fiscal_year::text$a$],
    ['public.tfai_client_copies(uuid)',
$a$period_id = d.period_id$a$,
$a$fiscal_year = d.fiscal_year$a$],
    ['public.tfai_checklist_basis(uuid, integer)',
$a$AND public.tfai_fiscal_year_no(f) $a$,
$a$AND extract(year FROM f.end_date) $a$],
    ['public.tfai_checklist_basis(uuid, integer)',
$a$public.tfai_fiscal_year_no(f)$a$,
$a$extract(year FROM f.end_date)::int$a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$ public.tfai_fiscal_year_no(f))$a$,
$a$ extract(year FROM f.end_date)::int)$a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year) AND (v_end IS NULL OR x.period_end = v_end) ORDER $a$,
$a$v_year) ORDER $a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year) AND (v_end IS NULL OR x.period_end = v_end)
    $a$,
$a$v_year)
    $a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$IF;
  IF p ? 'period_end' THEN SELECT f.end_date, public.tfai_fiscal_year_no(f) INTO v_end, v_year FROM public.tfai_output_period(p_company, p - 'what' - 'check_id') f; END IF;
  SELECT$a$,
$a$IF;
  SELECT$a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year int;
  v_end date;
  c $a$,
$a$v_year int;
  c $a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$', 'year', public.tfai_fiscal_year_no(per), 'form', '$a$,
$a$', 'year', extract(year FROM per.end_date)::int, 'form', '$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$NO_ASSESSMENT', 'year', public.tfai_fiscal_year_no(per));
  END IF;$a$,
$a$NO_ASSESSMENT', 'year', extract(year FROM per.end_date)::int);
  END IF;$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$NO_FILED_RETURN', 'year', public.tfai_fiscal_year_no(per));
  END IF;$a$,
$a$NO_FILED_RETURN', 'year', extract(year FROM per.end_date)::int);
  END IF;$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$', 'year', public.tfai_fiscal_year_no(per), 'form', q$a$,
$a$', 'year', extract(year FROM per.end_date)::int, 'form', q$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$) FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE e.content$a$,
$a$) FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$public.tfai_register_at(p_company, 'ASSET', per.end_date) e
$a$,
$a$public.tfai_register_now(p_company, 'ASSET') e
$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$  FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE e.content$a$,
$a$  FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE ($a$,
$a$FROM public.tfai_register_now(p_company, 'ASSET') e WHERE ($a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$public.tfai_fiscal_year_no(f)$a$,
$a$extract(year FROM f.end_date)::int$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$
  RETURN jsonb_build_object('moves', v_moves, 'folders', v_folders, 'notes', $a$,
$a$
  RETURN jsonb_build_object('folders', v_folders, 'notes', $a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$o.year_name),$a$,
$a$o.fiscal_year),$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$o.year_name,
$a$,
$a$o.fiscal_year,
$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$year_name <> ''$a$,
$a$fiscal_year > 0$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$public.tfai_output_line(x) = public.tfai_output_line(o)$a$,
$a$x.fiscal_year = o.fiscal_year$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$x.year_name AND$a$,
$a$x.fiscal_year AND$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$year_name = ''$a$,
$a$fiscal_year = 0$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$public.tfai_output_line(e) = public.tfai_output_line(x)$a$,
$a$e.fiscal_year = x.fiscal_year$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$IF;
  -- a folder that gets another name goes in a list of its own: a version of the agent that does not know the list leaves the folder as it is, and the reports still go into it
  SELECT coalesce(jsonb_agg(x) FILTER (WHERE x ? 'folder_id'), '[]'::jsonb), coalesce(jsonb_agg(x) FILTER (WHERE NOT x ? 'folder_id'), '[]'::jsonb) INTO v_moves, v_folders FROM jsonb_array_elements(v_folders) x;
  FOR n $a$,
$a$IF;
  FOR n $a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$v_folders jsonb;
  v_moves jsonb$a$,
$a$v_folders jsonb$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ public.tfai_output_line(q) = public.tfai_output_line(o) $a$,
$a$ q.fiscal_year = o.fiscal_year $a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$year_name = ''$a$,
$a$fiscal_year = 0$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ public.tfai_output_line(q) = public.tfai_output_line(o)
$a$,
$a$ q.fiscal_year = o.fiscal_year
$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ v_now, moved = false WHERE$a$,
$a$ v_now WHERE$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN t.parent_id ELSE excluded.parent_id END,
      folder_id = CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN t.folder_id ELSE excluded.folder_id END,  -- a rename that failed is tried again; the folder is still there
      code = CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN NULL ELSE excluded.code END, tried_at = excluded.tried_at, moved = t.moved AND coalesce(excluded.code <> 'E-DESK-GONE', false)$a$,
$a$excluded.parent_id, folder_id = excluded.folder_id, code = excluded.code, tried_at = excluded.tried_at$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$-- the folder got another name here while the agent was on its way: its row under the new path stays, and the agent gets the new name next
    CONTINUE WHEN x ->> 'folder_id' IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_drive_folder q WHERE q.company_id IS NOT DISTINCT FROM v_cid AND q.folder_id = x ->> 'folder_id' AND q.path <> x ->> 'path');
    INSERT INTO public.tfai_drive_folder AS t$a$,
$a$INSERT INTO public.tfai_drive_folder$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ v_now, moved = false
     $a$,
$a$ v_now
     $a$]];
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
CREATE FUNCTION public.tfai_output_order(p_company uuid, p_user bigint, p_report text, p_year int, p_variant text, p_spec jsonb) RETURNS public.tfai_output
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k record;
  o public.tfai_output;
  v_totals jsonb := public.tfai_output_totals(p_spec);
  v_sha text := encode(sha256(convert_to(p_spec::text, 'UTF8')), 'hex');
  v_no int;
  v_name text;
BEGIN
  IF p_report NOT IN ('EMPLOYEE_LIST', 'T4_DRAFTS') THEN  -- text of a document never becomes a mark for an employee's number
    p_spec := replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb;
    v_totals := public.tfai_output_totals(p_spec);
    v_sha := encode(sha256(convert_to(p_spec::text, 'UTF8')), 'hex');
  END IF;
  SELECT * INTO k FROM public.tfai_output_kinds() x WHERE x.report = p_report;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-output:' || p_company, 0));
  SELECT * INTO o FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = p_report AND x.fiscal_year = p_year AND x.variant = p_variant
   ORDER BY x.version_no DESC LIMIT 1;
  IF o.id IS NOT NULL AND o.spec_sha256 = v_sha AND o.state IN ('REQUESTED', 'WRITTEN')
     -- WP-16: a paper of a package that found a changed file is written anew, because its own file can be the changed one
     AND NOT EXISTS (SELECT 1 FROM public.tfai_cpa_package q WHERE q.company_id = p_company AND q.code = 'E-PACKAGE-FILE' AND o.state = 'WRITTEN' AND (q.index_id = o.id OR q.papers @> jsonb_build_array(jsonb_build_object('output_id', o.id))))
  THEN RETURN o; END IF;
  IF o.state = 'REQUESTED' AND o.tries = 0 THEN
    UPDATE public.tfai_output SET spec = p_spec, spec_sha256 = v_sha, totals = v_totals, requested_by_id = p_user, requested_at = public.tfai_clock()
     WHERE company_id = p_company AND id = o.id RETURNING * INTO o;
  ELSE
    v_no := coalesce(o.version_no, 0) + 1;
    v_name := concat_ws(' ', nullif(k.no, ''), k.title, CASE WHEN k.basis IN ('FISCAL', 'CALENDAR') THEN p_year END, nullif(p_variant, ''), 'v' || v_no);
    INSERT INTO public.tfai_output (company_id, report, fiscal_year, variant, version_no, name, folder, spec, spec_sha256, totals, state, requested_by_id, requested_at)
    VALUES (p_company, p_report, p_year, p_variant, v_no, v_name, replace(k.folder, 'YYYY', p_year::text), p_spec, v_sha, v_totals, 'REQUESTED', p_user, public.tfai_clock())
    RETURNING * INTO o;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'OUTPUT_REQUESTED', 'output:' || o.id, jsonb_build_object('name', o.name, 'spec_sha256', v_sha));
  RETURN o;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_output_order(uuid, bigint, text, integer, text, jsonb) FROM PUBLIC;
DROP FUNCTION
  public.tfai_tool_year_review_set(jsonb),
  public.tfai_decision_subject_year_review(uuid, jsonb),
  public.tfai_year_review_set_do(uuid, bigint, jsonb),
  public.tfai_tool_year_review(jsonb),
  public.tfai_year_review_do(uuid, bigint, jsonb),
  public.tfai_year_review_json(uuid, public.tfai_fiscal_period),
  public.tfai_year_stage(uuid, public.tfai_fiscal_period),
  public.tfai_year_review_last(uuid, uuid),
  public.tfai_year_facts(uuid, public.tfai_fiscal_period),
  public.tfai_year_old_rates(uuid, public.tfai_fiscal_period),
  public.tfai_year_open_counts(jsonb),
  public.tfai_year_open(uuid, public.tfai_fiscal_period),
  public.tfai_year_rates(uuid, public.tfai_fiscal_period),
  public.tfai_year_closed(uuid, public.tfai_fiscal_period),
  public.tfai_register_return_year(uuid, jsonb, jsonb, int),
  public.tfai_output_outdated(public.tfai_output),
  public.tfai_output_order(uuid, bigint, text, int, text, jsonb, uuid),
  public.tfai_year_relabel(uuid, jsonb),
  public.tfai_fiscal_period_moved(uuid, uuid, date, date),
  public.tfai_output_line(public.tfai_output),
  public.tfai_fiscal_period_name(),
  public.tfai_fiscal_year_no(public.tfai_fiscal_period);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_year_review';
DROP TABLE public.tfai_year_review;
ALTER TABLE public.tfai_client_delivery DROP COLUMN period_id;
ALTER TABLE public.tfai_output DROP COLUMN period_id, DROP COLUMN year_name, ADD UNIQUE (company_id, report, fiscal_year, variant, version_no);
REVOKE UPDATE (fiscal_year, folder, variant) ON public.tfai_output FROM tfai_svc;
ALTER TABLE public.tfai_drive_folder DROP COLUMN moved;
REVOKE UPDATE (path) ON public.tfai_drive_folder FROM tfai_svc;
REVOKE UPDATE (fiscal_year) ON public.tfai_invoice_run FROM tfai_svc;
REVOKE UPDATE (fiscal_year) ON public.tfai_gst_return FROM tfai_svc;
REVOKE UPDATE (fiscal_year) ON public.tfai_year_check FROM tfai_svc;
REVOKE UPDATE (start_date) ON public.tfai_fiscal_period FROM tfai_svc;
ALTER TABLE public.tfai_fiscal_period DROP COLUMN year_name;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 63;
UPDATE public.tfai_instance SET schema_head = 63;
