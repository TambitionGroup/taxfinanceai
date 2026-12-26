-- The entries of books that are kept here, the one place that reads both kinds of books, and the question whether a report of the outside ledger already holds an entry of
-- the CPA (R-073, R-074, R-100, R-104, R-107, R-178, R-180). No tool writes an entry yet: the page for keeping books comes with step 7 and calls tfai_entry_post_do.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. which books a year has
CREATE FUNCTION public.tfai_book_source_set_do(p_company uuid, p_user bigint, p_period uuid, p_source text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_book;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF p_source IS NULL OR p_source NOT IN ('WAVE', 'OWN') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source"}'); END IF;
  SELECT * INTO b FROM public.tfai_book x WHERE x.company_id = p_company AND x.period_id = p_period FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_id"}'; END IF;
  IF b.source = p_source THEN RETURN jsonb_build_object('period_id', p_period, 'source', b.source, 'outcome', 'UNCHANGED'); END IF;
  UPDATE public.tfai_book SET source = p_source, reason = public.tfai_note_text(jsonb_build_object('reason', p_reason), 'reason', 400), set_by_id = p_user, set_at = public.tfai_clock()
   WHERE company_id = p_company AND period_id = p_period;
  IF p_source = 'OWN' THEN PERFORM public.tfai_chart_open(p_company, p_user); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'BOOK_SOURCE_SET', 'fiscal_period:' || p_period, jsonb_build_object('source', p_source, 'previous', b.source));
  RETURN jsonb_build_object('period_id', p_period, 'source', p_source, 'outcome', 'RECORDED');
END
$fn$;

-- ---------------------------------------------------------------------------- 2. an entry
CREATE FUNCTION public.tfai_entry_json(e public.tfai_entry) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('entry_no', e.entry_no, 'version_no', e.version_no, 'entry_id', e.id, 'period_id', e.period_id, 'date', e.entry_date, 'kind', e.kind, 'state', e.state, 'origin', e.origin,
    'description', e.description, 'reason', e.reason, 'total_minor', e.total_minor, 'recorded_by_id', e.recorded_by_id, 'recorded_at', e.recorded_at,
    'lines', (SELECT jsonb_agg(jsonb_strip_nulls(to_jsonb(l) - ARRAY['company_id', 'entry_id']) ORDER BY l.line_no) FROM public.tfai_entry_line l WHERE l.company_id = e.company_id AND l.entry_id = e.id),
    'links', (SELECT jsonb_agg(jsonb_build_object('entry_no', k.target_no, 'amount_minor', k.amount_minor, 'date', k.link_date) ORDER BY k.link_no) FROM public.tfai_payment_link k WHERE k.company_id = e.company_id AND k.entry_id = e.id),
    'sources', (SELECT jsonb_agg(jsonb_build_object('kind', s.source_kind, 'id', s.source_id, 'event', s.event) ORDER BY s.source_kind, s.source_id) FROM public.tfai_entry_source s WHERE s.company_id = e.company_id AND s.entry_no = e.entry_no)))
$fn$;

