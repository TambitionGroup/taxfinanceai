-- Reverse of lines_base.sql, lines_run.sql and lines_out.sql: the other direction of the same pairs, then the functions and the table.
-- What a person wrote beside a line, and what an AI proposed for it, is history: with one row of it the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_line_note) OR EXISTS (SELECT 1 FROM public.tfai_user_decision d WHERE d.tool = 'line_answer') THEN
    RAISE EXCEPTION 'E-LINES-HISTORY: something was said about a bank line; the migration of the statement batch is not reversed';
  END IF;
END
$guard$;
RESET ROLE;

DELETE FROM public.tfai_user_decision_tool WHERE tool = ANY ('{line_answer}');
DELETE FROM public.tfai_tool WHERE name = ANY ('{line_answer}');

UPDATE public.tfai_tool SET client_use = 'NO', params = array_remove(array_remove(params, 'fiscal_year'), 'period_end'), types = types - 'fiscal_year', description = replace(description, ' With fiscal_year or period_end: the lines of that fiscal year.', '') WHERE name = 'line_confirm_list';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_recon_inputs_wp05(uuid,uuid,date)',
$a$                      AND l.duplicate_of_id IS NULL AND l.statement_id = ANY (v_stids) AND public.tfai_line_counts(p_company, l.id)
                      AND l.posted_on > v_me$a$,
