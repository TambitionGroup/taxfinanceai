-- Section 3: the import of a year connected to what exists: the agent reads the PDF, a report with text is taken in at once, rows before the first year follow the CPA's answer, and what is open is said where the year is judged.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_format_text_store(uuid,uuid,text,text)',
$a$  PERFORM public.tfai_mileage_read(p_company, p_source, p_text);
$a$,
$a$  PERFORM public.tfai_mileage_read(p_company, p_source, p_text);
  PERFORM public.tfai_wave_take(p_company, p_source, p_text);
$a$],
    ['public.tfai_agent_work(uuid)',
$a$'action', public.tfai_format_action(s.media_type, s.size_bytes),$a$,
$a$'action', coalesce(public.tfai_format_action(s.media_type, s.size_bytes), 'READ'),$a$],
    ['public.tfai_agent_work(uuid)',
$a$AND public.tfai_format_action(s.media_type, s.size_bytes) IS NOT NULL$a$,
$a$AND (public.tfai_format_action(s.media_type, s.size_bytes) IS NOT NULL OR public.tfai_wave_due(s.company_id, s.id, s.media_type))$a$],
    ['public.tfai_agent_parse_source(uuid,jsonb)',
$a$s.media_type NOT IN ('text/csv', 'text/plain') THEN$a$,
$a$(s.media_type NOT IN ('text/csv', 'text/plain') AND (b ? 'parse_request_id' OR NOT public.tfai_wave_due(v_cid, v_sid, s.media_type))) THEN$a$],
    ['public.tfai_agent_parse_source(uuid,jsonb)',
$a$    RAISE EXCEPTION 'E-PARSER-SOURCE' USING ERRCODE = 'TFA01';
  END IF;
  v_bytes := public$a$,
$a$    RAISE EXCEPTION 'E-PARSER-SOURCE' USING ERRCODE = 'TFA01';
  END IF;
  IF s.media_type = 'application/pdf' THEN  -- the agent read the text; it names the bytes that it read
    IF b ->> 'sha256' IS DISTINCT FROM bd.copy_sha256 THEN RAISE EXCEPTION 'E-PARSER-BYTES' USING ERRCODE = 'TFA01'; END IF;
    v_text := b ->> 'text';
    IF v_text IS NULL OR NOT starts_with(v_text, '#TFAI-PDF@1,') THEN
      PERFORM public.tfai_wave_picture(v_cid, v_sid, CASE WHEN b ->> 'no_text' ~ '^[A-Z]{3,20}$' THEN b ->> 'no_text' ELSE 'PICTURE' END, CASE WHEN b ->> 'pages' ~ '^[0-9]{1,5}$' THEN (b ->> 'pages')::int END);
      RETURN jsonb_build_object('outcome', 'NO_TEXT', 'source_id', v_sid);
    END IF;
    RETURN public.tfai_format_text_store(v_cid, v_sid, v_text, 'k4:' || left(coalesce(b ->> 'parser_version', 'PDF@1'), 36));
  END IF;
  v_bytes := public$a$],
    ['public.tfai_intake_args_ok(text,text)',
$a$'parse_request_id', 'parser_version']$a$,
$a$'parse_request_id', 'parser_version', 'sha256', 'pages', 'text', 'no_text']$a$],
    ['public.tfai_intake_args_ok(text,text)',
$a$'copy_revision', 'bytes_base64']$a$,
$a$'copy_revision']$a$],
    ['public.tfai_intake_args_ok(text,text)',
$a$       AND jsonb_typeof(b -> 'bytes_base64') = 'string'
$a$,
$a$       -- the bytes of a CSV or TXT file, or what the agent read in a PDF with the hash of its bytes, never both
       AND CASE WHEN b ? 'sha256' THEN NOT b ? 'bytes_base64' AND NOT b ? 'parse_request_id' AND coalesce((b ->> 'sha256') ~ '^[0-9a-f]{64}$', false)
                 AND (jsonb_typeof(b -> 'text') = 'string') IS DISTINCT FROM (jsonb_typeof(b -> 'no_text') = 'string') AND (NOT b ? 'pages' OR public.tfai_intake_int(b -> 'pages', 0, 99999))
                ELSE coalesce(jsonb_typeof(b -> 'bytes_base64') = 'string', false) AND NOT b ?| ARRAY['text', 'no_text', 'pages'] END
$a$],
    ['public.tfai_ledger_files_open(uuid,date,date)',
$a$     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = p_company AND d.source_id = x.id)
$a$,
$a$     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = p_company AND d.source_id = x.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_wave_report w WHERE w.company_id = p_company AND w.source_id = x.id AND w.state IN ('USED', 'KEPT', 'SAME'))
$a$],
    ['public.tfai_book_wave(uuid,date,date,bigint,text[])',
$a$  SELECT r.id, r.seq::bigint, r.source_id, l.source_row, l.entry_date, btrim($a$,
$a$  , e AS MATERIALIZED (  -- rows before the first fiscal year that the CPA counts to it (R-072)
    SELECT y.report_id, y.line_no FROM public.tfai_early_rows(p_company) y WHERE y.answer = 'YEAR' AND p_from = (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'))
  SELECT r.id, r.seq::bigint, r.source_id, l.source_row, greatest(l.entry_date, p_from), btrim($a$],
    ['public.tfai_book_wave(uuid,date,date,bigint,text[])',
$a$   WHERE l.entry_date BETWEEN p_from AND p_to AND ($a$,
$a$   WHERE (l.entry_date BETWEEN p_from AND p_to OR (r.id, l.line_no) IN (SELECT e.report_id, e.line_no FROM e)) AND ($a$],
    ['public.tfai_book_carried(uuid,public.tfai_fiscal_period)',
$a$    SELECT coalesce(jsonb_agg(jsonb_build_array(m.account_id, q.name, q.amount)), '[]'::jsonb) INTO v_open FROM (
      SELECT DISTINCT ON (lower(btrim(o.key))) btrim(o.key) AS name, o.value::bigint AS amount FROM public.tfai_ledger_report r CROSS JOIN LATERAL jsonb_each_text(r.openings) o
       WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.coverage_from = per.start_date
         AND EXISTS (SELECT 1 FROM public.tfai_book k WHERE k.company_id = p_company AND k.period_id = per.id AND k.source = 'WAVE') ORDER BY lower(btrim(o.key)), r.seq DESC) q
$a$,
$a$    SELECT coalesce(jsonb_agg(jsonb_build_array(coalesce(z.id, m.account_id), CASE WHEN z.id IS NULL THEN q.name ELSE 'Retained earnings' END, q.amount)), '[]'::jsonb) INTO v_open FROM (
      SELECT o.name, o.amount FROM public.tfai_early_opening(p_company, per.start_date) o
       WHERE EXISTS (SELECT 1 FROM public.tfai_book k WHERE k.company_id = p_company AND k.period_id = per.id AND k.source = 'WAVE')) q
$a$],
    ['public.tfai_book_carried(uuid,public.tfai_fiscal_period)',
$a$ORDER BY x.version_no DESC LIMIT 1) m ON true;
$a$,
$a$ORDER BY x.version_no DESC LIMIT 1) m ON true
      LEFT JOIN LATERAL (SELECT c.id FROM public.tfai_chart_account a JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.special = 'RETAINED' AND c.state = 'ACTIVE' WHERE a.company_id = p_company AND a.id = m.account_id AND a.grp IN ('INCOME', 'EXPENSE') LIMIT 1) z ON true
     WHERE z.id IS NULL OR q.amount IS DISTINCT FROM 0;
$a$],
    ['public.tfai_extraction_submit_do(uuid,bigint,jsonb)',
$a$                                               'values', n, 'supersedes', v_old));
$a$,
$a$                                               'values', n, 'supersedes', v_old));
  IF v_kind = 'LEDGER_EXPORT' THEN PERFORM public.tfai_wave_reading(p_company, v_id); END IF;
$a$],
    ['public.tfai_inbox_order_reading(uuid)',
$a$     AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot x WHERE x.company_id = p_company AND x.source_id = s.id)
$a$,
$a$     AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.source_id = s.id AND x.medium <> 'AI')
     AND NOT (s.processing_state = 'NEW' AND public.tfai_wave_due(p_company, s.id, s.media_type) AND EXISTS (SELECT 1 FROM public.tfai_verification_receipt v WHERE v.id = s.decided_receipt_id AND v.verifier_kind = 'APPS_SCRIPT'))  -- the fixed reader comes first
