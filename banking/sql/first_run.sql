-- Step 7 of the next version, block 7.0 (TFAI-DEC-NEXT-007): what the comparison with a filed year showed, corrected before anything new. The user of a CPA sees no amount
-- that is not released; an open question of the tax is said beside the comparison; a paper with figures can be read a second time; findings can be settled together with one reason.
ALTER TABLE public.tfai_second_reading DROP CONSTRAINT tfai_second_reading_basis_check, DROP CONSTRAINT tfai_second_reading_check;
ALTER TABLE public.tfai_second_reading ADD CONSTRAINT tfai_second_reading_basis_check CHECK (basis IN ('PREVIOUS_STATEMENT', 'SETTINGS_OPENING_BALANCE', 'NEXT_STATEMENT', 'TWO_READINGS')),
  ADD CONSTRAINT tfai_second_reading_check CHECK (accepted_at IS NULL OR (differences = '[]'::jsonb AND cardinality(reasons) = 0 AND (account_id IS NOT NULL OR basis = 'TWO_READINGS') AND basis IS NOT NULL AND checked_at IS NOT NULL));
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- decisions and proposals of a company whose CPA releases what its user sees (R-246): the kind and the day, never an amount, a name or an id of a decision
CREATE FUNCTION public.tfai_held_decisions(p_company uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_state text := coalesce(p ->> 'state', 'PENDING');
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF v_state NOT IN ('PENDING', 'CONFIRMED', 'DECLINED', 'ALL') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state"}'); END IF;
  RETURN jsonb_build_object('held', true, 'decisions', coalesce((SELECT jsonb_agg(jsonb_build_object('tool', d.tool, 'proposed_at', d.proposed_at, 'state', d.state) ORDER BY d.proposed_at DESC, d.id)
    FROM (SELECT x.id, x.tool, x.proposed_at, x.state FROM public.tfai_user_decision x WHERE x.company_id = p_company AND x.state <> 'PREVIEW' AND (v_state = 'ALL' OR x.state = v_state) ORDER BY x.proposed_at DESC, x.id LIMIT 200) d), '[]'::jsonb));
END
$fn$;
CREATE FUNCTION public.tfai_held_here() RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id())
$fn$;

-- ---- the open questions of the tax (R-241): which lines of the comparison a question can still change. NULL: a note, it changes nothing any more
CREATE FUNCTION public.tfai_tax_touch(p_code text, p_name text) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH v AS (SELECT CASE
      WHEN p_code IN ('ASSET_NO_CLASS', 'CLASS_UNKNOWN', 'ASSET_NO_USE_DAY', 'CCA_OPENING', 'CCA_OPENING_ESTIMATE', 'CCA_OPENING_SEVERAL', 'CCA_CLAIM_ESTIMATE', 'CCA_CLAIM_ABOVE', 'CCA_CEILING', 'CCA_NOT_101', 'CLASS_FOR_CPA', 'CCA_101_SOLD') THEN ARRAY['S1 403', 'S1 510', 'S8 217', 'NET']
      WHEN p_code = 'CCA_PROCEEDS' THEN ARRAY['S1 403', 'S1 404', 'S1 107', 'S1 500', 'S1 510', 'S8 217', 'NET']
      WHEN p_code IN ('GAIN_NO_CAD', 'GAIN_NOTE', 'BOOK_GAIN') THEN ARRAY['S1 113', 'S1 500', 'S7 002', 'S7 092', 'T2 440', 'NET']
      WHEN p_code IN ('DIVIDENDS_NO_SLIP', 'DIVIDENDS_DIFFER') THEN ARRAY['T2 320', 'S7 062', 'T2 440', 'T2 712', 'TAXABLE']
      WHEN p_code IN ('BALANCE_NOT_CONFIRMED', 'LOSS_ABOVE') THEN CASE p_name WHEN 'Non-capital loss' THEN ARRAY['T2 331', 'S4 102', 'TAXABLE'] WHEN 'Net capital loss' THEN ARRAY['T2 332', 'S7 022', 'TAXABLE'] WHEN 'Donations' THEN ARRAY['T2 311', 'TAXABLE']
        WHEN 'Eligible RDTOH' THEN ARRAY['REFUND', 'T2 530'] WHEN 'Non-eligible RDTOH' THEN ARRAY['REFUND', 'T2 545'] ELSE '{}'::text[] END
      WHEN p_code IN ('REFUND_NO_BALANCE', 'DIVIDEND_OPEN') THEN ARRAY['REFUND']
      WHEN p_code = 'EXCESS_DIVIDEND' THEN ARRAY['T2 770']
      WHEN p_code IN ('TB_UNEQUAL', 'SHEET_UNEQUAL') THEN ARRAY['GIFI 2599', 'GIFI 3499', 'GIFI 3620', 'NET']
      WHEN p_code = 'ADJUSTMENT_CANCELLED' THEN ARRAY['NET']
      WHEN p_code IN ('NO_GIFI', 'NO_TYPE', 'GIFI_UNKNOWN', 'GIFI_FARMING', 'ADJUSTMENT_UNCLEAR', 'NO_TRIAL_BALANCE', 'TB_OTHER_DAY', 'YEAR_RUNNING', 'OPENING_OPEN') THEN '{}'::text[] END AS t),
  w AS (SELECT t, CASE WHEN 'NET' = ANY (t) THEN 3 WHEN 'TAXABLE' = ANY (t) THEN 2 WHEN 'REFUND' = ANY (t) THEN 1 ELSE 0 END AS n FROM v)
  SELECT CASE WHEN t IS NOT NULL THEN array_remove(array_remove(array_remove(t, 'NET'), 'TAXABLE'), 'REFUND') || CASE WHEN n >= 3 THEN ARRAY['T2 300'] ELSE '{}'::text[] END
    || CASE WHEN n >= 2 THEN ARRAY['T2 360', 'T2 400', 'T2 405', 'T2 430', 'T2 440', 'T2 450', 'T2 545', 'T2 550', 'T2 560', 'T2 604', 'T2 608', 'T2 638', 'T2 639', 'T2 700', 'T2 760', 'T2 770', 'S5 270', 'S5 402', 'S4 110', 'S4 130', 'S4 180'] ELSE '{}'::text[] END
    || CASE WHEN n >= 1 THEN ARRAY['T2 784'] ELSE '{}'::text[] END END FROM w  -- NULL joined with an empty array would not stay NULL
