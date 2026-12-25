-- The page Ledger Reports (Owner, 2026-12-25): the exports of the ledger (Wave) as they were imported, to read only, and the CPA's word on
-- each: accepted, or to be corrected. A report to correct is made again in the ledger and comes through the Inbox; until then no report of
-- its fiscal year is made here.
CREATE TABLE public.tfai_ledger_mark (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  report_id uuid NOT NULL,                                                          -- tfai_ledger_report, or a journal export of tfai_ledger_snapshot
  mark text NOT NULL CHECK (mark IN ('ACCEPTED', 'CORRECT')),
  note text CHECK (length(note) <= 400),
  marked_by_id bigint NOT NULL,
  marked_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, report_id),
  CHECK (mark = 'ACCEPTED' OR note IS NOT NULL)
);
ALTER TABLE public.tfai_ledger_mark ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_ledger_mark FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_ledger_mark_svc_all ON public.tfai_ledger_mark FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_ledger_mark FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON public.tfai_ledger_mark TO tfai_svc;
GRANT DELETE ON public.tfai_ledger_mark TO tfai_bk_owner;
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_ledger_mark', 'BUSINESS_HISTORY', NULL);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- every export of the ledger on one list; newer: a later export of the same kind and account for the same fiscal year took its place
CREATE FUNCTION public.tfai_ledger_papers(p_company uuid) RETURNS TABLE (report_id uuid, kind text, name text, copy_file_id text, as_of date, from_day date, to_day date, account_code text, currency text,
  rows int, imported_at timestamptz, period_id uuid, fiscal_year int, mark text, note text, marked_at timestamptz, newer boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS (
    SELECT r.id, r.kind, r.source_id, r.as_of, r.coverage_from, r.coverage_to, r.account_code, r.currency, r.row_count, r.imported_at FROM public.tfai_ledger_report r WHERE r.company_id = p_company
    UNION ALL
    SELECT s.id, 'JOURNAL_LINES', s.source_id, (s.as_of AT TIME ZONE 'America/Toronto')::date, s.period_start, s.period_end, NULL, NULL, s.row_count, s.imported_at
      FROM public.tfai_ledger_snapshot s WHERE s.company_id = p_company AND s.report_id IS NULL AND s.form = 'JOURNAL_LINES'),
  b AS (SELECT a.*, f.id AS period_id, extract(year FROM f.end_date)::int AS fy FROM a LEFT JOIN LATERAL (SELECT x.id, x.end_date FROM public.tfai_fiscal_period x
           WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN' AND coalesce(a.coverage_to, a.as_of) BETWEEN x.start_date AND x.end_date ORDER BY x.end_date LIMIT 1) f ON true)
  SELECT b.id, b.kind, s.original_filename, s.copy_file_id, b.as_of, b.coverage_from, b.coverage_to, b.account_code, b.currency, b.row_count, b.imported_at, b.period_id, b.fy, m.mark, m.note, m.marked_at,
         EXISTS (SELECT 1 FROM b n WHERE n.kind = b.kind AND n.account_code IS NOT DISTINCT FROM b.account_code AND n.period_id IS NOT DISTINCT FROM b.period_id AND n.imported_at > b.imported_at)
    FROM b JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = b.source_id LEFT JOIN public.tfai_ledger_mark m ON m.company_id = p_company AND m.report_id = b.id
$fn$;

-- the exports in the Inbox folder of the ledger that were copied and that nobody imported yet; per NULL: of every year
CREATE FUNCTION public.tfai_ledger_files_open(p_company uuid, p_from date, p_to date) RETURNS TABLE (source_id uuid, name text, copy_file_id text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT x.id, x.original_filename, x.copy_file_id FROM public.tfai_source_record x
   WHERE x.company_id = p_company AND x.integrity_state <> 'REJECTED' AND public.tfai_source_folder_kind(p_company, x.id) = 'LEDGER_REPORT'
     AND (p_to IS NULL OR EXISTS (SELECT 1 FROM public.tfai_intake_item i WHERE i.company_id = p_company AND i.source_id = x.id
            AND public.tfai_folder_hint(i.folder) ->> 'year' IN (extract(year FROM p_to)::text, extract(year FROM p_from)::text)))
     AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record y WHERE y.company_id = p_company AND (y.id = x.id OR y.id IN (SELECT d.source_id FROM public.tfai_derivation d WHERE d.company_id = p_company AND x.id IN (d.parent_source_id, d.container_source_id)))
            AND (EXISTS (SELECT 1 FROM public.tfai_ledger_report l WHERE l.company_id = p_company AND l.source_id = y.id) OR EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot l WHERE l.company_id = p_company AND l.source_id = y.id)))
     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = p_company AND d.source_id = x.id)
   ORDER BY x.original_filename, x.id LIMIT 50
$fn$;

-- a report to correct that no newer one replaced: what is made from this year would be wrong
CREATE FUNCTION public.tfai_ledger_wrong(p_company uuid, p_period uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT q.report_id FROM public.tfai_ledger_papers(p_company) q WHERE q.period_id = p_period AND q.mark = 'CORRECT' AND NOT q.newer $fn$;

-- the list of a fiscal year (or all), or one report with its lines, 500 at a time
CREATE FUNCTION public.tfai_ledger_paper_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q record;
  v_year int;
  v_at int := 0;
  v_lines jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'fiscal_year' THEN
    IF NOT public.tfai_intake_int(p -> 'fiscal_year', 1990, 2200) THEN PERFORM public.tfai_refuse('E-OUTPUT-YEAR', '{"field": "fiscal_year"}'); END IF;
    v_year := (p ->> 'fiscal_year')::int;
  END IF;
  IF p ? 'after_line' THEN
    IF NOT public.tfai_intake_int(p -> 'after_line', 0, 10000000) THEN PERFORM public.tfai_refuse('E-INPUT-NUMBER', '{"field": "after_line"}'); END IF;
    v_at := (p ->> 'after_line')::int;
  END IF;
  IF p ? 'report_id' THEN
    SELECT * INTO q FROM public.tfai_ledger_papers(p_company) x WHERE x.report_id = public.tfai_uuid(p ->> 'report_id');
    IF q.report_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "report_id"}'); END IF;
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) INTO v_lines FROM (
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
    RETURN jsonb_build_object('report', jsonb_strip_nulls(to_jsonb(q)), 'lines', v_lines, 'next', CASE WHEN jsonb_array_length(v_lines) = 500 THEN v_lines #> '{499,no}' END);
  END IF;
  -- without a year: the year of the report read last, else the present fiscal year, else the newest
  v_year := coalesce(v_year, (SELECT z.fiscal_year FROM public.tfai_ledger_papers(p_company) z WHERE z.fiscal_year IS NOT NULL ORDER BY z.imported_at DESC, z.fiscal_year DESC LIMIT 1),
    (SELECT extract(year FROM f.end_date)::int FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY public.tfai_today() BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1));
  RETURN jsonb_build_object('fiscal_year', v_year,
    'reports', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) ORDER BY x.fiscal_year DESC NULLS LAST, x.kind, x.account_code, x.as_of DESC, x.imported_at DESC), '[]'::jsonb)
                  FROM (SELECT * FROM public.tfai_ledger_papers(p_company) z WHERE v_year IS NULL OR z.fiscal_year = v_year OR z.fiscal_year IS NULL LIMIT 500) x),
    'not_imported', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', f.source_id, 'name', f.name, 'copy_file_id', f.copy_file_id)), '[]'::jsonb) FROM public.tfai_ledger_files_open(p_company, NULL, NULL) f),
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'));
END
$fn$;

