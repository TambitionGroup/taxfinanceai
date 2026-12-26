-- The new data in the functions that were there before: the trial balance adds an entry of the CPA only while the ledger does not hold it, a report over closed and open years is taken for its
-- open days, a class set by a person confirms its line, the log. Then the tools and the schema head.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- the trial balance of the outside ledger that counts for a year: the newest one of its last day on file; none for a year whose books are kept here
CREATE FUNCTION public.tfai_year_tb(p_company uuid, per public.tfai_fiscal_period) RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT x.id FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of BETWEEN per.start_date AND per.end_date
  AND NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) ORDER BY x.as_of DESC, x.seq DESC LIMIT 1 $fn$;

-- Each piece replaces one place of the function as it is at schema head 62; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$  adj AS (
$a$,
$a$  -- an entry of the CPA is added once: only while the ledger does not hold it yet (R-178)
  pl AS MATERIALIZED (SELECT a.id, a.lines, coalesce(nullif(a.description, ''), a.locator) AS name, a.entry_date, public.tfai_adjustment_place(p_company, a, (SELECT r.id FROM r)) AS place
                        FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK'),
  adj AS (
$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$      FROM public.tfai_cpa_adjustment a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l
     WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK' AND public.tfai_cpa_adjustment_state_of(a) = 'IDENTIFIED' GROUP BY 1),$a$,
$a$      FROM pl a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l WHERE a.place ->> 'place' = 'NOT_IN_LEDGER' GROUP BY 1),$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$WHEN r.as_of <> per.end_date THEN 'TB_OTHER_DAY' ELSE 'OK' END, 'day'$a$,
$a$WHEN r.as_of <> per.end_date THEN 'TB_OTHER_DAY' WHEN EXISTS (SELECT 1 FROM pl WHERE pl.place ->> 'place' = 'UNCLEAR') THEN 'ADJUSTMENT_UNCLEAR' ELSE 'OK' END, 'day'$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$    'debit', (SELECT coalesce(sum(q.debit), 0)::bigint FROM q),$a$,
$a$    'unclear', (SELECT coalesce(jsonb_agg(jsonb_build_object('adjustment_id', pl.id, 'name', pl.name, 'day', pl.entry_date, 'why', pl.place ->> 'why') ORDER BY pl.entry_date, pl.id), '[]'::jsonb) FROM pl WHERE pl.place ->> 'place' = 'UNCLEAR'),
    'debit', (SELECT coalesce(sum(q.debit), 0)::bigint FROM q),$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$  SELECT jsonb_build_object('state', CASE WHEN r.id IS NULL THEN$a$,
$a$  -- a year whose books are kept here has its own trial balance (R-104)
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN public.tfai_book_tb(p_company, per) ELSE jsonb_build_object('state', CASE WHEN r.id IS NULL THEN$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$'credit', (SELECT coalesce(sum(q.credit), 0)::bigint FROM q))
    FROM (SELECT 1) one$a$,
$a$'credit', (SELECT coalesce(sum(q.credit), 0)::bigint FROM q)) END
    FROM (SELECT 1) one$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF NOT v_ok THEN v_ask := v_ask || public.tfai_tax_point(tb ->> 'state', NULL, NULL, (tb ->> 'day')::date); END IF;
$a$,
$a$  IF tb ->> 'state' = 'ADJUSTMENT_UNCLEAR' THEN
    v_ask := v_ask || (SELECT jsonb_agg(public.tfai_tax_point('ADJUSTMENT_UNCLEAR', z ->> 'name', NULL, (z ->> 'day')::date) ORDER BY n) FROM jsonb_array_elements(tb -> 'unclear') WITH ORDINALITY q (z, n));
  ELSIF NOT v_ok THEN v_ask := v_ask || public.tfai_tax_point(tb ->> 'state', NULL, NULL, (tb ->> 'day')::date); END IF;
$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_state := CASE WHEN NOT v_ok THEN 'NO_TRIAL_BALANCE'$a$,
$a$  v_state := CASE WHEN tb ->> 'state' = 'ADJUSTMENT_UNCLEAR' THEN 'CPA_CONFIRMATION_REQUIRED' WHEN NOT v_ok THEN 'NO_TRIAL_BALANCE'$a$],
    ['public.tfai_tax_says()',
$a$    ('ADJUSTMENT_CANCELLED', 'The ledger request of this CPA entry was cancelled. The entry is not counted.'),$a$,
$a$    ('ADJUSTMENT_CANCELLED', 'The ledger request of this CPA entry was cancelled. The entry is not counted.'), ('ADJUSTMENT_UNCLEAR', 'It is not certain whether the ledger already holds this CPA entry. Until a person decides, the papers wait.'),$a$],
    ['public.tfai_tax_says()',
$a$    ('NO_TRIAL_BALANCE', 'No trial balance of the last day of the fiscal year is on file.'),$a$,
$a$    ('NO_TRIAL_BALANCE', 'No trial balance of the last day of the fiscal year is on file.'), ('YEAR_RUNNING', 'The fiscal year has not ended. Its books still change.'), ('OPENING_OPEN', 'The balance of an account at the start of the year is not known.'),$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$'SHEET_UNEQUAL', 'ADJUSTMENT_CANCELLED');$a$,
$a$'SHEET_UNEQUAL', 'ADJUSTMENT_CANCELLED', 'ADJUSTMENT_UNCLEAR');$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$WHERE q ->> 'code' IN ('TB_OTHER_DAY',$a$,
$a$WHERE q ->> 'code' IN ('YEAR_RUNNING', 'OPENING_OPEN', 'TB_OTHER_DAY',$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$ARRAY['Trial balance of ' || (tb ->> 'day') || ', from the file ' || public.tfai_register_file(p_company, (tb ->> 'source_id')::uuid) || '.',$a$,
$a$ARRAY['Trial balance of ' || (tb ->> 'day') || CASE WHEN tb ->> 'book' = 'OWN' THEN ', from the books kept in TaxFinanceAI.' ELSE ', from the file ' || public.tfai_register_file(p_company, (tb ->> 'source_id')::uuid) || '.' END,$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$"sources": "The trial balance exported from the ledger, line by line"$a$,
$a$"sources": "The trial balance exported from the ledger, line by line, or the entries of the books kept in TaxFinanceAI"$a$],
    ['public.tfai_report_adjustments(uuid, integer, public.tfai_fiscal_period)',
$a$CASE public.tfai_cpa_adjustment_state_of(a) WHEN 'IDENTIFIED' THEN 'Not in the ledger yet' WHEN 'VERIFIED_IN_LEDGER' THEN 'In the ledger'$a$,
$a$CASE public.tfai_adjustment_place(p_company, a, public.tfai_year_tb(p_company, per)) ->> 'place' WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger yet' WHEN 'IN_LEDGER' THEN 'In the ledger' WHEN 'UNCLEAR' THEN 'To be clarified' ELSE CASE public.tfai_cpa_adjustment_state_of(a)$a$],
    ['public.tfai_report_adjustments(uuid, integer, public.tfai_fiscal_period)',
$a$ WHEN 'REQUEST_CANCELLED' THEN 'Request cancelled' ELSE 'Withdrawn' END,$a$,
$a$ WHEN 'REQUEST_CANCELLED' THEN 'Request cancelled' ELSE 'Withdrawn' END END,$a$],
    ['public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment)',
$a$    'state', public.tfai_cpa_adjustment_state_of(a), 'entry_date', a.entry_date,$a$,
$a$    'state', public.tfai_cpa_adjustment_state_of(a), 'ledger', CASE WHEN a.kind = 'BOOK' THEN (SELECT public.tfai_adjustment_place(a.company_id, a, public.tfai_year_tb(a.company_id, f)) || jsonb_build_object('report_id', public.tfai_year_tb(a.company_id, f))
      FROM public.tfai_fiscal_period f WHERE f.company_id = a.company_id AND f.id = a.period_id) END, 'entry_date', a.entry_date,$a$],
    ['public.tfai_line_classify_do(uuid, bigint, jsonb)',
$a$            jsonb_build_object('version_no', t.version_no, 'class', v_class, 'previous_class', cur.class));
$a$,
$a$            jsonb_build_object('version_no', t.version_no, 'class', v_class, 'previous_class', cur.class));
    PERFORM public.tfai_line_confirm_by_class(p_company, p_user, v_line);
$a$],
    ['public.tfai_dep_now(uuid, text, uuid)',
$a$      SELECT 1, coalesce(l.identity_sha256, public.tfai_dep_sha(concat_ws($a$,
$a$      SELECT l.version_no, coalesce(CASE WHEN l.version_no = 1 THEN l.identity_sha256 END, public.tfai_dep_sha(concat_ws($a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
$a$,
$a$  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
  v_left jsonb;  -- R-074: the open days of a report that also covers a closed year
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$v_start <> r.coverage_from) THEN$a$,
$a$v_start <> coalesce((r.left_out ->> 'from')::date, r.coverage_from)) THEN$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$AND (v_asof IS NULL OR r.as_of = v_asof)$a$,
$a$AND (v_asof IS NULL OR coalesce((r.left_out ->> 'to')::date, r.as_of) = v_asof)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$  SELECT encode(sha256(convert_to(coalesce(string_agg(x::text, E'\n' ORDER BY (x ->> 'n')::int), ''), 'UTF8')), 'hex')
$a$,
$a$  IF v_kind = 'GL_DETAIL' THEN
    v_left := public.tfai_ledger_open_days(p_company, v_from, v_to, rows, v_opens, v_sides);
    IF v_left IS NOT NULL THEN
      rows := v_left -> 'rows'; n := jsonb_array_length(rows); v_from := (v_left ->> 'from')::date; v_to := (v_left ->> 'to')::date; v_asof := v_to;
      v_open := v_open + CASE WHEN v_left ->> 'before' = '0' THEN 0 WHEN v_side = 'DEBIT' THEN (v_left ->> 'before')::bigint WHEN v_side = 'CREDIT' THEN -(v_left ->> 'before')::bigint END;
      v_close := v_close - CASE WHEN v_left ->> 'after' = '0' THEN 0 WHEN v_side = 'DEBIT' THEN (v_left ->> 'after')::bigint WHEN v_side = 'CREDIT' THEN -(v_left ->> 'after')::bigint END;
    END IF;
  END IF;
  SELECT encode(sha256(convert_to(coalesce(string_agg(x::text, E'\n' ORDER BY (x ->> 'n')::int), ''), 'UTF8')), 'hex')
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$record_id, openings, date_format)$a$,
$a$record_id, openings, date_format, left_out)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$          CASE WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit$a$,
$a$          CASE WHEN v_left IS NOT NULL THEN v_left -> 'openings' WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)',
$a$              FROM jsonb_each(v_opens) e) END, v_fmt);$a$,
$a$              FROM jsonb_each(v_opens) e) END, v_fmt, v_left -> 'left_out');$a$],
    ['public.tfai_ledger_report_json_wp06a(public.tfai_ledger_report)',
$a$'columns', r.columns, 'imported_at', r.imported_at))$a$,
$a$'columns', r.columns, 'imported_at', r.imported_at, 'left_out', r.left_out))$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'company_create', 'drive_root_request', 'log_list') THEN$a$,
$a$'company_create', 'drive_root_request', 'log_list',
                                  'chart_account_list', 'chart_account_set', 'line_confirm_list', 'line_confirm', 'line_correct', 'adjustment_place_set') THEN$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINE_CLASS_CONFIRMED', 'EVENT', true,$a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, 'Bank and card lines confirmed: ' || coalesce(d ->> 'lines', '0') || ' of ' || coalesce(d ->> 'statements', '0') || ' statement(s).'),
      ('STATEMENT_LINES_CORRECTED', 'EVENT', true, coalesce(d ->> 'lines', '0') || ' line(s) of a statement were corrected beside the original and wait for their confirmation again.'),
      ('BOOK_SOURCE_SET', 'EVENT', true, 'The books of a fiscal year are now ' || CASE d ->> 'source' WHEN 'OWN' THEN 'kept here' ELSE 'those of the outside ledger' END || '.'),
      ('ENTRY_POSTED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' recorded.'),
      ('ENTRY_CHANGED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' changed: version ' || coalesce(d ->> 'version_no', '') || '. The earlier version is kept.'),
      ('ENTRY_VOIDED', 'EVENT', true, 'Ledger entry ' || coalesce(d ->> 'entry_no', '') || ' cancelled. The earlier version is kept.'),
      ('CHART_ACCOUNT_SET', 'EVENT', true, 'Account of the chart: ' || CASE d ->> 'action' WHEN 'ADD' THEN 'added' WHEN 'ARCHIVE' THEN 'archived' WHEN 'RESTORE' THEN 'taken back into use' ELSE 'changed' END || coalesce(', CRA code ' || (d ->> 'gifi_code'), '') || '.'),
      ('ADJUSTMENT_PLACE_SET', 'EVENT', true, 'An entry of the CPA is ' || CASE d ->> 'place' WHEN 'IN_LEDGER' THEN 'already in the ledger report' ELSE 'not in the ledger report yet' END || ', decided by a person.'),
      ('LINE_CLASS_CONFIRMED', 'EVENT', true,$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$  WITH chart AS (SELECT * FROM public.tfai_coa_map(p_company)),
$a$,
$a$  WITH chart AS (SELECT * FROM public.tfai_account_map(p_company)),
  own AS (SELECT DISTINCT ON (lower(x.account)) lower(x.account) AS account, x.role FROM public.tfai_book_accounts(p_company) x WHERE x.role IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) ORDER BY lower(x.account), x.account_id),
$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$  SELECT n.account, n.name, coalesce(s.roles ->> n.account, CASE
$a$,
$a$  SELECT n.account, n.name, coalesce(s.roles ->> n.account, (SELECT own.role FROM own WHERE own.account = lower(n.account)), CASE
$a$],
    ['public.tfai_invoice_gl(uuid, date, date)',
$a$  roles AS MATERIALIZED (SELECT * FROM public.tfai_invoice_roles(p_company))
$a$,
$a$  roles AS MATERIALIZED (SELECT * FROM public.tfai_invoice_roles(p_company)),
  own AS MATERIALIZED (SELECT * FROM public.tfai_book_years(p_company))
$a$],
    ['public.tfai_invoice_gl(uuid, date, date)',
$a$AND (n.account IS NULL OR n.account = upper(btrim(l.account_code))))
$a$,
$a$AND (n.account IS NULL OR n.account = upper(btrim(l.account_code))))
     AND NOT EXISTS (SELECT 1 FROM own y WHERE l.entry_date BETWEEN y.start_date AND y.end_date)
  UNION ALL  -- the years whose books are kept here (R-104); what a year opened with is a balance and no entry of the year
  SELECT b.entry_date, CASE WHEN b.party IS NULL OR position(lower(b.party) IN lower(b.description)) > 0 THEN b.description ELSE b.party || ' - ' || b.description END, a.account, coalesce(o.role, 'OTHER'), b.debit, b.credit,
         1000000000 + row_number() OVER (ORDER BY b.entry_date, b.entry_no, b.line_no)
    FROM public.tfai_book_own(p_company, p_from, p_to) b JOIN public.tfai_book_accounts(p_company) a ON a.account_id = b.account_id LEFT JOIN roles o ON o.account = a.account
   WHERE b.kind <> 'OPENING'
$a$],
    ['public.tfai_invoice_ledger_covers(uuid, text, date)',
$a$  SELECT EXISTS (SELECT 1 FROM public.tfai_ledger_report r
$a$,
$a$  SELECT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE p_day BETWEEN y.start_date AND y.end_date) OR EXISTS (SELECT 1 FROM public.tfai_ledger_report r
$a$],
    ['public.tfai_register_results(uuid, date, date)',
$a$FROM public.tfai_coa_map(p_company) m$a$,
$a$FROM public.tfai_account_map(p_company) m$a$],
    ['public.tfai_register_income_accounts(uuid)',
$a$FROM public.tfai_coa_map(p_company) m$a$,
$a$FROM public.tfai_account_map(p_company) m$a$],
    ['public.tfai_register_month_known(uuid, date)',
$a$  SELECT coalesce(range_agg(daterange(r.coverage_from, r.coverage_to, '[]')) @> daterange(p_month, (p_month + interval '1 month')::date), false)
    FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL AND r.coverage_from IS NOT NULL AND r.coverage_to IS NOT NULL
$a$,
$a$  SELECT coalesce(range_agg(q.days) @> daterange(p_month, (p_month + interval '1 month')::date), false) FROM (
    SELECT daterange(r.coverage_from, r.coverage_to, '[]') AS days FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL AND r.coverage_from IS NOT NULL AND r.coverage_to IS NOT NULL
    UNION ALL  -- books that are kept here know every month that has begun
    SELECT daterange(y.start_date, least(y.end_date, (date_trunc('month', public.tfai_today()) + interval '1 month')::date - 1), '[]') FROM public.tfai_book_years(p_company) y WHERE y.start_date <= public.tfai_today()) q
$a$],
    ['public.tfai_register_opening(uuid, jsonb)',
$a$AND r.coverage_from IS NOT NULL AND (r.openings ->> k.key IS NOT NULL$a$,
$a$AND r.coverage_from IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE r.coverage_from BETWEEN y.start_date AND y.end_date) AND (r.openings ->> k.key IS NOT NULL$a$],
    ['public.tfai_register_opening(uuid, jsonb)',
$a$    UNION ALL SELECT 0, NULL, 'UNKNOWN', 2) q ORDER BY q.o LIMIT 1
$a$,
$a$    UNION ALL SELECT -y.amount, y.day, 'LEDGER', 1 FROM (SELECT public.tfai_book_opening(p_company, x.period_id, c ->> 'account') AS amount, x.start_date - 1 AS day FROM public.tfai_book_years(p_company) x ORDER BY x.start_date LIMIT 1) y WHERE y.amount IS NOT NULL
    UNION ALL SELECT 0, NULL, 'UNKNOWN', 2) q ORDER BY q.o, q.d LIMIT 1
$a$],
    ['public.tfai_register_ledger(uuid, text, date)',
$a$      UNION ALL SELECT t.day, t.balance, 0, t.seq, 'TRIAL_BALANCE' FROM t) q)
$a$,
$a$      UNION ALL SELECT t.day, t.balance, 0, t.seq, 'TRIAL_BALANCE' FROM t) q WHERE NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE q.day BETWEEN y.start_date AND y.end_date)
    UNION ALL SELECT k.day, k.balance, 1, 0, 'GENERAL_LEDGER' FROM public.tfai_book_at(p_company, p_account, p_day) k)