$fn$;
-- x: the base of the papers. The state says that questions are open as long as one of them can change a figure
CREATE FUNCTION public.tfai_tax_answered(x jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH q AS (SELECT z.v, z.n, public.tfai_tax_touch(z.v ->> 'code', z.v ->> 'name') AS t FROM jsonb_array_elements(coalesce(x -> 'questions', '[]'::jsonb)) WITH ORDINALITY z (v, n))
  SELECT jsonb_build_object('state', CASE WHEN x ->> 'state' = 'CALCULATED' AND EXISTS (SELECT 1 FROM q WHERE q.t IS NOT NULL) THEN 'QUESTIONS_OPEN' ELSE x ->> 'state' END, 'missing', x -> 'missing', 'unsupported', x -> 'unsupported',
    'questions', (SELECT coalesce(jsonb_agg(q.v || jsonb_build_object('open', q.t IS NOT NULL, 'lines', to_jsonb(coalesce(q.t, '{}'::text[]))) ORDER BY q.n), '[]'::jsonb) FROM q))
$fn$;
CREATE FUNCTION public.tfai_tax_marked(c jsonb, x jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH t AS (SELECT DISTINCT unnest(public.tfai_tax_touch(z.v ->> 'code', z.v ->> 'name')) AS line FROM jsonb_array_elements(coalesce(x -> 'questions', '[]'::jsonb)) z (v))
  SELECT c || jsonb_build_object('lines', (SELECT coalesce(jsonb_agg(l.v || CASE WHEN EXISTS (SELECT 1 FROM t WHERE t.line = (l.v ->> 'form') || ' ' || (l.v ->> 'code')) THEN '{"open": true}'::jsonb ELSE '{}'::jsonb END ORDER BY l.n), '[]'::jsonb) FROM jsonb_array_elements(c -> 'lines') WITH ORDINALITY l (v, n)))
$fn$;

-- ---- a second reading for every paper with figures (R-242): the notice of assessment, the return, the statements of a CPA and the investment statement. Two readings that agree
-- are enough; one that differs waits for a person, who chooses beside the picture. A bank or card statement keeps its own rules (OD-109)
CREATE FUNCTION public.tfai_second_paper(p_kind text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(p_kind IN ('ASSESSMENT_NOTICE', 'TAX_RETURN', 'CPA_FINAL_STATEMENTS', 'INVESTMENT_STATEMENT'), false)
$fn$;
CREATE FUNCTION public.tfai_second_kind(p_kind text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(p_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR public.tfai_second_paper(p_kind), false)
$fn$;
-- a paper that a person confirmed value by value needs no second reading any more
CREATE FUNCTION public.tfai_second_due(p_company uuid, p_record uuid, p_kind text, p_method text) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(public.tfai_second_kind(p_kind) AND p_method LIKE 'AI:%' AND NOT EXISTS (SELECT 1 FROM public.tfai_second_reading q WHERE q.company_id = p_company AND q.record_id = p_record)
    AND (NOT public.tfai_second_paper(p_kind) OR EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = p_record AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED'))), false)
$fn$;
-- the words beside a figure are read as they please; only what holds a figure, a day or an identifier has to agree
CREATE FUNCTION public.tfai_reading_words(p_key text, p_a text, p_b text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT p_key ~ '(^|[._])(label|description|name|text|note|title|remark|address)$' AND concat(p_a, p_b) !~ '[0-9]'
$fn$;
-- a figure is compared as a figure under every key of a paper: a sign or a decimal point that only one of the readings has is a difference
CREATE FUNCTION public.tfai_reading_figure(p_text text) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN x ~ '^(-?[0-9]{1,15}([.][0-9]{1,6})?-?|[(][0-9]{1,15}([.][0-9]{1,6})?[)])$' THEN CASE WHEN x ~ '[-(]' THEN -1 ELSE 1 END * regexp_replace(x, '[^0-9.]', '', 'g')::numeric END
    FROM (SELECT regexp_replace(p_text, '[[:space:]$,]', '', 'g') AS x) t
$fn$;
CREATE FUNCTION public.tfai_reading_agrees(p_kind text, p_key text, p_a text, p_b text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN public.tfai_second_paper(p_kind) AND public.tfai_extract_field_rule(p_key) IS NULL AND public.tfai_extract_key_type(p_key) <> 'DATE' AND coalesce(public.tfai_reading_figure(p_a), public.tfai_reading_figure(p_b)) IS NOT NULL
    THEN coalesce(public.tfai_reading_figure(p_a) = public.tfai_reading_figure(p_b), false) ELSE public.tfai_reading_same(p_key, p_a, p_b) END
$fn$;
-- what the second reading of a paper has instead stands beside the difference, so that a person can choose; for a statement only the place is named, as before
CREATE FUNCTION public.tfai_reading_differs(p_kind text, p_key text, p_how text, p_second text) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('key', p_key, 'difference', p_how, 'second', CASE WHEN public.tfai_second_paper(p_kind) THEN left(p_second, 2000) END))
$fn$;

-- the readings of some kinds that belong to a fiscal year and wait: read once only, or two readings that differ
CREATE FUNCTION public.tfai_reading_waits(p_company uuid, per public.tfai_fiscal_period, p_kinds text[]) RETURNS TABLE (source_id uuid, record_id uuid, kind text, name text, last4 text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT r.source_id, r.id, r.kind, s.original_filename, r.account_last4 FROM public.tfai_extraction_record r JOIN public.tfai_source_record s ON s.company_id = r.company_id AND s.id = r.source_id
    LEFT JOIN LATERAL (SELECT bool_or(public.tfai_iso_date(v.value) = per.end_date) AS yes FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.key IN ('period_end', 'fiscal_year_end', 'tax_year_end', 'year_end')) y ON r.kind <> 'INVESTMENT_STATEMENT'
   WHERE r.company_id = p_company AND r.state = 'ACTIVE' AND r.kind = ANY (p_kinds)
     AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
     AND CASE WHEN r.kind = 'INVESTMENT_STATEMENT' THEN coalesce(public.tfai_iso_date(public.tfai_source_document_date(p_company, r.source_id) ->> 'date') BETWEEN per.start_date AND per.end_date, (public.tfai_source_folder(p_company, r.source_id) ->> 'year')::int = public.tfai_fiscal_year_no(per), false)
              ELSE coalesce(y.yes, (public.tfai_source_folder(p_company, r.source_id) ->> 'year')::int = public.tfai_fiscal_year_no(per), false) END
$fn$;
CREATE FUNCTION public.tfai_tax_waits(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', w.source_id, 'record_id', w.record_id, 'kind', w.kind, 'name', w.name) ORDER BY w.kind DESC, w.name, w.source_id), '[]'::jsonb) FROM public.tfai_reading_waits(p_company, per, '{TAX_RETURN,ASSESSMENT_NOTICE}') w
$fn$;

-- the choice of a person between two readings that differ. The reading with what was chosen replaces the first one; both stay in the history
CREATE FUNCTION public.tfai_reading_choose_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_extraction_record;
  q public.tfai_second_reading;
  n public.tfai_extraction_record;
  v_now timestamptz := public.tfai_clock();
  v_two jsonb := '{}'::jsonb;    -- key -> the difference, where the second reading was chosen
  v_keys text[] := '{}';
  v_vals jsonb;
  x jsonb;
  d jsonb;
  k text;
  v_page jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN RAISE EXCEPTION 'E-USER-ACTION-REQUIRED' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO q FROM public.tfai_second_reading WHERE company_id = p_company AND record_id = r.id FOR UPDATE;
  IF NOT FOUND OR q.accepted_at IS NOT NULL OR NOT public.tfai_second_paper(r.kind) THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p -> 'choices') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'choices') NOT BETWEEN 1 AND 2000 THEN PERFORM public.tfai_refuse('E-INPUT-DECISIONS', '{"field": "choices"}'); END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(p -> 'choices') LOOP
    k := x ->> 'key';
    SELECT z.v INTO d FROM jsonb_array_elements(q.differences) z (v) WHERE z.v ->> 'key' = k;
    IF NOT FOUND OR k = ANY (v_keys) OR coalesce(x ->> 'take', '') NOT IN ('FIRST', 'SECOND') THEN PERFORM public.tfai_refuse('E-INPUT-DECISIONS', jsonb_build_object('field', 'choices')); END IF;
    v_keys := v_keys || k;
    -- as with every other confirmation: a value on page two or later needs the statement of the person that they compared it there
    v_page := (SELECT v.locator -> 'page' FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.key = k);
    IF jsonb_typeof(v_page) = 'number' AND (v_page)::numeric > 1 AND (jsonb_typeof(x -> 'page_seen') IS DISTINCT FROM 'number' OR (x -> 'page_seen')::numeric <> (v_page)::numeric) THEN
      PERFORM public.tfai_refuse('E-PAGE-NOT-SEEN', jsonb_build_object('field', 'choices', 'key', k, 'param', v_page));
    END IF;
    -- where the person found a value that only the second reading has
    IF x ? 'page' AND NOT public.tfai_intake_int(x -> 'page', 1, 100000) THEN PERFORM public.tfai_refuse('E-INPUT-DECISIONS', jsonb_build_object('field', 'choices', 'key', k)); END IF;
    IF x ->> 'take' = 'SECOND' THEN v_two := v_two || jsonb_build_object(k, d || jsonb_build_object('page', coalesce(x -> 'page', '1'::jsonb))); END IF;
  END LOOP;
  SELECT jsonb_agg(z.v ORDER BY z.o, z.k) INTO v_vals FROM (
    SELECT v.ord AS o, v.key AS k, jsonb_strip_nulls(CASE WHEN v_two ? v.key THEN jsonb_build_object('key', v.key, 'value', v_two #>> ARRAY[v.key, 'second'], 'locator', CASE WHEN v.locator = '{}'::jsonb THEN jsonb_build_object('page', v_two #> ARRAY[v.key, 'page']) ELSE v.locator END, 'confidence_reason', 'A person chose the second reading')
        WHEN v.present THEN jsonb_build_object('key', v.key, 'value', v.value, 'locator', v.locator, 'confidence', v.confidence, 'confidence_reason', v.confidence_reason) ELSE jsonb_build_object('key', v.key, 'absent', true) END) AS v
      FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND coalesce(v_two #>> ARRAY[v.key, 'difference'], '') <> 'ONLY_IN_FIRST'
    UNION ALL SELECT 1000000, t.key, jsonb_build_object('key', t.key, 'value', t.value ->> 'second', 'locator', jsonb_build_object('page', t.value -> 'page'), 'confidence_reason', 'A person chose the second reading')
      FROM jsonb_each(v_two) t WHERE t.key NOT IN ('kind', 'account_last4', 'currency') AND t.value ->> 'difference' = 'ONLY_IN_SECOND' AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.key = t.key)) z;
  x := public.tfai_extraction_submit_do(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('source_id', r.source_id, 'supersedes_record_id', r.id, 'host', substr(r.method, 4), 'model', r.method_version, 'copy_file_id', r.copy_file_id,
         'observed_sha256', r.observed_sha256, 'observed_md5', r.observed_md5, 'observed_revision', r.observed_revision, 'currency', coalesce(v_two #>> '{currency,second}', r.currency), 'account_last4', CASE WHEN v_two ? 'account_last4' THEN v_two #>> '{account_last4,second}' ELSE r.account_last4 END,
         'classification', jsonb_build_object('kind', coalesce(v_two #>> '{kind,second}', r.kind), 'evidence', r.classification -> 'evidence'), 'limitations', to_jsonb(r.limitations), 'values', v_vals)));
  SELECT * INTO n FROM public.tfai_extraction_record WHERE company_id = p_company AND id = (x ->> 'record_id')::uuid;
  -- what a person decided on the first reading stays decided, and what was chosen now is confirmed by it
  UPDATE public.tfai_extracted_value v SET state = 'REJECTED', rejected_by_id = o.rejected_by_id, rejected_at = o.rejected_at, rejected_reason = o.rejected_reason
    FROM public.tfai_extracted_value o WHERE v.company_id = p_company AND v.record_id = n.id AND o.company_id = p_company AND o.record_id = r.id AND o.key = v.key AND o.value = v.value AND o.state = 'REJECTED' AND NOT v.key = ANY (v_keys);
  UPDATE public.tfai_extracted_value v SET state = 'CONFIRMED', confirmed_by_id = coalesce(o.confirmed_by_id, p_user), confirmed_at = coalesce(o.confirmed_at, v_now), confirmed_sha256 = v.value_sha256, confirmed_record_sha256 = n.values_sha256
    FROM public.tfai_extracted_value w LEFT JOIN public.tfai_extracted_value o ON o.company_id = p_company AND o.record_id = r.id AND o.key = w.key AND o.value = w.value AND o.confirmed_at IS NOT NULL AND NOT w.key = ANY (v_keys)
   WHERE v.company_id = p_company AND v.record_id = n.id AND w.company_id = p_company AND w.id = v.id AND v.present AND v.state <> 'REJECTED' AND (v.key = ANY (v_keys) OR o.id IS NOT NULL);
  IF public.tfai_second_paper(n.kind) THEN
    INSERT INTO public.tfai_second_reading (company_id, id, record_id, values_sha256, compared, differences, method, method_version, processor, observed_sha256, observed_md5, observed_revision, read_by_id, read_at)
    VALUES (p_company, gen_random_uuid(), n.id, n.values_sha256, q.compared, (SELECT coalesce(jsonb_agg(z.v ORDER BY z.o), '[]'::jsonb) FROM jsonb_array_elements(q.differences) WITH ORDINALITY z (v, o) WHERE NOT z.v ->> 'key' = ANY (v_keys)),
            q.method, q.method_version, q.processor, q.observed_sha256, q.observed_md5, q.observed_revision, q.read_by_id, q.read_at);
    PERFORM public.tfai_second_reading_accept(p_company, p_user, n.id);
  END IF;
  PERFORM public.tfai_audit('READING_CHOSEN', 'extraction_record:' || n.id, jsonb_build_object('from', r.id, 'chosen', cardinality(v_keys), 'second', (SELECT count(*) FROM jsonb_object_keys(v_two))));
  RETURN public.tfai_extraction_json(n.id);
END
$fn$;
CREATE FUNCTION public.tfai_tool_reading_choose(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_reading_choose_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;


-- ---- findings of invoices settled together (R-243): one reason for all of them. A finding that forbids the acceptance is never part of a list
-- the fields a finding speaks about: a remark of the AI on one of them belongs to the finding
CREATE FUNCTION public.tfai_invoice_finding_field(p_code text) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_code IN ('OTHER_BUYER', 'NO_BUYER') THEN ARRAY['buyer'] WHEN p_code = 'DUPLICATE' THEN ARRAY['document_number']
              WHEN p_code IN ('WRONG_RATE', 'NO_TAX_STATEMENT', 'NO_TAX_CHARGED', 'TAX_NOT_REGISTERED') THEN ARRAY['tax_amount']
              WHEN p_code IN ('NO_SUPPLIER_NUMBER', 'SUPPLIER_NOT_REGISTERED', 'CHECK_REGISTRY', 'WRONG_OWN_NUMBER', 'NO_OWN_NUMBER') THEN ARRAY['supplier_gst_hst_number']
              WHEN p_code = 'WRONG_FOLDER' THEN ARRAY['side'] WHEN p_code = 'WRONG_YEAR' THEN ARRAY['issue_date'] WHEN p_code = 'SMALL_DIFFERENCE' THEN ARRAY['total', 'subtotal', 'tax_amount', 'lines']
              WHEN p_code = 'NO_DESCRIPTION' THEN ARRAY['description'] WHEN p_code = 'NO_TERMS' THEN ARRAY['due_date', 'terms'] WHEN p_code = 'ASSET_OR_EXPENSE' THEN ARRAY['account'] ELSE '{}'::text[] END
$fn$;
-- a finding that a list can settle: a rule of the program found it, and it forbids nothing
CREATE FUNCTION public.tfai_invoice_finding_listed(p_code text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(public.tfai_invoice_finding_weight(p_code) <> 'HARD' AND p_code NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME') AND public.tfai_invoice_code_text(p_code) <> p_code, false)
$fn$;
-- what stands against deciding one paper as part of a list. NULL: nothing. Otherwise the code, and the findings that a person has to look at one by one
CREATE FUNCTION public.tfai_invoice_list_check(p_company uuid, p_source uuid, p_record uuid, p_mark text, p_finding text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_extraction_record;
  ai public.tfai_invoice_review;
  c jsonb;
  v_said text;
  v_codes text[];
BEGIN
  r := public.tfai_invoice_reading(p_company, p_source);
  IF r.id IS NULL OR r.id IS DISTINCT FROM p_record THEN RETURN '{"code": "E-NOT-FOUND"}'; END IF;
  IF public.tfai_invoice_state(p_company, p_source) <> 'WAITING' THEN RETURN '{"code": "E-STATE-TRANSITION"}'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_invoice_taken(p_company, r.id) t WHERE public.tfai_year_locked(p_company, t.issue) IS NOT NULL) THEN RETURN '{"code": "E-YEAR-LOCKED"}'; END IF;
  IF p_mark <> 'ACCEPTED' OR (p_finding IS NULL AND public.tfai_invoice_not_clear(p_company, p_source, p_record) IS NULL) THEN RETURN NULL; END IF;
  SELECT * INTO ai FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1;
  v_said := coalesce(ai.said, ai.result);
  c := public.tfai_invoice_checks(p_company, r.id);
  v_codes := CASE WHEN c IS NULL THEN ARRAY['INCOMPLETE'] ELSE ARRAY(SELECT DISTINCT z ->> 'code' FROM jsonb_array_elements(c -> 'findings') z WHERE NOT z ? 'accepted') END
    || CASE WHEN ai.id IS NULL OR ai.record_id IS DISTINCT FROM r.id THEN ARRAY['NO_AI_REVIEW'] WHEN v_said = 'NOT_INVOICE' THEN ARRAY['AI_NOT_INVOICE'] WHEN v_said = 'REJECT' THEN ARRAY['AI_REJECT']
            WHEN (v_said = 'QUESTION' AND ai.points = '[]'::jsonb) OR EXISTS (SELECT 1 FROM jsonb_array_elements(ai.points) x WHERE NOT coalesce(x ->> 'field', '') = ANY (public.tfai_invoice_finding_field(p_finding))) THEN ARRAY['AI_QUESTION'] ELSE '{}'::text[] END
    || CASE WHEN ai.private_cost THEN ARRAY['PRIVATE_COST'] ELSE '{}'::text[] END
    || CASE WHEN EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'PERSON') THEN ARRAY['DECIDED_BEFORE'] ELSE '{}'::text[] END
    || CASE WHEN r.kind <> 'INVOICE' AND public.tfai_cost_of_source(p_company, p_source) IS NOT NULL THEN ARRAY['COST_ENTERED'] ELSE '{}'::text[] END;
  v_codes := array_remove(v_codes, p_finding);
  IF p_finding IS NOT NULL AND cardinality(v_codes) = 0 THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('code', 'E-INVOICE-REASON', 'findings', to_jsonb(v_codes));
END
$fn$;
-- One press for up to 50 papers: accepted without a question, or with the one finding that the person settles for all of them; rejected, asked for again or called no invoice with one reason.
-- Each paper is decided by itself: what does not fit stays and is named with its reason
CREATE OR REPLACE FUNCTION public.tfai_invoice_accept_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  c_marks constant text[] := ARRAY['ACCEPTED', 'REPLACE', 'REJECTED', 'NOT_INVOICE'];
  c_kinds constant text[] := ARRAY['BANKING', 'INVESTMENT', 'LEDGER_REPORT', 'TIMESHEET_PAYROLL', 'CORPORATION', 'CRA_REPORT', 'TAX_SLIP', 'OTHER'];
  v_mark text := coalesce(p ->> 'mark', '');
  v_finding text := nullif(p ->> 'finding', '');
  v_kind text := nullif(p ->> 'document_kind', '');
  v_reason text;
  z record;
  k record;
  o jsonb;
  v_no jsonb;
  v_detail text;
  v_source uuid;
  v_done uuid[] := '{}';
  v_numbers jsonb := '[]'::jsonb;
  v_left jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_mark <> ALL (c_marks) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'mark', 'allowed', to_jsonb(c_marks))); END IF;
  IF p ?| ARRAY['source_id', 'values', 'side', 'account', 'cost', 'reason_code', 'note', 'next_number'] OR jsonb_typeof(p -> 'invoices') <> 'array' OR (v_mark = 'ACCEPTED' AND v_finding IS NULL AND p ?| ARRAY['reason', 'document_kind']) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices"}'); END IF;
  IF jsonb_array_length(p -> 'invoices') NOT BETWEEN 1 AND 50 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices", "min": 1, "max": 50}'); END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'invoices') x WHERE jsonb_typeof(x) <> 'object' OR public.tfai_uuid(x ->> 'source_id') IS NULL OR public.tfai_uuid(x ->> 'record_id') IS NULL)
     OR (SELECT count(DISTINCT lower(x ->> 'source_id')) FROM jsonb_array_elements(p -> 'invoices') x) <> jsonb_array_length(p -> 'invoices') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices"}'); END IF;
  IF v_finding IS NOT NULL AND (v_mark <> 'ACCEPTED' OR NOT public.tfai_invoice_finding_listed(v_finding)) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "finding"}'); END IF;
  IF (v_mark = 'NOT_INVOICE') <> (v_kind IS NOT NULL) OR v_kind <> ALL (c_kinds) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'document_kind', 'allowed', to_jsonb(c_kinds))); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, v_mark IN ('ACCEPTED', 'NOT_INVOICE'));
  IF v_mark = 'ACCEPTED' AND public.tfai_invoice_finding_weight(v_finding) = 'REASON' AND length(coalesce(v_reason, '')) < 3 THEN PERFORM public.tfai_refuse('E-INVOICE-REASON', jsonb_build_object('field', 'reason', 'items', jsonb_build_array(jsonb_build_object('code', v_finding)))); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOR z IN SELECT x.v, x.n FROM jsonb_array_elements(p -> 'invoices') WITH ORDINALITY x (v, n) ORDER BY x.n LOOP
    v_source := public.tfai_uuid(z.v ->> 'source_id');
    v_no := public.tfai_invoice_list_check(p_company, v_source, public.tfai_uuid(z.v ->> 'record_id'), v_mark, v_finding);
    IF v_no IS NULL THEN
      BEGIN
        o := public.tfai_invoice_decide_do(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'source_id', v_source, 'in_list', true, 'finding', v_finding, 'reason', v_reason, 'document_kind', v_kind)));
        v_done := v_done || v_source;
        IF v_mark = 'ACCEPTED' THEN v_numbers := v_numbers || jsonb_build_array(o -> 'number'); END IF;
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN
        GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL;
        v_no := jsonb_build_object('code', SQLERRM) || CASE WHEN v_detail LIKE '{%' AND jsonb_typeof(v_detail::jsonb -> 'items') = 'array'
                  THEN jsonb_build_object('findings', (SELECT coalesce(jsonb_agg(DISTINCT x ->> 'code'), '[]'::jsonb) FROM jsonb_array_elements(v_detail::jsonb -> 'items') x WHERE x ->> 'code' IS DISTINCT FROM v_finding)) ELSE '{}'::jsonb END;
      END;
    END IF;
    IF v_no IS NOT NULL THEN
      v_left := v_left || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('source_id', v_source, 'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = v_source)) || v_no));
    END IF;
  END LOOP;
  FOR k IN SELECT DISTINCT d.side, f0.id, f0.end_date FROM (SELECT 'EXPENSE' AS side, issue_date FROM public.tfai_supplier_document WHERE company_id = p_company AND source_id = ANY (v_done)
             UNION SELECT 'INCOME', issue_date FROM public.tfai_customer_invoice WHERE company_id = p_company AND source_id = ANY (v_done)) d
      JOIN public.tfai_fiscal_period f0 ON f0.company_id = p_company AND f0.status <> 'WITHDRAWN' AND d.issue_date BETWEEN f0.start_date - 180 AND f0.end_date + 90
     WHERE (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, f) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = k.id;
  END LOOP;
  RETURN jsonb_build_object('outcome', CASE WHEN cardinality(v_done) > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'mark', v_mark, 'decided', cardinality(v_done), 'accepted', CASE WHEN v_mark = 'ACCEPTED' THEN cardinality(v_done) ELSE 0 END, 'numbers', v_numbers, 'left', v_left);
END
$fn$;
-- the invoices that wait, by question: the questions with the number of papers, and up to 50 papers of one of them
CREATE FUNCTION public.tfai_invoice_finding_page(p_company uuid, p_rows jsonb, p_code text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_of jsonb;      -- code -> the numbers of the rows
  v_groups jsonb;
  v_code text;
  v_accept boolean;
  v_list jsonb := '[]'::jsonb;
  v_more boolean := false;
  v_no jsonb;
  k record;
BEGIN
  WITH w AS (SELECT q.n, a.* FROM jsonb_array_elements(p_rows) WITH ORDINALITY q (x, n)
      LEFT JOIN LATERAL (SELECT coalesce(z.said, z.result) AS said, z.points, z.findings FROM public.tfai_invoice_review z WHERE z.company_id = p_company AND z.record_id = (q.x ->> 'record_id')::uuid AND z.actor = 'AI' ORDER BY z.seq DESC LIMIT 1) a ON true WHERE q.x ->> 'state' = 'WAITING'),
  f AS (SELECT DISTINCT w.n, z ->> 'code' AS code FROM w CROSS JOIN LATERAL jsonb_array_elements(coalesce(w.findings, '[]'::jsonb)) z WHERE NOT z ? 'accepted'),
  c AS (SELECT f.n, f.code FROM f
    UNION SELECT w.n, CASE WHEN w.said IS NULL THEN 'NO_AI_REVIEW' WHEN w.said = 'NOT_INVOICE' THEN 'AI_NOT_INVOICE' WHEN w.said = 'REJECT' THEN 'AI_REJECT' ELSE 'AI_QUESTION' END FROM w
     WHERE w.said IS NULL OR w.said IN ('NOT_INVOICE', 'REJECT') OR (w.said = 'QUESTION' AND w.points = '[]'::jsonb)
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(w.points) x WHERE NOT EXISTS (SELECT 1 FROM f WHERE f.n = w.n AND coalesce(x ->> 'field', '') = ANY (public.tfai_invoice_finding_field(f.code))))),
  g AS (SELECT c.code, count(*) AS n, jsonb_agg(c.n ORDER BY c.n) AS l FROM c GROUP BY c.code)
  SELECT coalesce(jsonb_object_agg(g.code, g.l), '{}'::jsonb), coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'count', g.n, 'weight', CASE WHEN g.code IN ('AI_NOT_INVOICE', 'AI_REJECT', 'AI_QUESTION', 'NO_AI_REVIEW') THEN 'AI' ELSE public.tfai_invoice_finding_weight(g.code) END) ORDER BY g.n DESC, g.code), '[]'::jsonb) INTO v_of, v_groups FROM g;
  v_code := CASE WHEN v_of ? p_code THEN p_code ELSE v_groups #>> '{0,code}' END;
  v_accept := public.tfai_invoice_finding_listed(v_code);
  FOR k IN SELECT q.x FROM jsonb_array_elements(p_rows) WITH ORDINALITY q (x, n) WHERE coalesce(v_of -> v_code, '[]'::jsonb) @> to_jsonb(q.n) ORDER BY q.n LOOP
    IF jsonb_array_length(v_list) = 50 THEN v_more := true; EXIT; END IF;
    v_no := public.tfai_invoice_list_check(p_company, (k.x ->> 'source_id')::uuid, (k.x ->> 'record_id')::uuid, CASE WHEN v_accept THEN 'ACCEPTED' ELSE 'REJECTED' END, CASE WHEN v_accept THEN v_code END);
    v_list := v_list || jsonb_build_array(k.x - '{state,ai,question,given}'::text[] || jsonb_strip_nulls(jsonb_build_object('fits', v_no IS NULL, 'stays', v_no ->> 'code', 'others', v_no -> 'findings',
      'account', (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = (k.x ->> 'source_id')::uuid AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1),
      'said', (SELECT CASE WHEN w.points <> '[]'::jsonb THEN w.points END FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = (k.x ->> 'record_id')::uuid AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1),
      'copy_file_id', (SELECT r.copy_file_id FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = (k.x ->> 'record_id')::uuid))));
  END LOOP;
  RETURN jsonb_strip_nulls(jsonb_build_object('rows', p_rows, 'filter', 'FINDING', 'groups', v_groups, 'finding', v_code, 'accept', v_accept, 'reason', public.tfai_invoice_finding_weight(v_code) = 'REASON', 'list', v_list, 'more', v_more,
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a WHERE a.account IN (SELECT z ->> 'account' FROM jsonb_array_elements(v_list) z))));
END
$fn$;

-- ---- an entry of the CPA where only trial balances were imported (R-245): their accounts are known, a new account comes with its group and its code
CREATE FUNCTION public.tfai_cpa_balance(p_company uuid) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.id FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) r WHERE r.id IS NOT NULL) ORDER BY x.as_of DESC, x.seq DESC LIMIT 1
$fn$;
-- the account as it is written in the books; NULL when nobody named it yet
CREATE FUNCTION public.tfai_cpa_account(p_company uuid, p_account text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT g.account_code FROM public.tfai_coa_gifi g WHERE g.company_id = p_company AND lower(g.account_code) = lower(btrim(p_account)) ORDER BY g.version_no DESC, g.account_code LIMIT 1),
    (SELECT btrim(p_account) WHERE EXISTS (SELECT 1 FROM public.tfai_gifi_map(p_company) m WHERE lower(m.account_code) = lower(btrim(p_account)) OR lower(m.account_name) = lower(btrim(p_account)))))
$fn$;
CREATE FUNCTION public.tfai_cpa_refused(p_company uuid, p_lines jsonb) RETURNS text[] LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN public.tfai_cpa_balance(p_company) IS NULL THEN public.tfai_coa_refused(p_company, p_lines)
    ELSE (SELECT coalesce(array_agg(DISTINCT left(btrim(x ->> 'account'), 60)), '{}') FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_lines) = 'array' THEN p_lines ELSE '[]'::jsonb END) x WHERE btrim(coalesce(x ->> 'account', '')) <> '' AND public.tfai_cpa_account(p_company, x ->> 'account') IS NULL) END