-- p: kind, date, description, lines [{account_id, debit_minor | credit_minor, foreign_minor, currency, rate, rate_source, tax_code, party, note, tag}], sources [{kind, id, line_no}],
--    links [{entry_no, amount_minor, date}]; to change an entry also entry_no, version_no (the version the person saw) and reason; void true takes it out of the books.
-- The same evidence sent twice gives the entry that is there, never a second one.
CREATE FUNCTION public.tfai_entry_post_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_entry;
  o public.tfai_entry;
  per public.tfai_fiscal_period;
  v_lines jsonb := coalesce(p -> 'lines', '[]'::jsonb);
  v_sources jsonb := coalesce(p -> 'sources', '[]'::jsonb);
  v_links jsonb := coalesce(p -> 'links', '[]'::jsonb);
  v_void boolean := coalesce(p ->> 'void', 'false') = 'true';
  v_nos bigint[];
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(v_lines) <> 'array' OR jsonb_typeof(v_sources) <> 'array' OR jsonb_typeof(v_links) <> 'array' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));  -- one entry at a time: the numbers follow one another, and one paper is booked once
  IF p ? 'entry_no' THEN
    SELECT * INTO o FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = (p ->> 'entry_no')::bigint ORDER BY x.version_no DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "entry_no"}'; END IF;
    IF o.version_no IS DISTINCT FROM (p ->> 'version_no')::int THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('version_no', o.version_no)::text;
    END IF;
  END IF;
  SELECT array_agg(DISTINCT s.entry_no) INTO v_nos FROM jsonb_array_elements(v_sources) q JOIN public.tfai_entry_source s
      ON s.company_id = p_company AND s.source_kind = q ->> 'kind' AND s.source_id = q ->> 'id' AND s.event = CASE WHEN q ->> 'kind' = 'STATEMENT_LINE' THEN 'BANK' ELSE p ->> 'kind' END
   WHERE s.entry_no IS DISTINCT FROM o.entry_no;
  IF v_nos IS NOT NULL THEN
    IF o.id IS NOT NULL OR cardinality(v_nos) > 1 THEN PERFORM public.tfai_refuse('E-SOURCE-BOOKED', jsonb_build_object('items', to_jsonb(v_nos))); END IF;
    SELECT * INTO e FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = v_nos[1] ORDER BY x.version_no DESC LIMIT 1;
    RETURN public.tfai_entry_json(e) || jsonb_build_object('outcome', 'UNCHANGED');
  END IF;
  IF v_void THEN  -- the entry leaves the books with its lines as they were
    IF o.id IS NULL OR o.state = 'VOID' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
    p := p || jsonb_build_object('kind', o.kind, 'date', o.entry_date, 'description', o.description);
    v_links := '[]'::jsonb; v_sources := '[]'::jsonb;
    SELECT jsonb_agg(to_jsonb(l) - ARRAY['company_id', 'entry_id', 'line_no'] ORDER BY l.line_no) INTO v_lines FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.entry_id = o.id;
  END IF;
  IF jsonb_array_length(v_lines) NOT BETWEEN 2 AND 200 THEN PERFORM public.tfai_refuse('E-ENTRY-UNBALANCED', '{"reason": "LINES"}'); END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_lines) l WHERE coalesce(l ->> 'debit_minor', '0') !~ '^[0-9]{1,16}$' OR coalesce(l ->> 'credit_minor', '0') !~ '^[0-9]{1,16}$') THEN
    PERFORM public.tfai_refuse('E-INPUT-AMOUNT', '{"field": "lines"}');  -- whole cents
  END IF;
  per := public.tfai_fiscal_period_require(p_company, ARRAY[public.tfai_iso_date(p ->> 'date')]);
  INSERT INTO public.tfai_entry (company_id, entry_no, version_no, period_id, entry_date, kind, state, origin, description, reason, line_count, total_minor, recorded_by_id, recorded_at)
  VALUES (p_company, coalesce(o.entry_no, (SELECT coalesce(max(x.entry_no), 0) + 1 FROM public.tfai_entry x WHERE x.company_id = p_company)), coalesce(o.version_no, 0) + 1, per.id, (p ->> 'date')::date, p ->> 'kind',
          CASE WHEN v_void THEN 'VOID' ELSE 'POSTED' END, coalesce(p ->> 'origin', 'PERSON'), coalesce(public.tfai_note_text(p, 'description', 400, true), ''),
          CASE WHEN o.id IS NOT NULL THEN public.tfai_note_text(p, 'reason', 400) END, jsonb_array_length(v_lines),
          greatest((SELECT sum(coalesce((l ->> 'debit_minor')::bigint, 0)) FROM jsonb_array_elements(v_lines) l), 1), p_user, public.tfai_clock())
  RETURNING * INTO e;
  INSERT INTO public.tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor, credit_minor, foreign_minor, currency, rate, rate_source, tax_code, party, note, tag)
  SELECT p_company, e.id, n, public.tfai_uuid(l ->> 'account_id'), coalesce((l ->> 'debit_minor')::bigint, 0), coalesce((l ->> 'credit_minor')::bigint, 0), (l ->> 'foreign_minor')::bigint, l ->> 'currency', (l ->> 'rate')::numeric,
         l ->> 'rate_source', l ->> 'tax_code', public.tfai_note_text(l, 'party', 200, true), public.tfai_note_text(l, 'note', 400, true), public.tfai_note_text(l, 'tag', 60, true)
    FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (l, n);
  INSERT INTO public.tfai_entry_source (company_id, event, source_kind, source_id, entry_no, first_entry_id, line_no, linked_at)
  SELECT p_company, CASE WHEN q ->> 'kind' = 'STATEMENT_LINE' THEN 'BANK' ELSE e.kind END, q ->> 'kind', q ->> 'id', e.entry_no, e.id, (q ->> 'line_no')::int, public.tfai_clock() FROM jsonb_array_elements(v_sources) q
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.entry_no = e.entry_no AND s.source_kind = q ->> 'kind' AND s.source_id = q ->> 'id'
                        AND s.event = CASE WHEN q ->> 'kind' = 'STATEMENT_LINE' THEN 'BANK' ELSE e.kind END);
  INSERT INTO public.tfai_payment_link (company_id, entry_id, link_no, target_no, amount_minor, link_date)
  SELECT p_company, e.id, n, (k ->> 'entry_no')::bigint, (k ->> 'amount_minor')::bigint, coalesce(public.tfai_iso_date(k ->> 'date'), e.entry_date) FROM jsonb_array_elements(v_links) WITH ORDINALITY z (k, n);
  -- what is refused is refused here, with its reason, and not when the call ends
  SET CONSTRAINTS public.tfai_entry_whole, public.tfai_entry_line_whole, public.tfai_payment_link_whole IMMEDIATE;
  SET CONSTRAINTS public.tfai_entry_whole, public.tfai_entry_line_whole, public.tfai_payment_link_whole DEFERRED;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN v_void THEN 'ENTRY_VOIDED' WHEN o.id IS NULL THEN 'ENTRY_POSTED' ELSE 'ENTRY_CHANGED' END, 'entry:' || e.entry_no,
                            jsonb_build_object('entry_no', e.entry_no, 'version_no', e.version_no, 'kind', e.kind, 'period', per.label));
  RETURN public.tfai_entry_json(e) || jsonb_build_object('outcome', 'RECORDED');
END
$fn$;

