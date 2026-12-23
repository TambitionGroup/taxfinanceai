-- Reverse of rel_r1_use.sql: the imports, the reading and the reconciliation as they were at schema head 36. Refused while
-- a report imported from a reading, a report read twice or an ACCOUNT_LINES snapshot exists, or a report whose reading
-- of the export (date form, account headings, unnamed columns, opening balances) head 36 has no place for
-- (REL-R1-UPD-009): head 36 cannot hold them.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.record_id IS NOT NULL OR r.date_format IS NOT NULL
                OR r.openings <> '{}'::jsonb
                OR EXISTS (SELECT 1 FROM jsonb_each_text(r.columns) e WHERE e.value = '(account section)' OR e.value ~ '^#'))
     OR EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot WHERE report_id IS NOT NULL) THEN
    RAISE EXCEPTION 'E-REVERSE-DATA: ledger reports or snapshots of schema head 37 exist';
  END IF;
END
$do$;
RESET ROLE;
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)', $a$  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  p := public.tfai_extract_table(p);  -- REL-R1-USE-002
  -- FU-3 (S3R2-01)$a$,
     $a$  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  -- FU-3 (S3R2-01)$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  IF snap.form = 'ACCOUNT_LINES' THEN  -- REL-R1-USE-003: the report's opening balance plus its rows
    IF v_cstate = 'SINGLE' THEN
      v_l := (SELECT public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL)
                FROM public.tfai_ledger_report g WHERE g.company_id = p_company AND g.id = snap.report_id)
             + coalesce((SELECT sum(r.signed) FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r
                          WHERE r.entry_date <= v_me), 0);
    END IF;
  ELSIF v_first IS NOT NULL AND snap.period_start <= v_first THEN
$a$,
     $a$  IF v_first IS NOT NULL AND snap.period_start <= v_first THEN
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  SELECT s.form INTO v_form FROM public.tfai_recon_run r JOIN public.tfai_ledger_snapshot s
      ON s.company_id = r.company_id AND s.id = r.snapshot_id
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month <> p_month
   ORDER BY r.month DESC, r.run_no DESC LIMIT 1;
  SELECT s.* INTO snap FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
      ON d.company_id = s.company_id AND d.id = s.designation_id AND d.superseded_at IS NULL
   WHERE s.company_id = p_company AND s.period_start <= p_month AND s.period_end >= v_me
     AND public.tfai_recon_snapshot_has(s, v_code)
   ORDER BY (s.form IS NOT DISTINCT FROM v_form) DESC, s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'NO_COVERING_SNAPSHOT'));
  ELSIF snap.form <> v_form THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'LEDGER_FORM'));
  END IF;
$a$,
     $a$  SELECT s.* INTO snap FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
      ON d.company_id = s.company_id AND d.id = s.designation_id AND d.superseded_at IS NULL
   WHERE s.company_id = p_company AND s.form = 'JOURNAL_LINES' AND s.period_start <= p_month AND s.period_end >= v_me
   ORDER BY s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'NO_COVERING_SNAPSHOT'));
  END IF;
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  snap public.tfai_ledger_snapshot;
  v_form text;  -- REL-R1-USE-003: the form of ledger export the account's other months were reconciled with