$fn$;

-- ---- the exchange rates: a currency for which the Bank of Canada gives no answer holds no other one up
CREATE FUNCTION public.tfai_fx_own_fault(p_reason text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(p_reason IN ('NO_SERIES', 'NOT_COMPLETE', 'OTHER_CURRENCY', 'NOT_A_RATE', 'DAY_TWICE', 'VALUE_JUMPS'), false)
$fn$;
-- a currency is silent when it was asked for alone and the answer itself was at fault, until it answers again
CREATE FUNCTION public.tfai_fx_silent() RETURNS TABLE (kind text, currency text, reason text, since timestamptz, last_at timestamptz) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT p.kind, p.currency, n.reason, (SELECT min(o.finished_at) FROM public.tfai_fx_request o WHERE o.kind = p.kind AND o.currencies = ARRAY[p.currency] AND o.state = 'FAILED' AND public.tfai_fx_own_fault(o.reason)
           AND o.seq > coalesce((SELECT max(r.seq) FROM public.tfai_fx_request r WHERE r.kind = p.kind AND p.currency = ANY (r.currencies) AND r.state = 'RECORDED'), 0)), n.finished_at
    FROM (SELECT DISTINCT x.kind, x.currencies[1] AS currency FROM public.tfai_fx_request x WHERE x.state = 'FAILED' AND cardinality(x.currencies) = 1 AND public.tfai_fx_own_fault(x.reason)) p
    CROSS JOIN LATERAL (SELECT x.state, x.reason, x.finished_at FROM public.tfai_fx_request x WHERE x.kind = p.kind AND p.currency = ANY (x.currencies) AND (x.state = 'RECORDED' OR (x.state = 'FAILED' AND cardinality(x.currencies) = 1 AND public.tfai_fx_own_fault(x.reason))) ORDER BY x.seq DESC LIMIT 1) n
   WHERE n.state = 'FAILED'
$fn$;
CREATE OR REPLACE FUNCTION public.tfai_fx_plan(OUT kind text, OUT currencies text[], OUT from_day date, OUT to_day date) RETURNS record LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_today date := public.tfai_today();
  v_since timestamptz := public.tfai_clock() - interval '170 minutes';
  v_silent jsonb := (SELECT coalesce(jsonb_object_agg(s.kind || ':' || s.currency, s.last_at), '{}'::jsonb) FROM public.tfai_fx_silent() s);
  v_all jsonb;    -- the currencies that were fetched before
  v_group bigint;
  n record;
  r record;
BEGIN
  -- backwards: the days before the first one that is needed, a year at a time, for one currency
  FOR n IN SELECT x.currency, x.day, p.first_day, w.covered_from, w.covered_to FROM public.tfai_fx_needs() x JOIN public.tfai_fx_published() p USING (currency) CROSS JOIN LATERAL public.tfai_fx_cover(x.currency) w WHERE x.day <= v_today ORDER BY x.currency LOOP
    CONTINUE WHEN (v_silent ->> ('BACKFILL:' || n.currency))::timestamptz > v_since;
    kind := 'BACKFILL';
    currencies := ARRAY[n.currency];
    IF n.covered_from IS NULL THEN
      from_day := greatest(n.day - 7, n.first_day, v_today - 365);
      to_day := v_today;
      RETURN;
    END IF;
    to_day := n.covered_from - 1;
    IF n.covered_from > greatest(n.day - 7, n.first_day) THEN
      from_day := greatest(n.day - 7, n.first_day, n.covered_from - 365);
      RETURN;
    END IF;
    IF n.covered_from > n.first_day AND NOT EXISTS (SELECT 1 FROM public.tfai_fx_rate x WHERE x.currency = n.currency AND x.day <= n.day) THEN  -- none in the seven days before: further back
      from_day := greatest(n.first_day, n.covered_from - 31);
      RETURN;
    END IF;
  END LOOP;
  -- forwards: the days since the last answer, and the week before them once more, because the Bank corrects rates
  SELECT coalesce(jsonb_agg(jsonb_build_object('cur', q.currency, 'upto', w.covered_to, 'late', NOT EXISTS (SELECT 1 FROM public.tfai_fx_rate x WHERE x.currency = q.currency AND x.day >= public.tfai_fx_expected()),
           'fresh', EXISTS (SELECT 1 FROM public.tfai_fx_request x WHERE x.kind = 'FORWARD' AND x.state = 'RECORDED' AND x.to_day = v_today AND x.finished_at > v_since AND q.currency = ANY (x.currencies)),
           'silent', v_silent ? ('FORWARD:' || q.currency)) ORDER BY q.currency), '[]'::jsonb) INTO v_all
    FROM public.tfai_fx_published() q CROSS JOIN LATERAL public.tfai_fx_cover(q.currency) w WHERE w.covered_to IS NOT NULL;
  -- an answer for several currencies was at fault: each one is asked for alone, so that the one at fault is found
  SELECT x.seq INTO v_group FROM (SELECT y.seq, y.state, y.reason FROM public.tfai_fx_request y WHERE y.kind = 'FORWARD' AND y.state <> 'OPEN' AND cardinality(y.currencies) > 1 ORDER BY y.seq DESC LIMIT 1) x WHERE x.state = 'FAILED' AND public.tfai_fx_own_fault(x.reason);
  SELECT q.c ->> 'cur' AS cur, (q.c ->> 'upto')::date AS upto INTO r FROM jsonb_array_elements(v_all) q (c)
   WHERE v_group IS NOT NULL AND (q.c -> 'late')::boolean AND NOT EXISTS (SELECT 1 FROM public.tfai_fx_request x WHERE x.kind = 'FORWARD' AND x.seq > v_group AND x.currencies = ARRAY[q.c ->> 'cur'] AND (x.state = 'RECORDED' OR (x.state = 'FAILED' AND public.tfai_fx_own_fault(x.reason)))) ORDER BY 1 LIMIT 1;
  IF NOT FOUND THEN
    SELECT string_agg(q.c ->> 'cur', ',' ORDER BY q.c ->> 'cur') AS cur, min((q.c ->> 'upto')::date) AS upto INTO r FROM jsonb_array_elements(v_all) q (c) WHERE NOT (q.c -> 'silent')::boolean
    HAVING bool_or((q.c -> 'late')::boolean AND NOT (q.c -> 'fresh')::boolean);
  END IF;
  IF NOT FOUND THEN  -- last the silent ones, each alone, as often as a failed question is repeated
    SELECT q.c ->> 'cur' AS cur, (q.c ->> 'upto')::date AS upto INTO r FROM jsonb_array_elements(v_all) q (c)
     WHERE (q.c -> 'silent')::boolean AND (q.c -> 'late')::boolean AND (v_silent ->> ('FORWARD:' || (q.c ->> 'cur')))::timestamptz <= v_since ORDER BY 1 LIMIT 1;
  END IF;
  IF FOUND THEN
    kind := 'FORWARD';
    currencies := string_to_array(r.cur, ',');
    from_day := r.upto - 7;
    to_day := least(v_today, from_day + 365);
    RETURN;
  END IF;
  kind := NULL;
  currencies := NULL;
  from_day := NULL;
  to_day := NULL;
END
$fn$;
-- The service as a whole: three failures in a row, each at another time. A currency that is silent alone is no fault of the service while another one answers
CREATE OR REPLACE FUNCTION public.tfai_fx_notice() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_others boolean := public.tfai_fx_others();
BEGIN
  IF (WITH f AS (SELECT x.seq, x.finished_at, cardinality(x.currencies) = 1 AND public.tfai_fx_own_fault(x.reason) AS own FROM public.tfai_fx_request x WHERE x.state = 'FAILED' AND x.seq > coalesce((SELECT max(y.seq) FROM public.tfai_fx_request y WHERE y.state = 'RECORDED'), 0))
      SELECT count(*) FROM f WHERE NOT (f.own AND v_others) AND NOT EXISTS (SELECT 1 FROM f e WHERE e.seq < f.seq AND e.finished_at > f.finished_at - interval '170 minutes')) < 3
     OR EXISTS (SELECT 1 FROM public.tfai_event_log l WHERE l.company_id IS NULL AND l.kind = 'FAULT' AND l.state = 'OPEN' AND l.source_ref = 'exchange-rates') THEN RETURN; END IF;
  PERFORM public.tfai_log_put(NULL, 'FAULT', 'FX-RATES', 'SYSTEM', false, 'The exchange rates of the Bank of Canada could not be fetched three times in a row. The system goes on trying; amounts in Canadian dollars are not affected.', 'exchange-rates', NULL, NULL);
END
$fn$;
CREATE FUNCTION public.tfai_fx_others() RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_fx_published() q WHERE (EXISTS (SELECT 1 FROM public.tfai_fx_needs() n WHERE n.currency = q.currency) OR (public.tfai_fx_cover(q.currency)).covered_to IS NOT NULL) AND NOT EXISTS (SELECT 1 FROM public.tfai_fx_silent() s WHERE s.currency = q.currency))
$fn$;
-- one notice for each silent currency, when nothing is left to ask for
CREATE FUNCTION public.tfai_fx_silent_notice() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  c record;
BEGIN
  IF NOT public.tfai_fx_others() THEN RETURN; END IF;
  FOR c IN SELECT DISTINCT s.currency FROM public.tfai_fx_silent() s WHERE NOT EXISTS (SELECT 1 FROM public.tfai_event_log l WHERE l.company_id IS NULL AND l.kind = 'FAULT' AND l.state = 'OPEN' AND l.source_ref = 'exchange-rates:' || s.currency) ORDER BY 1 LOOP
    PERFORM public.tfai_log_put(NULL, 'FAULT', 'FX-RATES', 'SYSTEM', false, 'The Bank of Canada gives no usable exchange rates for ' || c.currency || '. The other currencies are fetched; the system goes on asking for ' || c.currency || '. An own rate can be entered on the page of the exchange rates.', 'exchange-rates:' || c.currency, NULL, NULL);
  END LOOP;
