-- Reverse of wp03_exceptions.sql: no risk floors, thresholds, dispositions, system resolution, TFAI-CHK-2 checks,
-- dependency scope or completion; exception_raise, exception_resolve, exception_list, the worklist, dependency_status and
-- the DRAFT workpaper export as before WP-03 increment D; schema head 13. Refused while a threshold, a disposition, an
-- exception on an extracted value or a REVIEW_REQUIRED, DOCUMENT_TOTAL_MISMATCH or CURRENCY_ARITHMETIC exception exists
-- (product rule 5: the schema never drops business history; only the Owner's reset clears a company, after its verified
-- backup). Risks raised to a floor and review dates set at the raise stay as stored (R0 columns).
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_exception_threshold) OR EXISTS (SELECT 1 FROM public.tfai_exception_disposition)
     OR EXISTS (SELECT 1 FROM public.tfai_exception WHERE subject_type = 'EXTRACTED_VALUE'
                   OR code IN ('REVIEW_REQUIRED', 'DOCUMENT_TOTAL_MISMATCH', 'CURRENCY_ARITHMETIC')) THEN
    RAISE EXCEPTION 'E-EXCEPTION-HISTORY: exception history exists; the WP-03 increment D migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name IN ('exception_threshold_set', 'exception_disposition', 'statement_balance_confirm');
UPDATE public.tfai_tool SET description = 'Raise a catalogue exception on a source of the company, with a note.'
 WHERE name = 'exception_raise';
UPDATE public.tfai_tool SET description = 'List exceptions of the company (status OPEN, RESOLVED or ALL).'
 WHERE name = 'exception_list';
