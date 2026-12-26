-- Reverse of book_base.sql, book_chart.sql, book_entry.sql, book_confirm.sql and book_out.sql: the other direction of the same pairs, then the triggers, functions, tables and columns.
-- What a person entered in the new tables is history of the companies: with one row of it the migration is not reversed. Accounts taken over from the chart of the outside ledger, books of the
-- outside ledger and the mark "accepted before the confirmation was introduced" come back with the migration, and so does the confirmation of a line that a person classified (basis CLASS): the class itself stays.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_entry) OR EXISTS (SELECT 1 FROM public.tfai_line_confirmation c WHERE c.basis = 'PERSON') OR EXISTS (SELECT 1 FROM public.tfai_txn_line_version)
     OR EXISTS (SELECT 1 FROM public.tfai_book b WHERE b.source = 'OWN') OR EXISTS (SELECT 1 FROM public.tfai_chart_account_version v WHERE v.changed_by_id IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_account_match m WHERE m.basis = 'PERSON') OR EXISTS (SELECT 1 FROM public.tfai_adjustment_place) OR EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.left_out IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'NEXT-3') THEN
    RAISE EXCEPTION 'E-BOOK-HISTORY: entries, confirmations, corrections or accounts entered by a person exist; the migration of the ledger is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'NEXT-3';
DELETE FROM public.tfai_tool WHERE name = ANY ('{chart_account_list,chart_account_set,line_confirm_list,line_confirm,line_correct,adjustment_place_set}');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, 'Bank and card lines confirmed: ' || coalesce(d ->> 'lines', '0') || ' of ' || coalesce(d ->> 'statements', '0') || ' statement(s).'),
      ('STATEMENT_LINES_CORRECTED', 'EVENT', true, coalesce(d ->> 'lines', '0') || ' line(s) of a statement were corrected beside the original and wait for their confirmation again.'),
      ('BOOK_SOURCE_SET', 'EVENT', true, 'The books of a fiscal year are now ' || CASE d ->> 'source' WHEN 'OWN' THEN 'kept here' ELSE 'those of the outside ledger' END || '.'),
      ('ENTRY_POSTED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' recorded.'),
      ('ENTRY_CHANGED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' changed: version ' || coalesce(d ->> 'version_no', '') || '. The earlier version is kept.'),
      ('ENTRY_VOIDED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' cancelled. The earlier version is kept.'),
      ('CHART_ACCOUNT_SET', 'EVENT', true, 'Account of the chart: ' || CASE d ->> 'action' WHEN 'ADD' THEN 'added' WHEN 'ARCHIVE' THEN 'archived' WHEN 'RESTORE' THEN 'taken back into use' ELSE 'changed' END || coalesce(', CRA code ' || (d ->> 'gifi_code'), '') || '.'),
      ('ADJUSTMENT_PLACE_SET', 'EVENT', true, 'An entry of the CPA is ' || CASE d ->> 'place' WHEN 'IN_LEDGER' THEN 'already in the ledger report' ELSE 'not in the ledger report yet' END || ', decided by a person.'),
      ('LINE_CLASS_CONFIRMED', 'EVENT', true,$a$,
$a$      ('LINE_CLASS_CONFIRMED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'company_create', 'drive_root_request', 'log_list',
                                  'chart_account_list', 'chart_account_set', 'line_confirm_list', 'line_confirm', 'line_correct', 'adjustment_place_set') THEN$a$,
$a$'company_create', 'drive_root_request', 'log_list') THEN$a$],
    ['public.tfai_ledger_report_json_wp06a(public.tfai_ledger_report)',
$a$'columns', r.columns, 'imported_at', r.imported_at, 'left_out', r.left_out))$a$,
$a$'columns', r.columns, 'imported_at', r.imported_at))$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$              FROM jsonb_each(v_opens) e) END, v_fmt, v_left -> 'left_out');$a$,
$a$              FROM jsonb_each(v_opens) e) END, v_fmt);$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$          CASE WHEN v_left IS NOT NULL THEN v_left -> 'openings' WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit$a$,
$a$          CASE WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$record_id, openings, date_format, left_out)$a$,
$a$record_id, openings, date_format)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$  IF v_kind = 'GL_DETAIL' THEN
    v_left := public.tfai_ledger_open_days(p_company, v_from, v_to, rows, v_opens, v_sides);
    IF v_left IS NOT NULL THEN
      rows := v_left -> 'rows'; n := jsonb_array_length(rows); v_from := (v_left ->> 'from')::date; v_to := (v_left ->> 'to')::date; v_asof := v_to;
      v_open := v_open + CASE WHEN v_left ->> 'before' = '0' THEN 0 WHEN v_side = 'DEBIT' THEN (v_left ->> 'before')::bigint WHEN v_side = 'CREDIT' THEN -(v_left ->> 'before')::bigint END;
      v_close := v_close - CASE WHEN v_left ->> 'after' = '0' THEN 0 WHEN v_side = 'DEBIT' THEN (v_left ->> 'after')::bigint WHEN v_side = 'CREDIT' THEN -(v_left ->> 'after')::bigint END;
    END IF;
  END IF;
  SELECT encode(sha256(convert_to(coalesce(string_agg(x::text, E'\n' ORDER BY (x ->> 'n')::int), ''), 'UTF8')), 'hex')