END
$fn$;

-- ---- the codes of the ready chart of accounts (R-248), read in the guide RC4088, Rev. 23. A year that was closed before keeps the code of its day
CREATE FUNCTION public.tfai_chart_code_at(p_company uuid, p_account uuid, p_lock timestamptz, p_code text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_lock IS NULL OR p_account IS NULL OR v.content IS NULL THEN p_code ELSE v.content ->> 'gifi_code' END
    FROM (SELECT 1) one LEFT JOIN LATERAL (SELECT x.content FROM public.tfai_chart_account_version x WHERE x.company_id = p_company AND x.account_id = p_account AND x.changed_at <= p_lock ORDER BY x.version_no DESC LIMIT 1) v ON true
$fn$;
UPDATE public.tfai_chart_account a SET gifi_code = n.code, gifi_version = public.tfai_gifi_version(), version_no = a.version_no + 1, reason = 'Code of the guide RC4088, Rev. 23', changed_at = public.tfai_clock()
  FROM (VALUES ('Dividends declared, not yet paid', NULL, '2962'), ('Income received in advance', '2960', '2770'), ('Exchange differences', NULL, '8231'), ('Vehicle costs', NULL, '9281')) n (name, was, code)
 WHERE a.origin = 'STANDARD' AND a.name = n.name AND a.gifi_code IS NOT DISTINCT FROM n.was;

-- ---- what changes in the functions that are there: the text before, the text after
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_ai_steps_do(uuid, bigint, jsonb)',
$a$CASE WHEN x.record_id IS NULL THEN 'READ' WHEN x.read_kind NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR x.method NOT LIKE 'AI:%' THEN NULL
        WHEN s.id IS NULL THEN 'COMPARE' WHEN s.accepted_at IS NOT NULL THEN 'ENTER' END$a$,
$a$CASE WHEN x.record_id IS NULL THEN 'READ' WHEN public.tfai_second_due(p_company, x.record_id, x.read_kind, x.method) THEN 'COMPARE'
        WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') AND x.method LIKE 'AI:%' AND s.accepted_at IS NOT NULL THEN 'ENTER' END$a$],
    ['public.tfai_ai_steps_do(uuid, bigint, jsonb)',
$a$    UNION ALL SELECT 7, 'EXPLAIN', e.id::text$a$,
$a$    UNION ALL SELECT 6, 'COMPARE', x.id::text, x.name FROM x WHERE x.kind IN ('CRA_REPORT', 'CORPORATION', 'CPA_REPORT', 'TAX_SLIP') AND public.tfai_second_due(p_company, x.record_id, x.read_kind, x.method)
    -- a report that a check stopped is no finished work, although the AI can do nothing about it: a newer file or a corrected one ends it
    UNION ALL SELECT DISTINCT 5, 'STOPPED', w.source_id::text, s.original_filename FROM public.tfai_wave_report w JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = w.source_id
     WHERE w.company_id = p_company AND w.state = 'STOPPED' AND CASE WHEN w.period_to IS NULL THEN (public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = v_no ELSE w.period_to >= per.start_date AND coalesce(w.period_from, w.period_to) <= per.end_date END
       AND NOT EXISTS (SELECT 1 FROM public.tfai_wave_report y WHERE y.company_id = p_company AND y.seq > w.seq AND (y.source_id = w.source_id OR (y.state <> 'STOPPED' AND y.kind = w.kind AND y.period_to IS NOT DISTINCT FROM w.period_to AND y.period_from IS NOT DISTINCT FROM w.period_from)))
    UNION ALL SELECT 7, 'EXPLAIN', e.id::text$a$],
    ['public.tfai_ai_tools(text)', $a$extraction_submit,extraction_get,reference_register$a$, $a$extraction_submit,extraction_get,extraction_verify,reference_register$a$],
    ['public.tfai_book_balance(uuid, uuid)', $a$  v_open jsonb;
$a$, $a$  v_open jsonb;
  v_lock timestamptz;
$a$],
    ['public.tfai_book_balance(uuid, uuid)', $a$  v_open := public.tfai_book_carried(p_company, per);
$a$, $a$  v_open := public.tfai_book_carried(p_company, per);
  v_lock := public.tfai_fx_locked_at(p_company, per.end_date);  -- a closed year keeps the codes of the day it was closed
$a$],
    ['public.tfai_book_balance(uuid, uuid)', $a$max(c.gifi_code)$a$, $a$public.tfai_chart_code_at(p_company, z.id, v_lock, max(c.gifi_code))$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)', $a$'work_overview', 'letter_list') THEN$a$, $a$'work_overview', 'letter_list', 'reading_choose') THEN$a$],
    ['public.tfai_chart_standard()', $a$'已宣布未支付的股息', 'LIABILITY', NULL, NULL, false)$a$, $a$'已宣布未支付的股息', 'LIABILITY', '2962', NULL, true)$a$],
    ['public.tfai_chart_standard()', $a$'預收款', 'LIABILITY', '2960', NULL, false)$a$, $a$'預收款', 'LIABILITY', '2770', NULL, true)$a$],
    ['public.tfai_chart_standard()', $a$'匯兌差額', 'INCOME', NULL, NULL, false)$a$, $a$'匯兌差額', 'INCOME', '8231', NULL, true)$a$],
    ['public.tfai_chart_standard()', $a$'車輛費用', 'EXPENSE', NULL, NULL, false)$a$, $a$'車輛費用', 'EXPENSE', '9281', NULL, true)$a$],
    ['public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb)', $a$  n int := 0;
$a$, $a$  n int := 0;
  v_tb uuid;               -- only trial balances were imported: the newest one
  v_new jsonb := '{}';     -- account -> code, for the accounts that this entry brings
  v_name text;
  v_code text;
$a$],
    ['public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb)', $a$    FOR l IN SELECT x FROM jsonb_array_elements(p -> 'lines') x LOOP
$a$, $a$    v_tb := public.tfai_cpa_balance(p_company);
    FOR l IN SELECT x FROM jsonb_array_elements(p -> 'lines') x LOOP
$a$],
    ['public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb)', $a$      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', btrim(l ->> 'account'), $a$, $a$      v_name := btrim(l ->> 'account');
      IF v_tb IS NOT NULL THEN
        v_name := coalesce(public.tfai_cpa_account(p_company, v_name), (SELECT z.k FROM jsonb_object_keys(v_new) z (k) WHERE lower(z.k) = lower(v_name)));
        IF v_name IS NULL THEN  -- nobody named it before: its group and its code come with it
          v_name := btrim(l ->> 'account');
          v_code := btrim(coalesce(l ->> 'gifi_code', ''));
          IF length(v_name) > 60 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account', 'row', n, 'max', 60)); END IF;
          IF v_code = '' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'gifi_code', 'row', n, 'account', v_name)); END IF;
          IF coalesce(l ->> 'group', '') NOT IN ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'group', 'row', n, 'account', v_name, 'allowed', '["ASSET", "LIABILITY", "EQUITY", "INCOME", "EXPENSE"]'::jsonb)); END IF;
          IF v_code !~ '^[0-9]{4}$' OR public.tfai_chart_group(CASE WHEN v_code ~ '^[0-9]{4}$' THEN v_code END, NULL) IS DISTINCT FROM l ->> 'group' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'gifi_code', 'rule', 'GROUP', 'row', n, 'account', v_name)); END IF;
          v_new := v_new || jsonb_build_object(v_name, v_code);
        END IF;
      END IF;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', v_name, $a$],
    ['public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb)', $a$  IF v_kind = 'BOOK' THEN c := public.tfai_ledger_change_create($a$, $a$  FOR v_name, v_code IN SELECT z.key, z.value FROM jsonb_each_text(v_new) z ORDER BY 1 LOOP
    INSERT INTO public.tfai_coa_gifi (company_id, account_code, version_no, gifi_code, reason, report_id, set_by_id, set_at) VALUES (p_company, v_name, 1, v_code, left('New account of the adjusting entry ' || v_ref, 500), v_tb, p_user, public.tfai_clock());
    PERFORM public.tfai_audit(p_company, p_user, 'COA_GIFI_SET', 'coa_account:' || v_name, jsonb_build_object('version_no', 1, 'gifi_code', v_code, 'previous', NULL, 'report_id', v_tb));
  END LOOP;
  IF v_kind = 'BOOK' THEN c := public.tfai_ledger_change_create($a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id') FOR UPDATE;$a$,
$a$   WHERE company_id = p_company AND id = coalesce(public.tfai_uuid(p ->> 'record_id'), CASE WHEN NOT p ? 'record_id' THEN (SELECT z.id FROM public.tfai_extraction_record z
       WHERE z.company_id = p_company AND z.source_id = public.tfai_uuid(p ->> 'source_id') AND z.state = 'ACTIVE' AND z.method LIKE 'AI:%' AND public.tfai_second_kind(z.kind) ORDER BY z.seq DESC LIMIT 1) END) FOR UPDATE;$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$  IF r.kind NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR r.method$a$, $a$  IF NOT public.tfai_second_kind(r.kind) OR r.method$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$AND v.present AND v.key NOT LIKE 'line.%' AND NOT v_two ? v.key
$a$, $a$AND v.present AND NOT v_two ? v.key AND CASE WHEN public.tfai_second_paper(r.kind) THEN NOT p -> 'values' @> jsonb_build_array(jsonb_build_object('key', v.key, 'absent', true)) ELSE v.key NOT LIKE 'line.%' END
$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$    IF p ->> 'kind' IS NULL OR p ->> 'account_last4' IS NULL THEN$a$, $a$    IF p ->> 'kind' IS NULL OR (p ->> 'account_last4' IS NULL AND (r.account_last4 IS NOT NULL OR NOT public.tfai_second_paper(r.kind))) THEN$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$v_diff := v_diff || jsonb_build_object('key', 'kind', 'difference', 'DIFFERENT');$a$, $a$v_diff := v_diff || public.tfai_reading_differs(r.kind, 'kind', 'DIFFERENT', p ->> 'kind');$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$v_diff := v_diff || jsonb_build_object('key', 'account_last4', 'difference', 'DIFFERENT');$a$, $a$v_diff := v_diff || public.tfai_reading_differs(r.kind, 'account_last4', 'DIFFERENT', p ->> 'account_last4');$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$v_diff := v_diff || jsonb_build_object('key', 'currency', 'difference', 'DIFFERENT');$a$, $a$v_diff := v_diff || public.tfai_reading_differs(r.kind, 'currency', 'DIFFERENT', upper(coalesce(p ->> 'currency', 'CAD')));$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$      IF NOT v_two ? k THEN
        v_diff := v_diff || jsonb_build_object('key', k, 'difference', 'ONLY_IN_FIRST');$a$, $a$      CONTINUE WHEN public.tfai_second_paper(r.kind) AND public.tfai_reading_words(k, x ->> 'value', v_two ->> k);
      IF NOT v_two ? k THEN
        v_diff := v_diff || public.tfai_reading_differs(r.kind, k, 'ONLY_IN_FIRST', NULL);$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$ELSIF NOT public.tfai_reading_same(k, x ->> 'value', v_two ->> k) THEN$a$, $a$ELSIF NOT public.tfai_reading_agrees(r.kind, k, x ->> 'value', v_two ->> k) THEN$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$v_diff := v_diff || jsonb_build_object('key', k, 'difference', 'DIFFERENT');$a$, $a$v_diff := v_diff || public.tfai_reading_differs(r.kind, k, 'DIFFERENT', v_two ->> k);$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$jsonb_agg(jsonb_build_object('key', q.k, 'difference', 'ONLY_IN_SECOND') ORDER BY q.k)$a$, $a$jsonb_agg(public.tfai_reading_differs(r.kind, q.k, 'ONLY_IN_SECOND', v_two ->> q.k) ORDER BY q.k)$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$OR q.k IN ('period_start', 'period_end', 'opening_balance', 'closing_balance'))$a$, $a$OR q.k IN ('period_start', 'period_end', 'opening_balance', 'closing_balance') OR (public.tfai_second_paper(r.kind) AND NOT public.tfai_reading_words(q.k, NULL, v_two ->> q.k)))$a$],
    ['public.tfai_extraction_verify_do(uuid, bigint, jsonb)', $a$v.record_id = r.id AND v.present AND v.key NOT LIKE 'line.%'),