-- ---------------------------------------------------------------------------- 3. the one place that reads the books
-- the rows of the outside ledger that count: for a day and an account the newest report that covers both
CREATE FUNCTION public.tfai_book_wave(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (report_id uuid, seq bigint, source_id uuid, source_row integer, entry_date date, account text, description text, debit bigint, credit bigint, ord bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT x.id, x.seq, x.source_id, upper(btrim(x.account_code)) AS account, coalesce(x.coverage_from, x.coverage_to, x.as_of) AS d1, coalesce(x.coverage_to, x.as_of) AS d2, x.imported_at
                            FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND coalesce(x.coverage_from, x.coverage_to, x.as_of) <= p_to AND coalesce(x.coverage_to, x.as_of) >= p_from)
  SELECT r.id, r.seq::bigint, r.source_id, l.source_row, l.entry_date, btrim(l.account_code), btrim(l.description), l.debit_minor, l.credit_minor, row_number() OVER (ORDER BY r.seq, l.line_no)
    FROM r JOIN public.tfai_ledger_detail_line l ON l.company_id = p_company AND l.report_id = r.id
   WHERE l.entry_date BETWEEN p_from AND p_to
     AND NOT EXISTS (SELECT 1 FROM r n WHERE n.seq > r.seq AND l.entry_date BETWEEN n.d1 AND n.d2 AND (n.account IS NULL OR n.account = upper(btrim(l.account_code))))
$fn$;

-- the account an entry of the CPA names, as the ledger writes it: by its code or by its name
CREATE FUNCTION public.tfai_book_account_key(p_company uuid, p_account text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT lower(coalesce((SELECT m.account_code FROM public.tfai_coa_map(p_company) m WHERE lower(btrim(m.account_code)) = lower(btrim(p_account)) OR lower(btrim(m.account_name)) = lower(btrim(p_account))
                          ORDER BY lower(btrim(m.account_code)) = lower(btrim(p_account)) DESC, m.line_no LIMIT 1), btrim(p_account)))
$fn$;

-- Does this report of the ledger already hold this entry of the CPA? The answer decides whether the entry is added to the balances, so that it counts once, before and after
-- somebody entered it in the ledger (100,000 less 5,000 is 95,000 both times). In the order of their weight: the reference of the correction found by the comparison of the ledger;
-- the decision of a person; the rows of the general ledger by account, day and amount; the change of the trial balance from one report of that day to the next. What fits only in part, twice, or
-- with nothing to compare it to is UNCLEAR: a person decides, and the papers of the year wait. An equal row or an equal change counts as the entry by itself only when it came after the entry was
-- recorded: what the ledger held before may be another booking, so it is a proposal that a person confirms.
CREATE FUNCTION public.tfai_adjustment_place(p_company uuid, a public.tfai_cpa_adjustment, p_report uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_state text := public.tfai_cpa_adjustment_state_of(a);
  r public.tfai_ledger_report;
  per public.tfai_fiscal_period;
  v_place text;
  v_own boolean;  -- the decision is about this report
  v_known timestamptz := a.created_at;  -- the rows of the reports up to here are not the booking of this entry by themselves
  v_no boolean := false;  -- the newest decision says that the ledger did not hold the entry
  v_token text;
  v_keys text[];
  v_gl bigint;  -- the oldest of the newest reports that cover the day of the entry, one per account of the entry; none: NULL
  v_gl_at timestamptz;
  q record;
  t record;
  v_rows text;  -- what the general ledger says: IN, NONE, or why it is not clear
  v_sums text;  -- what the trial balances of that day say: IN, OUT, or why it is not clear; nothing to compare: NULL
  v_early boolean := false;  -- the balances moved by exactly these amounts before the entry was recorded
BEGIN
  IF a.kind = 'TAX_ONLY' THEN RETURN '{"place": "TAX_ONLY", "basis": "KIND"}'; END IF;
  IF v_state = 'VERIFIED_IN_LEDGER' THEN RETURN '{"place": "IN_LEDGER", "basis": "REFERENCE"}'; END IF;
  IF v_state <> 'IDENTIFIED' THEN RETURN jsonb_build_object('place', 'NONE', 'basis', v_state); END IF;
  SELECT * INTO r FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.id = p_report;
  IF NOT FOUND THEN RETURN '{"place": "NOT_IN_LEDGER", "basis": "NO_REPORT"}'; END IF;
  -- a decision holds for its report; what was found in the ledger once stays there in the reports after it, until a person says otherwise about a newer one
  SELECT d.place, d.report_id = r.id INTO v_place, v_own FROM public.tfai_adjustment_place d JOIN public.tfai_ledger_report x ON x.company_id = d.company_id AND x.id = d.report_id
   WHERE d.company_id = p_company AND d.adjustment_id = a.id AND x.seq <= r.seq
     AND NOT EXISTS (SELECT 1 FROM public.tfai_adjustment_place n WHERE n.company_id = d.company_id AND n.adjustment_id = d.adjustment_id AND n.report_id = d.report_id AND n.version_no > d.version_no)
   ORDER BY x.seq DESC LIMIT 1;
  IF v_own OR v_place = 'IN_LEDGER' THEN RETURN jsonb_build_object('place', v_place, 'basis', 'PERSON'); END IF;
  -- "not in the ledger" also answers what the equal rows up to that report are: another booking. Only a row that comes after them raises the question again
  SELECT d.place = 'NOT_IN_LEDGER', CASE WHEN d.place = 'NOT_IN_LEDGER' THEN greatest(a.created_at, x.imported_at) ELSE a.created_at END INTO v_no, v_known
    FROM public.tfai_adjustment_place d JOIN public.tfai_ledger_report x ON x.company_id = d.company_id AND x.id = d.report_id WHERE d.company_id = p_company AND d.adjustment_id = a.id
     AND NOT EXISTS (SELECT 1 FROM public.tfai_adjustment_place n WHERE n.company_id = d.company_id AND n.adjustment_id = d.adjustment_id AND n.report_id = d.report_id AND n.version_no > d.version_no)
   ORDER BY x.seq DESC LIMIT 1;
  v_no := coalesce(v_no, false);
  v_known := coalesce(v_known, a.created_at);
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = a.period_id;
  SELECT c.token INTO v_token FROM public.tfai_ledger_change_request c WHERE c.company_id = p_company AND c.id = a.change_request_id;
  SELECT array_agg(DISTINCT public.tfai_book_account_key(p_company, l ->> 'account')) INTO v_keys FROM jsonb_array_elements(a.lines) l;
  SELECT CASE WHEN bool_and(z.seq IS NOT NULL) THEN min(z.seq) END, min(z.at) INTO v_gl, v_gl_at FROM unnest(v_keys) k LEFT JOIN LATERAL (
    SELECT x.seq, x.imported_at AS at FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND a.entry_date BETWEEN coalesce(x.coverage_from, x.coverage_to, x.as_of) AND coalesce(x.coverage_to, x.as_of)
       AND (x.account_code IS NULL OR lower(btrim(x.account_code)) = k) ORDER BY x.seq DESC LIMIT 1) z ON true;
  IF v_gl IS NOT NULL THEN
    WITH g AS MATERIALIZED (SELECT lower(w.account) AS k, w.entry_date, w.debit, w.credit, v_token IS NOT NULL AND position(v_token IN w.description) > 0 AS marked
                              FROM public.tfai_book_wave(p_company, per.start_date, per.end_date) w WHERE lower(w.account) = ANY (v_keys)),
    l AS (SELECT public.tfai_book_account_key(p_company, x ->> 'account') AS k, (x ->> 'debit_minor')::bigint AS debit, (x ->> 'credit_minor')::bigint AS credit, count(*) AS n FROM jsonb_array_elements(a.lines) x GROUP BY 1, 2, 3),
    h AS (SELECT l.k, l.debit, (SELECT count(*) FROM g WHERE g.k = l.k AND g.entry_date = a.entry_date AND (g.debit, g.credit) = (l.debit, l.credit)) / l.n AS same,
                 (SELECT count(*) FROM g WHERE g.k = l.k AND (g.debit, g.credit) = (l.debit, l.credit)) / l.n AS any_day,
                 (SELECT count(*) FROM g WHERE g.k = l.k AND g.entry_date = a.entry_date AND (g.debit > 0) = (l.debit > 0)) / l.n AS side,
                 -- how many of the equal rows the report before did not have; no report of that day before: NULL
                 (SELECT ((SELECT count(*) FROM g WHERE g.k = l.k AND g.entry_date = a.entry_date AND (g.debit, g.credit) = (l.debit, l.credit)) - (SELECT count(*) FROM public.tfai_ledger_detail_line b
                            WHERE b.company_id = p_company AND b.report_id = o.id AND b.entry_date = a.entry_date AND lower(btrim(b.account_code)) = l.k AND (b.debit_minor, b.credit_minor) = (l.debit, l.credit))) / l.n
                    FROM public.tfai_ledger_report o WHERE o.company_id = p_company AND o.kind = 'GL_DETAIL' AND a.entry_date BETWEEN coalesce(o.coverage_from, o.coverage_to, o.as_of) AND coalesce(o.coverage_to, o.as_of)
                     AND (o.account_code IS NULL OR lower(btrim(o.account_code)) = l.k) AND o.imported_at <= v_known ORDER BY o.seq DESC LIMIT 1) AS added FROM l)
    SELECT min(h.same) AS same, max(h.same) AS some, min(h.any_day) AS any_day, min(h.side) AS side, min(h.added) AS added, bool_and(h.added IS NOT NULL) AS known, (SELECT count(*) FROM g WHERE g.marked) AS marked,
           (SELECT count(*) FROM g WHERE g.marked AND g.entry_date = a.entry_date AND EXISTS (SELECT 1 FROM l WHERE (l.k, l.debit, l.credit) = (g.k, g.debit, g.credit))) AS fits INTO q FROM h;
    v_rows := CASE WHEN q.marked > 0 AND q.fits = q.marked AND q.same >= 1 THEN 'IN' WHEN q.marked > 0 THEN 'AMOUNT_DIFFERS' WHEN q.same >= 1 AND q.known AND q.added < 1 AND v_no THEN 'NONE'
                   WHEN q.same > 1 THEN 'TWICE' WHEN q.same = 1 AND q.known AND q.added >= 1 THEN 'IN' WHEN q.same = 1 AND q.added < 1 THEN 'ROW_OLDER' WHEN q.same = 1 THEN 'ROW_AGE_UNKNOWN'
                   WHEN q.some >= 1 THEN 'PART' WHEN q.any_day >= 1 THEN 'OTHER_DAY' WHEN q.side >= 1 THEN 'AMOUNT_DIFFERS' ELSE 'NONE' END;
  END IF;
  IF r.kind = 'TRIAL_BALANCE' THEN  -- the reports of that day one after the other: what the accounts of the entry moved from each to the next
    FOR t IN SELECT z.seq, z.imported_at, z.place, bool_or(z.moved IS NULL) AS first, bool_and(z.moved = 0) AS none_moved, bool_and(z.moved = z.want) AS all_in, bool_and(z.moved = -z.want) AS all_out FROM (
        SELECT x.seq, x.imported_at, d.place, k.want, y.amount - lag(y.amount) OVER (PARTITION BY k.k ORDER BY x.seq) AS moved
          FROM public.tfai_ledger_report x
         CROSS JOIN (SELECT public.tfai_book_account_key(p_company, l ->> 'account') AS k, sum((l ->> 'debit_minor')::bigint - (l ->> 'credit_minor')::bigint) AS want FROM jsonb_array_elements(a.lines) l GROUP BY 1) k
         CROSS JOIN LATERAL (SELECT coalesce(sum(b.debit_minor - b.credit_minor), 0) AS amount FROM public.tfai_ledger_report_line b WHERE b.company_id = p_company AND b.report_id = x.id AND lower(btrim(b.account_code)) = k.k) y
          LEFT JOIN LATERAL (SELECT n.place FROM public.tfai_adjustment_place n WHERE n.company_id = p_company AND n.adjustment_id = a.id AND n.report_id = x.id ORDER BY n.version_no DESC LIMIT 1) d ON true
         WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of = r.as_of AND x.seq <= r.seq) z GROUP BY z.seq, z.imported_at, z.place ORDER BY z.seq LOOP
      v_sums := CASE WHEN t.place IS NOT NULL THEN CASE t.place WHEN 'IN_LEDGER' THEN 'IN' ELSE 'OUT' END
                     WHEN t.first THEN CASE WHEN t.imported_at <= a.created_at THEN 'OUT' END
                     WHEN t.none_moved THEN v_sums
                     WHEN t.all_in THEN CASE WHEN v_sums IN ('IN', 'TWICE', 'BALANCE_OLDER') THEN 'TWICE' WHEN t.imported_at <= a.created_at THEN 'BALANCE_OLDER' ELSE 'IN' END
                     WHEN t.all_out THEN CASE WHEN v_sums = 'TWICE' AND v_early THEN 'BALANCE_OLDER' WHEN v_sums = 'TWICE' THEN 'IN' ELSE 'OUT' END
                     WHEN t.imported_at <= a.created_at THEN v_sums  -- the work on the books before the CPA gave the entry
                     ELSE 'BALANCE_CHANGED' END;
      v_early := coalesce(v_sums = 'BALANCE_OLDER' OR (v_early AND v_sums = 'TWICE'), false);
    END LOOP;
  END IF;
  RETURN CASE
    WHEN v_rows NOT IN ('IN', 'NONE', 'ROW_AGE_UNKNOWN') THEN jsonb_build_object('place', 'UNCLEAR', 'basis', 'GENERAL_LEDGER', 'why', v_rows)
    WHEN v_sums = 'IN' THEN '{"place": "IN_LEDGER", "basis": "TRIAL_BALANCE"}'
    WHEN v_rows = 'ROW_AGE_UNKNOWN' THEN '{"place": "UNCLEAR", "basis": "GENERAL_LEDGER", "why": "ROW_AGE_UNKNOWN"}'
    WHEN v_rows = 'IN' AND (r.kind <> 'TRIAL_BALANCE' OR r.seq > v_gl OR r.imported_at > v_gl_at - interval '1 day') THEN '{"place": "IN_LEDGER", "basis": "GENERAL_LEDGER"}'  -- reports of one day are one batch
    WHEN v_rows = 'IN' THEN '{"place": "UNCLEAR", "basis": "TRIAL_BALANCE", "why": "REPORT_OLDER"}'
    WHEN v_rows = 'NONE' AND (r.kind <> 'TRIAL_BALANCE' OR v_gl > r.seq OR v_gl_at > r.imported_at - interval '1 day') THEN '{"place": "NOT_IN_LEDGER", "basis": "GENERAL_LEDGER"}'
    WHEN v_sums = 'OUT' OR (v_sums IS NULL AND v_rows = 'NONE') THEN '{"place": "NOT_IN_LEDGER", "basis": "TRIAL_BALANCE"}'
    WHEN v_sums IS NOT NULL THEN jsonb_build_object('place', 'UNCLEAR', 'basis', 'TRIAL_BALANCE', 'why', v_sums)
    ELSE '{"place": "UNCLEAR", "basis": "TRIAL_BALANCE", "why": "NOTHING_TO_COMPARE"}' END::jsonb;
END
$fn$;

-- a person says whether the report holds the entry
CREATE FUNCTION public.tfai_adjustment_place_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_cpa_adjustment;
  per public.tfai_fiscal_period;
  v_report uuid := public.tfai_uuid(p ->> 'report_id');
  v_reason text;
  v_was jsonb;
  v_no int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_reason := public.tfai_note_text(p, 'reason', 400);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p ->> 'place', '') NOT IN ('IN_LEDGER', 'NOT_IN_LEDGER') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "place"}'); END IF;
  SELECT * INTO a FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'adjustment_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "adjustment_id"}'; END IF;
  PERFORM 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.id = v_report AND r.kind IN ('TRIAL_BALANCE', 'GL_DETAIL');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "report_id"}'; END IF;
  IF a.kind <> 'BOOK' OR public.tfai_cpa_adjustment_state_of(a) <> 'IDENTIFIED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = a.period_id;
  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN
    RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period_end', per.end_date)::text;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  v_was := public.tfai_adjustment_place(p_company, a, v_report);
  IF v_was ->> 'place' = p ->> 'place' AND v_was ->> 'basis' = 'PERSON' THEN RETURN v_was || jsonb_build_object('adjustment_id', a.id, 'report_id', v_report, 'outcome', 'UNCHANGED'); END IF;
  SELECT coalesce(max(d.version_no), 0) + 1 INTO v_no FROM public.tfai_adjustment_place d WHERE d.company_id = p_company AND d.adjustment_id = a.id AND d.report_id = v_report;
  INSERT INTO public.tfai_adjustment_place (company_id, adjustment_id, report_id, version_no, place, reason, set_by_id, set_at)
  VALUES (p_company, a.id, v_report, v_no, p ->> 'place', v_reason, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'ADJUSTMENT_PLACE_SET', 'cpa_adjustment:' || a.id, jsonb_build_object('place', p ->> 'place', 'previous', v_was ->> 'place', 'report_id', v_report));
  RETURN jsonb_build_object('adjustment_id', a.id, 'report_id', v_report, 'place', p ->> 'place', 'basis', 'PERSON', 'outcome', 'RECORDED');
