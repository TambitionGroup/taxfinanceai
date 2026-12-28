-- Section 2 of the statement batch: when a statement counts, what the page Bookkeeping shows beside the lines, and one answer for many lines.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- A statement counts, with its closing balance, when it adds up and a person confirmed each of its lines as it stands now
CREATE FUNCTION public.tfai_statement_counts(p_company uuid, p_statement uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = p_statement AND s.balance_state = 'BALANCED')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = p_statement AND t.duplicate_of_id IS NULL
                        AND NOT EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = t.id AND i.line_version = t.version_no))
$fn$;

-- After lines began or ceased to count: the comparison of the invoices of every year they can belong to is made again.
-- The caller holds the lock of the lines (tfai_line_class); the lock of the invoice check follows it.
CREATE FUNCTION public.tfai_lines_recheck(p_company uuid, p_user bigint, p_lines uuid[]) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from date;
  v_to date;
  k record;
BEGIN
  SELECT min(t.posted_on), max(t.posted_on) INTO v_from, v_to FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (p_lines);
  IF v_from IS NULL THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOR k IN SELECT q.side, f.id FROM public.tfai_fiscal_period f CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q (side)
            WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date - 185 <= v_to AND f.end_date + 270 >= v_from
              AND (public.tfai_invoice_latest(p_company, q.side, f.id)).id IS NOT NULL ORDER BY f.start_date, q.side LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
END
$fn$;

-- What the page shows beside the lines v holds: notes, papers, readings that are no statement yet, and files that were there already
CREATE FUNCTION public.tfai_line_extras(p_company uuid, p_from date, p_to date, p_account uuid, v jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS MATERIALIZED (SELECT public.tfai_uuid(x ->> 'line_id') AS id FROM jsonb_array_elements(v -> 'lines') x),
  n AS (SELECT DISTINCT ON (q.line_id) q.* FROM public.tfai_line_note q JOIN l ON l.id = q.line_id WHERE q.company_id = p_company ORDER BY q.line_id, q.version_no DESC),
  p AS (SELECT DISTINCT public.tfai_uuid(y ->> 'line') AS line_id, public.tfai_uuid(d ->> 'source_id') AS source_id, d ->> 'party' AS party, d ->> 'number' AS number, q.side
          FROM public.tfai_fiscal_period f CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, q.side, f.id)).result -> 'documents') d
          CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(d -> 'paid') = 'array' THEN d -> 'paid' ELSE '[]'::jsonb END) y
         WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date - 185 <= coalesce(p_to, 'infinity') AND f.end_date + 270 >= coalesce(p_from, '-infinity')),
  r AS (  -- read by an AI, and no statement was made from it: a check stopped it
    SELECT e.id, e.source_id, e.kind, CASE WHEN EXISTS (SELECT 1 FROM public.tfai_second_reading z WHERE z.company_id = p_company AND z.record_id = e.id) THEN public.tfai_second_reading_check(p_company, e.id) -> 'reasons' ELSE '["SECOND_READING"]'::jsonb END AS reasons
      FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.state = 'ACTIVE' AND e.method LIKE 'AI:%' AND e.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')
       AND NOT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.record_id = e.id)
       AND coalesce(public.tfai_iso_date(public.tfai_source_document_date(p_company, e.source_id) ->> 'date') BETWEEN coalesce(p_from, '-infinity') AND coalesce(p_to, 'infinity'), true)
       AND (p_account IS NULL OR e.account_last4 IS NULL OR e.account_last4 = (SELECT right(a.masked_identifier, 4) FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = p_account))),
  d AS (SELECT DISTINCT ON (x.inbox_file_id) x.inbox_file_id, x.related_source_id AS source_id, (SELECT f.name FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = x.inbox_file_id) AS name, x.recorded_at
          FROM public.tfai_intake_receipt x JOIN public.tfai_source_record o ON o.company_id = p_company AND o.id = x.related_source_id AND o.inbox_file_id IS DISTINCT FROM x.inbox_file_id
         WHERE x.company_id = p_company AND x.outcome = 'DUPLICATE'
           AND x.related_source_id IN (SELECT public.tfai_uuid(s ->> 'source_id') FROM jsonb_array_elements((v -> 'statements') || (v -> 'failed')) s) ORDER BY x.inbox_file_id, x.recorded_at DESC)
  SELECT jsonb_build_object(
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'account', a.display_name, 'kind', a.kind, 'currency', a.currency) ORDER BY lower(a.display_name), a.id), '[]'::jsonb)
                   FROM public.tfai_account a WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id)),
    'notes', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line_id', n.line_id, 'note', n.note, 'source_id', n.source_id, 'at', n.set_at)) ORDER BY n.line_id), '[]'::jsonb) FROM n WHERE n.note IS NOT NULL OR n.source_id IS NOT NULL),
    'papers', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line_id', p.line_id, 'source_id', p.source_id, 'party', p.party, 'number', p.number, 'side', p.side)) ORDER BY p.line_id, p.source_id), '[]'::jsonb) FROM p JOIN l ON l.id = p.line_id),
    'readings', (SELECT coalesce(jsonb_agg(jsonb_build_object('record_id', r.id, 'source_id', r.source_id, 'kind', r.kind, 'reasons', r.reasons) ORDER BY r.id), '[]'::jsonb) FROM r),
    'repeated', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('source_id', d.source_id, 'name', d.name, 'at', d.recorded_at)) ORDER BY d.recorded_at, d.inbox_file_id), '[]'::jsonb) FROM d))
$fn$;

