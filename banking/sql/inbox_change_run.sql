-- TFAI-DEC-NEXT-003, step 4: checks of new files, changes in the Inbox, copies that follow, papers that are made again.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- this transaction also reads what was taken out, until it says so again; no other one sees anything of it
CREATE FUNCTION public.tfai_source_out_open(p_company uuid, p_open boolean) RETURNS void
LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $function$
  UPDATE public.tfai_source_out SET open_in = CASE WHEN p_open THEN pg_current_xact_id() END WHERE company_id = p_company
$function$;

-- the same for the full export, which runs with the rights of the web login: only the company of the call
CREATE FUNCTION public.tfai_export_rows(p_open boolean) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
  SELECT public.tfai_source_out_open(public.tfai_ctx_company_id(), p_open)
$function$;

-- the folder of a file as it counts: the corrected one, otherwise the one the reading of the Inbox recorded
CREATE FUNCTION public.tfai_item_folder(p_company uuid, p_file text, p_folder text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT coalesce((SELECT f.folder FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = p_file AND f.drive_folder IS NOT NULL), p_folder)
$function$;

-- the kinds of a file with the folder of each when the company has none
CREATE FUNCTION public.tfai_inbox_kinds() RETURNS TABLE (n int, kind text, folder text, families text[])
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $function$
  VALUES (1, 'BANKING', '21-Banking', '{STATEMENT}'::text[]), (2, 'INVESTMENT', '22-Investment', '{STATEMENT}'), (3, 'INVOICE_INCOME', '23-Invoice-Income', '{INCOME}'), (4, 'INVOICE_EXPENSE', '24-Invoice-Expense', '{EXPENSE}'),
         (5, 'TAX_SLIP', '25-Tax-Form', '{REFERENCE}'), (6, 'TIMESHEET_PAYROLL', '26-Timesheet-Payroll', '{PAYROLL}'), (7, 'CORPORATION', '27-Corporation', '{REFERENCE,LEDGER}'), (8, 'LEDGER_REPORT', '28-Ledger-Report', '{LEDGER}'),
         (9, 'CRA_REPORT', '29-CRA-Notices', '{REFERENCE}'), (10, 'CPA_REPORT', '30-CPA-Report', '{REFERENCE,LEDGER}')
$function$;

-- the family of a reading by its kind
CREATE FUNCTION public.tfai_reading_family(p_kind text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT CASE WHEN p_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') THEN 'STATEMENT' WHEN p_kind = 'INVOICE' THEN 'INCOME' WHEN p_kind IN ('BILL', 'RECEIPT') THEN 'EXPENSE'
              WHEN p_kind = 'LEDGER_EXPORT' THEN 'LEDGER' WHEN p_kind IN ('TAX_RETURN', 'ASSESSMENT_NOTICE', 'CPA_FINAL_STATEMENTS') THEN 'REFERENCE' ELSE 'OTHER' END
$function$;

-- the folder of a file whose year or kind a person corrected
CREATE FUNCTION public.tfai_inbox_place(p_company uuid, p_old text, p_year int, p_kind text) RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  h jsonb := public.tfai_folder_hint(p_old);
  v_year int := coalesce(p_year, (h ->> 'year')::int);
  v_kind text := coalesce(p_kind, h ->> 'kind');
  v text;
BEGIN
  IF v_kind IS NOT DISTINCT FROM h ->> 'kind' THEN  -- only the year: the folders below it stay
    IF h ->> 'year' IS NULL THEN RETURN left(v_year || CASE WHEN p_old <> '' THEN '/' || p_old ELSE '' END, 255); END IF;
    RETURN (SELECT string_agg(CASE WHEN x.n = f.n THEN v_year::text ELSE x.part END, '/' ORDER BY x.n) FROM unnest(string_to_array(p_old, '/')) WITH ORDINALITY x (part, n)
              CROSS JOIN (SELECT min(y.n) AS n FROM unnest(string_to_array(p_old, '/')) WITH ORDINALITY y (part, n) WHERE btrim(y.part) = h ->> 'year') f);
  END IF;
  SELECT d.path INTO v FROM public.tfai_inbox_folder d WHERE d.company_id = p_company AND d.gone_at IS NULL AND public.tfai_folder_hint(d.path) ->> 'kind' = v_kind AND (public.tfai_folder_hint(d.path) ->> 'year')::int IS NOT DISTINCT FROM v_year
   ORDER BY length(d.path), d.path LIMIT 1;
  IF v IS NOT NULL THEN RETURN v; END IF;
  SELECT split_part(d.path, '/', 2) INTO v FROM public.tfai_inbox_folder d WHERE d.company_id = p_company AND d.gone_at IS NULL AND d.path ~ '^(19|20)[0-9]{2}/[^/]+$' AND public.tfai_folder_hint(d.path) ->> 'kind' = v_kind ORDER BY d.path DESC LIMIT 1;
  RETURN concat_ws('/', v_year::text, coalesce(v, (SELECT k.folder FROM public.tfai_inbox_kinds() k WHERE k.kind = v_kind)));
END
$function$;

-- why a waiting file is not taken in without a look: the same content, another year or kind, another company, not readable
CREATE FUNCTION public.tfai_inbox_findings(f public.tfai_inbox_file) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  k public.tfai_inbox_check;
  h jsonb := public.tfai_folder_hint(f.folder);
  v jsonb := '[]'::jsonb;
  t record;
BEGIN
  IF f.state IN ('ACCEPTED', 'REMOVED') THEN RETURN v; END IF;
  IF f.sha256 IS NOT NULL THEN
    SELECT q.* INTO t FROM (
      SELECT 1 AS o, s.original_filename AS name, coalesce((SELECT i.folder FROM public.tfai_inbox_file i WHERE i.company_id = f.company_id AND i.file_id = s.inbox_file_id), '') AS folder, s.verified_at AS at
        FROM public.tfai_source_record s WHERE s.company_id = f.company_id AND s.blob_sha256 = f.sha256 AND s.inbox_file_id IS DISTINCT FROM f.file_id AND s.integrity_state = 'VERIFIED'
      UNION ALL SELECT 2, i.name, i.folder, i.first_seen FROM public.tfai_inbox_file i WHERE i.company_id = f.company_id AND i.sha256 = f.sha256 AND i.file_id <> f.file_id AND i.gone_at IS NULL AND i.state IN ('WAITING', 'ACCEPTED')
         AND (i.state = 'ACCEPTED' OR (i.first_seen, i.file_id) < (f.first_seen, f.file_id))) q ORDER BY q.o, q.at, q.name LIMIT 1;
    IF t.name IS NOT NULL THEN v := v || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'DUPLICATE', 'name', t.name, 'folder', t.folder, 'kind', public.tfai_folder_hint(t.folder) -> 'kind', 'at', t.at))); END IF;
  END IF;
  SELECT * INTO k FROM public.tfai_inbox_check c WHERE c.company_id = f.company_id AND c.file_id = f.file_id AND c.revision = f.revision;
  IF k.file_id IS NULL THEN RETURN v; END IF;
  IF f.drive_folder IS NULL THEN  -- a person who corrected the place has decided it
    IF k.year IS NOT NULL AND (h ->> 'year')::int IS DISTINCT FROM k.year THEN v := v || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'YEAR', 'proposed', k.year, 'note', k.note))); END IF;
    IF k.kind IS NOT NULL AND h ->> 'kind' IS DISTINCT FROM k.kind THEN v := v || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'KIND', 'proposed', k.kind, 'note', k.note))); END IF;
  END IF;
  IF k.company_ok = false THEN v := v || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'COMPANY', 'note', k.note))); END IF;
  IF k.legible = false THEN v := v || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'LEGIBLE', 'note', k.note))); END IF;
  RETURN v;