$a$],
    ['public.tfai_register_problems(uuid, public.tfai_fiscal_period)',
$a$WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL') THEN 'OPENING_UNKNOWN'$a$,
$a$WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL') OR EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) THEN 'OPENING_UNKNOWN'$a$],
    ['public.tfai_report_gl_detail(uuid, integer, public.tfai_fiscal_period)',
$a$ARRAY['Every entry of the fiscal year, by account and day, as the ledger exports give it. Where two exports cover the same days, the later export counts.'],$a$,
$a$ARRAY[CASE WHEN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN 'Every entry of the fiscal year, by account and day, from the books kept in TaxFinanceAI. The newest version of an entry counts. What the year opened with is not listed here.'
      ELSE 'Every entry of the fiscal year, by account and day, as the ledger exports give it. Where two exports cover the same days, the later export counts.' END],$a$],
    ['public.tfai_report_gl_detail(uuid, integer, public.tfai_fiscal_period)',
$a$FROM public.tfai_coa_map(p_company) m GROUP BY 1$a$,
$a$FROM public.tfai_account_map(p_company) m GROUP BY 1$a$],
    ['public.tfai_report_gl_detail(uuid, integer, public.tfai_fiscal_period)',
$a$"sources": "The general ledger exports named on the sheet Ledger exports"$a$,
$a$"sources": "The general ledger exports named on the sheet Ledger exports, or the entries of the books kept in TaxFinanceAI"$a$],
    ['public.tfai_check_ledger(uuid, bigint, public.tfai_fiscal_period)',
$a$WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of = per.end_date) THEN
$a$,
$a$WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of = per.end_date)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN
$a$],
    ['public.tfai_expected_slot_year(uuid, uuid, text, date)',
$a$  IF p_kind = 'GL_DETAIL' THEN  -- R1B-REV-011: by coverage of the required accounts and days
$a$,
$a$  IF p_kind IN ('GL_DETAIL', 'TRIAL_BALANCE', 'AR_AGING', 'AP_AGING', 'CHART_OF_ACCOUNTS') AND EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = p_period) THEN
    state := 'NOT_APPLICABLE';  -- the books of this year are kept here: no report of an outside ledger is expected
    documents := '[]'::jsonb;
    RETURN NEXT;
    RETURN;
  ELSIF p_kind = 'GL_DETAIL' THEN  -- R1B-REV-011: by coverage of the required accounts and days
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