$a$                      AND l.duplicate_of_id IS NULL AND l.statement_id = ANY (v_stids)
                      AND l.posted_on > v_me$a$],
    ['public.tfai_recon_inputs_wp05(uuid,uuid,date)',
$a$     AND l.statement_id = ANY (v_stids) AND public.tfai_line_counts(p_company, l.id)
     AND ((l.posted_on >= p_month$a$,
$a$     AND l.statement_id = ANY (v_stids)
     AND ((l.posted_on >= p_month$a$],
    ['public.tfai_recon_inputs_wp05(uuid,uuid,date)',
$a$                              AND o.duplicate_of_id IS NULL AND o.amount_minor = l.amount_minor AND public.tfai_line_counts(p_company, o.id)
$a$,
$a$                              AND o.duplicate_of_id IS NULL AND o.amount_minor = l.amount_minor
$a$],
    ['public.tfai_recon_inputs_wp05(uuid,uuid,date)',
$a$  -- the closing balance counts when a person confirmed every line up to that day
  IF FOUND AND NOT EXISTS (SELECT 1 FROM public.tfai_txn_line w WHERE w.company_id = p_company AND w.statement_id = st.id AND w.posted_on <= v_me AND w.duplicate_of_id IS NULL AND NOT public.tfai_line_counts(p_company, w.id)) THEN
    v_s := st.opening_minor$a$,
$a$  IF FOUND THEN
    v_s := st.opening_minor$a$],
    ['public.tfai_invoice_lines(uuid,text,date,date)',
$a$AND l.duplicate_of_id IS NULL AND l.amount_minor > 0 AND public.tfai_line_counts(p_company, l.id)
$a$,
$a$AND l.duplicate_of_id IS NULL AND l.amount_minor > 0
$a$],
    ['public.tfai_payroll_bank(uuid,date,date)',
$a$              AND b.duplicate_of_id IS NULL AND public.tfai_line_counts(p_company, b.id) AND b.posted_on$a$,
$a$              AND b.duplicate_of_id IS NULL AND b.posted_on$a$],
    ['public.tfai_payroll_remit_json(uuid,date)',
$a$WHERE b.company_id = p_company AND b.duplicate_of_id IS NULL AND public.tfai_line_counts(p_company, b.id) AND$a$,
$a$WHERE b.company_id = p_company AND b.duplicate_of_id IS NULL AND$a$],
    ['public.tfai_payroll_remittance_match_do(uuid,bigint,jsonb)',
$a$    IF NOT public.tfai_line_counts(p_company, b.id) THEN PERFORM public.tfai_refuse('E-PAYROLL-PAYMENT', '{"field": "line_id", "rule": "a line of the bank that a person confirmed"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_payroll_payment x WHERE$a$,
$a$    IF EXISTS (SELECT 1 FROM public.tfai_payroll_payment x WHERE$a$],
    ['public.tfai_bank_settled(uuid)',
$a$    SELECT CASE WHEN EXISTS (SELECT 1 FROM public.tfai_statement s JOIN public.tfai_line_confirmation_item i ON i.company_id = s.company_id AND i.line_id = t.id AND i.line_version = t.version_no  -- as tfai_line_counts, readable in the caller's own rights
                              WHERE s.company_id = t.company_id AND s.id = t.statement_id AND s.balance_state = 'BALANCED') THEN t.match_state ELSE 'UNCONFIRMED' END AS match_state FROM public.tfai_proposal p
$a$,
$a$    SELECT t.match_state FROM public.tfai_proposal p
$a$],
    ['public.tfai_report_foreign(uuid,integer,public.tfai_fiscal_period)',
$a$AND t.duplicate_of_id IS NULL AND v IS NOT NULL AND public.tfai_line_counts(p_company, t.id);$a$,
$a$AND t.duplicate_of_id IS NULL AND v IS NOT NULL;$a$],
    ['public.tfai_supdoc_payment_line(uuid,public.tfai_supplier_document)',
$a$WHERE l.company_id = p_company AND l.duplicate_of_id IS NULL AND a.kind IN ('BANK', 'CARD') AND public.tfai_line_counts(p_company, l.id)
$a$,
$a$WHERE l.company_id = p_company AND l.duplicate_of_id IS NULL AND a.kind IN ('BANK', 'CARD')
$a$],
    ['public.tfai_register_cash(uuid,date)',
$a$s WHERE s.period_end = p_day AND public.tfai_statement_counts(p_company, s.id) LIMIT 1)$a$,
$a$s WHERE s.period_end = p_day LIMIT 1)$a$],
    ['public.tfai_register_forecast(uuid)',
$a$FROM public.tfai_recon_statements(p_company, x.id) y WHERE public.tfai_statement_counts(p_company, y.id) ORDER BY$a$,
$a$FROM public.tfai_recon_statements(p_company, x.id) y ORDER BY$a$],
    ['public.tfai_register_recurring(uuid,date)',
$a$FROM public.tfai_recon_statements(p_company, z.aid) s WHERE public.tfai_statement_counts(p_company, s.id)), false)$a$,
$a$FROM public.tfai_recon_statements(p_company, z.aid) s), false)$a$],
    ['public.tfai_report_bank_summary(uuid,integer,public.tfai_fiscal_period)',
$a$CASE WHEN x ->> 'end' IS NULL THEN CASE WHEN x ->> 'open' IS NULL THEN 'No statement' ELSE 'Statement not confirmed' END ELSE$a$,
$a$CASE WHEN x ->> 'end' IS NULL THEN 'No statement' ELSE$a$],
    ['public.tfai_report_bank_summary(uuid,integer,public.tfai_fiscal_period)',
$a$z WHERE z.period_end BETWEEN m::date AND (m + interval '1 month')::date - 1 AND public.tfai_statement_counts(p_company, z.id) ORDER BY$a$,
$a$z WHERE z.period_end BETWEEN m::date AND (m + interval '1 month')::date - 1 ORDER BY$a$],
    ['public.tfai_report_bank_summary(uuid,integer,public.tfai_fiscal_period)',
$a$'closing', s.closing_minor, 'end', s.period_end, 'open', (SELECT max(z.period_end) FROM public.tfai_recon_statements(p_company, x.id) z WHERE z.period_end BETWEEN m::date AND (m + interval '1 month')::date - 1), 'st', q.st,$a$,
$a$'closing', s.closing_minor, 'end', s.period_end, 'st', q.st,$a$],
    ['public.tfai_year_waiting(uuid,boolean)',
$a$    UNION ALL SELECT max(t.posted_on) FROM public.tfai_txn_line t JOIN public.tfai_statement s ON s.company_id = p_company AND s.id = t.statement_id AND s.balance_state = 'BALANCED'  -- a statement whose lines wait for the confirmation
     WHERE NOT p_client AND t.company_id = p_company AND t.duplicate_of_id IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = t.id AND i.line_version = t.version_no) GROUP BY t.statement_id
    UNION ALL SELECT a.valid_to FROM public.tfai_office_area a$a$,