END
$function$;

CREATE FUNCTION public.tfai_inbox_check_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  f public.tfai_inbox_file;
  v_kind text := p ->> 'kind';
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_note := public.tfai_note_text(p, 'note', 400, true);
  IF v_kind IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_inbox_kinds() k WHERE k.kind = v_kind) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'allowed', (SELECT jsonb_agg(k.kind ORDER BY k.n) FROM public.tfai_inbox_kinds() k))); END IF;
  IF p ? 'year' AND NOT public.tfai_intake_int(p -> 'year', 1990, 2200) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "year", "min": 1990, "max": 2200}'); END IF;
  SELECT * INTO f FROM public.tfai_inbox_file x WHERE x.company_id = p_company AND x.file_id = p ->> 'file_id' AND x.gone_at IS NULL FOR UPDATE;
  IF f.file_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "file_id"}'); END IF;
  IF f.revision IS DISTINCT FROM p ->> 'revision' THEN PERFORM public.tfai_refuse('E-INBOX-CHANGED', jsonb_build_object('field', 'revision', 'name', f.name)); END IF;
  IF f.state <> 'WAITING' THEN PERFORM public.tfai_refuse('E-INBOX-DECIDED', jsonb_build_object('field', 'file_id', 'name', f.name)); END IF;
  INSERT INTO public.tfai_inbox_check AS t (company_id, file_id, revision, year, kind, company_ok, legible, note, checked_by_id, checked_at)
  VALUES (p_company, f.file_id, f.revision, (p ->> 'year')::int, v_kind, (p ->> 'company_ok')::boolean, (p ->> 'legible')::boolean, v_note, p_user, public.tfai_clock())
  ON CONFLICT (company_id, file_id, revision) DO UPDATE SET year = excluded.year, kind = excluded.kind, company_ok = excluded.company_ok, legible = excluded.legible, note = excluded.note, checked_by_id = excluded.checked_by_id, checked_at = excluded.checked_at;
  RETURN jsonb_build_object('outcome', 'RECORDED', 'file_id', f.file_id, 'findings', public.tfai_inbox_findings(f));
