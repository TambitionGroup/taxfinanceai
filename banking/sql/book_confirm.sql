-- The confirmation of bank and card lines (R-107, R-178, R-180; TFAI-NVR-002 OD-161): what waits, one press for exactly the lines that were shown, and a correction beside the original.
-- The owner or the CPA of the company confirms, in the web app; an AI, a client and a person without that right are refused, and the refusal is on record.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- why a statement cannot be confirmed yet: its lines do not add up to its balance, or a check of it is open. NULL: it can
CREATE FUNCTION public.tfai_statement_wait(p_company uuid, p_statement uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN s.balance_state <> 'BALANCED' THEN 'BALANCE_MISMATCH' ELSE (
           SELECT e.code FROM public.tfai_exception e WHERE e.company_id = p_company AND e.subject_type = 'STATEMENT' AND e.subject_id = s.id AND e.status = 'OPEN'
              AND e.code IN ('BALANCE_MISMATCH', 'BALANCE_FAILED', 'CONTINUITY_GAP', 'STATEMENT_CHANGED', 'STATEMENT_OVERLAP', 'COVERAGE_OVERLAP') ORDER BY e.raised_at, e.id LIMIT 1) END
    FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = p_statement
$fn$;

-- the lines as the list shows them. "mark" names the line, its version and the version of what it is for; the confirmation sends the marks back
CREATE FUNCTION public.tfai_line_confirm_rows(p_company uuid, p_from date, p_to date, p_account uuid, p_statement uuid, p_lines uuid[] DEFAULT NULL)
  RETURNS TABLE (statement_id uuid, line_id uuid, line_no integer, account_id uuid, posted_on date, description text, in_minor bigint, out_minor bigint, currency text, class text, class_basis text, version_no integer,
                 class_version integer, confirmation_id uuid)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT t.statement_id, t.id, t.line_no, t.account_id, t.posted_on, t.description, CASE WHEN public.tfai_line_out(a.kind, t.effect) THEN 0 ELSE t.amount_minor END, CASE WHEN public.tfai_line_out(a.kind, t.effect) THEN t.amount_minor ELSE 0 END,
         t.currency, coalesce(c.class, 'UNRESOLVED'), coalesce(c.basis, 'NONE'), t.version_no, coalesce(c.version_no, 0), i.confirmation_id
    FROM public.tfai_txn_line t JOIN public.tfai_account a ON a.company_id = t.company_id AND a.id = t.account_id
    LEFT JOIN LATERAL (SELECT x.class, x.basis, x.version_no FROM public.tfai_line_class x WHERE x.company_id = t.company_id AND x.line_id = t.id ORDER BY x.version_no DESC LIMIT 1) c ON true
    LEFT JOIN public.tfai_line_confirmation_item i ON i.company_id = t.company_id AND i.line_id = t.id AND i.line_version = t.version_no
   WHERE t.company_id = p_company AND t.duplicate_of_id IS NULL AND t.posted_on BETWEEN coalesce(p_from, '-infinity') AND coalesce(p_to, 'infinity')
     AND (p_account IS NULL OR t.account_id = p_account) AND (p_statement IS NULL OR t.statement_id = p_statement) AND (p_lines IS NULL OR t.id = ANY (p_lines))
$fn$;

CREATE FUNCTION public.tfai_line_confirm_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_from date := public.tfai_iso_date(p ->> 'from');
  v_to date := public.tfai_iso_date(p ->> 'to');
  v_account uuid := public.tfai_uuid(p ->> 'account_id');
  v_statement uuid := public.tfai_uuid(p ->> 'statement_id');
  v_line uuid := public.tfai_uuid(p ->> 'line_id');
  v_all boolean := coalesce(p ->> 'state', 'WAITING') = 'ALL';
  v_last date;
  v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF coalesce(p ->> 'state', 'WAITING') NOT IN ('WAITING', 'ALL') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state"}'); END IF;
  IF (p ? 'from' AND v_from IS NULL) OR (p ? 'to' AND v_to IS NULL) OR v_from > v_to THEN PERFORM public.tfai_refuse('E-INPUT-PERIOD', '{"field": "from"}'); END IF;
  IF p ? 'line_id' THEN  -- one line with everything it said and everybody who confirmed it
    SELECT jsonb_build_object('line_id', t.id, 'statement_id', t.statement_id, 'line_no', t.line_no, 'versions',
             (SELECT jsonb_agg(z ORDER BY (z ->> 'version_no')::int DESC) FROM (
                SELECT jsonb_strip_nulls(v0.content || jsonb_build_object('version_no', v0.version_no, 'replaced_by_id', v0.replaced_by_id, 'replaced_at', v0.replaced_at, 'reason', v0.reason, 'confirmation', public.tfai_line_confirmation_json(p_company, t.id, v0.version_no))) AS z
                  FROM public.tfai_txn_line_version v0 WHERE v0.company_id = p_company AND v0.line_id = t.id
                UNION ALL
                SELECT jsonb_strip_nulls(public.tfai_txn_line_content(t) || jsonb_build_object('version_no', t.version_no, 'confirmation', public.tfai_line_confirmation_json(p_company, t.id, t.version_no)))) q)) INTO v
      FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = v_line;
    IF v IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "line_id"}'; END IF;
    RETURN v;
  END IF;
  IF p ? 'period_id' THEN
    SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = public.tfai_uuid(p ->> 'period_id') AND f.status <> 'WITHDRAWN';
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_id"}'; END IF;
    v_from := greatest(v_from, per.start_date); v_to := least(v_to, per.end_date);
  END IF;
  WITH r AS MATERIALIZED (SELECT * FROM public.tfai_line_confirm_rows(p_company, v_from, v_to, v_account, v_statement)),
  s AS MATERIALIZED (
    SELECT x.id, x.account_id, x.source_id, x.period_start, x.period_end, x.opening_minor, x.closing_minor, x.currency, public.tfai_statement_wait(p_company, x.id) AS wait
      FROM public.tfai_statement x WHERE x.company_id = p_company AND x.period_start <= coalesce(v_to, 'infinity') AND x.period_end >= coalesce(v_from, '-infinity') AND (v_account IS NULL OR x.account_id = v_account)
       AND (v_statement IS NULL OR x.id = v_statement)),
  g AS MATERIALIZED (  -- the lines shown, statement after statement; not more than 5,000 at once, and the answer says when there are more
    SELECT r.*, row_number() OVER (ORDER BY s.account_id, s.period_start, s.id, r.line_no) AS n FROM r JOIN s ON s.id = r.statement_id AND s.wait IS NULL
     WHERE (v_all OR r.confirmation_id IS NULL)),
  w AS (SELECT r.account_id, r.currency, count(DISTINCT r.statement_id) AS statements, count(*) AS lines, sum(r.in_minor)::bigint AS in_minor, sum(r.out_minor)::bigint AS out_minor, count(*) FILTER (WHERE r.class = 'UNRESOLVED') AS open
          FROM g r WHERE r.confirmation_id IS NULL AND r.n <= 5000 GROUP BY 1, 2)
  SELECT jsonb_build_object(
    -- what the press will confirm, account by account
    'waiting', (SELECT coalesce(jsonb_agg(jsonb_build_object('account_id', w.account_id, 'account', a.display_name, 'kind', a.kind, 'currency', w.currency, 'statements', w.statements, 'lines', w.lines, 'in_minor', w.in_minor,
                                                            'out_minor', w.out_minor, 'to_clarify', w.open) ORDER BY lower(a.display_name), a.id), '[]'::jsonb)
                  FROM w JOIN public.tfai_account a ON a.company_id = p_company AND a.id = w.account_id),
    'statements', (SELECT coalesce(jsonb_agg(jsonb_build_object('statement_id', s.id, 'account_id', s.account_id, 'source_id', s.source_id, 'from', s.period_start, 'to', s.period_end, 'currency', s.currency, 'opening_minor', s.opening_minor,
                       'closing_minor', s.closing_minor, 'in_minor', z.in_minor, 'out_minor', z.out_minor, 'lines', z.lines, 'waiting', z.waiting) ORDER BY s.account_id, s.period_start, s.id), '[]'::jsonb)
                     FROM s CROSS JOIN LATERAL (SELECT coalesce(sum(r.in_minor), 0)::bigint AS in_minor, coalesce(sum(r.out_minor), 0)::bigint AS out_minor, count(*) AS lines, count(*) FILTER (WHERE r.confirmation_id IS NULL) AS waiting
                                                  FROM r WHERE r.statement_id = s.id) z WHERE s.wait IS NULL),
    'lines', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line_id', g.line_id, 'statement_id', g.statement_id, 'line_no', g.line_no, 'date', g.posted_on, 'description', g.description, 'in_minor', nullif(g.in_minor, 0),
                        'out_minor', nullif(g.out_minor, 0), 'currency', g.currency, 'class', g.class, 'class_basis', g.class_basis, 'mark', g.line_no || '.' || g.version_no || '.' || g.class_version, 'corrected', CASE WHEN g.version_no > 1 THEN true END,
                        'confirmation', CASE WHEN g.confirmation_id IS NOT NULL THEN public.tfai_line_confirmation_json(p_company, g.line_id, g.version_no) END)) ORDER BY g.n), '[]'::jsonb) FROM g WHERE g.n <= 5000),
    'more', EXISTS (SELECT 1 FROM g WHERE g.n > 5000),
    -- what stays out, with its reason
    'failed', (SELECT coalesce(jsonb_agg(jsonb_build_object('statement_id', s.id, 'account_id', s.account_id, 'source_id', s.source_id, 'from', s.period_start, 'to', s.period_end, 'reason', s.wait) ORDER BY s.account_id, s.period_start, s.id), '[]'::jsonb)
                 FROM s WHERE s.wait IS NOT NULL)) INTO v;
  -- days of the year that no statement of an account covers
  v_last := least(v_to, public.tfai_today());
  RETURN v || jsonb_build_object('missing', CASE WHEN v_from IS NULL OR v_to IS NULL OR v_statement IS NOT NULL THEN '[]'::jsonb ELSE (
    WITH c AS (SELECT x.account_id, x.period_start AS f, x.period_end AS t FROM public.tfai_statement x WHERE x.company_id = p_company AND (v_account IS NULL OR x.account_id = v_account) AND x.period_start <= v_last AND x.period_end >= v_from),
    k AS (SELECT c.account_id, coalesce(max(c.t) OVER (PARTITION BY c.account_id ORDER BY c.f, c.t ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), v_from - 1) + 1 AS f, c.f - 1 AS t FROM c
          UNION ALL SELECT c.account_id, max(c.t) + 1, v_last FROM c GROUP BY 1)
    SELECT coalesce(jsonb_agg(jsonb_build_object('account_id', k.account_id, 'account', a.display_name, 'from', k.f, 'to', k.t) ORDER BY lower(a.display_name), k.f), '[]'::jsonb)
      FROM k JOIN public.tfai_account a ON a.company_id = p_company AND a.id = k.account_id WHERE k.f <= k.t) END);