REVOKE ALL ON FUNCTION
  public.tfai_book_no_change(),
  public.tfai_book_open(),
  public.tfai_book_guard(),
  public.tfai_book_report_guard(),
  public.tfai_chart_account_guard(),
  public.tfai_chart_account_keep(),
  public.tfai_entry_guard(),
  public.tfai_entry_whole(),
  public.tfai_entry_line_guard(),
  public.tfai_entry_source_guard(),
  public.tfai_payment_link_guard(),
  public.tfai_txn_line_correct_guard(),
  public.tfai_line_confirmation_guard(),
  public.tfai_line_confirmation_item_guard(),
  public.tfai_line_confirmation_whole(),
  public.tfai_line_confirm_right(uuid, bigint),
  public.tfai_line_counts(uuid, uuid),
  public.tfai_entry_open(uuid, bigint, date),
  public.tfai_gifi_version(),
  public.tfai_chart_standard(),
  public.tfai_chart_group(text, text),
  public.tfai_chart_open(uuid, bigint),
  public.tfai_chart_from_ledger(uuid),
  public.tfai_chart_follow(),
  public.tfai_chart_account_json(public.tfai_chart_account),
  public.tfai_chart_account_list_do(uuid, bigint, jsonb),
  public.tfai_tool_chart_account_list(jsonb),
  public.tfai_chart_account_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_chart_account(uuid, jsonb),
  public.tfai_tool_chart_account_set(jsonb),
  public.tfai_book_source_set_do(uuid, bigint, uuid, text, text),
  public.tfai_entry_json(public.tfai_entry),
  public.tfai_entry_post_do(uuid, bigint, jsonb),
  public.tfai_book_wave(uuid, date, date, bigint, text[]),
  public.tfai_book_account_key(uuid, text),
  public.tfai_adjustment_place(uuid, public.tfai_cpa_adjustment, uuid),
  public.tfai_adjustment_report(uuid, public.tfai_cpa_adjustment, text),
  public.tfai_adjustment_place_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_adjustment_place(uuid, jsonb),
  public.tfai_tool_adjustment_place_set(jsonb),
  public.tfai_book_row(uuid, date, date),
  public.tfai_book_balance(uuid, uuid),
  public.tfai_book_years(uuid),
  public.tfai_book_accounts(uuid),
  public.tfai_account_map(uuid),
  public.tfai_book_own(uuid, date, date),
  public.tfai_book_carried(uuid, public.tfai_fiscal_period),
  public.tfai_book_opening(uuid, uuid, text),
  public.tfai_book_at(uuid, text, date),
  public.tfai_book_tb(uuid, public.tfai_fiscal_period),
  public.tfai_ledger_open_days(uuid, date, date, jsonb, jsonb, jsonb),
  public.tfai_statement_wait(uuid, uuid),
  public.tfai_line_confirm_rows(uuid, date, date, uuid, uuid, uuid[]),
  public.tfai_line_confirm_list_do(uuid, bigint, jsonb),
  public.tfai_txn_line_content(public.tfai_txn_line),
  public.tfai_line_confirmation_json(uuid, uuid, integer),
  public.tfai_tool_line_confirm_list(jsonb),
  public.tfai_line_confirm_write(uuid, bigint, text, uuid[]),
  public.tfai_line_confirm_do(uuid, bigint, jsonb),
  public.tfai_tool_line_confirm(jsonb),
  public.tfai_line_confirm_by_class(uuid, bigint, uuid),
  public.tfai_line_used(uuid, uuid),
  public.tfai_line_correct_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_line_correct(uuid, jsonb),
  public.tfai_tool_line_correct(jsonb),
  public.tfai_year_tb(uuid, public.tfai_fiscal_period) FROM PUBLIC;