END
$function$;

-- a source and everything that was taken out of it (a member of a ZIP, a converted copy)
CREATE FUNCTION public.tfai_source_family(p_company uuid, p_file text) RETURNS uuid[]
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  WITH RECURSIVE s AS (
    SELECT r.id FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.inbox_file_id = p_file AND r.integrity_state <> 'REJECTED'
    UNION SELECT d.source_id FROM s JOIN public.tfai_derivation d ON d.company_id = p_company AND s.id IN (d.parent_source_id, d.container_source_id) WHERE d.source_id IS NOT NULL)
  SELECT coalesce(array_agg(s.id ORDER BY s.id), '{}') FROM s
$function$;

-- the days the content of these sources speaks of; money: those that an invoice check can hold
CREATE FUNCTION public.tfai_source_days(p_company uuid, p_sources uuid[]) RETURNS TABLE (day date, money boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT d.issue_date, true FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.source_id = ANY (p_sources)
  UNION SELECT d.issue_date, true FROM public.tfai_customer_invoice d WHERE d.company_id = p_company AND d.source_id = ANY (p_sources)
  UNION SELECT x, true FROM public.tfai_statement s CROSS JOIN LATERAL (VALUES (s.period_start), (s.period_end)) v (x) WHERE s.company_id = p_company AND s.source_id = ANY (p_sources)
  UNION SELECT t.posted_on, true FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.source_id = ANY (p_sources)
  UNION SELECT x, false FROM public.tfai_ledger_report r CROSS JOIN LATERAL (VALUES (r.as_of), (r.coverage_from), (r.coverage_to)) v (x) WHERE r.company_id = p_company AND r.source_id = ANY (p_sources) AND x IS NOT NULL
  UNION SELECT x, false FROM public.tfai_wave_report r CROSS JOIN LATERAL (VALUES (r.period_from), (r.period_to)) v (x) WHERE r.company_id = p_company AND r.source_id = ANY (p_sources) AND x IS NOT NULL
  UNION SELECT x, false FROM public.tfai_ledger_snapshot r CROSS JOIN LATERAL (VALUES (r.period_start), (r.period_end)) v (x) WHERE r.company_id = p_company AND r.source_id = ANY (p_sources)
  UNION SELECT r.period_end, false FROM public.tfai_reference_document r WHERE r.company_id = p_company AND r.source_id = ANY (p_sources)
  UNION SELECT x, false FROM public.tfai_mileage_report r CROSS JOIN LATERAL (VALUES (r.from_date), (r.to_date)) v (x) WHERE r.company_id = p_company AND r.source_id = ANY (p_sources) AND x IS NOT NULL
$function$;

-- the figures of the return of these years, to be compared before and after a change
CREATE FUNCTION public.tfai_figures_of(p_company uuid, p_periods uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT coalesce(jsonb_object_agg(f.id || ' ' || q.form || ' ' || q.code, jsonb_build_object('form', q.form, 'line', q.code, 'label', q.label, 'year', public.tfai_fiscal_year_no(f), 'amount', q.amount)), '{}'::jsonb)
    FROM public.tfai_fiscal_period f CROSS JOIN LATERAL public.tfai_tax_figures(public.tfai_tax_calc(p_company, f)) q WHERE f.company_id = p_company AND f.id = ANY (p_periods) AND NOT q.soft
$function$;

-- a person changes the year or the kind of a file, takes it out or takes it back; the original stays where it is
CREATE FUNCTION public.tfai_inbox_change_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  f public.tfai_inbox_file;
  v_act text := coalesce(p ->> 'action', '');
  v_kind text := nullif(p ->> 'kind', '');
  v_year int;
  v_reason text;
  v_old jsonb;
  v_new text;
  v_drive text;
  v_src uuid[];
  v_days date[];
  v_from date;
  v_to date;
  v_lock date;
  v_periods uuid[];
  v_watch uuid[];
  v_before jsonb := '{}'::jsonb;
  v_items jsonb;
  v_hide text[];
  v_moved boolean;
  v_numbers text[] := '{}';
  v_no text;
  v_sid uuid;
  v_name text;
  s record;
  k record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_act NOT IN ('CHANGE', 'TAKE_OUT', 'TAKE_BACK') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["CHANGE", "TAKE_OUT", "TAKE_BACK"]}'); END IF;
  IF p ? 'year' THEN
    IF NOT public.tfai_intake_int(p -> 'year', 1990, 2200) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "year", "min": 1990, "max": 2200}'); END IF;
    v_year := (p ->> 'year')::int;
  END IF;
  IF v_kind IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_inbox_kinds() x WHERE x.kind = v_kind) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'allowed', (SELECT jsonb_agg(x.kind ORDER BY x.n) FROM public.tfai_inbox_kinds() x))); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  SELECT * INTO f FROM public.tfai_inbox_file x WHERE x.company_id = p_company AND x.file_id = p ->> 'file_id' FOR UPDATE;
  IF f.file_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "file_id"}'); END IF;
  IF f.revision IS DISTINCT FROM p ->> 'revision' THEN PERFORM public.tfai_refuse('E-INBOX-CHANGED', jsonb_build_object('field', 'revision', 'name', f.name)); END IF;
  IF (f.state = 'REMOVED') <> (v_act = 'TAKE_BACK') THEN PERFORM public.tfai_refuse('E-INBOX-STATE', jsonb_build_object('field', 'action', 'name', f.name)); END IF;
  IF v_act = 'TAKE_BACK' THEN  -- the same content came again in the meantime
    v_name := (SELECT min(s2.original_filename) FROM public.tfai_source_record s2 WHERE s2.company_id = p_company AND s2.integrity_state = 'VERIFIED' AND s2.blob_sha256 = f.sha256 AND s2.inbox_file_id IS DISTINCT FROM f.file_id);
    IF v_name IS NOT NULL THEN PERFORM public.tfai_refuse('E-INBOX-DUPLICATE', jsonb_build_object('field', 'file_id', 'name', v_name)); END IF;
  END IF;
  v_old := public.tfai_folder_hint(f.folder);
  v_new := f.folder;
  IF v_act = 'CHANGE' THEN
    IF v_year IS NULL AND v_kind IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "kind"}'); END IF;
    v_new := public.tfai_inbox_place(p_company, f.folder, v_year, v_kind);
    IF v_new = f.folder THEN PERFORM public.tfai_refuse('E-INBOX-SAME', jsonb_build_object('field', 'kind', 'name', f.name)); END IF;
  END IF;

  PERFORM public.tfai_source_out_open(p_company, true);  -- also what is out at the moment
  v_src := public.tfai_source_family(p_company, f.file_id);
  SELECT coalesce(array_agg(DISTINCT d.day), '{}'), min(d.day) FILTER (WHERE d.money), max(d.day) FILTER (WHERE d.money) INTO v_days, v_from, v_to FROM public.tfai_source_days(p_company, v_src) d;
  PERFORM public.tfai_source_out_open(p_company, false);
  v_reason := public.tfai_change_reason(p, cardinality(v_src) = 0);
  SELECT coalesce(array_agg(x.id ORDER BY x.start_date), '{}'), min(x.end_date) FILTER (WHERE public.tfai_year_locked(p_company, x.end_date) IS NOT NULL) INTO v_periods, v_lock FROM public.tfai_fiscal_period x
   WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN' AND (EXISTS (SELECT 1 FROM unnest(v_days) d WHERE d BETWEEN x.start_date AND x.end_date)
     OR x.id IN ((public.tfai_folder_period(p_company, f.folder)).id, (public.tfai_folder_period(p_company, v_new)).id));
  IF v_lock IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'file_id', 'name', f.name, 'year', public.tfai_fiscal_year_no(public.tfai_fiscal_period_at(p_company, v_lock)), 'period_end', v_lock)); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_timesheet_paper t WHERE t.company_id = p_company AND t.source_id = ANY (v_src) AND t.state = 'CONFIRMED') OR EXISTS (SELECT 1 FROM public.tfai_timesheet_reading t WHERE t.company_id = p_company AND t.source_id = ANY (v_src) AND t.state = 'ACCEPTED') THEN
    PERFORM public.tfai_refuse('E-INBOX-USED', jsonb_build_object('field', 'file_id', 'name', f.name, 'rule', 'PAYROLL'));  -- corrected on the page Payroll
  END IF;
  IF v_act <> 'TAKE_BACK' AND (v_act = 'TAKE_OUT' OR (v_kind IS NOT NULL AND v_old ->> 'kind' IS DISTINCT FROM v_kind))
     AND EXISTS (SELECT 1 FROM public.tfai_txn_line t JOIN public.tfai_txn_line a ON a.company_id = t.company_id AND a.id = t.duplicate_of_id WHERE t.company_id = p_company AND a.source_id = ANY (v_src) AND t.source_id <> ALL (v_src)) THEN
    PERFORM public.tfai_refuse('E-INBOX-USED', jsonb_build_object('field', 'file_id', 'name', f.name, 'rule', 'OVERLAP'));  -- the lines of another statement count only once, by this one
  END IF;
  IF cardinality(v_src) > 0 THEN
    SELECT coalesce(array_agg(x.id), '{}') INTO v_watch FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.id = ANY (v_periods) AND (public.tfai_year_filed(p_company, x) OR (public.tfai_year_review_last(p_company, x.id)).act = 'REVIEWED');
    IF cardinality(v_watch) > 0 THEN v_before := public.tfai_figures_of(p_company, v_watch); END IF;
  END IF;

  -- the file: the folder that Google Drive shows is kept beside the corrected one
  v_drive := CASE WHEN v_new <> f.folder AND v_new <> coalesce(f.drive_folder, f.folder) THEN coalesce(f.drive_folder, f.folder) WHEN v_new = f.folder THEN f.drive_folder END;
  UPDATE public.tfai_inbox_file SET folder = v_new, drive_folder = v_drive, recheck_at = NULL, recheck_note = NULL, changed = false, reason = CASE v_act WHEN 'CHANGE' THEN CASE WHEN state = 'ACCEPTED' THEN reason END WHEN 'TAKE_OUT' THEN v_reason END,
         state = CASE v_act WHEN 'TAKE_OUT' THEN 'REMOVED' WHEN 'TAKE_BACK' THEN CASE WHEN public.tfai_inbox_receipt(p_company, f.file_id, f.revision) THEN 'ACCEPTED' ELSE 'WAITING' END ELSE CASE WHEN state = 'ACCEPTED' THEN state ELSE 'WAITING' END END,
         decided_at = CASE WHEN v_act = 'TAKE_OUT' OR state = 'ACCEPTED' THEN public.tfai_clock() END, decided_by_id = CASE WHEN v_act = 'TAKE_OUT' OR state = 'ACCEPTED' THEN p_user END
   WHERE company_id = p_company AND file_id = f.file_id;
  PERFORM public.tfai_client_todo_settle(p_company, p_user, 'INBOX', f.file_id);

  FOREACH v_sid IN ARRAY v_src LOOP
    PERFORM public.tfai_source_out_open(p_company, true);
    SELECT r.copy_file_id, r.original_filename INTO s FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.id = v_sid;
    v_hide := coalesce((SELECT o.hidden FROM public.tfai_source_out o WHERE o.company_id = p_company AND o.source_id = v_sid), '{}');
    IF v_act = 'CHANGE' AND v_kind IS NOT NULL AND v_old ->> 'kind' IS DISTINCT FROM v_kind THEN
      v_hide := ARRAY(SELECT x FROM unnest('{STATEMENT,INCOME,EXPENSE,LEDGER,REFERENCE,PAYROLL}'::text[]) x WHERE x <> ALL ((SELECT q.families FROM public.tfai_inbox_kinds() q WHERE q.kind = v_kind)::text[]));
    END IF;
    INSERT INTO public.tfai_source_out AS o (company_id, source_id, removed, hidden, records, set_by_id, set_at)
    SELECT p_company, v_sid, v_act = 'TAKE_OUT', v_hide, ARRAY(SELECT e.id FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = v_sid AND (v_act = 'TAKE_OUT' OR public.tfai_reading_family(e.kind) = ANY (v_hide)) ORDER BY e.seq), p_user, public.tfai_clock()
    ON CONFLICT (company_id, source_id) DO UPDATE SET removed = excluded.removed, hidden = excluded.hidden, records = excluded.records, set_by_id = excluded.set_by_id, set_at = excluded.set_at;
    PERFORM public.tfai_source_out_open(p_company, false);
    -- an invoice is looked at again, and its number is not used a second time
    UPDATE public.tfai_invoice_mark SET mark = 'WAITING', note = v_reason, marked_by_id = p_user, marked_at = public.tfai_clock() WHERE company_id = p_company AND source_id = v_sid;
    PERFORM public.tfai_client_todo_settle(p_company, p_user, 'INVOICE', v_sid::text);
    v_no := public.tfai_invoice_number_void(p_company, p_user, v_sid, v_reason);
    IF v_no IS NOT NULL THEN v_numbers := v_numbers || v_no; END IF;
    IF s.copy_file_id IS NOT NULL THEN  -- the copy follows: its folder, and its name without the number
      INSERT INTO public.tfai_copy_move AS m (company_id, copy_file_id, archive, year_name, asked_at)
      VALUES (p_company, s.copy_file_id, v_act = 'TAKE_OUT', CASE WHEN v_act = 'TAKE_OUT' THEN coalesce((public.tfai_folder_period(p_company, v_new)).year_name, v_old ->> 'year', extract(year FROM public.tfai_today())::text) ELSE public.tfai_folder_hint(v_new) ->> 'year' END, public.tfai_clock())
      ON CONFLICT (company_id, copy_file_id) DO UPDATE SET archive = excluded.archive, year_name = excluded.year_name, asked_at = excluded.asked_at, tries = 0, tried_at = NULL, code = NULL, moved_at = NULL;
      v_name := coalesce(public.tfai_inbox_copy_name(p_company, s.original_filename, v_new), s.original_filename);
      IF v_act <> 'TAKE_OUT' AND v_name <> '' AND (SELECT count(*) FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.copy_file_id = s.copy_file_id) = 1 THEN
        INSERT INTO public.tfai_copy_name AS t (company_id, source_id, name, asked_at) VALUES (p_company, v_sid, left(v_name, 300), public.tfai_clock())
        ON CONFLICT (company_id, source_id) DO UPDATE SET name = excluded.name, asked_at = excluded.asked_at, tries = 0, tried_at = NULL, code = NULL, named_at = NULL;
      END IF;
    END IF;
    PERFORM public.tfai_dep_propagate(p_company, 'SOURCE', v_sid);
  END LOOP;

  -- the last check of every year that could hold these invoices or payments is made again
  FOR k IN SELECT q.side, z.id FROM public.tfai_fiscal_period z CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q (side) WHERE v_from IS NOT NULL AND z.company_id = p_company AND z.status <> 'WITHDRAWN' AND z.start_date - 185 <= v_to AND z.end_date + 270 >= v_from
             AND (public.tfai_invoice_latest(p_company, q.side, z.id)).id IS NOT NULL ORDER BY z.start_date, q.side LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;

  IF v_before <> '{}'::jsonb THEN  -- a year that was reviewed or filed: the lines that change are shown first
    SELECT jsonb_agg(jsonb_build_object('form', coalesce(a.v, b.v) -> 'form', 'line', coalesce(a.v, b.v) -> 'line', 'label', coalesce(a.v, b.v) -> 'label', 'year', coalesce(a.v, b.v) -> 'year',
             'stated', coalesce((b.v ->> 'amount')::bigint, 0), 'calculated', coalesce((a.v ->> 'amount')::bigint, 0),
             'difference', coalesce((a.v ->> 'amount')::bigint, 0) - coalesce((b.v ->> 'amount')::bigint, 0)) ORDER BY key) INTO v_items
      FROM jsonb_each(v_before) b (key, v) FULL JOIN jsonb_each(public.tfai_figures_of(p_company, v_watch)) a (key, v) USING (key) WHERE coalesce((a.v ->> 'amount')::bigint, 0) <> coalesce((b.v ->> 'amount')::bigint, 0);
    IF v_items IS NOT NULL AND (p -> 'confirm') IS DISTINCT FROM 'true'::jsonb THEN PERFORM public.tfai_refuse('E-FIGURES-CHANGE', jsonb_build_object('field', 'confirm', 'name', f.name, 'year', v_items #> '{0,year}', 'items', v_items)); END IF;
  END IF;

  INSERT INTO public.tfai_inbox_change (company_id, file_id, name, action, old_folder, new_folder, sources, periods, numbers, reason, changed_by_id, changed_at)
  VALUES (p_company, f.file_id, f.name, v_act, f.folder, v_new, v_src, CASE WHEN cardinality(v_src) > 0 THEN v_periods ELSE '{}' END, v_numbers, v_reason, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, CASE v_act WHEN 'CHANGE' THEN 'INBOX_CHANGED' WHEN 'TAKE_OUT' THEN 'INBOX_REMOVED' ELSE 'INBOX_TAKEN_BACK' END, left('inbox_file:' || f.file_id, 200),
    jsonb_strip_nulls(jsonb_build_object('name', left(f.name, 120), 'from', CASE WHEN v_act = 'CHANGE' THEN f.folder END, 'to', CASE WHEN v_act = 'CHANGE' THEN v_new END, 'reason', v_reason, 'numbers', nullif(array_to_string(v_numbers, ', '), ''))));
  RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'RECORDED', 'action', v_act, 'file_id', f.file_id, 'name', f.name, 'folder', v_new, 'sources', cardinality(v_src), 'numbers', nullif(to_jsonb(v_numbers), '[]'::jsonb), 'figures', v_items,
    'out_of_date', (SELECT count(*) FROM public.tfai_output o WHERE o.company_id = p_company AND o.period_id = ANY (v_periods) AND o.state = 'WRITTEN' AND cardinality(v_src) > 0
                       AND NOT EXISTS (SELECT 1 FROM public.tfai_output n WHERE n.company_id = o.company_id AND n.report = o.report AND n.period_id = o.period_id AND n.variant = o.variant AND n.version_no > o.version_no))));