$a$, $a$v.record_id = r.id AND v.present AND (v.key NOT LIKE 'line.%' OR public.tfai_second_paper(r.kind))),
$a$],
    ['public.tfai_fx_lookup(uuid, text, date, text)', $a$OR c.covered_from <= c.first_day THEN$a$, $a$OR c.covered_from <= c.first_day OR EXISTS (SELECT 1 FROM public.tfai_fx_silent() s WHERE s.kind = 'BACKFILL' AND s.currency = c.code) THEN$a$],
    ['public.tfai_fx_rate_list_do(uuid, bigint, jsonb)', $a$ LIMIT 1), 'covers', (SELECT$a$, $a$ LIMIT 1),
                  'silent', (SELECT coalesce(jsonb_agg(jsonb_build_object('currency', s.currency, 'reason', s.reason, 'since', s.since) ORDER BY s.currency, s.kind), '[]'::jsonb) FROM public.tfai_fx_silent() s), 'covers', (SELECT$a$],
    ['public.tfai_fx_read(public.tfai_fx_request, integer, text)', $a$  IF p_status IS DISTINCT FROM 200 THEN$a$, $a$  IF p_status IN (400, 404) THEN RETURN '{"reason": "NO_SERIES"}'; END IF;
  IF p_status IS DISTINCT FROM 200 THEN$a$],
    ['public.tfai_fx_step(jsonb, text, jsonb)', $a$q.finished_at > v_now - interval '170 minutes' THEN RETURN$a$, $a$q.finished_at > v_now - interval '170 minutes' AND NOT public.tfai_fx_own_fault(q.reason) THEN RETURN$a$],
    ['public.tfai_fx_step(jsonb, text, jsonb)', $a$    IF w.kind IS NULL THEN RETURN '{"ok": true, "state": "NOTHING"}'; END IF;$a$, $a$    IF w.kind IS NULL THEN
      PERFORM public.tfai_fx_silent_notice();
      RETURN jsonb_build_object('ok', true, 'state', CASE WHEN q.state = 'FAILED' AND q.finished_at > v_now - interval '170 minutes' THEN 'WAIT' ELSE 'NOTHING' END);
    END IF;$a$],
    ['public.tfai_fx_step(jsonb, text, jsonb)', $a$  PERFORM public.tfai_log_fault_over(NULL, 'exchange-rates');
$a$, $a$  PERFORM public.tfai_log_fault_over(NULL, 'exchange-rates');
  PERFORM public.tfai_log_fault_over(NULL, 'exchange-rates:' || z.cur) FROM unnest(q.currencies) z (cur) WHERE NOT EXISTS (SELECT 1 FROM public.tfai_fx_silent() s WHERE s.currency = z.cur);
$a$],
    ['public.tfai_gst_checks(uuid, date, date, jsonb)', $a$'BAD_ARITHMETIC', $a$, $a$'BAD_ARITHMETIC', 'SMALL_DIFFERENCE', $a$],
    ['public.tfai_invoice_code_text(text)', $a$    ('COST_DOCUMENT_GAP', 'A bill seems to be missing'),
$a$, $a$    ('COST_DOCUMENT_GAP', 'A bill seems to be missing'),
    ('SMALL_DIFFERENCE', 'The parts and the total differ by a small amount'), ('WRONG_YEAR', 'In the folder of another fiscal year'), ('OTHER_READING', 'Another reading of the same file'),
$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)', $a$    IF v_ask IS NOT NULL THEN
$a$, $a$    IF v_ask IS NOT NULL THEN
      -- the reason of a list was given for one finding: what else came up is looked at by itself
      IF p ? 'finding' AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' IS DISTINCT FROM p ->> 'finding') THEN PERFORM public.tfai_refuse('E-INVOICE-REASON', jsonb_build_object('field', 'reason', 'items', v_ask)); END IF;