DROP TRIGGER tfai_exception_risk ON public.tfai_exception;
DROP TRIGGER tfai_statement_gap_fill ON public.tfai_statement;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id),
                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1));$a$,
    $a$                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id));$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21
    || E'\n';
  v_csv :=$a$,
    $a$    || E'\n';
  v_csv :=$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_workpaper_export(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse of tfai_tool_workpaper_export: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$      'check', public.tfai_dep_verdict(p_company, v_kind, v_id, v_ver),
      'completion', public.tfai_dep_completion(p_company, v_kind, v_id, v_ver));  -- WP-03 FU-21$a$,
    $a$      'check', public.tfai_dep_verdict(p_company, v_kind, v_id, v_ver));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_dependency_status_do(uuid, jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse of tfai_dependency_status_do: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  SELECT public.tfai_r0_worklist(p) || public.tfai_exc_worklist(public.tfai_ctx_company_id())  -- WP-03 FU-21
    || jsonb_build_object('settings', ($a$,
    $a$  SELECT public.tfai_r0_worklist(p) || jsonb_build_object('settings', ($a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_worklist(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse of tfai_tool_worklist: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$(SELECT risk, count(*) n FROM public.tfai_exception WHERE status = 'OPEN'
                    AND public.tfai_exc_status(company_id, id, status) = 'OPEN' GROUP BY risk)$a$,
    $a$(SELECT risk, count(*) n FROM public.tfai_exception WHERE status = 'OPEN' GROUP BY risk)$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_worklist_b09(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse of tfai_worklist_b09: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  IF e.code IN ('MATCH_DIFFERENCE', 'BALANCE_MISMATCH', 'BALANCE_FAILED', 'CONTINUITY_GAP',
                 'DOCUMENT_TOTAL_MISMATCH') THEN  -- WP-03 FU-21$a$,
    $a$  IF e.code IN ('MATCH_DIFFERENCE') THEN$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_exception_resolve(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse of tfai_tool_exception_resolve: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_tool_exception_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_status text := coalesce(p->>'status', 'OPEN');
BEGIN
  IF v_status NOT IN ('OPEN', 'RESOLVED', 'ALL') OR coalesce(p->>'risk', 'INFO') NOT IN ('INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
     OR (p->>'subject_id' IS NOT NULL AND public.tfai_uuid(p->>'subject_id') IS NULL)
     OR (p->>'subject_type' IS NOT NULL AND p->>'subject_type' !~ '^[A-Z_]{1,40}$') THEN
    RAISE EXCEPTION 'E-INPUT-FILTER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN (SELECT jsonb_build_object('exceptions', coalesce(jsonb_agg(jsonb_build_object(
           'exception_id', e.id, 'code', e.code, 'risk', e.risk, 'status', e.status,
           'subject_type', e.subject_type, 'subject_id', e.subject_id, 'raised_by_kind', e.raised_by_kind,
           'raised_at', e.raised_at, 'resolution_reason', e.resolution_reason, 'evidence_refs', e.evidence_refs)
           ORDER BY e.status, e.raised_at DESC), '[]'))
    FROM (SELECT * FROM public.tfai_exception
           WHERE (v_status = 'ALL' OR status = v_status)
             AND (p->>'risk' IS NULL OR risk = p->>'risk')
             AND (p->>'subject_type' IS NULL OR subject_type = p->>'subject_type')
             AND (p->>'subject_id' IS NULL OR subject_id = public.tfai_uuid(p->>'subject_id'))
           ORDER BY status, raised_at DESC LIMIT 500) e);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_exception_raise(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_type text := coalesce(p->>'subject_type', '');
  v_sid uuid := public.tfai_uuid(p->>'subject_id');
  v_code text := coalesce(p->>'code', '');
  v_note text := btrim(coalesce(p->>'note', ''));
  v_risk text;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  IF v_type <> 'SOURCE' OR v_sid IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  v_risk := public.tfai_exc_member_risk(v_type, v_code);
  IF v_risk IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-CODE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_note = '' OR length(v_note) > 1000 THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM 1 FROM public.tfai_source_record WHERE id = v_sid;  -- RLS: context company only
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), public.tfai_ctx_company_id(), v_code, v_risk, v_type, v_sid,
          jsonb_build_object('note', v_note), 'USER', public.tfai_ctx_user_id(), 'OPEN', now(), '', '')
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('EXCEPTION_RAISED', 'exception:' || v_id,
    jsonb_build_object('code', v_code, 'risk', v_risk, 'origin', 'USER', 'subject', 'source:' || v_sid));
  RETURN jsonb_build_object('exception_id', v_id, 'risk', v_risk);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_dep_verdict(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_dep_consumer;
  e jsonb;
  p jsonb;
  x record;
  v_state text;
BEGIN
  SELECT * INTO s FROM public.tfai_dep_consumer
   WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DEP-BLOCKED', 'reason', 'NO_DEPENDENCY_RECORD');
  END IF;
  SELECT ex.id exception_id, d.producer_kind, d.producer_id INTO x
    FROM public.tfai_dependency d
    JOIN public.tfai_exception ex ON ex.company_id = d.company_id AND ex.status = 'OPEN'
                                 AND ex.risk IN ('HIGH', 'CRITICAL')
   WHERE d.company_id = p_company AND d.consumer_kind = p_kind AND d.consumer_id = p_id AND d.consumer_version = p_version
     AND (ex.subject_id = d.producer_id
          OR (d.producer_kind = 'TXN_LINE' AND ex.subject_id IN
                (SELECT t.statement_id FROM public.tfai_txn_line t WHERE t.company_id = d.company_id AND t.id = d.producer_id
                 UNION ALL
                 SELECT t.source_id FROM public.tfai_txn_line t WHERE t.company_id = d.company_id AND t.id = d.producer_id))
          OR (d.producer_kind = 'EXTRACTED_VALUE' AND ex.subject_id IN
                (SELECT r.source_id FROM public.tfai_extracted_value v JOIN public.tfai_extraction_record r
                    ON r.company_id = v.company_id AND r.id = v.record_id
                  WHERE v.company_id = d.company_id AND v.id = d.producer_id
                 UNION ALL
                 SELECT r.statement_id FROM public.tfai_extracted_value v JOIN public.tfai_extraction_record r
                    ON r.company_id = v.company_id AND r.id = v.record_id
                  WHERE v.company_id = d.company_id AND v.id = d.producer_id)))
   ORDER BY ex.raised_at, ex.id LIMIT 1;
  IF FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DEP-BLOCKED', 'producer_kind', x.producer_kind,
                              'producer_id', x.producer_id, 'reason', 'EXCEPTION', 'exception_id', x.exception_id);
  END IF;
  e := public.tfai_dep_evaluate(p_company, p_kind, p_id, p_version);
  v_state := (ARRAY['CURRENT', 'STALE', 'BLOCKED'])[greatest(public.tfai_dep_rank(s.dep_state),
                                                             public.tfai_dep_rank(e->>'state')) + 1];
  IF v_state = 'CURRENT' THEN RETURN jsonb_build_object('ok', true, 'state', 'CURRENT'); END IF;
  p := coalesce(e->'producers'->0, s.dep_reason->'producers'->0, '{}'::jsonb);
  RETURN jsonb_build_object('ok', false, 'state', v_state,
                            'code', CASE v_state WHEN 'BLOCKED' THEN 'E-DEP-BLOCKED' ELSE 'E-DEP-STALE' END,
                            'producer_kind', p->>'producer_kind', 'producer_id', p->>'producer_id',
                            'reason', coalesce(p->>'reason', 'RECOMPUTE_REQUIRED'));
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_extraction_statement_check() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb;
BEGIN
  IF NEW.method <> 'PARSER' AND NEW.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') THEN
    FOR f IN SELECT x FROM jsonb_array_elements(NEW.validation -> 'failed') x
              WHERE x ->> 'check' IN ('TOTALS', 'PERIOD') LOOP
      PERFORM public.tfai_check_raise(NEW.company_id, 'BALANCE_MISMATCH', 'SOURCE', NEW.source_id,
                                      jsonb_build_object('check', f ->> 'check', 'record_id', NEW.id));
    END LOOP;
  END IF;
  RETURN NEW;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_extract_validate(p_kind text, p_currency text, p_values jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  failed jsonb := '[]'::jsonb;
  passed text[] := '{}';
  bad text[] := '{}';
  vals jsonb := '{}'::jsonb;  -- key -> value of the present values
  v_open numeric; v_close numeric; v_sum numeric := 0;
  v_start date; v_end date; d date;
  k text;
  v_lines text[] := '{}';
  v_out text[] := '{}';
BEGIN
  FOR x IN SELECT * FROM jsonb_array_elements(p_values) LOOP
    IF (x ->> 'present')::boolean THEN
      vals := vals || jsonb_build_object(x ->> 'key', x ->> 'value');
      IF public.tfai_extract_key_type(x ->> 'key') = 'AMOUNT'
         AND NOT public.tfai_field_valid('F-070', to_jsonb(x ->> 'value')) THEN
        bad := bad || (x ->> 'key');
      ELSIF public.tfai_extract_key_type(x ->> 'key') = 'DATE' AND public.tfai_iso_date(x ->> 'value') IS NULL THEN
        bad := bad || (x ->> 'key');
      END IF;
    END IF;
  END LOOP;
  IF cardinality(bad) > 0 THEN
    failed := failed || jsonb_build_object('check', 'FORMAT', 'keys', to_jsonb(bad));
  ELSE
    passed := passed || 'FORMAT'::text;
  END IF;
  IF p_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') THEN
    IF NOT (vals ? 'opening_balance' AND vals ? 'closing_balance' AND vals ? 'period_start' AND vals ? 'period_end') THEN
      failed := failed || jsonb_build_object('check', 'REQUIRED', 'keys', to_jsonb(ARRAY(
                  SELECT q FROM unnest(ARRAY['opening_balance', 'closing_balance', 'period_start', 'period_end']) q
                   WHERE NOT vals ? q)));
    ELSE
      passed := passed || 'REQUIRED'::text;
    END IF;
    IF cardinality(bad) = 0 AND vals ? 'opening_balance' AND vals ? 'closing_balance' THEN
      v_open := (vals ->> 'opening_balance')::numeric;
      v_close := (vals ->> 'closing_balance')::numeric;
      FOR k IN SELECT q FROM jsonb_object_keys(vals) q WHERE q ~ '^line\.[^.]+\.amount$' ORDER BY q LOOP
        v_sum := v_sum + (vals ->> k)::numeric;
        v_lines := v_lines || k;
      END LOOP;
      IF v_open + v_sum = v_close THEN
        passed := passed || 'TOTALS'::text;
      ELSE
        failed := failed || jsonb_build_object('check', 'TOTALS',
                    'keys', to_jsonb(ARRAY['opening_balance', 'closing_balance'] || v_lines));
      END IF;
    END IF;
    IF cardinality(bad) = 0 AND vals ? 'period_start' AND vals ? 'period_end' THEN
      v_start := (vals ->> 'period_start')::date;
      v_end := (vals ->> 'period_end')::date;
      FOR k IN SELECT q FROM jsonb_object_keys(vals) q WHERE q ~ '^line\.[^.]+\.date$' ORDER BY q LOOP
        d := (vals ->> k)::date;
        IF d < v_start OR d > v_end THEN v_out := v_out || k; END IF;
      END LOOP;
      IF v_start > v_end THEN v_out := ARRAY['period_start', 'period_end'] || v_out; END IF;
      IF cardinality(v_out) = 0 THEN
        passed := passed || 'PERIOD'::text;
      ELSE
        failed := failed || jsonb_build_object('check', 'PERIOD', 'keys', to_jsonb(v_out));
      END IF;
    END IF;
  ELSIF p_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND cardinality(bad) = 0
        AND vals ? 'subtotal' AND vals ? 'tax_amount' AND vals ? 'total' THEN
    IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric - (vals ->> 'total')::numeric) <= 0.01 THEN
      passed := passed || 'TOTALS'::text;
    ELSE
      failed := failed || jsonb_build_object('check', 'TOTALS', 'keys', '["subtotal", "tax_amount", "total"]'::jsonb);
    END IF;
  END IF;
  RETURN jsonb_build_object('check_set', 'TFAI-CHK-1', 'values_sha256', public.tfai_values_sha256(p_values),
                            'currency', p_currency, 'passed', to_jsonb(passed), 'failed', failed);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_extract_key_type(p_key text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_key ~ '(^|\.)(amount|opening_balance|closing_balance|total|subtotal|tax_amount|balance)$' THEN 'AMOUNT'
    WHEN p_key ~ '(^|\.)(date|period_start|period_end|issue_date|due_date)$' THEN 'DATE'
    ELSE 'TEXT' END
$fn$;

DROP FUNCTION public.tfai_tool_exception_threshold_set(jsonb), public.tfai_tool_exception_disposition(jsonb),
  public.tfai_tool_statement_balance_confirm(jsonb), public.tfai_exc_worklist(uuid), public.tfai_exc_thresholds(uuid),
  public.tfai_exc_subject_exists(uuid, text, uuid), public.tfai_statement_balance_confirm_do(uuid, bigint, jsonb),
  public.tfai_exception_disposition_do(uuid, bigint, jsonb), public.tfai_exception_threshold_set_do(uuid, bigint, jsonb),
  public.tfai_exc_scope(uuid, text, uuid), public.tfai_dep_completion_md(uuid, uuid),
  public.tfai_dep_completion(uuid, text, uuid, integer), public.tfai_dep_scope_exceptions(uuid, text, uuid, integer),
  public.tfai_statement_gap_fill(), public.tfai_exc_check_raise(uuid, text, text, text, uuid, jsonb),
  public.tfai_exc_resolve_system(uuid, uuid, bigint, text, text), public.tfai_exc_order(uuid, uuid),
  public.tfai_exc_view(uuid, uuid), public.tfai_exc_status(uuid, uuid, text), public.tfai_exception_risk(),
  public.tfai_exc_threshold(uuid, text), public.tfai_risk_max(text, text), public.tfai_risk_rank(text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM public.tfai_exception_subject WHERE type = 'EXTRACTED_VALUE';
DROP POLICY exception_svc_update ON public.tfai_exception;
REVOKE UPDATE (status, resolved_by_id, resolved_at, resolution_reason, resolution_evidence) ON public.tfai_exception
  FROM tfai_svc;
DROP TABLE public.tfai_exception_disposition, public.tfai_exception_threshold, public.tfai_exception_floor;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_exception_immutable();
RESET ROLE;
DELETE FROM tfai_bk.table_class
 WHERE tbl IN ('tfai_exception_floor', 'tfai_exception_threshold', 'tfai_exception_disposition');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 13;
UPDATE public.tfai_instance SET schema_head = 13;