$a$    UNION ALL SELECT a.valid_to FROM public.tfai_office_area a$a$],
    ['public.tfai_line_confirm_do(uuid,bigint,jsonb)',
$a$'statements', cardinality(v_ids)));
  PERFORM public.tfai_lines_recheck(p_company, p_user, v_new);
  RETURN (SELECT$a$,
$a$'statements', cardinality(v_ids)));
  RETURN (SELECT$a$],
    ['public.tfai_line_correct_do(uuid,bigint,jsonb)',
$a$  PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids);
  RETURN jsonb_build_object('statement_id', st.id, 'outcome', 'RECORDED', 'lines',$a$,
$a$  RETURN jsonb_build_object('statement_id', st.id, 'outcome', 'RECORDED', 'lines',$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)',
$a$JOIN s ON s.id = r.statement_id AND (s.wait IS NULL OR v_statement IS NOT NULL)  -- one statement by its name also when a check stopped it: it is put right line by line
$a$,
$a$JOIN s ON s.id = r.statement_id AND s.wait IS NULL
$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)',
$a$'to', s.period_end, 'reason', s.wait, 'currency', s.currency, 'difference_minor', (SELECT nullif(x.closing_minor - x.computed_closing_minor, 0) FROM public.tfai_statement x WHERE x.company_id = p_company AND x.id = s.id))$a$,
$a$'to', s.period_end, 'reason', s.wait)$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)',
$a$  IF p ? 'fiscal_year' OR p ? 'period_end' THEN
    per := public.tfai_output_period(p_company, p);
    v_from := greatest(v_from, per.start_date); v_to := least(v_to, per.end_date);
  END IF;
  IF p ? 'period_id' THEN
    SELECT * INTO per$a$,
$a$  IF p ? 'period_id' THEN
    SELECT * INTO per$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)',
$a$  v := v || public.tfai_line_extras(p_company, v_from, v_to, v_account, v);
  RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v), 'missing'$a$,
$a$  RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v), 'missing'$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)',
$a$    v := v || public.tfai_line_history(p_company, v_line);
    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));$a$,
$a$    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));$a$],
    ['public.tfai_todo_list_do(uuid,bigint,jsonb)',
$a$    'lines', CASE WHEN public.tfai_is_client(p_user) THEN 0 ELSE (  -- the lines of the bank and the cards that wait for the one confirmation, in the years that are open
      SELECT count(*) FROM public.tfai_txn_line t JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id AND s.balance_state = 'BALANCED' WHERE t.company_id = p_company AND t.duplicate_of_id IS NULL
         AND NOT EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = t.id AND i.line_version = t.version_no) AND public.tfai_year_locked(p_company, t.posted_on) IS NULL) END,
    'mail', (SELECT jsonb_strip_nulls($a$,
$a$    'mail', (SELECT jsonb_strip_nulls($a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'ledger_reading_confirm', 'early_row_answer', 'line_answer', $a$,
$a$'ledger_reading_confirm', 'early_row_answer', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_ANSWERED', 'EVENT', true, coalesce(d ->> 'changed', '0') || ' bank lines answered' || coalesce(': ' || lower(replace(d ->> 'class', '_', ' ')), '') || '.'),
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

DROP FUNCTION
  public.tfai_tool_line_answer(jsonb),
  public.tfai_decision_subject_line_answer(uuid, jsonb),
  public.tfai_line_answer_do(uuid, bigint, jsonb),
  public.tfai_line_history(uuid, uuid),
  public.tfai_line_extras(uuid, date, date, uuid, jsonb),
  public.tfai_lines_recheck(uuid, bigint, uuid[]),
  public.tfai_statement_counts(uuid, uuid);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP POLICY tfai_line_confirmation_item_app_select ON public.tfai_line_confirmation_item;
REVOKE SELECT (company_id, line_id, line_version) ON public.tfai_line_confirmation_item FROM tfai_app;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_line_note}');
DROP TABLE public.tfai_line_note;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 69;
UPDATE public.tfai_instance SET schema_head = 69;