$a$,
     $a$  snap public.tfai_ledger_snapshot;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
    IF NOT (rd ->> 'usable')::boolean THEN  -- the figures add up; the user's confirmation is what is missing
      PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));
    END IF;
  END IF;
  SELECT encode(sha256(convert_to(coalesce(string_agg(upper(btrim(l.account_code)) || '|' || l.debit_minor || '|'$a$,
     $a$  SELECT encode(sha256(convert_to(coalesce(string_agg(upper(btrim(l.account_code)) || '|' || l.debit_minor || '|'$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    n := n + 1;
    v_sum := v_sum + v_dr - v_cr;
    INSERT INTO public.tfai_ledger_report_line$a$,
     $a$    n := n + 1;
    INSERT INTO public.tfai_ledger_report_line$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
    CONTINUE WHEN v_acct ~* '^(grand )?totals?$';  -- read as an account it would count every figure twice
$a$,
     $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$                                         lines_sha256, imported_by_id, imported_at, record_id)
  VALUES (p_company, v_id, 'TRIAL_BALANCE', src.id, v_asof, v_cur, v_cols, 0, repeat('0', 64), p_user,
          public.tfai_clock(), (rd ->> 'record_id')::uuid);$a$,
     $a$                                         lines_sha256, imported_by_id, imported_at)
  VALUES (p_company, v_id, 'TRIAL_BALANCE', src.id, v_asof, v_cur, v_cols, 0, repeat('0', 64), p_user,
          public.tfai_clock());$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN
    IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05: verified bytes, the text is the file
  END IF;
  v_lines := regexp_split_to_array(regexp_replace(CASE
      WHEN rd IS NOT NULL THEN rd ->> 'body'
      ELSE public.tfai_ledger_csv_layout(p_company, 'TRIAL_BALANCE', src.body, v_cols, NULL, false) END,$a$,
     $a$  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05: verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body,$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$AND source_id = src.id AND kind = 'TRIAL_BALANCE'
     AND record_id IS NOT DISTINCT FROM (rd ->> 'record_id')::uuid;$a$,
     $a$AND source_id = src.id AND kind = 'TRIAL_BALANCE';$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  r public.tfai_ledger_report;
  rd jsonb;  -- REL-R1-USE-002: the reading, when the call names one
  v_sum bigint := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF p ? 'record_id' THEN
    rd := public.tfai_ledger_reading_do(p_company, p);
    p := p || jsonb_build_object('source_id', rd ->> 'source_id');
    v_cols := rd -> 'columns';
    v_cur := rd ->> 'currency';
    v_asof := (rd ->> 'as_of')::date;
  END IF;
$a$,
     $a$  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$         || jsonb_build_object('current', public.tfai_ledger_report_is_current(p_company, r), 'outcome', 'RECORDED')
         || jsonb_strip_nulls(jsonb_build_object('record_id', r.record_id,
              'snapshot_id', public.tfai_ledger_account_snapshot_do(p_company, p_user, r.id)));$a$,
     $a$         || jsonb_build_object('current', public.tfai_ledger_report_is_current(p_company, r), 'outcome', 'RECORDED');$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_basis, (rd ->> 'record_id')::uuid,
          CASE WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit; the side as the account's rows showed it
            SELECT coalesce(jsonb_object_agg(e.key, CASE WHEN e.value = '0'::jsonb THEN e.value
                                                         WHEN v_sides ->> e.key = 'DEBIT' THEN e.value
                                                         WHEN v_sides ->> e.key = 'CREDIT' THEN to_jsonb(-(e.value)::bigint)
                                                         ELSE 'null'::jsonb END), '{}')
              FROM jsonb_each(v_opens) e) END, v_fmt);
$a$,
     $a$          v_basis);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                                         account_code, opening_minor, closing_minor, balance_side, asof_basis,
                                         record_id, openings, date_format)$a$,
     $a$                                         account_code, opening_minor, closing_minor, balance_side, asof_basis)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL AND EXISTS (SELECT 1 FROM jsonb_array_elements(rows) x
                                        WHERE (x ->> 'date')::date NOT BETWEEN v_start AND v_asof) THEN
      PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', (
        SELECT 'row ' || (x ->> 'row') FROM jsonb_array_elements(rows) x
         WHERE (x ->> 'date')::date NOT BETWEEN v_start AND v_asof ORDER BY (x ->> 'n')::int LIMIT 1)));
    END IF;
    v_to := v_asof;
  END IF;
  IF rd IS NOT NULL THEN
    -- nothing of the document may be missing: every account from its opening to its closing balance; an aging's total
    IF v_kind = 'GL_DETAIL' THEN
      SELECT min(q.a) INTO v_text
        FROM (SELECT x ->> 'account' a FROM jsonb_array_elements(rows) x
              UNION SELECT jsonb_object_keys(v_opens) UNION SELECT jsonb_object_keys(v_ends)) q
       WHERE NOT (v_opens ? q.a AND v_ends ? q.a);
      IF v_text IS NOT NULL OR v_opens = '{}'::jsonb OR NOT v_cols ? 'balance' THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', coalesce('account ' || v_text, 'balance'),
                                                                          'rule', 'OPENING_AND_CLOSING'));
      END IF;
    ELSIF v_kind IN ('AR_AGING', 'AP_AGING')
          AND v_aging IS DISTINCT FROM (SELECT sum((x ->> 'total')::bigint)::bigint FROM jsonb_array_elements(rows) x) THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total'));
    END IF;
    IF NOT (rd ->> 'usable')::boolean THEN  -- the figures add up; the user's confirmation is what is missing
      PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));
    END IF;
  END IF;