END
$fn$;
CREATE FUNCTION public.tfai_decision_subject_adjustment_place(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('adjustment_id', p ->> 'adjustment_id', 'report_id', p ->> 'report_id',
    'now', (SELECT public.tfai_adjustment_place(p_company, a, public.tfai_uuid(p ->> 'report_id')) FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(p ->> 'adjustment_id')))
$fn$;
CREATE FUNCTION public.tfai_tool_adjustment_place_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('adjustment_place_set', p);
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_adjustment_place_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the fiscal years whose books are kept here
CREATE FUNCTION public.tfai_book_years(p_company uuid) RETURNS TABLE (period_id uuid, start_date date, end_date date)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT f.id, f.start_date, f.end_date FROM public.tfai_book b JOIN public.tfai_fiscal_period f ON f.company_id = b.company_id AND f.id = b.period_id
   WHERE b.company_id = p_company AND b.source = 'OWN' AND f.status <> 'WITHDRAWN'
$fn$;
-- the accounts of the chart as the reports call them. An account that stands for one of the outside ledger keeps the name it has there: a year kept there and a year kept here go on in one report
CREATE FUNCTION public.tfai_book_accounts(p_company uuid) RETURNS TABLE (account_id uuid, account text, name text, type text, gifi_code text, role text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH m AS MATERIALIZED (SELECT DISTINCT ON (x.source_key) x.source_key, x.source_name, x.account_id FROM public.tfai_account_match x WHERE x.company_id = p_company ORDER BY x.source_key, x.version_no DESC)
  SELECT c.id, coalesce((SELECT btrim(m.source_name) FROM m WHERE m.account_id = c.id AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account o WHERE o.company_id = p_company AND o.id <> c.id AND lower(o.name) = m.source_key)
                          ORDER BY m.source_key = lower(c.name) DESC, m.source_key LIMIT 1), c.name),
         c.name, initcap(c.grp), c.gifi_code,
         CASE WHEN c.special IN ('BANK', 'CARD', 'CASH') THEN 'BANK' WHEN c.special IN ('RECEIVABLE', 'PAYABLE', 'TAX') THEN c.special WHEN c.special = 'PERSON' THEN 'SHAREHOLDER' WHEN c.special IN ('CLARIFY', 'RETAINED') THEN 'OTHER' END
    FROM public.tfai_chart_account c WHERE c.company_id = p_company
$fn$;
-- the chart of accounts the reports look an account up in: the one of the outside ledger, and for a company that keeps books here its own accounts too
CREATE FUNCTION public.tfai_account_map(p_company uuid)
  RETURNS TABLE (account_code text, account_name text, account_type text, active boolean, gifi_code text, gifi_basis text, line_no integer, report_id uuid)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH w AS MATERIALIZED (SELECT * FROM public.tfai_coa_map(p_company))
  SELECT w.* FROM w
  UNION ALL
  SELECT a.account, a.name, a.type, true, a.gifi_code, CASE WHEN a.gifi_code IS NOT NULL THEN 'CHART' END, (1000000 + row_number() OVER (ORDER BY a.account, a.account_id))::int, NULL::uuid
    FROM public.tfai_book_accounts(p_company) a
   WHERE EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) AND NOT EXISTS (SELECT 1 FROM w WHERE lower(btrim(w.account_code)) = lower(a.account))