$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)', $a$      -- "no duplicate" holds for both of them
$a$, $a$      IF v_ask @> '[{"code": "SMALL_DIFFERENCE"}]' THEN  -- the printed total counts: the document stops no proposal any more
        FOR k IN SELECT e.id FROM public.tfai_exception e WHERE e.company_id = p_company AND e.status = 'OPEN' AND e.code = 'DOCUMENT_TOTAL_MISMATCH' AND e.subject_type = 'SOURCE' AND e.subject_id = v_source LOOP
          PERFORM public.tfai_exc_resolve_system(p_company, k.id, p_user, v_reason, 'Accepted in the review of the invoice: the printed total counts');
        END LOOP;
      END IF;
      -- "no duplicate" holds for both of them
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$  v_included boolean;
$a$, $a$  v_included boolean;
  v_off bigint;   -- by how much the parts miss the printed total
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$    IF v_sub + coalesce(v_tax, 0) + v_other + v_tip <> d.total_minor
       OR (jsonb_array_length(d.lines) > 0 AND NOT v_included AND (SELECT sum((l ->> 'amount_minor')::bigint) FROM jsonb_array_elements(d.lines) l) NOT IN (v_sub, d.total_minor)) THEN
      f := f || '{"code": "BAD_ARITHMETIC"}';
    END IF;