END
$fn$;
CREATE FUNCTION public.tfai_txn_line_content(t public.tfai_txn_line) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('date', t.posted_on, 'effect', t.effect, 'amount_minor', t.amount_minor, 'currency', t.currency, 'description', t.description, 'external_ref', t.external_ref) $fn$;
CREATE FUNCTION public.tfai_line_confirmation_json(p_company uuid, p_line uuid, p_version integer) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('basis', c.basis, 'by_id', c.confirmed_by_id, 'by', nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), 'at', c.confirmed_at))
    FROM public.tfai_line_confirmation_item i JOIN public.tfai_line_confirmation c ON c.company_id = i.company_id AND c.id = i.confirmation_id LEFT JOIN public.auth_user u ON u.id = c.confirmed_by_id
   WHERE i.company_id = p_company AND i.line_id = p_line AND i.line_version = p_version
$fn$;
CREATE FUNCTION public.tfai_tool_line_confirm_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_line_confirm_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- one confirmation for the lines given; the caller has looked at them and holds the lock of the lines
CREATE FUNCTION public.tfai_line_confirm_write(p_company uuid, p_user bigint, p_basis text, p_lines uuid[]) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.tfai_line_confirmation (company_id, basis, statements, lines, shown, confirmed_by_id, confirmed_at)
  SELECT p_company, p_basis, count(DISTINCT r.statement_id), count(*),
         (SELECT jsonb_agg(z ORDER BY z ->> 'account_id') FROM (SELECT jsonb_build_object('account_id', q.account_id, 'currency', q.currency, 'lines', count(*), 'in_minor', sum(q.in_minor)::bigint, 'out_minor', sum(q.out_minor)::bigint) AS z
            FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL, p_lines) q GROUP BY q.account_id, q.currency) y), p_user, public.tfai_clock()
    FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL, p_lines) r
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_line_confirmation_item (company_id, line_id, line_version, confirmation_id, class, class_version)
  SELECT p_company, r.line_id, r.version_no, v_id, r.class, r.class_version FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL, p_lines) r;
  RETURN v_id;