$fn$;
-- the lines of the entries that count: the newest version of each, not cancelled, in the years whose books are kept here
CREATE FUNCTION public.tfai_book_own(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (period_id uuid, entry_date date, account_id uuid, description text, debit bigint, credit bigint, party text, entry_no bigint, version_no integer, line_no integer, kind text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT e.period_id, e.entry_date, l.account_id, coalesce(l.note, e.description), l.debit_minor, l.credit_minor, l.party, e.entry_no, e.version_no, l.line_no, e.kind
    FROM public.tfai_book_years(p_company) y JOIN public.tfai_entry e ON e.company_id = p_company AND e.period_id = y.period_id AND e.state = 'POSTED' AND e.entry_date BETWEEN p_from AND p_to
    JOIN public.tfai_entry_line l ON l.company_id = p_company AND l.entry_id = e.id
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)
$fn$;

-- every row of the books between two days, whatever the year is kept in: own entries (OWN), the rows of the outside ledger (WAVE), and the entries of the CPA that they do not hold yet (CPA)
CREATE FUNCTION public.tfai_book_row(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (period_id uuid, entry_date date, account_id uuid, account text, description text, debit bigint, credit bigint, party text, origin text, entry_no bigint, evidence jsonb)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH m AS MATERIALIZED (SELECT DISTINCT ON (x.source_key) x.source_key, x.account_id FROM public.tfai_account_match x WHERE x.company_id = p_company ORDER BY x.source_key, x.version_no DESC),
  f AS MATERIALIZED (SELECT y.id, y.start_date, y.end_date, b.source FROM public.tfai_fiscal_period y JOIN public.tfai_book b ON b.company_id = y.company_id AND b.period_id = y.id
                      WHERE y.company_id = p_company AND y.status <> 'WITHDRAWN' AND y.start_date <= p_to AND y.end_date >= p_from),
  a AS MATERIALIZED (
    SELECT x.id, x.period_id, x.entry_date, x.description, x.lines, x.source_id, public.tfai_adjustment_place(p_company, x, CASE WHEN f.source = 'WAVE' THEN
             (SELECT r.id FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND x.entry_date BETWEEN coalesce(r.coverage_from, r.coverage_to, r.as_of) AND coalesce(r.coverage_to, r.as_of)
               ORDER BY r.seq DESC LIMIT 1) END) ->> 'place' AS place
      FROM f JOIN public.tfai_cpa_adjustment x ON x.company_id = p_company AND x.period_id = f.id AND x.kind = 'BOOK' AND x.entry_date BETWEEN p_from AND p_to)
  SELECT b.period_id, b.entry_date, b.account_id, c.name, b.description, b.debit, b.credit, b.party, 'OWN', b.entry_no, jsonb_build_object('entry_no', b.entry_no, 'version_no', b.version_no, 'line_no', b.line_no, 'kind', b.kind)
    FROM public.tfai_book_own(p_company, p_from, p_to) b JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = b.account_id
  UNION ALL
  SELECT f.id, w.entry_date, m.account_id, w.account, w.description, w.debit, w.credit, NULL, 'WAVE', NULL, jsonb_build_object('report_id', w.report_id, 'source_id', w.source_id, 'row', w.source_row)
    FROM public.tfai_book_wave(p_company, p_from, p_to) w LEFT JOIN f ON w.entry_date BETWEEN f.start_date AND f.end_date LEFT JOIN m ON m.source_key = lower(w.account)
   WHERE f.source IS DISTINCT FROM 'OWN'
  UNION ALL
  SELECT a.period_id, a.entry_date, coalesce(m.account_id, c.id), l ->> 'account', a.description, coalesce((l ->> 'debit_minor')::bigint, 0), coalesce((l ->> 'credit_minor')::bigint, 0), NULL, 'CPA', NULL,
         jsonb_build_object('adjustment_id', a.id, 'source_id', a.source_id)
    FROM a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l
    LEFT JOIN m ON m.source_key = public.tfai_book_account_key(p_company, l ->> 'account')
    LEFT JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.state = 'ACTIVE' AND lower(c.name) = lower(btrim(l ->> 'account'))
   WHERE a.place = 'NOT_IN_LEDGER'
$fn$;

-- what a year opens with, account by account: [account_id, account, amount], debit less credit. A year opens with the balances the year before closed with, the entries of the CPA included, and
-- the result of that year in retained earnings; where no year before has rows, with the opening balances the ledger prints. The opening entry of a year comes on top of it. An account that
-- belongs to no group cannot be carried into the next year: its amount is NULL, not known, until a person says what it is.
CREATE FUNCTION public.tfai_book_carried(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_fiscal_period;
  v_open jsonb;
BEGIN
  -- what a person recorded as the opening of the year stands in place of what the year before closed with, never beside it
  IF EXISTS (SELECT 1 FROM public.tfai_book_own(p_company, per.start_date, per.end_date) o WHERE o.kind = 'OPENING' AND o.period_id = per.id) THEN RETURN '[]'::jsonb; END IF;
  b := public.tfai_fiscal_period_prior(p_company, per);
  IF b.id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_book_row(p_company, b.start_date, b.end_date)) THEN
    WITH x AS MATERIALIZED (SELECT * FROM public.tfai_book_balance(p_company, b.id))
    SELECT coalesce(jsonb_agg(jsonb_build_array(q.id, q.name, q.amount)), '[]'::jsonb) INTO v_open FROM (
      SELECT x.account_id AS id, x.account AS name, CASE WHEN x.grp IS NOT NULL THEN x.closing END AS amount FROM x WHERE x.grp IS NULL OR x.grp NOT IN ('INCOME', 'EXPENSE')
      UNION ALL
      SELECT (SELECT c.id FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.special = 'RETAINED' AND c.state = 'ACTIVE'), 'Retained earnings', CASE WHEN bool_and(x.closing IS NOT NULL) THEN sum(x.closing)::bigint END
        FROM x WHERE x.grp IN ('INCOME', 'EXPENSE') HAVING bool_or(x.closing IS NULL) OR sum(x.closing) <> 0) q;
  ELSE
    SELECT coalesce(jsonb_agg(jsonb_build_array(m.account_id, q.name, q.amount)), '[]'::jsonb) INTO v_open FROM (
      SELECT DISTINCT ON (lower(btrim(o.key))) btrim(o.key) AS name, o.value::bigint AS amount FROM public.tfai_ledger_report r CROSS JOIN LATERAL jsonb_each_text(r.openings) o
       WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.coverage_from = per.start_date
         AND EXISTS (SELECT 1 FROM public.tfai_book k WHERE k.company_id = p_company AND k.period_id = per.id AND k.source = 'WAVE') ORDER BY lower(btrim(o.key)), r.seq DESC) q
      LEFT JOIN LATERAL (SELECT x.account_id FROM public.tfai_account_match x WHERE x.company_id = p_company AND x.source_key = lower(q.name) ORDER BY x.version_no DESC LIMIT 1) m ON true;
  END IF;
  RETURN v_open;
END
$fn$;
-- the balances of a year, account by account: what it opened with, what moved, what the CPA adds, what it closes with (debit less credit). Opening and closing are NULL where they are not known.
CREATE FUNCTION public.tfai_book_balance(p_company uuid, p_period uuid)
  RETURNS TABLE (account_id uuid, account text, grp text, gifi_code text, opening bigint, moved bigint, adjusted bigint, closing bigint)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_open jsonb;
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period AND f.status <> 'WITHDRAWN';
  IF NOT FOUND THEN RETURN; END IF;
  v_open := public.tfai_book_carried(p_company, per);
  RETURN QUERY
  WITH z AS (
    SELECT public.tfai_uuid(o ->> 0) AS id, o ->> 1 AS name, (o ->> 2)::bigint AS opens, 0::bigint AS moves, 0::bigint AS adds FROM jsonb_array_elements(v_open) o
    UNION ALL
    SELECT w.account_id, w.account, CASE WHEN w.origin = 'OWN' AND w.kind = 'OPENING' THEN w.debit - w.credit ELSE 0 END, CASE WHEN w.origin = 'CPA' OR w.kind = 'OPENING' THEN 0 ELSE w.debit - w.credit END,
           CASE WHEN w.origin = 'CPA' THEN w.debit - w.credit ELSE 0 END
      FROM (SELECT r.*, coalesce(r.evidence ->> 'kind', '') AS kind FROM public.tfai_book_row(p_company, per.start_date, per.end_date) r) w)
  SELECT z.id, coalesce(max(c.name), min(z.name)), max(c.grp), max(c.gifi_code), CASE WHEN bool_and(z.opens IS NOT NULL) THEN sum(z.opens)::bigint END, sum(z.moves)::bigint, sum(z.adds)::bigint,
         CASE WHEN bool_and(z.opens IS NOT NULL) THEN sum(z.opens + z.moves + z.adds)::bigint END
    FROM z LEFT JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = z.id GROUP BY z.id, CASE WHEN z.id IS NULL THEN lower(z.name) END;
END
$fn$;

-- what an account opens a year with whose books are kept here; NULL: the chart has no such account, or its balance is not known
CREATE FUNCTION public.tfai_book_opening(p_company uuid, p_period uuid, p_account text) RETURNS bigint
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_ids uuid[] := ARRAY(SELECT a.account_id FROM public.tfai_book_accounts(p_company) a WHERE lower(btrim(p_account)) IN (lower(a.account), lower(a.name)));
  v bigint;
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period;
  IF NOT FOUND OR v_ids = '{}' THEN RETURN NULL; END IF;
  SELECT CASE WHEN count(*) FILTER (WHERE o ->> 2 IS NULL) = 0 THEN coalesce(sum((o ->> 2)::bigint), 0) END INTO v FROM jsonb_array_elements(public.tfai_book_carried(p_company, per)) o WHERE public.tfai_uuid(o ->> 0) = ANY (v_ids);
  RETURN v + coalesce((SELECT sum(b.debit - b.credit) FROM public.tfai_book_own(p_company, per.start_date, per.end_date) b WHERE b.kind = 'OPENING' AND b.account_id = ANY (v_ids)), 0);
END
$fn$;
-- the balance of an account on a day of the last year begun by then whose books are kept here, without the entries of the CPA; no row: not known
CREATE FUNCTION public.tfai_book_at(p_company uuid, p_account text, p_day date) RETURNS TABLE (day date, balance bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.day, (q.opens + coalesce((SELECT sum(b.debit - b.credit) FROM public.tfai_book_own(p_company, q.start_date, q.day) b JOIN public.tfai_book_accounts(p_company) a ON a.account_id = b.account_id
                                      WHERE b.kind <> 'OPENING' AND lower(btrim(p_account)) IN (lower(a.account), lower(a.name))), 0))::bigint
    FROM (SELECT y.start_date, least(p_day, y.end_date) AS day, public.tfai_book_opening(p_company, y.period_id, p_account) AS opens
            FROM (SELECT * FROM public.tfai_book_years(p_company) x WHERE x.start_date <= p_day ORDER BY x.start_date DESC LIMIT 1) y) q WHERE q.opens IS NOT NULL
$fn$;
-- the trial balance of a year whose books are kept here, in the form the papers read (tfai_tax_tb): the entries of the year, and beside them the entries of the CPA
CREATE FUNCTION public.tfai_book_tb(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH b AS MATERIALIZED (SELECT x.* FROM public.tfai_book_balance(p_company, per.id) x WHERE x.opening IS DISTINCT FROM 0 OR x.moved <> 0 OR x.adjusted <> 0),
  -- entries of the CPA alone are no trial balance: they correct one, here as for a year of the outside ledger
  q AS MATERIALIZED (
    SELECT coalesce(a.account, b.account) AS account, coalesce(a.name, b.account) AS name, coalesce(a.type, '') AS type, b.gifi_code AS gifi, b.opening IS NULL AS open, coalesce(b.opening, 0) + b.moved AS amount, b.adjusted,
           array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], b.grp) AS n
      FROM b LEFT JOIN public.tfai_book_accounts(p_company) a ON a.account_id = b.account_id
     WHERE EXISTS (SELECT 1 FROM b x WHERE x.opening IS DISTINCT FROM 0 OR x.moved <> 0))
  SELECT jsonb_build_object('state', CASE WHEN NOT EXISTS (SELECT 1 FROM q) THEN 'NO_TRIAL_BALANCE' WHEN per.end_date >= public.tfai_today() THEN 'YEAR_RUNNING' WHEN EXISTS (SELECT 1 FROM q WHERE q.open) THEN 'OPENING_OPEN' ELSE 'OK' END,
    'day', per.end_date, 'source_id', NULL, 'report_id', NULL, 'book', 'OWN',
    'rows', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', q.account, 'name', q.name, 'type', q.type, 'gifi', q.gifi, 'basis', CASE WHEN q.gifi IS NOT NULL THEN 'CHART' END, 'debit', greatest(q.amount, 0), 'credit', greatest(-q.amount, 0),
               'adjusted', q.adjusted, 'balance', q.amount + q.adjusted, 'side', public.tfai_tax_side(q.gifi, q.type)) ORDER BY q.n NULLS LAST, q.gifi NULLS LAST, q.account), '[]'::jsonb) FROM q),
    'unclear', '[]'::jsonb, 'debit', (SELECT coalesce(sum(greatest(q.amount, 0)), 0)::bigint FROM q), 'credit', (SELECT coalesce(sum(greatest(-q.amount, 0)), 0)::bigint FROM q))