$a$,
     $a$    v_to := v_asof;
  END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF rd IS NOT NULL AND v_text ~* '^total' THEN
        v_aging := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'total')))::int], v_cur);
      END IF;
      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$,
     $a$      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            v_close := v_amt;
          END IF;
          IF coalesce(v_acct, '') <> '' THEN v_ends := v_ends || jsonb_build_object(v_acct, v_amt); END IF;
$a$,
     $a$            v_close := v_amt;
          END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            IF coalesce(v_acct, '') <> '' THEN v_run := v_run || jsonb_build_object(v_acct, v_amt); END IF;
          ELSE
            v_open := v_amt;
          END IF;
          IF coalesce(v_acct, '') <> '' THEN v_opens := v_opens || jsonb_build_object(v_acct, v_amt); END IF;$a$,
     $a$            IF coalesce(v_acct, '') <> '' THEN v_run := v_run || jsonb_build_object(v_acct, v_amt); END IF;
          ELSE
            v_open := v_amt;
          END IF;$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$(starting|opening|beginning|ending|closing) balance|balance change|net movement|(^|[^a-z])totals?$a$,
     $a$(starting|opening|beginning|ending|closing) balance|(^|[^a-z])totals?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
  IF rd IS NOT NULL THEN
    v_basis := 'EXPORT_HEADER';  -- the dates the document prints, confirmed by the user
    IF v_kind = 'GL_DETAIL' AND v_start IS NULL THEN
      PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', 'period_start'));
    END IF;
  END IF;
  IF v_start > v_asof THEN PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', 'period_start')); END IF;
$a$,
     $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN
    IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  END IF;
  v_lines := regexp_split_to_array(regexp_replace(CASE
      WHEN rd IS NOT NULL THEN rd ->> 'body'
      WHEN v_sect OR v_fmt IS NOT NULL OR EXISTS (
        SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.value ~ '^#')
      THEN public.tfai_ledger_csv_layout(p_company, v_kind, src.body, v_cols, v_fmt, v_sect) ELSE src.body END,$a$,
     $a$  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body,$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED')
             || jsonb_strip_nulls(jsonb_build_object('record_id', r.record_id,
                  'snapshot_id', public.tfai_ledger_account_snapshot_do(p_company, p_user, r.id)));$a$,
     $a$      RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED');$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$WHERE company_id = p_company AND source_id = src.id AND kind = v_kind
     AND record_id IS NOT DISTINCT FROM (rd ->> 'record_id')::uuid;
  IF FOUND AND (r.date_format IS DISTINCT FROM v_fmt OR v_start <> r.coverage_from) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('report_id', r.id)::text;
  END IF;
  IF FOUND THEN$a$,
     $a$WHERE company_id = p_company AND source_id = src.id AND kind = v_kind;
  IF FOUND THEN$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  r public.tfai_ledger_report;
  rd jsonb;  -- REL-R1-USE-002: the reading, when the call names one
  v_opens jsonb := '{}'::jsonb;  -- account -> opening balance as shown
  v_ends jsonb := '{}'::jsonb;  -- account -> closing balance as shown
  v_aging bigint;
  v_start date := public.tfai_intake_run_date(p, 'period_start');  -- REL-R1-USE-004
  v_fmt text := p ->> 'date_format';
  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'record_id' THEN
    rd := public.tfai_ledger_reading_do(p_company, p);
    p := p || jsonb_build_object('source_id', rd ->> 'source_id');
    v_cols := rd -> 'columns';
    v_cur := rd ->> 'currency';
    v_asof := (rd ->> 'as_of')::date;
    v_acct_param := nullif(btrim(coalesce(rd ->> 'account_code', '')), '');
    v_start := (rd ->> 'period_start')::date;
  END IF;
  IF v_fmt NOT IN ('%Y-%m-%d', '%Y/%m/%d', '%m/%d/%Y', '%d/%m/%Y', '%d-%m-%Y', '%Y%m%d') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'date_format'));
  END IF;
  IF v_start IS NOT NULL AND rd IS NULL AND v_kind IS DISTINCT FROM 'GL_DETAIL' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'period_start'));
  END IF;
  IF v_sect THEN
    IF v_kind IS DISTINCT FROM 'GL_DETAIL' OR v_acct_param IS NOT NULL OR v_cols ? 'account' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_sections'));
    END IF;
    v_cols := v_cols || '{"account": "(account section)"}';
  END IF;