$a$],
    ['public.tfai_ledger_report_import_do(uuid,bigint,jsonb)',
$a$  IF FOUND AND (r.date_format IS DISTINCT FROM v_fmt OR$a$,
$a$  IF FOUND AND r.columns ->> 'reader' = 'WAVE@1' THEN  -- taken in by the reader of the Wave reports already
    RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED')
           || jsonb_strip_nulls(jsonb_build_object('record_id', r.record_id, 'snapshot_id', public.tfai_ledger_account_snapshot_do(p_company, p_user, r.id)));
  END IF;
  IF FOUND AND (r.date_format IS DISTINCT FROM v_fmt OR$a$],
    ['public.tfai_trial_balance_import_do(uuid,bigint,jsonb)',
$a$    IF r.as_of = v_asof AND r.columns = v_cols AND r.currency = v_cur THEN$a$,
$a$    IF r.columns ->> 'reader' = 'WAVE@1' OR (r.as_of = v_asof AND r.columns = v_cols AND r.currency = v_cur) THEN$a$],
    ['public.tfai_year_waiting(uuid,boolean)',
$a$    UNION ALL SELECT (d.input ->> 'fiscal_year')::int FROM public.tfai_user_decision d WHERE NOT p_client$a$,
$a$    UNION ALL SELECT (public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int FROM public.tfai_wave_report w WHERE NOT p_client AND w.company_id = p_company AND w.state = 'STOPPED'  -- a report that a check stopped
    UNION ALL SELECT (d.input ->> 'fiscal_year')::int FROM public.tfai_user_decision d WHERE NOT p_client$a$],
    ['public.tfai_year_waiting(uuid,boolean)',
$a$    UNION ALL SELECT per.id, runs.n FROM runs JOIN per$a$,
$a$    UNION ALL SELECT per.id, 1 FROM per CROSS JOIN LATERAL public.tfai_fiscal_period_at(p_company, per.end_date) f CROSS JOIN LATERAL public.tfai_wave_remark(p_company, f) m WHERE NOT p_client AND m.code = 'SECOND_REPORT_DIFFERS'
    UNION ALL SELECT p1.id, 1 FROM (SELECT per.id FROM per ORDER BY per.start_date LIMIT 1) p1 WHERE NOT p_client AND EXISTS (SELECT 1 FROM public.tfai_early_rows(p_company) e WHERE e.answer IS NULL)  -- rows before the first year without an answer
    UNION ALL SELECT per.id, runs.n FROM runs JOIN per$a$],
    ['public.tfai_check_ledger(uuid,bigint,public.tfai_fiscal_period)',
$a$FROM public.tfai_ledger_files_open(p_company, per.start_date, per.end_date) q);
$a$,
$a$FROM public.tfai_ledger_files_open(p_company, per.start_date, per.end_date) q);
  -- the general ledger was checked without a trial balance of its last day, or does not agree with it (8.17)
  gaps := gaps || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', q.code, 'name', q.name, 'day', q.day, 'account', q.accounts #>> '{0,account}'))), '[]'::jsonb) FROM public.tfai_wave_remark(p_company, per) q);
  gaps := gaps || (SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'WAVE_REPORT_STOPPED', 'source_id', q.id, 'name', q.original_filename) ORDER BY q.original_filename), '[]'::jsonb) FROM public.tfai_wave_report w JOIN public.tfai_source_record q ON q.company_id = p_company AND q.id = w.source_id
             WHERE w.company_id = p_company AND w.state = 'STOPPED' AND w.period_to >= per.start_date AND w.period_from <= per.end_date);