CREATE FUNCTION public.tfai_ledger_paper_mark_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q record;
  v_mark text := coalesce(p ->> 'mark', '');
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF v_mark NOT IN ('ACCEPTED', 'CORRECT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "mark", "allowed": ["ACCEPTED", "CORRECT"]}'); END IF;
  SELECT * INTO q FROM public.tfai_ledger_papers(p_company) x WHERE x.report_id = public.tfai_uuid(p ->> 'report_id');
  IF q.report_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "report_id"}'); END IF;
  v_note := public.tfai_note_text(p, 'note', 400, v_mark = 'ACCEPTED');
  INSERT INTO public.tfai_ledger_mark (company_id, report_id, mark, note, marked_by_id, marked_at) VALUES (p_company, q.report_id, v_mark, v_note, p_user, public.tfai_clock())
  ON CONFLICT (company_id, report_id) DO UPDATE SET mark = excluded.mark, note = excluded.note, marked_by_id = excluded.marked_by_id, marked_at = excluded.marked_at;
  PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_REPORT_MARKED', 'ledger_report:' || q.report_id, jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'kind', q.kind, 'as_of', q.as_of, 'reason', v_note)));
  SELECT * INTO q FROM public.tfai_ledger_papers(p_company) x WHERE x.report_id = q.report_id;
  RETURN jsonb_strip_nulls(to_jsonb(q));
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_ledger_mark(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('mark', (SELECT to_jsonb(m) FROM public.tfai_ledger_mark m WHERE m.company_id = p_company AND m.report_id::text = p ->> 'report_id')) $fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
