-- Reverse of rec_base.sql, rec_run.sql and rec_out.sql. Refused once a year was reconciled: the reports are part of the history of the company.
SET LOCAL ROLE tfai_svc;
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_rec_run) OR EXISTS (SELECT 1 FROM public.tfai_rec_answer) THEN
    RAISE EXCEPTION 'E-REC-HISTORY: a fiscal year was reconciled here; this migration is not taken back';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = ANY ('{reconcile_year,reconcile_list,difference_explain,difference_propose,ledger_account_link}');
UPDATE public.tfai_tool SET params = array_remove(array_remove(params, 'content'), 'day'), types = types - 'content', description = replace(description, ' content true adds the first 40 lines of each export in force; day gives the entries that count in the ledger on one day.', '') WHERE name = 'ledger_papers';
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) || CASE WHEN p -> 'content' = 'true'::jsonb AND NOT x.newer THEN jsonb_build_object('lines', public.tfai_ledger_paper_lines(p_company, x.report_id, 0, 40)) ELSE '{}'::jsonb END ORDER BY x.fiscal_year DESC NULLS LAST, x.kind$a$,
$a$jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) ORDER BY x.fiscal_year DESC NULLS LAST, x.kind$a$],
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$  IF p ? 'day' THEN
    IF public.tfai_iso_date(p ->> 'day') IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-DATE', '{"field": "day"}'); END IF;
    RETURN jsonb_build_object('fiscal_year', v_year, 'day', p -> 'day', 'entries', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) FROM (
      SELECT row_number() OVER (ORDER BY b.origin, b.entry_no, b.description, b.debit = 0, b.account, b.debit, b.credit) AS no, b.entry_date AS day, b.account, b.description AS name, nullif(b.debit, 0) AS debit, nullif(b.credit, 0) AS credit, b.entry_no AS entry, nullif(b.origin, 'WAVE') AS origin
        FROM public.tfai_book_row(p_company, public.tfai_iso_date(p ->> 'day'), public.tfai_iso_date(p ->> 'day')) b ORDER BY 1 LIMIT 500) z));
  END IF;
  IF p ? 'report_id' THEN
$a$,
$a$  IF p ? 'report_id' THEN
$a$],
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$    v_lines := public.tfai_ledger_paper_lines(p_company, q.report_id, v_at, 500);
$a$,
$a$    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) INTO v_lines FROM (
      SELECT * FROM (
        SELECT l.line_no AS no, NULL::date AS day, l.account_code AS account, l.account_name AS name, l.debit_minor AS debit, l.credit_minor AS credit, NULL::bigint AS balance, NULL::date AS due
          FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.line_no, l.entry_date, l.account_code, l.description, l.debit_minor, l.credit_minor, l.balance_minor, NULL
          FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.line_no, l.document_date, l.document_number, l.party, NULL, NULL, l.total_minor, l.due_date
          FROM public.tfai_ledger_aging_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.row_no, l.entry_date, l.account_code, l.memo, l.debit_minor, l.credit_minor, NULL, NULL
          FROM public.tfai_ledger_row l WHERE l.company_id = p_company AND l.snapshot_id = q.report_id) u
       WHERE u.no > v_at ORDER BY u.no LIMIT 500) z;
$a$],
    ['public.tfai_year_open(uuid,public.tfai_fiscal_period)',
$a$    UNION ALL SELECT 4, x FROM public.tfai_rec_points(p_company, per) x
$a$,
$a$    UNION ALL SELECT 4, jsonb_strip_nulls(jsonb_build_object('code', 'NOT_RECONCILED', 'account_id', i -> 'account_id', 'reason', coalesce(i ->> 'detail', i ->> 'state')))
      FROM jsonb_array_elements(public.tfai_close_checklist(p_company, per, per.start_date, per.end_date)) i WHERE i ->> 'item' = 'RECONCILIATION' AND i ->> 'state' <> 'SATISFIED'
$a$],
    ['public.tfai_year_facts(uuid,public.tfai_fiscal_period)',
$a$    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id),
    (public.tfai_rec_latest(p_company, per.id)).result_sha256, (SELECT max(a.seq) FROM public.tfai_rec_answer a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind <> 'PROPOSE'),
    (SELECT string_agg(concat_ws('|', e.id, e.status, (SELECT extract(epoch FROM max(d.disposed_at)) FROM public.tfai_exception_disposition d WHERE d.company_id = p_company AND d.exception_id = e.id)), ';' ORDER BY e.id) FROM public.tfai_exception e
      WHERE e.company_id = p_company AND public.tfai_iso_date(public.tfai_exception_span(p_company, e) ->> 'to') BETWEEN per.start_date AND per.end_date),
    (SELECT string_agg(concat_ws('|', t.subject, t.class), ';' ORDER BY t.subject) FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t),
    (SELECT string_agg(concat_ws('|', i.item_id, i.version_no), ';' ORDER BY i.item_id) FROM public.tfai_cost_item_now(p_company) i WHERE i.from_date <= per.end_date AND i.to_date >= per.start_date)), 'UTF8')), 'hex')$a$,