$a$],
    ['public.tfai_report_trial_balance(uuid,integer,public.tfai_fiscal_period)',
$a$  IF tb ->> 'state' = 'NO_TRIAL_BALANCE' THEN RETURN NULL; END IF;$a$,
$a$  IF tb ->> 'state' = 'NO_TRIAL_BALANCE' THEN RETURN public.tfai_wave_trial(p_company, per); END IF;$a$],
    ['public.tfai_report_trial_balance(uuid,integer,public.tfai_fiscal_period)',
$a$is an open point and is never put under another code.'],$a$,
$a$is an open point and is never put under another code.']
      || ARRAY(SELECT CASE q.code WHEN 'NO_SECOND_REPORT' THEN 'Checked without a second report: ' || q.name || '.' ELSE 'The general ledger ' || q.name || ' does not agree with the trial balance of ' || q.day || '.' END FROM public.tfai_wave_remark(p_company, per) q),$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'invoice_review', 'invoice_series_set', $a$,
$a$'invoice_review', 'invoice_series_set', 'year_import', 'year_import_list', 'ledger_reading_confirm', 'early_row_answer', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('WAVE_REPORT_USED', 'EVENT', false, 'Wave report imported: ' || CASE d ->> 'kind' WHEN 'GL_DETAIL' THEN 'account transactions' WHEN 'TRIAL_BALANCE' THEN 'trial balance' ELSE lower(replace(coalesce(d ->> 'kind', 'unknown'), '_', ' ')) END || '.'),
      ('WAVE_REPORT_KEPT', 'EVENT', false, 'Wave report read: ' || CASE d ->> 'kind' WHEN 'GL_DETAIL' THEN 'account transactions' WHEN 'TRIAL_BALANCE' THEN 'trial balance' ELSE lower(replace(coalesce(d ->> 'kind', 'unknown'), '_', ' ')) END || '.'),
      ('WAVE_REPORT_SAME', 'EVENT', false, 'Wave report already there: ' || CASE d ->> 'kind' WHEN 'GL_DETAIL' THEN 'account transactions' WHEN 'TRIAL_BALANCE' THEN 'trial balance' ELSE lower(replace(coalesce(d ->> 'kind', 'unknown'), '_', ' ')) END || '.'),
      ('WAVE_REPORT_WAITING', 'EVENT', true, 'Wave report read by the AI, waits for its confirmation: ' || CASE d ->> 'kind' WHEN 'GL_DETAIL' THEN 'account transactions' WHEN 'TRIAL_BALANCE' THEN 'trial balance' ELSE lower(replace(coalesce(d ->> 'kind', 'unknown'), '_', ' ')) END || '.'),
      ('WAVE_REPORT_STOPPED', 'EVENT', true, 'Wave report not imported, a check failed: ' || CASE d ->> 'kind' WHEN 'GL_DETAIL' THEN 'account transactions' WHEN 'TRIAL_BALANCE' THEN 'trial balance' ELSE lower(replace(coalesce(d ->> 'kind', 'unknown'), '_', ' ')) END || ', ' || lower(replace(coalesce(d ->> 'rule', ''), '_', ' ')) || '.'),
      ('LEDGER_READING_CONFIRMED', 'EVENT', true, 'Reading of a Wave report confirmed: ' || coalesce(d ->> 'rows', '0') || ' rows.'),
      ('EARLY_ROWS_ANSWERED', 'EVENT', true, coalesce(d ->> 'rows', '0') || ' ledger rows before the first fiscal year counted to ' || CASE d ->> 'answer' WHEN 'YEAR' THEN 'that year' ELSE 'the opening balance' END || '.'),
      ('YEAR_IMPORT', 'EVENT', true, 'Import of the fiscal year ' || coalesce(d ->> 'fiscal_year', '') || ' started: ' || coalesce(d ->> 'files', '0') || ' files accepted.'),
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
CREATE FUNCTION public.tfai_tool_year_import(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_year_import_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_year_import_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_year_import_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_ledger_reading_confirm(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_ledger_reading_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_early_row_answer(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_early_row_answer_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('early_row_answer', 'tfai_tool_early_row_answer', true, 'DENY_EARLY_ROW_ANSWER', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{answer,rows,all,reason,reason_code}', '{"rows": {"type": "array"}, "all": {"type": "boolean"}}', 'NO',
        'The answer on ledger rows dated before the first fiscal year: YEAR counts them to that year, OPENING to its opening balance. rows holds the keys of year_import_list, or all for those without an answer. Only the CPA or the owner in the web app does this.'),
       ('ledger_reading_confirm', 'tfai_tool_ledger_reading_confirm', true, 'DENY_LEDGER_READING_CONFIRM', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{report_id,content_sha256}', '{}', 'NO',
        'Confirm once, as a whole, a Wave report that an AI read from a picture. content_sha256 names the content that was shown. Only the CPA or the owner in the web app does this.'),
       ('year_import', 'tfai_tool_year_import', true, 'DENY_YEAR_IMPORT', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,reason,reason_code}', '{"fiscal_year": {"type": "integer"}}', 'NO',
        'Import a whole fiscal year with one press: accepts every document that waits in the Inbox folder of the year, tries again the reports that a check stopped, and orders the reading of pictures. What is processed is not touched. Only the CPA or the owner in the web app does this.'),
       ('year_import_list', 'tfai_tool_year_import_list', true, 'DENY_YEAR_IMPORT_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,report_id,after_line}', '{"fiscal_year": {"type": "integer"}, "after_line": {"type": "integer"}}', 'NO',
        'State of the import of a fiscal year: for each kind of paper found, processed, waiting and refused with every document name; the Wave reports that were recognised with their checks, what stopped them (page, account, row), what a new version changed and the comparison with a second report; rows dated before the first fiscal year. With report_id one report with its lines, 500 at a time from after_line.');

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_wave_date(text),
  public.tfai_wave_titles(),
  public.tfai_wave_name(text),
  public.tfai_wave_lines(text),
  public.tfai_wave_read(text, text),
  public.tfai_wave_check(uuid, text, public.tfai_fiscal_period, date, jsonb),
  public.tfai_wave_opens(uuid, uuid),
  public.tfai_wave_second(uuid, uuid, jsonb),
  public.tfai_wave_openings(uuid, jsonb, jsonb),
  public.tfai_wave_changes(uuid, uuid, uuid),
  public.tfai_wave_put(uuid, bigint, uuid, uuid, text, text, jsonb, boolean),
  public.tfai_wave_currency(uuid),
  public.tfai_wave_take(uuid, uuid, text),
  public.tfai_wave_picture(uuid, uuid, text, integer),
  public.tfai_wave_reading(uuid, uuid),
  public.tfai_wave_compare(uuid, public.tfai_wave_report),
  public.tfai_early_rows(uuid),
  public.tfai_early_opening(uuid, date),
  public.tfai_early_row_answer_do(uuid, bigint, jsonb),
  public.tfai_ledger_reading_confirm_do(uuid, bigint, jsonb),
  public.tfai_year_import_do(uuid, bigint, jsonb),
  public.tfai_wave_json(uuid, public.tfai_wave_report),
  public.tfai_year_import_list_do(uuid, bigint, jsonb),
  public.tfai_wave_remark(uuid, public.tfai_fiscal_period),
  public.tfai_wave_trial(uuid, public.tfai_fiscal_period),
  public.tfai_wave_due(uuid, uuid, text),
  public.tfai_tool_year_import(jsonb),
  public.tfai_tool_year_import_list(jsonb),
  public.tfai_tool_ledger_reading_confirm(jsonb),
  public.tfai_tool_early_row_answer(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_early_row_answer_do(uuid, bigint, jsonb),
  public.tfai_ledger_reading_confirm_do(uuid, bigint, jsonb),
  public.tfai_year_import_do(uuid, bigint, jsonb),
  public.tfai_year_import_list_do(uuid, bigint, jsonb),
  public.tfai_tool_year_import(jsonb),
  public.tfai_tool_year_import_list(jsonb),
  public.tfai_tool_ledger_reading_confirm(jsonb),
  public.tfai_tool_early_row_answer(jsonb) TO tfai_app;
RESET ROLE;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 69;
UPDATE public.tfai_instance SET schema_head = 69;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