$a$, $a$    v_off := greatest(abs(v_sub + coalesce(v_tax, 0) + v_other + v_tip - d.total_minor), CASE WHEN jsonb_array_length(d.lines) > 0 AND NOT v_included THEN
      (SELECT least(abs(q.s - v_sub), abs(q.s - d.total_minor)) FROM (SELECT sum((l ->> 'amount_minor')::bigint) AS s FROM jsonb_array_elements(d.lines) l) q) END);
    IF v_off > 0 AND v_off <= power(10, (SELECT z.exponent FROM public.tfai_currency z WHERE z.code = d.currency)) THEN
      f := f || jsonb_build_object('code', 'SMALL_DIFFERENCE', 'detail', public.tfai_minor_decimal(v_off, d.currency) || ' ' || d.currency);
      v_sub := d.total_minor - coalesce(v_tax, 0) - v_other - v_tip;  -- the printed total counts
    ELSIF v_off > 0 THEN f := f || '{"code": "BAD_ARITHMETIC"}'; END IF;
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$'IN_ALLOWANCE', 'OFFICE_SHARE_MISSING') AND NOT x ? 'accepted')$a$, $a$'IN_ALLOWANCE', 'OFFICE_SHARE_MISSING', 'SMALL_DIFFERENCE') AND NOT x ? 'accepted')$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$ARRAY['side', 'view', 'source_id', 'after', 'filter']$a$, $a$ARRAY['side', 'view', 'source_id', 'after', 'filter', 'finding']$a$],
    ['public.tfai_invoice_finding_weight(text)', $a$'COST_AS_INCOME') THEN 'REASON'$a$, $a$'COST_AS_INCOME', 'SMALL_DIFFERENCE') THEN 'REASON'$a$],
    ['public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb)', $a$  IF v_pick IS NULL OR p ? 'after' THEN
$a$, $a$  IF p ->> 'filter' = 'FINDING' THEN RETURN public.tfai_invoice_finding_page(p_company, v_rows, p ->> 'finding'); END IF;
  IF v_pick IS NULL OR p ? 'after' THEN
$a$],
    ['public.tfai_ledger_change_create(uuid, bigint, text, uuid, text, date, text, jsonb, text)', $a$  v_bad text[] := public.tfai_coa_refused(p_company, p_lines);$a$, $a$  v_bad text[] := CASE WHEN p_origin = 'CPA_ADJUSTMENT' THEN public.tfai_cpa_refused(p_company, p_lines) ELSE public.tfai_coa_refused(p_company, p_lines) END;$a$],
    ['public.tfai_log_rule(text, jsonb)', $a$      ('DENY_RESET', 'EVENT', false, $a$, $a$      ('READING_CHOSEN', 'EVENT', true, 'A person chose between two readings of a document.'),
      ('DENY_RESET', 'EVENT', false, $a$],
    ['public.tfai_rec_compute(uuid, public.tfai_fiscal_period, boolean, jsonb, jsonb)', $a$  IF NOT v_over THEN v_gaps := $a$, $a$  -- an investment statement that was read once, or in two ways, leaves its account open and stops nothing else
  v_gaps := v_gaps || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', 'INVESTMENT_NOT_CONFIRMED', 'source_id', w.source_id, 'name', coalesce('*' || w.last4, w.name))) ORDER BY w.name, w.source_id), '[]'::jsonb) FROM public.tfai_reading_waits(p_company, per, '{INVESTMENT_STATEMENT}') w);
  IF NOT v_over THEN v_gaps := $a$],
    ['public.tfai_rec_facts(uuid, public.tfai_fiscal_period)', $a$ FROM public.tfai_rec_link(p_company) k))::text, 'UTF8')), 'hex')$a$, $a$ FROM public.tfai_rec_link(p_company) k))::text || coalesce((SELECT string_agg(w.source_id::text, ';' ORDER BY w.source_id) FROM public.tfai_reading_waits(p_company, per, '{INVESTMENT_STATEMENT}') w), ''), 'UTF8')), 'hex')$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)', $a$'INVOICE', 'BILL', 'RECEIPT', 'OTHER')$a$, $a$'INVOICE', 'BILL', 'RECEIPT', 'OTHER', 'ASSESSMENT_NOTICE', 'TAX_RETURN', 'CPA_FINAL_STATEMENTS', 'INVESTMENT_STATEMENT')$a$],
    ['public.tfai_second_reading_check(uuid, uuid)', $a$  IF jsonb_array_length(r.validation -> 'failed') > 0
$a$, $a$  IF public.tfai_second_paper(r.kind) THEN  -- a paper continues no account: two readings that agree are enough
    RETURN jsonb_build_object('basis', 'TWO_READINGS', 'reasons', to_jsonb(v_reasons || CASE WHEN jsonb_array_length(r.validation -> 'failed') > 0 THEN ARRAY['CHECK_FAILED'] ELSE '{}'::text[] END));
  END IF;
  IF jsonb_array_length(r.validation -> 'failed') > 0
$a$],
    ['public.tfai_second_reading_holds(uuid, uuid)', $a$r.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')$a$, $a$public.tfai_second_kind(r.kind)$a$],
    ['public.tfai_supdoc_propose_plan_do(uuid, bigint, jsonb)', $a$  IF d.totals_state = 'MISMATCH' THEN$a$, $a$  IF d.totals_state = 'MISMATCH' AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, 'EXPENSE') a WHERE a.subject = 'DOC:' || d.id AND a.question = 'FINDING' AND a.target = 'SMALL_DIFFERENCE' AND a.answer = 'ACCEPT') THEN$a$],
    ['public.tfai_tax_compare_do(uuid, bigint, jsonb)', $a$  x jsonb;
$a$, $a$  x jsonb;
  c jsonb;
  v_waits jsonb;
$a$],
    ['public.tfai_tax_compare_do(uuid, bigint, jsonb)', $a$  r := public.tfai_rec_latest(p_company, per.id);
$a$, $a$  r := public.tfai_rec_latest(p_company, per.id);
  c := public.tfai_tax_marked(public.tfai_tax_compared(p_company, per, x), x);
  v_waits := public.tfai_tax_waits(p_company, per);  -- a return or a notice that was read once only, or in two ways
  IF v_waits <> '[]'::jsonb THEN c := c || '{"ready": false}'; END IF;
$a$],
    ['public.tfai_tax_compare_do(uuid, bigint, jsonb)', $a$'tax', jsonb_build_object('state', x -> 'state', 'missing', x -> 'missing', 'unsupported', x -> 'unsupported'), 'compared', public.tfai_tax_compared(p_company, per, x),$a$, $a$'tax', public.tfai_tax_answered(x), 'compared', c, 'waits', CASE WHEN v_waits <> '[]'::jsonb THEN v_waits END,$a$],
    ['public.tfai_tool_decision_list(jsonb)', $a$  RETURN public.tfai_user_decision_list_do($a$, $a$  IF public.tfai_held_here() THEN RETURN public.tfai_held_decisions(public.tfai_ctx_company_id(), p); END IF;
  RETURN public.tfai_user_decision_list_do($a$],
    ['public.tfai_tool_invoice_mark(jsonb)', $a$p - 'in_list')$a$, $a$p - ARRAY['in_list', 'finding'])$a$],
    ['public.tfai_tool_proposal_get(jsonb)', $a$  RETURN j || $a$, $a$  IF public.tfai_held_here() THEN RETURN jsonb_build_object('held', true, 'proposal_id', j -> 'proposal_id', 'kind', j -> 'kind', 'status', j -> 'status'); END IF;
  RETURN j || $a$],
    ['public.tfai_tool_proposal_list(jsonb)', $a$  SELECT jsonb_build_object('proposals', coalesce(jsonb_agg(public.tfai_proposal_json(x.id) ORDER BY x.created_at DESC), '[]'))
    FROM (SELECT id, created_at FROM$a$, $a$  SELECT CASE WHEN public.tfai_held_here() THEN jsonb_build_object('held', true, 'proposals', coalesce(jsonb_agg(jsonb_build_object('proposal_id', x.id, 'kind', x.kind, 'status', x.status, 'created_at', x.created_at) ORDER BY x.created_at DESC), '[]'))
         ELSE jsonb_build_object('proposals', coalesce(jsonb_agg(public.tfai_proposal_json(x.id) ORDER BY x.created_at DESC), '[]')) END
    FROM (SELECT id, kind, status, created_at FROM$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

-- ---- rights and tools
REVOKE ALL ON FUNCTION public.tfai_held_decisions(uuid, jsonb), public.tfai_held_here(), public.tfai_tax_touch(text, text), public.tfai_tax_answered(jsonb), public.tfai_tax_marked(jsonb, jsonb), public.tfai_second_paper(text), public.tfai_second_kind(text),
  public.tfai_second_due(uuid, uuid, text, text), public.tfai_reading_words(text, text, text), public.tfai_reading_figure(text), public.tfai_reading_agrees(text, text, text, text), public.tfai_reading_differs(text, text, text, text), public.tfai_reading_waits(uuid, public.tfai_fiscal_period, text[]), public.tfai_tax_waits(uuid, public.tfai_fiscal_period),
  public.tfai_reading_choose_do(uuid, bigint, jsonb), public.tfai_tool_reading_choose(jsonb), public.tfai_invoice_finding_field(text), public.tfai_invoice_finding_listed(text), public.tfai_invoice_list_check(uuid, uuid, uuid, text, text), public.tfai_invoice_finding_page(uuid, jsonb, text),
  public.tfai_cpa_balance(uuid), public.tfai_cpa_account(uuid, text), public.tfai_cpa_refused(uuid, jsonb), public.tfai_fx_own_fault(text), public.tfai_fx_silent(), public.tfai_fx_others(), public.tfai_fx_silent_notice(), public.tfai_chart_code_at(uuid, uuid, timestamptz, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_held_decisions(uuid, jsonb), public.tfai_held_here(), public.tfai_reading_choose_do(uuid, bigint, jsonb), public.tfai_tool_reading_choose(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('reading_choose', 'tfai_tool_reading_choose', true, 'DENY_READING_CHOOSE', 'extraction_record', 'record_id', false, 'IMPORT_SOURCES', false, false, '{record_id,choices}', '{"choices": {"type": "array", "items": {"type": "object"}}}', 'NO', 'CPA_FIRST',
        'Choose between two readings of one document that differ, by a person in the web app only: record_id and choices [{key, take}] with take FIRST or SECOND for each value that differs. Both readings stay in the history.');
UPDATE public.tfai_tool SET params = params || '{source_id}'::text[], description = 'The second reading of a bank or card statement, an investment statement, a notice of assessment, a tax return or the final statements of a CPA that extraction_submit recorded. Call it with record_id or source_id alone first: it names the keys to read (head_keys, line_fields, the number of the first line). Then open the document again, read every value from the page and not from the first reading, and call it with record_id, kind, account_last4, currency and values [{key, value}], the lines numbered in printed order; a value that the page does not have is given as {key, absent: true}. A bank or card statement is accepted when both readings agree, the balances add up and the statement continues the account; statement_import may then use it without the user''s confirmation. Every other document is accepted when both readings agree. Otherwise the reasons are named: correct a wrong first reading with extraction_submit, import an earlier statement that is missing first, or leave the choice to a person in the web app. One second reading per record; afterwards record_id alone checks again.'
 WHERE name = 'extraction_verify';
UPDATE public.tfai_tool SET description = 'The decisions reserved to the user that an AI host proposed (default PENDING; or CONFIRMED, DECLINED, ALL), newest first: the tool, the input, the subject they are bound to, the dry-run preview and, for a pending one, whether its subject is unchanged. The user confirms or declines them in the web app, view Decisions. A client whose CPA releases the results gets the tool, the day and the state only (held).' WHERE name = 'decision_list';
UPDATE public.tfai_tool SET description = 'One proposal with problems. A client whose CPA releases the results gets its kind and state only (held).' WHERE name = 'proposal_get';
UPDATE public.tfai_tool SET description = 'Proposals, optionally by status. A client whose CPA releases the results gets kind, state and day only (held).' WHERE name = 'proposal_list';
UPDATE public.tfai_tool SET params = params || '{finding}'::text[], description = 'The decision of a person on one invoice, in the web app only: ACCEPTED (it counts and gets its number; values holds the fields that were corrected), REPLACE (a corrected one is requested), REJECTED or NOT_INVOICE with document_kind. A change after a decision needs a reason. invoices ([{source_id, record_id}], up to 50, instead of source_id) decides the marked ones of a list together: ACCEPTED without a question, or with finding and one reason those that have only this finding; REPLACE and REJECTED with one reason; NOT_INVOICE with one document_kind. What does not fit stays and is named in left with its findings.' WHERE name = 'invoice_mark';
UPDATE public.tfai_tool SET params = params || '{finding}'::text[], description = 'The invoices of one fiscal year, or all of them, with the state of the review: waiting, accepted, rejected, to be replaced or not an invoice, and the number each one got. view REVIEW gives the invoices to review with one of them in full: the one of source_id, else the first that waits; after names the one before it, filter QUESTION leaves only those with a question, filter CLEAR lists those without any, filter FINDING groups those that wait by question and lists the ones of finding.' WHERE name = 'invoice_documents';
UPDATE public.tfai_tool SET description = replace(replace(description, 'ready is true when no line is without a reason and none is an error of the system.', 'ready is true when no line is without a reason, none is an error of the system and no return or notice waits for its second reading (waits). tax.state QUESTIONS_OPEN: calculated, but the questions with open true can still change the lines they name, and those lines carry open.'), '  ', ' ') WHERE name = 'tax_compare';
UPDATE public.tfai_tool SET description = replace(description, 'BOOK with lines (account, debit or credit),', 'BOOK with lines (account, debit or credit; where only trial balances were imported, an account that they do not have also needs group, one of ASSET, LIABILITY, EQUITY, INCOME, EXPENSE, and gifi_code, its code in the guide RC4088),') WHERE name = 'cpa_adjustment_record';
UPDATE public.tfai_tool SET description = replace(description, 'when the last download worked.', 'when the last download worked, and the currencies for which the Bank gives no usable rates (silent).') WHERE name = 'fx_rate_list';
UPDATE public.tfai_tool SET description = replace(description, 'do a step only when that list is empty.', 'do a step only when that list is empty. STOPPED names a ledger report that a check stopped: a person brings a corrected one.') WHERE name = 'ai_steps';