$fn$;

-- ---------------------------------------------------------------------------- 4. a report over closed and open years
-- the last run of open days of a general ledger that also covers a closed year, with the opening balances of its first day worked out from the rows before it (R-074).
-- NULL: nothing to leave out, or no day is open, and then the report is refused as a whole. A row is {n, row, date, account, text, dr, cr, bal}
CREATE FUNCTION public.tfai_ledger_open_days(p_company uuid, p_from date, p_to date, p_rows jsonb, p_opens jsonb, p_sides jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from date;
  v_to date := p_to;
  v_end date;
BEGIN
  IF p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN RETURN NULL; END IF;
  LOOP
    v_end := public.tfai_year_locked(p_company, v_to);
    EXIT WHEN v_end IS NULL;
    SELECT l.year_start - 1 INTO v_to FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.year_end = v_end ORDER BY l.id DESC LIMIT 1;
    IF v_to < p_from THEN RETURN NULL; END IF;
  END LOOP;
  SELECT max(q.year_end) + 1 INTO v_from FROM (SELECT DISTINCT ON (l.year_end) l.year_end, l.act FROM public.tfai_year_lock l WHERE l.company_id = p_company ORDER BY l.year_end, l.id DESC) q
   WHERE q.act = 'LOCK' AND q.year_end BETWEEN p_from AND v_to;
  v_from := coalesce(v_from, p_from);
  IF (v_from, v_to) = (p_from, p_to) THEN RETURN NULL; END IF;
  RETURN (
    WITH x AS MATERIALIZED (SELECT r, (r ->> 'date')::date AS day, r ->> 'account' AS account, (r ->> 'dr')::bigint - (r ->> 'cr')::bigint AS moved FROM jsonb_array_elements(p_rows) r),
    b AS (SELECT x.account, sum(x.moved)::bigint AS moved FROM x WHERE x.day < v_from GROUP BY 1),
    o AS (  -- the balance as it is printed, as debit less credit; the side is unknown: only a balance of zero is known
      SELECT coalesce(e.key, b.account) AS account, coalesce(b.moved, 0) AS moved,
             CASE WHEN e.value = '0'::jsonb THEN 0 WHEN jsonb_typeof(e.value) = 'number' THEN CASE p_sides ->> e.key WHEN 'DEBIT' THEN (e.value #>> '{}')::bigint WHEN 'CREDIT' THEN -(e.value #>> '{}')::bigint END END AS opens
        FROM jsonb_each(coalesce(p_opens, '{}'::jsonb)) e FULL JOIN b ON b.account = e.key)
    SELECT jsonb_build_object('from', v_from, 'to', v_to,
      'rows', (SELECT coalesce(jsonb_agg(x.r ORDER BY (x.r ->> 'n')::int), '[]'::jsonb) FROM x WHERE x.day BETWEEN v_from AND v_to),
      'openings', (SELECT coalesce(jsonb_object_agg(o.account, o.opens + o.moved), '{}'::jsonb) FROM o),
      'before', (SELECT coalesce(sum(b.moved), 0)::bigint FROM b), 'after', (SELECT coalesce(sum(x.moved), 0)::bigint FROM x WHERE x.day > v_to),
      'left_out', jsonb_build_object('reason', 'YEAR_CLOSED', 'from', p_from, 'to', p_to, 'parts', (
        SELECT jsonb_agg(jsonb_build_object('from', q.f, 'to', q.t, 'rows', (SELECT count(*) FROM x WHERE x.day BETWEEN q.f AND q.t)) ORDER BY q.f)
          FROM (VALUES (p_from, v_from - 1), (v_to + 1, p_to)) q (f, t) WHERE q.f <= q.t))));
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