-- entries of books that are kept here have no tool yet: the functions stay closed to the application until step 7
GRANT EXECUTE ON FUNCTION
  public.tfai_chart_account_list_do(uuid, bigint, jsonb),
  public.tfai_tool_chart_account_list(jsonb),
  public.tfai_chart_account_set_do(uuid, bigint, jsonb),
  public.tfai_tool_chart_account_set(jsonb),
  public.tfai_adjustment_place_set_do(uuid, bigint, jsonb),
  public.tfai_tool_adjustment_place_set(jsonb),
  public.tfai_line_confirm_list_do(uuid, bigint, jsonb),
  public.tfai_tool_line_confirm_list(jsonb),
  public.tfai_line_confirm_do(uuid, bigint, jsonb),
  public.tfai_tool_line_confirm(jsonb),
  public.tfai_line_correct_do(uuid, bigint, jsonb),
  public.tfai_tool_line_correct(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('chart_account_list', 'tfai_tool_chart_account_list', true, 'DENY_CHART_ACCOUNT_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{account_id}', '{}', 'NO',
        'The chart of accounts of the company with the CRA code (GIFI) of each account, the names in the languages of the web app, the accounts of the outside ledger that stand for it, and what is open: accounts without a code. account_id: one account with every version.'),
       ('chart_account_set', 'tfai_tool_chart_account_set', true, 'DENY_CHART_ACCOUNT_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{account_id,version_no,action,name,names,group,gifi_code,parent_id,ledger_account,reason}', '{"version_no": {"type": "integer"}, "names": {"type": "object"}}', 'NO',
        'Add an account of the chart or change one (action SAVE), take it out of use (ARCHIVE) or back into use (RESTORE). An account that was used is never deleted. reason says why; account_id and version_no name the account and the version you saw.'),
       ('line_confirm_list', 'tfai_tool_line_confirm_list', true, 'DENY_LINE_CONFIRM_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{period_id,from,to,account_id,statement_id,state,line_id}', '{}', 'NO',
        'The bank and card lines that wait for the one confirmation, statement by statement, with the number of statements and lines and the sums of each account; the statements that do not add up and the days no statement covers, with their reason. state ALL: the confirmed ones too. line_id: one line with every version and who confirmed it.'),
       ('line_confirm', 'tfai_tool_line_confirm', true, 'DENY_LINE_CONFIRM', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{statements}', '{"statements": {"type": "array"}}', 'NO',
        'Confirm exactly the lines that were shown, in the web app only: statements [{statement_id, lines}], lines being the marks of line_confirm_list. If one of them changed meanwhile nothing is confirmed and the line is named. An AI cannot confirm.'),
       ('line_correct', 'tfai_tool_line_correct', true, 'DENY_LINE_CORRECT', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{statement_id,reason,lines}', '{"lines": {"type": "array"}}', 'NO',
        'Correct the reading of statement lines beside the original: lines [{line_no, version_no, date, amount, direction IN or OUT, description}] with the reason. The first reading is kept, the statement is checked again, and only these lines wait for their confirmation again.'),
       ('adjustment_place_set', 'tfai_tool_adjustment_place_set', true, 'DENY_ADJUSTMENT_PLACE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{adjustment_id,report_id,place,reason}', '{}', 'NO',
        'Decide whether a ledger report already holds an entry of the CPA: place IN_LEDGER or NOT_IN_LEDGER, with the reason. Needed only where the reference of its correction does not settle it.');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
VALUES ('chart_account_set', 'tfai_decision_subject_chart_account', 'NEXT-3'),
       ('line_correct', 'tfai_decision_subject_line_correct', 'NEXT-3'),
       ('adjustment_place_set', 'tfai_decision_subject_adjustment_place', 'NEXT-3');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 63;
UPDATE public.tfai_instance SET schema_head = 63;
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF;
END
$cls$;