-- Everything that was said about one line, the newest first
CREATE FUNCTION public.tfai_line_history(p_company uuid, p_line uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'classes', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('class', c.class, 'basis', c.basis, 'reason', c.reason, 'by', nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), 'at', c.set_at)) ORDER BY c.version_no DESC), '[]'::jsonb)
                  FROM public.tfai_line_class c LEFT JOIN public.auth_user u ON u.id = c.set_by_id WHERE c.company_id = p_company AND c.line_id = p_line),
    'notes', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('note', n.note, 'source_id', n.source_id, 'by', nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), 'at', n.set_at)) ORDER BY n.version_no DESC), '[]'::jsonb)
                FROM public.tfai_line_note n LEFT JOIN public.auth_user u ON u.id = n.set_by_id WHERE n.company_id = p_company AND n.line_id = p_line))
$fn$;

-- One answer for one line or for many: what they are for, a note, the paper. The amount, the day and the text of a line are not touched here.
-- When the owner or the CPA says it in the web app, the press is the confirmation of the line as well (section 11 of the design); a client can say it but confirms nothing.
CREATE FUNCTION public.tfai_line_answer_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ids uuid[];
  v_note text := public.tfai_note_text(p, 'note', 400, true);
  v_source uuid := public.tfai_uuid(p ->> 'source_id');
  v_why text;
  v_filed jsonb;
  v_end date;
  v_id uuid;
  n public.tfai_line_note;
  v_changed int := 0;
  v_before int;
  r jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_why := public.tfai_change_reason(p, true);
  IF jsonb_typeof(p -> 'line_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'line_ids') NOT BETWEEN 1 AND 500 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line_ids", "min": 1, "max": 500}'); END IF;
  IF NOT (p ? 'class' OR p ? 'note' OR p ? 'source_id') THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "class"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- one classification at a time
  SELECT array_agg(t.id ORDER BY t.posted_on, t.statement_id, t.line_no) INTO v_ids FROM public.tfai_txn_line t
   WHERE t.company_id = p_company AND t.duplicate_of_id IS NULL AND t.id IN (SELECT public.tfai_uuid(x #>> '{}') FROM jsonb_array_elements(p -> 'line_ids') x);
  IF v_ids IS NULL OR cardinality(v_ids) <> (SELECT count(DISTINCT x) FROM jsonb_array_elements(p -> 'line_ids') x) THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "line_ids"}'; END IF;
  IF coalesce(p ->> 'source_id', '') <> '' AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = v_source) THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "source_id"}'; END IF;
  SELECT public.tfai_year_locked(p_company, q.day) INTO v_end FROM (SELECT DISTINCT t.posted_on AS day FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_ids)) q WHERE public.tfai_year_locked(p_company, q.day) IS NOT NULL LIMIT 1;
  IF v_end IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'line_ids', 'period_end', v_end)); END IF;
  -- what the CPA or the owner has confirmed is not changed by a client
  IF p ? 'class' AND public.tfai_is_client(p_user) AND EXISTS (SELECT 1 FROM unnest(v_ids) x WHERE public.tfai_line_counts(p_company, x)) THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  v_filed := public.tfai_filed_of(p_company, ARRAY(SELECT DISTINCT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_ids)));
  IF p ? 'class' AND v_filed ? 'filed' AND v_why IS NULL THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  SELECT count(*) INTO v_before FROM unnest(v_ids) x WHERE public.tfai_line_counts(p_company, x);
  FOREACH v_id IN ARRAY v_ids LOOP
    r := '{}';
    IF p ? 'class' THEN
      r := public.tfai_line_classify_do(p_company, p_user, jsonb_build_object('line_id', v_id, 'class', p ->> 'class', 'reason', coalesce(v_why, CASE WHEN length(v_note) >= 3 THEN v_note END, 'Said in the list of the bank lines')));
    END IF;
    IF p ? 'note' OR p ? 'source_id' THEN
      SELECT * INTO n FROM public.tfai_line_note x WHERE x.company_id = p_company AND x.line_id = v_id ORDER BY x.version_no DESC LIMIT 1;
      IF (n.note, n.source_id) IS DISTINCT FROM (CASE WHEN p ? 'note' THEN v_note ELSE n.note END, CASE WHEN p ? 'source_id' THEN v_source ELSE n.source_id END) THEN
        INSERT INTO public.tfai_line_note (company_id, line_id, version_no, note, source_id, set_by_id, set_at)
        VALUES (p_company, v_id, coalesce(n.version_no, 0) + 1, CASE WHEN p ? 'note' THEN v_note ELSE n.note END, CASE WHEN p ? 'source_id' THEN v_source ELSE n.source_id END, p_user, public.tfai_clock());
        r := r || '{"noted": true}';
      END IF;
    END IF;
    IF r ? 'noted' OR r #> '{lines,0,changed}' = 'true'::jsonb THEN v_changed := v_changed + 1; END IF;
  END LOOP;
  IF v_changed > 0 THEN PERFORM public.tfai_audit(p_company, p_user, 'LINES_ANSWERED', 'company:' || p_company, jsonb_strip_nulls(jsonb_build_object('lines', cardinality(v_ids), 'changed', v_changed, 'class', p -> 'class'))); END IF;
  v_before := (SELECT count(*) FROM unnest(v_ids) x WHERE public.tfai_line_counts(p_company, x)) - v_before;
  IF v_before > 0 THEN PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids); END IF;
  RETURN jsonb_build_object('outcome', CASE WHEN v_changed > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'lines', cardinality(v_ids), 'changed', v_changed, 'confirmed', v_before) || v_filed;
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