END
$fn$;

-- the press: p statements [{statement_id, lines "1.1.2 2.1.0 ..."}], the marks of the lines that were shown. One mark that is no longer right: nothing is confirmed and the lines are named.
-- Lines that are confirmed already stay as they are, so a second press and a second device change nothing.
CREATE FUNCTION public.tfai_line_confirm_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_statements jsonb := p -> 'statements';
  v_ids uuid[];
  v_all uuid[];
  v_new uuid[];
  v_bad jsonb;
  v_n int;
  v_wait record;
  v_id uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(v_statements) IS DISTINCT FROM 'array' OR jsonb_array_length(v_statements) NOT BETWEEN 1 AND 1000 OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_statements) s
      WHERE jsonb_typeof(s) <> 'object' OR public.tfai_uuid(s ->> 'statement_id') IS NULL OR coalesce(s ->> 'lines', '') !~ '^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}( [0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})*$') THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "statements"}');
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- nobody classifies, corrects or confirms a line of the company meanwhile
  SELECT array_agg(DISTINCT s.id) INTO v_ids FROM jsonb_array_elements(v_statements) q JOIN public.tfai_statement s ON s.company_id = p_company AND s.id = public.tfai_uuid(q ->> 'statement_id');
  IF v_ids IS NULL OR cardinality(v_ids) <> jsonb_array_length(v_statements) THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "statement_id"}'; END IF;
  SELECT s.id AS statement_id, public.tfai_statement_wait(p_company, s.id) AS reason INTO v_wait FROM public.tfai_statement s
   WHERE s.company_id = p_company AND s.id = ANY (v_ids) AND public.tfai_statement_wait(p_company, s.id) IS NOT NULL ORDER BY s.period_start, s.id LIMIT 1;
  IF FOUND THEN PERFORM public.tfai_refuse('E-STATEMENT-CHECK', jsonb_build_object('reason', v_wait.reason, 'items', jsonb_build_array(v_wait.statement_id))); END IF;
  WITH m AS MATERIALIZED (SELECT public.tfai_uuid(q ->> 'statement_id') AS sid, split_part(k, '.', 1)::int AS line_no, split_part(k, '.', 2)::int AS v, split_part(k, '.', 3)::int AS c
                            FROM jsonb_array_elements(v_statements) q CROSS JOIN LATERAL regexp_split_to_table(q ->> 'lines', ' ') k),
  r AS MATERIALIZED (SELECT * FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL) x WHERE x.statement_id = ANY (v_ids)),
  j AS (SELECT m.sid, m.line_no, r.line_id, r.confirmation_id, r.line_id IS NOT NULL AND (r.version_no, r.class_version) = (m.v, m.c) AS same FROM m LEFT JOIN r ON r.statement_id = m.sid AND r.line_no = m.line_no)
  SELECT count(*), array_agg(j.line_id), array_agg(j.line_id) FILTER (WHERE j.confirmation_id IS NULL),
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object('statement_id', j.sid, 'line_no', j.line_no, 'line_id', j.line_id)) ORDER BY j.sid, j.line_no) FILTER (WHERE NOT j.same) INTO v_n, v_all, v_new, v_bad FROM j;
  IF v_bad IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-LINE-CHANGED', jsonb_build_object('items', (SELECT jsonb_agg(z) FROM (SELECT z FROM jsonb_array_elements(v_bad) z LIMIT 50) q), 'max', jsonb_array_length(v_bad)));
  END IF;
  IF v_n <> (SELECT count(DISTINCT x) FROM unnest(v_all) x) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "statements", "rule": "TWICE"}'); END IF;
  IF v_new IS NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'lines', 0, 'already', v_n); END IF;
  v_id := public.tfai_line_confirm_write(p_company, p_user, 'PERSON', v_new);
  PERFORM public.tfai_audit(p_company, p_user, 'LINES_CONFIRMED', 'line_confirmation:' || v_id, jsonb_build_object('lines', cardinality(v_new), 'statements', cardinality(v_ids)));
  RETURN (SELECT jsonb_build_object('outcome', 'RECORDED', 'confirmation_id', c.id, 'lines', c.lines, 'statements', c.statements, 'already', v_n - c.lines, 'accounts', c.shown, 'confirmed_at', c.confirmed_at,
                                    'to_clarify', (SELECT count(*) FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.confirmation_id = c.id AND i.class = 'UNRESOLVED'))
            FROM public.tfai_line_confirmation c WHERE c.company_id = p_company AND c.id = v_id);