$a$,
$a$  SELECT encode(sha256(convert_to(coalesce(string_agg(x::text, E'\n' ORDER BY (x ->> 'n')::int), ''), 'UTF8')), 'hex')
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$AND (v_asof IS NULL OR coalesce((r.left_out ->> 'to')::date, r.as_of) = v_asof)$a$,
$a$AND (v_asof IS NULL OR r.as_of = v_asof)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$v_start <> coalesce((r.left_out ->> 'from')::date, r.coverage_from)) THEN$a$,
$a$v_start <> r.coverage_from) THEN$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
  v_left jsonb;  -- R-074: the open days of a report that also covers a closed year
$a$,
$a$  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
$a$],
    ['public.tfai_dep_now(uuid, text, uuid)',
$a$      SELECT l.version_no, coalesce(CASE WHEN l.version_no = 1 THEN l.identity_sha256 END, public.tfai_dep_sha(concat_ws($a$,
$a$      SELECT 1, coalesce(l.identity_sha256, public.tfai_dep_sha(concat_ws($a$],
    ['public.tfai_line_classify_do(uuid, bigint, jsonb)',
$a$            jsonb_build_object('version_no', t.version_no, 'class', v_class, 'previous_class', cur.class));
    PERFORM public.tfai_line_confirm_by_class(p_company, p_user, v_line);
$a$,
$a$            jsonb_build_object('version_no', t.version_no, 'class', v_class, 'previous_class', cur.class));
$a$],
    ['public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment)',
$a$    'state', public.tfai_cpa_adjustment_state_of(a), 'ledger', CASE WHEN a.kind = 'BOOK' THEN (SELECT public.tfai_adjustment_place(a.company_id, a, public.tfai_year_tb(a.company_id, f)) || jsonb_build_object('report_id', public.tfai_year_tb(a.company_id, f))
      FROM public.tfai_fiscal_period f WHERE f.company_id = a.company_id AND f.id = a.period_id) END, 'entry_date', a.entry_date,$a$,
$a$    'state', public.tfai_cpa_adjustment_state_of(a), 'entry_date', a.entry_date,$a$],
    ['public.tfai_report_adjustments(uuid, integer, public.tfai_fiscal_period)',
$a$ WHEN 'REQUEST_CANCELLED' THEN 'Request cancelled' ELSE 'Withdrawn' END END,$a$,
$a$ WHEN 'REQUEST_CANCELLED' THEN 'Request cancelled' ELSE 'Withdrawn' END,$a$],
    ['public.tfai_report_adjustments(uuid, integer, public.tfai_fiscal_period)',
$a$CASE public.tfai_adjustment_place(p_company, a, public.tfai_year_tb(p_company, per)) ->> 'place' WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger yet' WHEN 'IN_LEDGER' THEN 'In the ledger' WHEN 'UNCLEAR' THEN 'To be clarified' ELSE CASE public.tfai_cpa_adjustment_state_of(a)$a$,
$a$CASE public.tfai_cpa_adjustment_state_of(a) WHEN 'IDENTIFIED' THEN 'Not in the ledger yet' WHEN 'VERIFIED_IN_LEDGER' THEN 'In the ledger'$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$'SHEET_UNEQUAL', 'ADJUSTMENT_CANCELLED', 'ADJUSTMENT_UNCLEAR');$a$,
$a$'SHEET_UNEQUAL', 'ADJUSTMENT_CANCELLED');$a$],
    ['public.tfai_tax_says()',
$a$    ('ADJUSTMENT_CANCELLED', 'The ledger request of this CPA entry was cancelled. The entry is not counted.'), ('ADJUSTMENT_UNCLEAR', 'It is not certain whether the ledger already holds this CPA entry. Until a person decides, the papers wait.'),$a$,
$a$    ('ADJUSTMENT_CANCELLED', 'The ledger request of this CPA entry was cancelled. The entry is not counted.'),$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_state := CASE WHEN tb ->> 'state' = 'ADJUSTMENT_UNCLEAR' THEN 'CPA_CONFIRMATION_REQUIRED' WHEN NOT v_ok THEN 'NO_TRIAL_BALANCE'$a$,
$a$  v_state := CASE WHEN NOT v_ok THEN 'NO_TRIAL_BALANCE'$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF tb ->> 'state' = 'ADJUSTMENT_UNCLEAR' THEN
    v_ask := v_ask || (SELECT jsonb_agg(public.tfai_tax_point('ADJUSTMENT_UNCLEAR', z ->> 'name', NULL, (z ->> 'day')::date) ORDER BY n) FROM jsonb_array_elements(tb -> 'unclear') WITH ORDINALITY q (z, n));
  ELSIF NOT v_ok THEN v_ask := v_ask || public.tfai_tax_point(tb ->> 'state', NULL, NULL, (tb ->> 'day')::date); END IF;
$a$,
$a$  IF NOT v_ok THEN v_ask := v_ask || public.tfai_tax_point(tb ->> 'state', NULL, NULL, (tb ->> 'day')::date); END IF;
$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$    'unclear', (SELECT coalesce(jsonb_agg(jsonb_build_object('adjustment_id', pl.id, 'name', pl.name, 'day', pl.entry_date, 'why', pl.place ->> 'why') ORDER BY pl.entry_date, pl.id), '[]'::jsonb) FROM pl WHERE pl.place ->> 'place' = 'UNCLEAR'),
    'debit', (SELECT coalesce(sum(q.debit), 0)::bigint FROM q),$a$,
$a$    'debit', (SELECT coalesce(sum(q.debit), 0)::bigint FROM q),$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$WHEN r.as_of <> per.end_date THEN 'TB_OTHER_DAY' WHEN EXISTS (SELECT 1 FROM pl WHERE pl.place ->> 'place' = 'UNCLEAR') THEN 'ADJUSTMENT_UNCLEAR' ELSE 'OK' END, 'day'$a$,
$a$WHEN r.as_of <> per.end_date THEN 'TB_OTHER_DAY' ELSE 'OK' END, 'day'$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$      FROM pl a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l WHERE a.place ->> 'place' = 'NOT_IN_LEDGER' GROUP BY 1),$a$,
$a$      FROM public.tfai_cpa_adjustment a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l
     WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK' AND public.tfai_cpa_adjustment_state_of(a) = 'IDENTIFIED' GROUP BY 1),$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$  -- an entry of the CPA is added once: only while the ledger does not hold it yet (R-074, R-100)
  pl AS MATERIALIZED (SELECT a.id, a.lines, coalesce(nullif(a.description, ''), a.locator) AS name, a.entry_date, public.tfai_adjustment_place(p_company, a, (SELECT r.id FROM r)) AS place
                        FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK'),
  adj AS (
$a$,
$a$  adj AS (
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
DROP FUNCTION public.tfai_year_tb(uuid, public.tfai_fiscal_period);
RESET ROLE;
DROP TRIGGER tfai_chart_follow ON public.tfai_coa_line;
DROP TRIGGER tfai_chart_follow ON public.tfai_coa_gifi;
DROP TRIGGER tfai_book_open ON public.tfai_fiscal_period;
DROP TRIGGER tfai_book_report_guard ON public.tfai_ledger_report;
DROP TRIGGER tfai_txn_line_correct ON public.tfai_txn_line;
DO $trg$
DECLARE t record;
BEGIN
  FOR t IN SELECT g.tgname, c.relname FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
            WHERE NOT g.tgisinternal AND c.relname = ANY ('{tfai_book,tfai_chart_account,tfai_chart_account_version,tfai_account_match,tfai_entry,tfai_entry_line,tfai_entry_source,tfai_payment_link,tfai_txn_line_version,tfai_line_confirmation,tfai_line_confirmation_item,tfai_adjustment_place}') LOOP
    EXECUTE format('DROP TRIGGER %I ON public.%I', t.tgname, t.relname);
  END LOOP;
END
$trg$;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION
  public.tfai_tool_line_correct(jsonb),
  public.tfai_decision_subject_line_correct(uuid, jsonb),
  public.tfai_line_correct_do(uuid, bigint, jsonb),
  public.tfai_line_used(uuid, uuid),
  public.tfai_line_confirm_by_class(uuid, bigint, uuid),
  public.tfai_tool_line_confirm(jsonb),
  public.tfai_line_confirm_do(uuid, bigint, jsonb),
  public.tfai_line_confirm_write(uuid, bigint, text, uuid[]),
  public.tfai_tool_line_confirm_list(jsonb),
  public.tfai_line_confirmation_json(uuid, uuid, integer),
  public.tfai_txn_line_content(public.tfai_txn_line),
  public.tfai_line_confirm_list_do(uuid, bigint, jsonb),
  public.tfai_line_confirm_rows(uuid, date, date, uuid, uuid, uuid[]),
  public.tfai_statement_wait(uuid, uuid),
  public.tfai_ledger_open_days(uuid, date, date, jsonb, jsonb, jsonb),
  public.tfai_book_balance(uuid, uuid),
  public.tfai_book_row(uuid, date, date),
  public.tfai_tool_adjustment_place_set(jsonb),
  public.tfai_decision_subject_adjustment_place(uuid, jsonb),
  public.tfai_adjustment_place_set_do(uuid, bigint, jsonb),
  public.tfai_adjustment_place(uuid, public.tfai_cpa_adjustment, uuid),
  public.tfai_book_account_key(uuid, text),
  public.tfai_book_wave(uuid, date, date),
  public.tfai_entry_post_do(uuid, bigint, jsonb),
  public.tfai_entry_json(public.tfai_entry),
  public.tfai_book_source_set_do(uuid, bigint, uuid, text, text),
  public.tfai_tool_chart_account_set(jsonb),
  public.tfai_decision_subject_chart_account(uuid, jsonb),
  public.tfai_chart_account_set_do(uuid, bigint, jsonb),
  public.tfai_tool_chart_account_list(jsonb),
  public.tfai_chart_account_list_do(uuid, bigint, jsonb),
  public.tfai_chart_account_json(public.tfai_chart_account),
  public.tfai_chart_follow(),
  public.tfai_chart_from_ledger(uuid),
  public.tfai_chart_open(uuid, bigint),
  public.tfai_chart_group(text, text),
  public.tfai_chart_standard(),
  public.tfai_gifi_version(),
  public.tfai_entry_open(uuid, bigint, date),
  public.tfai_line_counts(uuid, uuid),
  public.tfai_line_confirm_right(uuid, bigint),
  public.tfai_line_confirmation_whole(),
  public.tfai_line_confirmation_item_guard(),
  public.tfai_line_confirmation_guard(),
  public.tfai_txn_line_correct_guard(),
  public.tfai_payment_link_guard(),
  public.tfai_entry_source_guard(),
  public.tfai_entry_line_guard(),
  public.tfai_entry_whole(),
  public.tfai_entry_guard(),
  public.tfai_chart_account_keep(),
  public.tfai_chart_account_guard(),
  public.tfai_book_report_guard(),
  public.tfai_book_guard(),
  public.tfai_book_open(),
  public.tfai_book_no_change();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_book,tfai_chart_account,tfai_chart_account_version,tfai_account_match,tfai_entry,tfai_entry_line,tfai_entry_source,tfai_payment_link,tfai_txn_line_version,tfai_line_confirmation,tfai_line_confirmation_item,tfai_adjustment_place}');
DROP TABLE public.tfai_adjustment_place, public.tfai_line_confirmation_item, public.tfai_line_confirmation, public.tfai_txn_line_version, public.tfai_payment_link, public.tfai_entry_source, public.tfai_entry_line, public.tfai_entry,
  public.tfai_account_match, public.tfai_chart_account_version, public.tfai_chart_account, public.tfai_book;
ALTER TABLE public.tfai_ledger_report DROP COLUMN left_out;
DROP POLICY tfai_txn_line_svc_update ON public.tfai_txn_line;
REVOKE UPDATE (posted_on, effect, amount_minor, description, external_ref, version_no) ON public.tfai_txn_line FROM tfai_svc;
ALTER TABLE public.tfai_txn_line DROP COLUMN version_no;
DROP POLICY tfai_statement_svc_update ON public.tfai_statement;
REVOKE UPDATE (computed_closing_minor, balance_state) ON public.tfai_statement FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 62;
UPDATE public.tfai_instance SET schema_head = 62;