$a$    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id)), 'UTF8')), 'hex')$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$public.tfai_iso_date(z.j ->> 'to') BETWEEN per.start_date AND per.end_date
    UNION ALL SELECT 7, 'RECONCILE', per.id::text, per.year_name FROM (SELECT public.tfai_rec_latest(p_company, per.id) AS r) k
     WHERE public.tfai_year_locked(p_company, per.end_date) IS NULL AND ((k.r).id IS NULL OR (k.r).facts_sha256 <> public.tfai_rec_facts(p_company, per)) AND public.tfai_rec_open(p_company, per) = '[]'::jsonb
    UNION ALL SELECT 7, 'EXPLAIN_DIFFERENCE', i ->> 'key', coalesce(i ->> 'text', i ->> 'code') FROM (SELECT public.tfai_rec_latest(p_company, per.id) AS r) k CROSS JOIN LATERAL jsonb_array_elements(public.tfai_rec_state(p_company, per.id, (k.r).result -> 'items')) i
     WHERE public.tfai_year_locked(p_company, per.end_date) IS NULL AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'),
$a$,
$a$public.tfai_iso_date(z.j ->> 'to') BETWEEN per.start_date AND per.end_date),
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'ai_steps', 'cra_notice_list', 'cra_notice_set', 'settings_fill', 'reconcile_year', 'reconcile_list', 'difference_explain', 'difference_propose', 'ledger_account_link', $a$,
$a$'ai_steps', 'cra_notice_list', 'cra_notice_set', 'settings_fill', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('YEAR_RECONCILED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ' reconciled with the ledger: ' || coalesce(d ->> 'items', '0') || ' items compared, ' || coalesce(d ->> 'open', '0') || ' differences open.'),
      ('DIFFERENCES_EXPLAINED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'items', '0') || CASE d ->> 'kind' WHEN 'WITHDRAW' THEN ' reasons for differences taken back.' ELSE ' differences explained.' END),
      ('LEDGER_ACCOUNT_LINKED', 'EVENT', true, 'Account ' || coalesce(d ->> 'name', '') || CASE WHEN d ->> 'ledger' IS NULL THEN ' has no account in the ledger any more.' ELSE ' is account ' || (d ->> 'ledger') || ' of the ledger.' END),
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
DROP FUNCTION public.tfai_tool_ledger_account_link(jsonb);
DROP FUNCTION public.tfai_tool_difference_propose(jsonb);
DROP FUNCTION public.tfai_tool_difference_explain(jsonb);
DROP FUNCTION public.tfai_tool_reconcile_list(jsonb);
DROP FUNCTION public.tfai_tool_reconcile_year(jsonb);
DROP FUNCTION public.tfai_ledger_account_link_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_ledger_paper_lines(uuid, uuid, int, int);
DROP FUNCTION public.tfai_difference_propose_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_difference_explain_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_difference_say(uuid, bigint, jsonb, text);
DROP FUNCTION public.tfai_reconcile_list_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_reconcile_year_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_rec_since(jsonb, jsonb);
DROP FUNCTION public.tfai_rec_points(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_rec_left(uuid, public.tfai_rec_run);
DROP FUNCTION public.tfai_rec_facts(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_rec_open(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_rec_state(uuid, uuid, jsonb);
DROP FUNCTION public.tfai_rec_latest(uuid, uuid);
DROP FUNCTION public.tfai_rec_sha(jsonb);
DROP FUNCTION public.tfai_rec_compute(uuid, public.tfai_fiscal_period, boolean, jsonb, jsonb);
DROP FUNCTION public.tfai_rec_invoices(uuid, text, jsonb, jsonb);
DROP FUNCTION public.tfai_adjustment_numbers(uuid, uuid);
DROP FUNCTION public.tfai_rec_items(text, jsonb, jsonb, jsonb, date, date, boolean, text);
DROP FUNCTION public.tfai_rec_match(jsonb, jsonb);
DROP FUNCTION public.tfai_rec_subset(bigint, text[], bigint[]);
DROP FUNCTION public.tfai_rec_rows(uuid, date, date);
DROP FUNCTION public.tfai_rec_link(uuid);
DROP FUNCTION public.tfai_rec_accounts(uuid);
DROP FUNCTION public.tfai_rec_rate(bigint, bigint, text, text);
DROP FUNCTION public.tfai_rec_words(text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_rec_run,tfai_rec_answer}');
DROP TABLE public.tfai_rec_answer;
DROP TABLE public.tfai_rec_run;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 76;
UPDATE public.tfai_instance SET schema_head = 76;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