END
$fn$;
CREATE FUNCTION public.tfai_tool_line_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  -- not even as a proposal: a confirmation that an AI prepared would be one press for lines nobody looked at
  IF session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_line_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the CPA or the owner says what a line is for: that press is its confirmation, where the statement allows it
CREATE FUNCTION public.tfai_line_confirm_by_class(p_company uuid, p_user bigint, p_line uuid) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_txn_line;
BEGIN
  IF session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN RETURN; END IF;
  SELECT * INTO t FROM public.tfai_txn_line x WHERE x.company_id = p_company AND x.id = p_line;
  IF t.duplicate_of_id IS NOT NULL OR NOT public.tfai_line_confirm_right(p_company, p_user) OR public.tfai_statement_wait(p_company, t.statement_id) IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = p_line AND i.line_version = t.version_no) THEN RETURN; END IF;
  PERFORM public.tfai_line_confirm_write(p_company, p_user, 'CLASS', ARRAY[p_line]);
END
$fn$;

-- what rests on a line and would no longer be right with another amount, direction or day
CREATE FUNCTION public.tfai_line_used(p_company uuid, p_line uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = p_line AND (t.match_state <> 'UNMATCHED' OR t.economic_event_id IS NOT NULL)) THEN 'MATCHED'
              WHEN EXISTS (SELECT 1 FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = p_line::text) THEN 'BOOKED'
              WHEN EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.line_id = p_line AND y.withdrawn_at IS NULL) THEN 'PAYROLL'
              WHEN EXISTS (SELECT 1 FROM public.tfai_gst_event g WHERE g.company_id = p_company AND g.line_id = p_line AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_event v WHERE v.void_id = g.id)) THEN 'GST'
              WHEN EXISTS (SELECT 1 FROM public.tfai_line_fx f WHERE f.company_id = p_company AND f.line_id = p_line) THEN 'EXCHANGE_RATE'
              WHEN EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class d WHERE d.company_id = p_company AND d.line_id = p_line
                              AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class n WHERE n.company_id = d.company_id AND n.document_id = d.document_id AND n.version_no > d.version_no)) THEN 'SUPPLIER_DOCUMENT' END