END
$function$;

-- nothing new is written for a source that is out, or as the kind of document it is not any more
CREATE FUNCTION public.tfai_source_out_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE o public.tfai_source_out;
BEGIN
  SELECT * INTO o FROM public.tfai_source_out x WHERE x.company_id = NEW.company_id AND x.source_id = NEW.source_id;
  IF o.removed THEN PERFORM public.tfai_refuse('E-SOURCE-REMOVED', '{"field": "source_id"}'); END IF;
  IF TG_ARGV[0] = ANY (o.hidden) THEN PERFORM public.tfai_refuse('E-SOURCE-KIND', '{"field": "source_id"}'); END IF;
  RETURN NEW;
END
$function$;
GRANT EXECUTE ON FUNCTION public.tfai_source_out_guard() TO tfai_migrator;  -- CREATE TRIGGER needs it; revoked below

-- papers that a change of the Inbox made out of date are written anew: a few with every call of the agent, never one of a closed year
CREATE FUNCTION public.tfai_outdated_remake(p_companies uuid[]) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  o record;
  per public.tfai_fiscal_period;
  v_spec jsonb;
  v_n int := 0;
BEGIN
  FOR o IN SELECT x.id, x.company_id, x.report, x.fiscal_year, x.period_id, x.requested_by_id, k.fn FROM public.tfai_output x JOIN public.tfai_output_kinds() k ON k.report = x.report AND k.basis = 'FISCAL'
            WHERE x.company_id = ANY (p_companies) AND x.state = 'WRITTEN' AND x.variant = '' AND x.period_id IS NOT NULL
              AND EXISTS (SELECT 1 FROM public.tfai_inbox_change c WHERE c.company_id = x.company_id AND x.period_id = ANY (c.periods) AND c.changed_at > x.requested_at AND c.changed_at > public.tfai_clock() - interval '3 days')
              AND NOT EXISTS (SELECT 1 FROM public.tfai_output n WHERE n.company_id = x.company_id AND n.report = x.report AND n.period_id = x.period_id AND n.variant = '' AND n.version_no > x.version_no)
            ORDER BY x.requested_at, x.id LOOP
    EXIT WHEN v_n >= 3;
    SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND f.id = o.period_id;
    CONTINUE WHEN public.tfai_year_locked(o.company_id, per.end_date) IS NOT NULL;
    BEGIN
      EXECUTE format('SELECT public.%I($1, $2, $3)', o.fn) INTO v_spec USING o.company_id, o.fiscal_year, per;
      CONTINUE WHEN v_spec IS NULL;  -- nothing is left to report: the old paper stays marked
      PERFORM public.tfai_output_order(o.company_id, o.requested_by_id, o.report, o.fiscal_year, '', v_spec, per.id);
      v_n := v_n + 1;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      CONTINUE;  -- it says itself why it cannot be made: the page shows it as out of date
    END;
  END LOOP;
END
$function$;

CREATE FUNCTION public.tfai_copy_move_due(p_ok uuid[]) RETURNS SETOF public.tfai_copy_move
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT m.* FROM public.tfai_copy_move m WHERE m.company_id = ANY (p_ok) AND m.moved_at IS NULL AND (m.tried_at IS NULL OR m.tried_at < public.tfai_clock() - CASE WHEN m.tries < 5 THEN interval '10 minutes' ELSE interval '12 hours' END)
$function$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