$a$,
     $a$  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
$a$],
    ['public.tfai_tool_snapshot_import(jsonb)', $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_r0_statement_import(jsonb)', $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'STATEMENT');  -- S03R-04, REL-R1-USE-001$a$,
     $a$IF src.kind <> 'STATEMENT_CSV' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;  -- S03R-04$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs LOOP
    d := pg_get_functiondef(x[1]::regprocedure);
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-USE-001 patch of %: the anchor is not found exactly once', x[1];
    END IF;
    EXECUTE replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_source_use_do(uuid, uuid, text);
DROP FUNCTION public.tfai_extract_table(jsonb);
DROP FUNCTION public.tfai_ledger_reading_do(uuid, jsonb);
DROP FUNCTION public.tfai_ledger_account_snapshot_do(uuid, bigint, uuid);
DROP FUNCTION public.tfai_recon_snapshot_has(public.tfai_ledger_snapshot, text);
DROP FUNCTION public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean);
DROP FUNCTION public.tfai_ledger_section_account(uuid, text);
DROP FUNCTION public.tfai_csv_line(text[]);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET params = array_remove(array_remove(array_remove(params, 'date_format'), 'period_start'),
                                                  'account_sections') WHERE name = 'ledger_report_import';
UPDATE public.tfai_tool SET params = array_remove(params, 'record_id'),
       description = left(description, strpos(description, ' For a report that is a PDF, pass record_id') - 1)
 WHERE name IN ('ledger_report_import', 'trial_balance_import');
UPDATE public.tfai_tool SET params = array_remove(params, 'table'),
       description = left(description, strpos(description, ' A ledger report is read as a table:') - 1)
 WHERE name = 'extraction_submit';

DROP POLICY tfai_ledger_snapshot_svc_insert ON public.tfai_ledger_snapshot;
DROP POLICY tfai_ledger_row_svc_insert ON public.tfai_ledger_row;
REVOKE INSERT ON public.tfai_ledger_snapshot, public.tfai_ledger_row FROM tfai_svc;
DROP INDEX public.tfai_ledger_snapshot_source, public.tfai_ledger_snapshot_report;
ALTER TABLE public.tfai_ledger_snapshot DROP CONSTRAINT tfai_ledger_snapshot_origin,
  DROP CONSTRAINT tfai_ledger_snapshot_identity, DROP CONSTRAINT tfai_ledger_snapshot_form_check, DROP COLUMN report_id;
ALTER TABLE public.tfai_ledger_snapshot ALTER COLUMN mapping_id SET NOT NULL,
  ADD CONSTRAINT tfai_ledger_snapshot_form_check CHECK (form IN ('JOURNAL_LINES', 'INVOICE_LIST', 'UNSUPPORTED')),
  ADD CONSTRAINT tfai_ledger_snapshot_check3 CHECK (form = 'UNSUPPORTED' OR entry_identity IS NOT NULL),
  ADD CONSTRAINT tfai_ledger_snapshot_company_id_source_id_key UNIQUE (company_id, source_id);
ALTER TABLE public.tfai_ledger_report DROP CONSTRAINT tfai_ledger_report_source_kind_record, DROP COLUMN record_id,
  DROP COLUMN date_format, DROP COLUMN openings, ADD CONSTRAINT tfai_ledger_report_company_id_source_id_kind_key UNIQUE (company_id, source_id, kind);

-- CSV@2 is the active parser again; the row of CSV@3 stays, retired, with any PARSER records that name it
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 3;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 2;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 36;
UPDATE public.tfai_instance SET schema_head = 36;