$fn$;

-- a reading that was wrong, corrected beside the original: p statement_id, reason, lines [{line_no, version_no, date, amount, direction IN | OUT, description}]. Every wrong line of a statement goes in
-- one call: a statement that adds up never stops adding up through a correction. What each line said before is kept, the statement is checked again, and only the corrected lines wait again.
CREATE FUNCTION public.tfai_line_correct_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  st public.tfai_statement;
  o public.tfai_txn_line;
  n public.tfai_txn_line;
  v_kind text;
  v_reason text := public.tfai_note_text(p, 'reason', 400);
  q jsonb;
  v_used text;
  v_delta bigint := 0;
  v_ids uuid[] := '{}';
  v_end date;
  e record;
  v_chk jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
  IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'lines') NOT BETWEEN 1 AND 500 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));
  SELECT * INTO st FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(p ->> 'statement_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "statement_id"}'; END IF;
  v_kind := (SELECT a.kind FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = st.account_id);
  FOR q IN SELECT z FROM jsonb_array_elements(p -> 'lines') z LOOP
    IF jsonb_typeof(q) <> 'object' OR q - ARRAY['line_no', 'version_no', 'date', 'amount', 'direction', 'description'] <> '{}'::jsonb OR coalesce(q ->> 'line_no', '') !~ '^[0-9]{1,9}$' OR coalesce(q ->> 'version_no', '') !~ '^[0-9]{1,9}$' THEN
      PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines"}');
    END IF;
    SELECT * INTO o FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = st.id AND t.line_no = (q ->> 'line_no')::int FOR UPDATE;
    IF NOT FOUND OR o.version_no <> (q ->> 'version_no')::int THEN  -- also a line named twice in one call
      PERFORM public.tfai_refuse('E-LINE-CHANGED', jsonb_build_object('row', (q ->> 'line_no')::int));
    END IF;
    n := o;
    IF q ? 'date' THEN n.posted_on := public.tfai_iso_date(q ->> 'date'); END IF;
    IF n.posted_on IS NULL OR n.posted_on NOT BETWEEN st.period_start AND st.period_end THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('row', o.line_no, 'field', 'date')); END IF;
    IF q ? 'amount' THEN n.amount_minor := public.tfai_parse_minor(q ->> 'amount', st.currency); END IF;
    IF n.amount_minor <= 0 THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', jsonb_build_object('row', o.line_no, 'field', 'amount')); END IF;
    IF q ? 'direction' THEN
      IF q ->> 'direction' NOT IN ('IN', 'OUT') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('row', o.line_no, 'field', 'direction')); END IF;
      n.effect := CASE WHEN public.tfai_line_out(v_kind, 'INCREASE') = (q ->> 'direction' = 'OUT') THEN 'INCREASE' ELSE 'DECREASE' END;
    END IF;
    IF q ? 'description' THEN n.description := left(public.tfai_mask_digits(public.tfai_note_text(q, 'description', 500)), 500); END IF;
    CONTINUE WHEN (n.posted_on, n.amount_minor, n.effect, n.description) = (o.posted_on, o.amount_minor, o.effect, o.description);
    IF (n.posted_on, n.amount_minor, n.effect) <> (o.posted_on, o.amount_minor, o.effect) THEN
      v_used := public.tfai_line_used(p_company, o.id);
      IF v_used IS NOT NULL THEN PERFORM public.tfai_refuse('E-LINE-USED', jsonb_build_object('row', o.line_no, 'reason', v_used)); END IF;
    END IF;
    v_end := coalesce(public.tfai_year_locked(p_company, o.posted_on), public.tfai_year_locked(p_company, n.posted_on));
    IF v_end IS NOT NULL THEN RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('year', extract(year FROM v_end)::int, 'period_end', v_end)::text; END IF;
    INSERT INTO public.tfai_txn_line_version (company_id, line_id, version_no, content, replaced_by_id, replaced_at, reason)
    VALUES (p_company, o.id, o.version_no, public.tfai_txn_line_content(o), p_user, public.tfai_clock(), v_reason);
    UPDATE public.tfai_txn_line SET posted_on = n.posted_on, effect = n.effect, amount_minor = n.amount_minor, description = n.description, version_no = o.version_no + 1 WHERE company_id = p_company AND id = o.id;
    v_delta := v_delta + CASE n.effect WHEN 'INCREASE' THEN n.amount_minor ELSE -n.amount_minor END - CASE o.effect WHEN 'INCREASE' THEN o.amount_minor ELSE -o.amount_minor END;
    v_ids := v_ids || o.id;
  END LOOP;
  IF v_ids = '{}' THEN RETURN jsonb_build_object('statement_id', st.id, 'outcome', 'UNCHANGED'); END IF;
  IF st.balance_state = 'BALANCED' AND v_delta <> 0 THEN
    PERFORM public.tfai_refuse('E-STATEMENT-CHECK', jsonb_build_object('reason', 'BALANCE_MISMATCH', 'items', jsonb_build_array(st.id)));
  END IF;
  IF v_delta <> 0 THEN
    UPDATE public.tfai_statement SET computed_closing_minor = st.computed_closing_minor + v_delta, balance_state = CASE WHEN st.computed_closing_minor + v_delta = st.closing_minor THEN 'BALANCED' ELSE 'BALANCE_FAILED' END
     WHERE company_id = p_company AND id = st.id RETURNING * INTO st;
    IF st.balance_state = 'BALANCED' THEN  -- what the import found is put right
      FOR e IN SELECT x.id FROM public.tfai_exception x WHERE x.company_id = p_company AND x.subject_type = 'STATEMENT' AND x.subject_id = st.id AND x.status = 'OPEN' AND x.code IN ('BALANCE_MISMATCH', 'BALANCE_FAILED')
                  AND x.evidence_refs ->> 'check' IS DISTINCT FROM 'PERIOD' ORDER BY x.raised_at, x.id LOOP
        PERFORM public.tfai_exc_resolve_system(p_company, e.id, p_user, 'CORRECTED_BESIDE_ORIGINAL', 'statement ' || st.id);
      END LOOP;
    END IF;
  END IF;
  v_chk := public.tfai_statement_verify_do(p_company, st.id, true);
  FOR o IN SELECT * FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_ids) ORDER BY t.line_no LOOP
    PERFORM public.tfai_line_class_apply(p_company, p_user, o.id);  -- the rules look at the corrected text; what a person decided stays
    PERFORM public.tfai_dep_propagate(p_company, 'TXN_LINE', o.id);
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'STATEMENT_LINES_CORRECTED', 'statement:' || st.id, jsonb_build_object('lines', cardinality(v_ids), 'balance_state', st.balance_state));
  RETURN jsonb_build_object('statement_id', st.id, 'outcome', 'RECORDED', 'lines', cardinality(v_ids), 'balance_state', st.balance_state, 'checks', v_chk);
END
$fn$;
CREATE FUNCTION public.tfai_decision_subject_line_correct(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('statement_id', p ->> 'statement_id', 'balance_state', (SELECT s.balance_state FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(p ->> 'statement_id')),
    'lines', (SELECT jsonb_agg(jsonb_build_array(t.line_no, t.version_no) ORDER BY t.line_no) FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = public.tfai_uuid(p ->> 'statement_id')
                 AND t.line_no::text IN (SELECT z ->> 'line_no' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'lines') = 'array' THEN p -> 'lines' ELSE '[]'::jsonb END) z)))
$fn$;
CREATE FUNCTION public.tfai_tool_line_correct(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('line_correct', p);  -- an AI may find the mistake; a person looks at the original and decides
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_line_correct_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
