-- WP-03 increment D1, K3 side: exceptions and local blocking (FSD 1.0 Part B FU-21, FU-25 item 5; Annex B §24;
-- EXC-001, EXC-002, EXC-003, EXC-004, EXC-005; AT-061 in builder form; decision TFAI-DEC-R1A-002; build note
-- D-17 to D-23).
--
--   risk floors            public.tfai_exception_floor (global, rows by migration only): a balance failure
--                          (BALANCE_MISMATCH, BALANCE_FAILED, CONTINUITY_GAP, DOCUMENT_TOTAL_MISMATCH), a receipt conflict
--                          and a cross-company reference are at least HIGH (EXC-002).
--   thresholds             public.tfai_exception_threshold: the user's business thresholds per code, append-only versions,
--                          never below the floor (E-RISK-FLOOR), set with the new tool exception_threshold_set.
--   raise                  a BEFORE INSERT trigger on tfai_exception, whatever inserts the row: the risk becomes the
--                          highest of the raised risk, the floor and the company's threshold (audit EXCEPTION_RISK_RAISED
--                          when it changes), and next_review_on defaults to CRITICAL +1 day, HIGH +7, MEDIUM +30 (EXC-005).
--                          The risk of a stored exception is never changed (R0 E-IMMUTABLE), so it can never be lowered.
--   disposition            public.tfai_exception_disposition and the new tool exception_disposition: the user's
--                          "source statement defective" (or "source document defective") with a note clears a check
--                          exception from the open items without resolving it. The exception row stays OPEN in the R0
--                          table, so every dependent stays blocked and the statement stays INCOMPLETE; the effective
--                          status DISPOSITIONED is shown by exception_list and the worklist (build note D-18).
--   check codes            BALANCE_MISMATCH, BALANCE_FAILED, CONTINUITY_GAP, DOCUMENT_TOTAL_MISMATCH are never resolved
--                          by exception_resolve (E-INPUT-CODE): only by a superseding extraction that passes, an
--                          institution's balance confirmation (statement_balance_confirm) or a statement that fills the
--                          gap (FU-25 item 5, FU-21 table).
--   checks (EXC-001)       the host-path check set becomes TFAI-CHK-2: TFAI-CHK-1 plus LINES (line items against the
--                          document subtotal or total) and FX (foreign amount x rate = converted amount); a failed
--                          document TOTALS or LINES raises DOCUMENT_TOTAL_MISMATCH, a failed FX raises
--                          CURRENCY_ARITHMETIC (MEDIUM), on the source.
--   dependency scope       an exception reaches exactly the consumers of its subject in the FU-15 graph, through every
--                          level (a proposal that adjusts a proposal, a workpaper line that cites a proposal):
--                          tfai_dep_scope_exceptions. tfai_dep_verdict blocks on a HIGH or CRITICAL one (E-DEP-BLOCKED);
--                          tfai_dep_completion gives COMPLETE, COMPLETED_WITH_EXCEPTIONS (only INFO, LOW, MEDIUM
--                          exceptions in scope, listed), INCOMPLETE (STALE) or BLOCKED; dependency_status and the DRAFT
--                          workpaper export show it with the list (EXC-003, EXC-004).
--   exception_raise        extended: subjects SOURCE, STATEMENT, TXN_LINE, EXTRACTED_VALUE, PROPOSAL; code
--                          REVIEW_REQUIRED with the user's risk; returns the dependency scope (the consumers it blocks or
--                          lists).
--   exception_list         effective status (OPEN, DISPOSITIONED, RESOLVED), owner, next-review date, overdue first.
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 14.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_exception_floor (
  code text PRIMARY KEY CHECK (code ~ '^[A-Z][A-Z0-9_]{2,60}$'),
  risk text NOT NULL CHECK (risk IN ('INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  reason text NOT NULL CHECK (length(reason) BETWEEN 1 AND 200)
);
INSERT INTO public.tfai_exception_floor (code, risk, reason) VALUES
  ('BALANCE_MISMATCH', 'HIGH', 'balance failure (FU-21, EXC-002)'),
  ('BALANCE_FAILED', 'HIGH', 'balance failure (FU-21, EXC-002; R0 name of BALANCE_MISMATCH)'),
  ('CONTINUITY_GAP', 'HIGH', 'balance failure: statement continuity (FU-21, FU-25 item 5)'),
  ('DOCUMENT_TOTAL_MISMATCH', 'HIGH', 'balance failure: line items against the document total (EXC-001, EXC-002)'),
  ('RECEIPT_CONFLICT', 'HIGH', 'receipt conflict (FU-21, EXC-002)'),
  ('CROSS_COMPANY_REFERENCE', 'HIGH', 'cross-company reference (FU-21, EXC-002)');

CREATE TABLE public.tfai_exception_threshold (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  code text NOT NULL CHECK (code ~ '^[A-Z][A-Z0-9_]{2,60}$'),
  version_no integer NOT NULL CHECK (version_no >= 1),
  risk text NOT NULL CHECK (risk IN ('INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 1000),
  set_by bigint NOT NULL,
  set_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, code, version_no)
);

CREATE TABLE public.tfai_exception_disposition (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  exception_id uuid NOT NULL,
  disposition text NOT NULL CHECK (disposition IN ('SOURCE_STATEMENT_DEFECTIVE', 'SOURCE_DOCUMENT_DEFECTIVE')),
  note text NOT NULL CHECK (length(btrim(note)) BETWEEN 1 AND 1000),
  disposed_by bigint NOT NULL,
  disposed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, exception_id)
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_exception_floor', 'BUSINESS_HISTORY', NULL),
  ('tfai_exception_threshold', 'BUSINESS_HISTORY', NULL),
  ('tfai_exception_disposition', 'BUSINESS_HISTORY', NULL);

-- the floor list is public design data, read by the runtime and K3
REVOKE ALL ON public.tfai_exception_floor FROM PUBLIC;
GRANT SELECT ON public.tfai_exception_floor TO tfai_app, tfai_svc;

-- forced RLS: tenant tables read and written only by the K3 definer functions; the runtime has no grant
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_exception_threshold', 'tfai_exception_disposition'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT, INSERT ON public.tfai_exception_threshold, public.tfai_exception_disposition TO tfai_svc;
-- FU-33 (b) step 6: the reset executor clears every company table
GRANT DELETE ON public.tfai_exception_threshold, public.tfai_exception_disposition TO tfai_bk_owner;

-- system resolution (a superseding extraction, a balance confirmation, a statement that fills a gap) is written by K3;
-- the R0 transition trigger still requires the reason, the evidence of a HIGH or CRITICAL one and the acting user
GRANT UPDATE (status, resolved_by_id, resolved_at, resolution_reason, resolution_evidence) ON public.tfai_exception
  TO tfai_svc;
CREATE POLICY exception_svc_update ON public.tfai_exception FOR UPDATE TO tfai_svc USING (true) WITH CHECK (true);

-- an extracted value can be the subject of an exception (FU-21: subjects for the R1 objects)
INSERT INTO public.tfai_exception_subject VALUES ('EXTRACTED_VALUE') ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------------- 2. risk, review date, effective status
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_risk_rank(p_risk text) RETURNS integer
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT array_position(ARRAY['INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL'], p_risk) - 1
$fn$;

-- the higher of two risks (NULL is ignored)
CREATE FUNCTION public.tfai_risk_max(p_a text, p_b text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_b IS NULL OR public.tfai_risk_rank(p_a) >= public.tfai_risk_rank(p_b) THEN p_a ELSE p_b END
$fn$;

-- the company's current threshold of a code, or NULL
CREATE FUNCTION public.tfai_exc_threshold(p_company uuid, p_code text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT t.risk FROM public.tfai_exception_threshold t WHERE t.company_id = p_company AND t.code = p_code
   ORDER BY t.version_no DESC LIMIT 1
$fn$;

-- EXC-002 and EXC-005 at the raise, whatever inserts the row: floor, threshold, next-review default
CREATE FUNCTION public.tfai_exception_risk() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_floor text;
  v_thr text;
  v_risk text;
BEGIN
  SELECT f.risk INTO v_floor FROM public.tfai_exception_floor f WHERE f.code = NEW.code;
  v_thr := public.tfai_exc_threshold(NEW.company_id, NEW.code);
  v_risk := public.tfai_risk_max(public.tfai_risk_max(NEW.risk, v_floor), v_thr);
  IF v_risk IS DISTINCT FROM NEW.risk AND public.tfai_risk_rank(NEW.risk) IS NOT NULL THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (NEW.company_id, NULL, 'SYSTEM', 'EXCEPTION_RISK_RAISED', 'exception:' || NEW.id,
            jsonb_strip_nulls(jsonb_build_object('code', NEW.code, 'from', NEW.risk, 'to', v_risk, 'floor', v_floor,
                                                 'threshold', v_thr)));
    NEW.risk := v_risk;
  END IF;
  IF NEW.next_review_on IS NULL THEN
    NEW.next_review_on := public.tfai_today() + CASE NEW.risk WHEN 'CRITICAL' THEN 1 WHEN 'HIGH' THEN 7
                                                               WHEN 'MEDIUM' THEN 30 END;
  END IF;
  RETURN NEW;
END
$fn$;

-- the effective status: RESOLVED, DISPOSITIONED (open, cleared from the open items by the user's disposition) or OPEN
CREATE FUNCTION public.tfai_exc_status(p_company uuid, p_exception uuid, p_status text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT CASE WHEN p_status = 'RESOLVED' THEN 'RESOLVED'
              WHEN EXISTS (SELECT 1 FROM public.tfai_exception_disposition d
                            WHERE d.company_id = p_company AND d.exception_id = p_exception) THEN 'DISPOSITIONED'
              ELSE p_status END
  );
END
$fn$;

-- the EXC-005 view of one exception: effective status, owner (the user), review date, overdue, disposition
CREATE FUNCTION public.tfai_exc_view(p_company uuid, p_exception uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT jsonb_build_object(
           'status', public.tfai_exc_status(e.company_id, e.id, e.status),
           'owner_user_id', coalesce(e.assignee_id,
                                     (SELECT m.user_id FROM public.tfai_membership m
                                       WHERE m.company_id = e.company_id AND m.status = 'ACTIVE'
                                       ORDER BY m.user_id LIMIT 1)),
           'next_review_on', e.next_review_on,
           'overdue', e.status = 'OPEN' AND public.tfai_exc_status(e.company_id, e.id, e.status) = 'OPEN'
                      AND e.next_review_on IS NOT NULL AND e.next_review_on < public.tfai_today(),
           'disposition', (SELECT jsonb_build_object('disposition', d.disposition, 'note', d.note,
                                                     'disposed_by', d.disposed_by, 'disposed_at', d.disposed_at)
                             FROM public.tfai_exception_disposition d
                            WHERE d.company_id = e.company_id AND d.exception_id = e.id))
    FROM public.tfai_exception e WHERE e.company_id = p_company AND e.id = p_exception
  );
END
$fn$;

-- the order of the worklist and exception_list: overdue first, then the earliest review date, then the highest risk
CREATE FUNCTION public.tfai_exc_order(p_company uuid, p_exception uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT CASE public.tfai_exc_status(e.company_id, e.id, e.status) WHEN 'OPEN' THEN '0' WHEN 'DISPOSITIONED' THEN '1'
                                                                    ELSE '2' END
         || CASE WHEN e.next_review_on < public.tfai_today() AND e.status = 'OPEN' THEN '0' ELSE '1' END
         || coalesce(to_char(e.next_review_on, 'YYYYMMDD'), '99999999')
         || (9 - public.tfai_risk_rank(e.risk))::text
         || to_char(9999999999 - extract(epoch FROM e.raised_at)::bigint, 'FM0000000000')
    FROM public.tfai_exception e WHERE e.company_id = p_company AND e.id = p_exception
  );
END
$fn$;

-- K3 resolution of a check exception by a superseding event; the acting user is the user who caused the event
CREATE FUNCTION public.tfai_exc_resolve_system(p_company uuid, p_exception uuid, p_user bigint, p_reason text,
                                               p_evidence text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_exception;
BEGIN
  IF p_user IS NULL THEN RETURN false; END IF;  -- no acting user: the exception stays open
  UPDATE public.tfai_exception SET status = 'RESOLVED', resolved_by_id = p_user, resolution_reason = p_reason,
         resolution_evidence = p_evidence
   WHERE company_id = p_company AND id = p_exception AND status = 'OPEN'
  RETURNING * INTO e;
  IF NOT FOUND THEN RETURN false; END IF;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'EXCEPTION_RESOLVED', 'exception:' || e.id,
          jsonb_build_object('code', e.code, 'risk', e.risk, 'origin', 'SUPERSEDING_EVENT', 'reason', p_reason));
  RETURN true;
END
$fn$;

-- a K3 check exception with its risk (one open exception per subject, code and evidence; tfai_check_raise is HIGH)
CREATE FUNCTION public.tfai_exc_check_raise(p_company uuid, p_code text, p_risk text, p_subject_type text,
                                            p_subject uuid, p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id uuid;
BEGIN
  SELECT e.id INTO v_id FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.subject_type = p_subject_type AND e.subject_id = p_subject AND e.code = p_code
     AND e.status = 'OPEN' AND e.evidence_refs = p_refs;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), p_company, p_code, p_risk, p_subject_type, p_subject, p_refs, 'SYSTEM', NULL, 'OPEN',
          now(), '', '')
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'SYSTEM', 'EXCEPTION_RAISED', 'exception:' || v_id,
          jsonb_build_object('code', p_code, 'risk', p_risk, 'origin', 'EXTRACTION_CHECK',
                             'subject', lower(p_subject_type) || ':' || p_subject));
  RETURN v_id;
END
$fn$;

-- ---------------------------------------------------------------------------- 3. checks (EXC-001)
-- a value key's type for the FORMAT check: AMOUNT (F-070), DATE (F-071), RATE (an exchange rate) or TEXT
CREATE OR REPLACE FUNCTION public.tfai_extract_key_type(p_key text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_key ~ '(^|\.)(amount|opening_balance|closing_balance|total|subtotal|tax_amount|balance|foreign_amount|converted_amount)$'
      THEN 'AMOUNT'
    WHEN p_key ~ '(^|\.)(date|period_start|period_end|issue_date|due_date)$' THEN 'DATE'
    WHEN p_key ~ '(^|\.)fx_rate$' THEN 'RATE'
    ELSE 'TEXT' END
$fn$;

-- The deterministic check set TFAI-CHK-2 over the values as they will be stored: TFAI-CHK-1 (FORMAT; for a statement
-- REQUIRED, TOTALS, PERIOD; for an invoice, bill or receipt TOTALS) and, from WP-03 increment D (EXC-001):
--   LINES  for an invoice, bill or receipt with line items (line.<n>.amount): their sum equals the subtotal, or the
--          total when no subtotal is given, to the cent;
--   FX     for any kind with foreign_amount, fx_rate and converted_amount: foreign_amount x fx_rate, rounded half up
--          to the cent, equals converted_amount within 0.01.
-- Returns {check_set, values_sha256, passed[], failed[{check, keys[]}]}.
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
  v_base text;
BEGIN
  FOR x IN SELECT * FROM jsonb_array_elements(p_values) LOOP
    IF (x ->> 'present')::boolean THEN
      vals := vals || jsonb_build_object(x ->> 'key', x ->> 'value');
      IF public.tfai_extract_key_type(x ->> 'key') = 'AMOUNT'
         AND NOT public.tfai_field_valid('F-070', to_jsonb(x ->> 'value')) THEN
        bad := bad || (x ->> 'key');
      ELSIF public.tfai_extract_key_type(x ->> 'key') = 'DATE' AND public.tfai_iso_date(x ->> 'value') IS NULL THEN
        bad := bad || (x ->> 'key');
      ELSIF public.tfai_extract_key_type(x ->> 'key') = 'RATE'
            AND (x ->> 'value') !~ '^[0-9]{1,6}(\.[0-9]{1,10})?$' THEN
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
  ELSIF p_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND cardinality(bad) = 0 THEN
    IF vals ? 'subtotal' AND vals ? 'tax_amount' AND vals ? 'total' THEN
      IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric - (vals ->> 'total')::numeric) <= 0.01 THEN
        passed := passed || 'TOTALS'::text;
      ELSE
        failed := failed || jsonb_build_object('check', 'TOTALS', 'keys', '["subtotal", "tax_amount", "total"]'::jsonb);
      END IF;
    END IF;
    v_base := CASE WHEN vals ? 'subtotal' THEN 'subtotal' WHEN vals ? 'total' THEN 'total' END;
    FOR k IN SELECT q FROM jsonb_object_keys(vals) q WHERE q ~ '^line\.[^.]+\.amount$' ORDER BY q LOOP
      v_sum := v_sum + (vals ->> k)::numeric;
      v_lines := v_lines || k;
    END LOOP;
    IF cardinality(v_lines) > 0 AND v_base IS NOT NULL THEN
      IF v_sum = (vals ->> v_base)::numeric THEN
        passed := passed || 'LINES'::text;
      ELSE
        failed := failed || jsonb_build_object('check', 'LINES', 'keys', to_jsonb(v_base || v_lines));
      END IF;
    END IF;
  END IF;
  IF cardinality(bad) = 0 AND vals ? 'foreign_amount' AND vals ? 'fx_rate' AND vals ? 'converted_amount' THEN
    IF abs(round((vals ->> 'foreign_amount')::numeric * (vals ->> 'fx_rate')::numeric, 2)
           - (vals ->> 'converted_amount')::numeric) <= 0.01 THEN
      passed := passed || 'FX'::text;
    ELSE
      failed := failed || jsonb_build_object('check', 'FX', 'keys', '["foreign_amount", "fx_rate", "converted_amount"]'::jsonb);
    END IF;
  END IF;
  RETURN jsonb_build_object('check_set', 'TFAI-CHK-2', 'values_sha256', public.tfai_values_sha256(p_values),
                            'currency', p_currency, 'passed', to_jsonb(passed), 'failed', failed);
END
$fn$;

-- A record read on the host path is checked the same way as the parser's (FU-25 item 5, EXC-001): a failed statement
-- TOTALS or PERIOD raises BALANCE_MISMATCH, a failed document TOTALS or LINES raises DOCUMENT_TOTAL_MISMATCH, a failed
-- FX raises CURRENCY_ARITHMETIC (MEDIUM), each on the source with the check and the record. A record that supersedes
-- another and passes every check resolves the check exceptions of the records it supersedes (FU-21: "resolved only by a
-- superseding extraction that passes"); confirming values never does.
CREATE OR REPLACE FUNCTION public.tfai_extraction_statement_check() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb;
  v_chain uuid[] := '{}';
  v_old uuid := NEW.supersedes_id;
  e record;
BEGIN
  FOR f IN SELECT x FROM jsonb_array_elements(NEW.validation -> 'failed') x LOOP
    IF NEW.method <> 'PARSER' AND NEW.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT')
       AND f ->> 'check' IN ('TOTALS', 'PERIOD') THEN
      PERFORM public.tfai_check_raise(NEW.company_id, 'BALANCE_MISMATCH', 'SOURCE', NEW.source_id,
                                      jsonb_build_object('check', f ->> 'check', 'record_id', NEW.id));
    ELSIF NEW.kind IN ('INVOICE', 'BILL', 'RECEIPT') AND f ->> 'check' IN ('TOTALS', 'LINES') THEN
      PERFORM public.tfai_exc_check_raise(NEW.company_id, 'DOCUMENT_TOTAL_MISMATCH', 'HIGH', 'SOURCE', NEW.source_id,
                                          jsonb_build_object('check', f ->> 'check', 'record_id', NEW.id));
    ELSIF f ->> 'check' = 'FX' THEN
      PERFORM public.tfai_exc_check_raise(NEW.company_id, 'CURRENCY_ARITHMETIC', 'MEDIUM', 'SOURCE', NEW.source_id,
                                          jsonb_build_object('check', 'FX', 'record_id', NEW.id));
    END IF;
  END LOOP;
  IF v_old IS NOT NULL AND jsonb_array_length(coalesce(NEW.validation -> 'failed', '[]'::jsonb)) = 0 THEN
    WHILE v_old IS NOT NULL AND NOT v_old = ANY (v_chain) AND cardinality(v_chain) < 1000 LOOP
      v_chain := v_chain || v_old;
      SELECT r.supersedes_id INTO v_old FROM public.tfai_extraction_record r
       WHERE r.company_id = NEW.company_id AND r.id = v_old;
    END LOOP;
    FOR e IN SELECT x.id FROM public.tfai_exception x
              WHERE x.company_id = NEW.company_id AND x.subject_type = 'SOURCE' AND x.subject_id = NEW.source_id
                AND x.status = 'OPEN'
                AND x.code IN ('BALANCE_MISMATCH', 'DOCUMENT_TOTAL_MISMATCH', 'CURRENCY_ARITHMETIC')
                AND public.tfai_uuid(x.evidence_refs ->> 'record_id') = ANY (v_chain)
              ORDER BY x.raised_at, x.id LOOP
      PERFORM public.tfai_exc_resolve_system(NEW.company_id, e.id,
                                             coalesce(NEW.created_by_id, public.tfai_ctx_user_id()),
                                             'SUPERSEDED_BY_PASSING_EXTRACTION', 'extraction record ' || NEW.id);
    END LOOP;
  END IF;
  RETURN NEW;
END
$fn$;

-- A statement that fills a gap (FU-25 item 5): when a statement is imported between two statements of the account, the
-- CONTINUITY_GAP of the later one is resolved if the new statement's closing balance equals its opening balance and no
-- other statement lies between them. The new statement's own continuity is checked by the import (TFAI-CHK-1).
CREATE FUNCTION public.tfai_statement_gap_fill() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e record;
BEGIN
  FOR e IN SELECT x.id FROM public.tfai_exception x
             JOIN public.tfai_statement nx ON nx.company_id = x.company_id AND nx.id = x.subject_id
            WHERE x.company_id = NEW.company_id AND x.subject_type = 'STATEMENT' AND x.code = 'CONTINUITY_GAP'
              AND x.status = 'OPEN' AND nx.account_id = NEW.account_id AND nx.period_start > NEW.period_end
              AND nx.opening_minor = NEW.closing_minor
              AND public.tfai_uuid(x.evidence_refs ->> 'other_statement_id') IS DISTINCT FROM NEW.id
              AND NOT EXISTS (SELECT 1 FROM public.tfai_statement m
                               WHERE m.company_id = NEW.company_id AND m.account_id = NEW.account_id
                                 AND m.id NOT IN (NEW.id, nx.id) AND m.period_end > NEW.period_end
                                 AND m.period_end < nx.period_start)
            ORDER BY x.raised_at, x.id LOOP
    PERFORM public.tfai_exc_resolve_system(NEW.company_id, e.id, coalesce(NEW.imported_by, public.tfai_ctx_user_id()),
                                           'GAP_FILLED_BY_STATEMENT', 'statement ' || NEW.id);
  END LOOP;
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------------------- 4. dependency scope (EXC-003, EXC-004)
-- Every open exception (DISPOSITIONED included: it is still open) whose subject is a producer of the consumer version,
-- at any depth of the FU-15 graph: a proposal or workpaper line that is itself a producer is followed to its own
-- producers (the version the edge names; a superseded workpaper line is not followed). A producer maps to the subjects
-- that cover it: a transaction line to its statement and source, an extracted value to its record's source and
-- statement, a manual record to its source. The consumer itself is not in its scope (the R0 proposal checks read the
-- exceptions on a proposal, E-EXC-OPEN).
CREATE FUNCTION public.tfai_dep_scope_exceptions(p_company uuid, p_kind text, p_id uuid, p_version integer)
RETURNS TABLE (exception_id uuid, code text, risk text, status text, subject_type text, subject_id uuid,
               raised_at timestamptz, next_review_on date, producer_kind text, producer_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH RECURSIVE cl(kind, id, ver) AS (
    SELECT d.producer_kind, d.producer_id, d.producer_version FROM public.tfai_dependency d
     WHERE d.company_id = p_company AND d.consumer_kind = p_kind AND d.consumer_id = p_id AND d.consumer_version = p_version
    UNION
    SELECT d.producer_kind, d.producer_id, d.producer_version
      FROM cl JOIN public.tfai_dependency d
        ON d.company_id = p_company AND d.consumer_kind = cl.kind AND d.consumer_id = cl.id AND d.consumer_version = cl.ver
     WHERE cl.kind IN ('PROPOSAL', 'WORKPAPER_LINE')
  ),
  live AS (
    SELECT cl.* FROM cl
     WHERE NOT (cl.kind = 'WORKPAPER_LINE' AND EXISTS (
                  SELECT 1 FROM public.tfai_dep_consumer c WHERE c.company_id = p_company
                     AND c.consumer_kind = 'WORKPAPER_LINE' AND c.consumer_id = cl.id AND c.superseded_by IS NOT NULL))
  ),
  subj(stype, sid, kind, id) AS (
    SELECT l.kind, l.id, l.kind, l.id FROM live l WHERE l.kind IN ('SOURCE', 'TXN_LINE', 'EXTRACTED_VALUE', 'PROPOSAL')
    UNION ALL
    SELECT 'STATEMENT', t.statement_id, l.kind, l.id FROM live l
      JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = l.id WHERE l.kind = 'TXN_LINE'
    UNION ALL
    SELECT 'SOURCE', t.source_id, l.kind, l.id FROM live l
      JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = l.id WHERE l.kind = 'TXN_LINE'
    UNION ALL
    SELECT 'SOURCE', r.source_id, l.kind, l.id FROM live l
      JOIN public.tfai_extracted_value v ON v.company_id = p_company AND v.id = l.id
      JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
     WHERE l.kind = 'EXTRACTED_VALUE'
    UNION ALL
    SELECT 'STATEMENT', r.statement_id, l.kind, l.id FROM live l
      JOIN public.tfai_extracted_value v ON v.company_id = p_company AND v.id = l.id
      JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
     WHERE l.kind = 'EXTRACTED_VALUE' AND r.statement_id IS NOT NULL
    UNION ALL
    SELECT 'SOURCE', mr.source_id, l.kind, l.id FROM live l
      JOIN public.tfai_manual_record mr ON mr.company_id = p_company AND mr.id = l.id
     WHERE l.kind = 'MANUAL_RECORD' AND mr.source_id IS NOT NULL
  )
  SELECT DISTINCT ON (ex.id) ex.id, ex.code, ex.risk, public.tfai_exc_status(ex.company_id, ex.id, ex.status),
         ex.subject_type, ex.subject_id, ex.raised_at, ex.next_review_on, s.kind, s.id
    FROM subj s
    JOIN public.tfai_exception ex ON ex.company_id = p_company AND ex.subject_type = s.stype AND ex.subject_id = s.sid
                                 AND ex.status = 'OPEN'
   ORDER BY ex.id, s.kind, s.id
$fn$;

-- The completion of a consumer version (EXC-003): BLOCKED when its dependency state is BLOCKED or a HIGH or CRITICAL
-- exception is in its scope; INCOMPLETE when it is STALE; COMPLETED_WITH_EXCEPTIONS when LOW or MEDIUM exceptions are
-- in its scope; else COMPLETE. INFO exceptions are listed and do not change it. {status, exceptions[]}
CREATE FUNCTION public.tfai_dep_completion(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
  v_list jsonb;
  v_top integer;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', x.exception_id, 'code', x.code, 'risk', x.risk,
                                               'status', x.status, 'subject_type', x.subject_type,
                                               'subject_id', x.subject_id, 'next_review_on', x.next_review_on,
                                               'producer_kind', x.producer_kind, 'producer_id', x.producer_id)
                            ORDER BY public.tfai_risk_rank(x.risk) DESC, x.raised_at, x.exception_id), '[]'::jsonb),
         max(public.tfai_risk_rank(x.risk))
    INTO v_list, v_top
    FROM public.tfai_dep_scope_exceptions(p_company, p_kind, p_id, p_version) x;
  v := public.tfai_dep_verdict(p_company, p_kind, p_id, p_version);
  RETURN jsonb_build_object(
    'status', CASE WHEN v->>'code' = 'E-DEP-BLOCKED' OR v_top >= 3 THEN 'BLOCKED'
                   WHEN v->>'code' = 'E-DEP-STALE' THEN 'INCOMPLETE'
                   WHEN v_top >= 1 THEN 'COMPLETED_WITH_EXCEPTIONS'
                   ELSE 'COMPLETE' END,
    'exceptions', v_list);
END
$fn$;

-- the markdown of a workpaper's completion for its DRAFT export: the status line and the exception list
CREATE FUNCTION public.tfai_dep_completion_md(p_company uuid, p_workpaper uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT E'\n## Completion\n\n' || (j->>'status') || E'\n\n## Exceptions\n\n'
         || coalesce((SELECT string_agg('- ' || (x->>'code') || ' (' || (x->>'risk') || ', ' || (x->>'status') || ') on '
                                        || lower(x->>'subject_type') || ' ' || (x->>'subject_id')
                                        || ', exception ' || (x->>'exception_id'), E'\n' ORDER BY o)
                        FROM jsonb_array_elements(j->'exceptions') WITH ORDINALITY q(x, o)), '- None') || E'\n'
    FROM (SELECT public.tfai_dep_completion(p_company, 'WORKPAPER', p_workpaper, 1) j) q
  );
END
$fn$;

-- the consumers an exception on a subject reaches (its dependency scope): every current consumer version reachable
-- from the producers the subject covers, at most 500
CREATE FUNCTION public.tfai_exc_scope(p_company uuid, p_type text, p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  WITH RECURSIVE seeds(kind, id) AS (
    SELECT p_type, p_id WHERE p_type IN ('SOURCE', 'TXN_LINE', 'EXTRACTED_VALUE', 'PROPOSAL')
    UNION ALL SELECT 'TXN_LINE', t.id FROM public.tfai_txn_line t
     WHERE t.company_id = p_company AND ((p_type = 'STATEMENT' AND t.statement_id = p_id)
                                         OR (p_type = 'SOURCE' AND t.source_id = p_id))
    UNION ALL SELECT 'EXTRACTED_VALUE', v.id FROM public.tfai_extracted_value v
      JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
     WHERE v.company_id = p_company AND ((p_type = 'STATEMENT' AND r.statement_id = p_id)
                                         OR (p_type = 'SOURCE' AND r.source_id = p_id))
    UNION ALL SELECT 'MANUAL_RECORD', mr.id FROM public.tfai_manual_record mr
     WHERE mr.company_id = p_company AND p_type = 'SOURCE' AND mr.source_id = p_id
  ),
  walk(kind, id, ver) AS (
    SELECT d.consumer_kind, d.consumer_id, d.consumer_version FROM seeds s
      JOIN public.tfai_dependency d ON d.company_id = p_company AND d.producer_kind = s.kind AND d.producer_id = s.id
    UNION
    SELECT d.consumer_kind, d.consumer_id, d.consumer_version FROM walk w
      JOIN public.tfai_dependency d ON d.company_id = p_company AND d.producer_kind = public.tfai_dep_as_producer(w.kind)
                                   AND d.producer_id = w.id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'id', q.id, 'version_no', q.ver,
                                               'dep_state', q.dep_state) ORDER BY q.kind, q.id), '[]'::jsonb)
    FROM (SELECT DISTINCT w.kind, w.id, w.ver, c.dep_state FROM walk w
            JOIN public.tfai_dep_consumer c ON c.company_id = p_company AND c.consumer_kind = w.kind
                                           AND c.consumer_id = w.id AND c.consumer_version = w.ver
           WHERE c.superseded_by IS NULL ORDER BY 1, 2 LIMIT 500) q
  );
END
$fn$;

-- the verdict reads the exceptions of the whole scope (build note D-20), not only the direct producers
CREATE OR REPLACE FUNCTION public.tfai_dep_verdict(p_company uuid, p_kind text, p_id uuid, p_version integer)
RETURNS jsonb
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
  SELECT q.exception_id, q.producer_kind, q.producer_id INTO x
    FROM public.tfai_dep_scope_exceptions(p_company, p_kind, p_id, p_version) q
   WHERE q.risk IN ('HIGH', 'CRITICAL')
   ORDER BY q.raised_at, q.exception_id LIMIT 1;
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

-- ---------------------------------------------------------------------------- 5. user tools
-- EXC-002: the user's business threshold of a code, never below its floor (E-RISK-FLOOR); a new version each time
CREATE FUNCTION public.tfai_exception_threshold_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_code text := p->>'code';
  v_risk text := p->>'risk';
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_floor text;
  v_no integer;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF jsonb_typeof(p->'code') IS DISTINCT FROM 'string' OR v_code !~ '^[A-Z][A-Z0-9_]{2,60}$' THEN
    PERFORM public.tfai_refuse('E-INPUT-CODE', jsonb_build_object('param', 'code'));
  END IF;
  IF jsonb_typeof(p->'risk') IS DISTINCT FROM 'string' OR public.tfai_risk_rank(v_risk) IS NULL THEN
    PERFORM public.tfai_refuse('E-INPUT-RISK', jsonb_build_object('param', 'risk'));
  END IF;
  IF jsonb_typeof(p->'reason') IS DISTINCT FROM 'string' OR v_reason = '' OR length(v_reason) > 1000 THEN
    PERFORM public.tfai_refuse('E-INPUT-REASON', jsonb_build_object('param', 'reason'));
  END IF;
  SELECT f.risk INTO v_floor FROM public.tfai_exception_floor f WHERE f.code = v_code;
  IF public.tfai_risk_rank(v_risk) < coalesce(public.tfai_risk_rank(v_floor), 0) THEN
    PERFORM public.tfai_refuse('E-RISK-FLOOR', jsonb_build_object('reason', 'FLOOR_' || v_floor));
  END IF;
  SELECT coalesce(max(t.version_no), 0) + 1 INTO v_no FROM public.tfai_exception_threshold t
   WHERE t.company_id = p_company AND t.code = v_code;
  INSERT INTO public.tfai_exception_threshold (company_id, code, version_no, risk, reason, set_by)
  VALUES (p_company, v_code, v_no, v_risk, public.tfai_mask_digits(v_reason), p_user);
  PERFORM public.tfai_audit(p_company, p_user, 'EXCEPTION_THRESHOLD_SET', 'company:' || p_company,
                            jsonb_strip_nulls(jsonb_build_object('code', v_code, 'risk', v_risk, 'version_no', v_no,
                                                                 'floor', v_floor)));
  RETURN jsonb_strip_nulls(jsonb_build_object('code', v_code, 'version_no', v_no, 'risk', v_risk, 'floor', v_floor));
END
$fn$;

-- FU-21, FU-25 item 5: "source statement defective" (or "source document defective") with a note clears a check
-- exception from the open items without resolving it; it stays OPEN in the register and keeps blocking its scope
CREATE FUNCTION public.tfai_exception_disposition_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_exception;
  v_disp text := p->>'disposition';
  v_note text := btrim(coalesce(p->>'note', ''));
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO e FROM public.tfai_exception
   WHERE company_id = p_company AND id = public.tfai_uuid(p->>'exception_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT ((e.code IN ('BALANCE_MISMATCH', 'BALANCE_FAILED', 'CONTINUITY_GAP') AND v_disp = 'SOURCE_STATEMENT_DEFECTIVE')
          OR (e.code = 'DOCUMENT_TOTAL_MISMATCH' AND v_disp = 'SOURCE_DOCUMENT_DEFECTIVE')) THEN
    PERFORM public.tfai_refuse('E-INPUT-CODE', jsonb_build_object('param', 'disposition'));
  END IF;
  IF jsonb_typeof(p->'note') IS DISTINCT FROM 'string' OR v_note = '' OR length(v_note) > 1000 THEN
    PERFORM public.tfai_refuse('E-INPUT-REASON', jsonb_build_object('param', 'note'));
  END IF;
  IF e.status <> 'OPEN' OR EXISTS (SELECT 1 FROM public.tfai_exception_disposition d
                                    WHERE d.company_id = p_company AND d.exception_id = e.id) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_exception_disposition (company_id, exception_id, disposition, note, disposed_by)
  VALUES (p_company, e.id, v_disp, public.tfai_mask_digits(v_note), p_user);
  PERFORM public.tfai_audit(p_company, p_user, 'EXCEPTION_DISPOSITIONED', 'exception:' || e.id,
                            jsonb_build_object('code', e.code, 'risk', e.risk, 'disposition', v_disp));
  RETURN jsonb_build_object('exception_id', e.id, 'status', 'DISPOSITIONED', 'disposition', v_disp,
                            'resolved', false);
END
$fn$;

-- FU-25 item 5: a balance confirmation issued by the institution, registered as a source and read as a usable
-- closing_balance value, resolves the TOTALS failure of a statement when it equals the statement's opening balance
-- plus its lines (the printed closing balance was wrong); any other value is refused and nothing changes
CREATE FUNCTION public.tfai_statement_balance_confirm_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  st public.tfai_statement;
  v public.tfai_extracted_value;
  r public.tfai_extraction_record;
  v_minor bigint;
  v_exp integer;
  v_ids uuid[] := '{}';
  e record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO st FROM public.tfai_statement WHERE company_id = p_company AND id = public.tfai_uuid(p->>'statement_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO v FROM public.tfai_extracted_value WHERE company_id = p_company AND id = public.tfai_uuid(p->>'value_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = v.record_id;
  IF NOT public.tfai_value_usable(v.id) THEN
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'value_id'));
  END IF;
  IF v.key <> 'closing_balance' OR r.source_id = st.source_id OR r.currency IS DISTINCT FROM st.currency THEN
    PERFORM public.tfai_refuse('E-BALANCE-UNCONFIRMED', jsonb_build_object('reason', 'NOT_A_CONFIRMATION'));
  END IF;
  SELECT c.exponent INTO v_exp FROM public.tfai_currency c WHERE c.code = st.currency;
  v_minor := round(v.value::numeric * (10::numeric ^ v_exp))::bigint;
  IF v_minor IS DISTINCT FROM st.computed_closing_minor THEN
    PERFORM public.tfai_refuse('E-BALANCE-UNCONFIRMED', jsonb_build_object('reason', 'CONFIRMED_BALANCE_DIFFERS'));
  END IF;
  FOR e IN SELECT x.id FROM public.tfai_exception x
            WHERE x.company_id = p_company AND x.subject_type = 'STATEMENT' AND x.subject_id = st.id
              AND x.status = 'OPEN'
              AND (x.code = 'BALANCE_FAILED' OR (x.code = 'BALANCE_MISMATCH' AND x.evidence_refs->>'check' = 'TOTALS'))
            ORDER BY x.raised_at, x.id LOOP
    IF public.tfai_exc_resolve_system(p_company, e.id, p_user, 'BALANCE_CONFIRMED_BY_INSTITUTION',
                                      'extracted value ' || v.id || ' of source ' || r.source_id) THEN
      v_ids := v_ids || e.id;
    END IF;
  END LOOP;
  IF cardinality(v_ids) = 0 THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('statement_id', st.id, 'confirmed_closing_minor', v_minor,
                            'resolved_exception_ids', to_jsonb(v_ids));
END
$fn$;

-- the subject of a user exception exists in the company
CREATE FUNCTION public.tfai_exc_subject_exists(p_company uuid, p_type text, p_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT CASE p_type
    WHEN 'SOURCE' THEN EXISTS (SELECT 1 FROM public.tfai_source_record WHERE company_id = p_company AND id = p_id)
    WHEN 'STATEMENT' THEN EXISTS (SELECT 1 FROM public.tfai_statement WHERE company_id = p_company AND id = p_id)
    WHEN 'TXN_LINE' THEN EXISTS (SELECT 1 FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_id)
    WHEN 'EXTRACTED_VALUE' THEN EXISTS (SELECT 1 FROM public.tfai_extracted_value WHERE company_id = p_company AND id = p_id)
    WHEN 'PROPOSAL' THEN EXISTS (SELECT 1 FROM public.tfai_proposal WHERE company_id = p_company AND id = p_id)
    ELSE false END
  );
END
$fn$;

-- exception_raise (FC-09.01 as extended by FU-21): the R0 member codes on a source with their catalogue risk, and
-- REVIEW_REQUIRED on a source, statement, transaction line, extracted value or proposal with the user's risk
-- (default MEDIUM; the floor and the company threshold still apply). Returns the dependency scope: the consumers the
-- exception reaches (blocked when HIGH or CRITICAL, listed otherwise).
CREATE OR REPLACE FUNCTION public.tfai_tool_exception_raise(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_type text := coalesce(p->>'subject_type', '');
  v_sid uuid := public.tfai_uuid(p->>'subject_id');
  v_code text := coalesce(p->>'code', '');
  v_note text := btrim(coalesce(p->>'note', ''));
  v_cid uuid := public.tfai_ctx_company_id();
  v_risk text;
  v_id uuid;
  x public.tfai_exception;
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  IF v_type NOT IN ('SOURCE', 'STATEMENT', 'TXN_LINE', 'EXTRACTED_VALUE', 'PROPOSAL') OR v_sid IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_code = 'REVIEW_REQUIRED' THEN
    v_risk := coalesce(p->>'risk', 'MEDIUM');
    IF public.tfai_risk_rank(v_risk) IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-RISK' USING ERRCODE = 'TFA01';
    END IF;
  ELSE
    v_risk := public.tfai_exc_member_risk(v_type, v_code);
  END IF;
  IF v_risk IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-CODE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_note = '' OR length(v_note) > 1000 THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT public.tfai_exc_subject_exists(v_cid, v_type, v_sid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), v_cid, v_code, v_risk, v_type, v_sid,
          jsonb_build_object('note', v_note), 'USER', public.tfai_ctx_user_id(), 'OPEN', now(), '', '')
  RETURNING * INTO x;
  PERFORM public.tfai_audit('EXCEPTION_RAISED', 'exception:' || x.id,
    jsonb_build_object('code', v_code, 'risk', x.risk, 'origin', 'USER', 'subject', lower(v_type) || ':' || v_sid));
  RETURN jsonb_build_object('exception_id', x.id, 'risk', x.risk, 'next_review_on', x.next_review_on,
                            'scope', public.tfai_exc_scope(v_cid, v_type, v_sid));
END
$fn$;

-- exception_list (EXC-005): effective status OPEN, DISPOSITIONED or RESOLVED (or ALL), owner, review date, overdue
-- first; the floors and the company's current thresholds
CREATE OR REPLACE FUNCTION public.tfai_tool_exception_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_status text := coalesce(p->>'status', 'OPEN');
  v_cid uuid := public.tfai_ctx_company_id();
BEGIN
  IF v_status NOT IN ('OPEN', 'DISPOSITIONED', 'RESOLVED', 'ALL')
     OR coalesce(p->>'risk', 'INFO') NOT IN ('INFO', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
     OR (p->>'subject_id' IS NOT NULL AND public.tfai_uuid(p->>'subject_id') IS NULL)
     OR (p->>'subject_type' IS NOT NULL AND p->>'subject_type' !~ '^[A-Z_]{1,40}$') THEN
    RAISE EXCEPTION 'E-INPUT-FILTER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN (SELECT jsonb_build_object('exceptions', coalesce(jsonb_agg(jsonb_build_object(
           'exception_id', e.id, 'code', e.code, 'risk', e.risk,
           'subject_type', e.subject_type, 'subject_id', e.subject_id, 'raised_by_kind', e.raised_by_kind,
           'raised_at', e.raised_at, 'resolution_reason', e.resolution_reason, 'evidence_refs', e.evidence_refs)
           || public.tfai_exc_view(e.company_id, e.id) ORDER BY e.o), '[]'),
           'floors', (SELECT coalesce(jsonb_object_agg(f.code, f.risk), '{}'::jsonb) FROM public.tfai_exception_floor f),
           'thresholds', public.tfai_exc_thresholds(v_cid))
    FROM (SELECT x.*, public.tfai_exc_order(x.company_id, x.id) o FROM public.tfai_exception x
           WHERE (v_status = 'ALL' OR public.tfai_exc_status(x.company_id, x.id, x.status) = v_status)
             AND (p->>'risk' IS NULL OR risk = p->>'risk')
             AND (p->>'subject_type' IS NULL OR subject_type = p->>'subject_type')
             AND (p->>'subject_id' IS NULL OR subject_id = public.tfai_uuid(p->>'subject_id'))
           ORDER BY o LIMIT 500) e);
END
$fn$;

CREATE FUNCTION public.tfai_exc_thresholds(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT coalesce(jsonb_object_agg(q.code, q.risk), '{}'::jsonb)
    FROM (SELECT DISTINCT ON (t.code) t.code, t.risk FROM public.tfai_exception_threshold t
           WHERE t.company_id = p_company ORDER BY t.code, t.version_no DESC) q
  );
END
$fn$;

-- the worklist's exception section (EXC-005): the open items, overdue first; dispositioned ones are counted apart
CREATE FUNCTION public.tfai_exc_worklist(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT jsonb_build_object('exceptions', jsonb_build_object(
    'overdue', (SELECT count(*) FROM public.tfai_exception e WHERE e.company_id = p_company AND e.status = 'OPEN'
                   AND e.next_review_on < public.tfai_today()
                   AND public.tfai_exc_status(e.company_id, e.id, e.status) = 'OPEN'),
    'dispositioned', (SELECT count(*) FROM public.tfai_exception e WHERE e.company_id = p_company AND e.status = 'OPEN'
                         AND public.tfai_exc_status(e.company_id, e.id, e.status) = 'DISPOSITIONED'),
    'open', (SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', q.id, 'code', q.code, 'risk', q.risk,
                                                          'subject_type', q.subject_type, 'subject_id', q.subject_id)
                                       || public.tfai_exc_view(q.company_id, q.id) ORDER BY q.o), '[]'::jsonb)
               FROM (SELECT e.*, public.tfai_exc_order(e.company_id, e.id) o FROM public.tfai_exception e
                      WHERE e.company_id = p_company AND e.status = 'OPEN'
                        AND public.tfai_exc_status(e.company_id, e.id, e.status) = 'OPEN'
                      ORDER BY o LIMIT 50) q)))
  );
END
$fn$;

CREATE FUNCTION public.tfai_tool_exception_threshold_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  RETURN public.tfai_exception_threshold_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_exception_disposition(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESOLVE_EXCEPTION_HIGH');
  RETURN public.tfai_exception_disposition_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_statement_balance_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESOLVE_EXCEPTION_HIGH');
  RETURN public.tfai_statement_balance_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. use points in R0 and C functions
-- exception_resolve: the check codes have their own resolution paths (FU-21 table)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  IF e.code IN ('MATCH_DIFFERENCE') THEN$a$,
    $a$  IF e.code IN ('MATCH_DIFFERENCE', 'BALANCE_MISMATCH', 'BALANCE_FAILED', 'CONTINUITY_GAP',
                 'DOCUMENT_TOTAL_MISMATCH') THEN  -- WP-03 FU-21$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_exception_resolve(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_exception_resolve: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the worklist counts by risk only the open items (a dispositioned exception is cleared from them)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$(SELECT risk, count(*) n FROM public.tfai_exception WHERE status = 'OPEN' GROUP BY risk)$a$,
    $a$(SELECT risk, count(*) n FROM public.tfai_exception WHERE status = 'OPEN'
                    AND public.tfai_exc_status(company_id, id, status) = 'OPEN' GROUP BY risk)$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_worklist_b09(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_worklist_b09: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the worklist lists the open exceptions, overdue first (EXC-005)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  SELECT public.tfai_r0_worklist(p) || jsonb_build_object('settings', ($a$,
    $a$  SELECT public.tfai_r0_worklist(p) || public.tfai_exc_worklist(public.tfai_ctx_company_id())  -- WP-03 FU-21
    || jsonb_build_object('settings', ($a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_worklist(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_worklist: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- dependency_status shows the completion and the exceptions in scope of a consumer (EXC-003, EXC-004)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$      'check', public.tfai_dep_verdict(p_company, v_kind, v_id, v_ver));$a$,
    $a$      'check', public.tfai_dep_verdict(p_company, v_kind, v_id, v_ver),
      'completion', public.tfai_dep_completion(p_company, v_kind, v_id, v_ver));  -- WP-03 FU-21$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_dependency_status_do(uuid, jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_dependency_status_do: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the DRAFT workpaper export prints its completion and the exceptions in its scope (EXC-003)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$    || E'\n';
  v_csv :=$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21
    || E'\n';
  v_csv :=$a$,
    $a$                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id));$a$,
    $a$                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id),
                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_workpaper_export(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_workpaper_export: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_risk_rank(text), public.tfai_risk_max(text, text), public.tfai_exc_threshold(uuid, text),
  public.tfai_exc_status(uuid, uuid, text), public.tfai_exc_view(uuid, uuid),
  public.tfai_exc_order(uuid, uuid), public.tfai_exc_resolve_system(uuid, uuid, bigint, text, text),
  public.tfai_exc_check_raise(uuid, text, text, text, uuid, jsonb),
  public.tfai_dep_scope_exceptions(uuid, text, uuid, integer), public.tfai_dep_completion(uuid, text, uuid, integer),
  public.tfai_dep_completion_md(uuid, uuid), public.tfai_exc_scope(uuid, text, uuid),
  public.tfai_exception_threshold_set_do(uuid, bigint, jsonb), public.tfai_exception_disposition_do(uuid, bigint, jsonb),
  public.tfai_statement_balance_confirm_do(uuid, bigint, jsonb), public.tfai_exc_subject_exists(uuid, text, uuid),
  public.tfai_exc_thresholds(uuid), public.tfai_exc_worklist(uuid), public.tfai_tool_exception_threshold_set(jsonb),
  public.tfai_tool_exception_disposition(jsonb), public.tfai_tool_statement_balance_confirm(jsonb) FROM PUBLIC;
-- the runtime's entry points and the helpers its invoker functions call
GRANT EXECUTE ON FUNCTION public.tfai_risk_rank(text), public.tfai_exc_status(uuid, uuid, text),
  public.tfai_exc_view(uuid, uuid), public.tfai_exc_order(uuid, uuid), public.tfai_dep_completion(uuid, text, uuid, integer),
  public.tfai_dep_completion_md(uuid, uuid), public.tfai_exc_scope(uuid, text, uuid),
  public.tfai_exception_threshold_set_do(uuid, bigint, jsonb), public.tfai_exception_disposition_do(uuid, bigint, jsonb),
  public.tfai_statement_balance_confirm_do(uuid, bigint, jsonb), public.tfai_exc_subject_exists(uuid, text, uuid),
  public.tfai_exc_thresholds(uuid), public.tfai_exc_worklist(uuid), public.tfai_tool_exception_threshold_set(jsonb),
  public.tfai_tool_exception_disposition(jsonb), public.tfai_tool_statement_balance_confirm(jsonb) TO tfai_app;
-- thresholds and dispositions are append-only; the floor list changes only with a migration
CREATE FUNCTION public.tfai_exception_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 7. triggers
CREATE TRIGGER tfai_exception_risk BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_risk();
CREATE TRIGGER tfai_statement_gap_fill AFTER INSERT ON public.tfai_statement
  FOR EACH ROW EXECUTE FUNCTION public.tfai_statement_gap_fill();
CREATE TRIGGER tfai_exception_threshold_append_only BEFORE UPDATE ON public.tfai_exception_threshold
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_immutable();
CREATE TRIGGER tfai_exception_threshold_no_delete BEFORE DELETE ON public.tfai_exception_threshold
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_exception_immutable();
CREATE TRIGGER tfai_exception_disposition_append_only BEFORE UPDATE ON public.tfai_exception_disposition
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_immutable();
CREATE TRIGGER tfai_exception_disposition_no_delete BEFORE DELETE ON public.tfai_exception_disposition
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_exception_immutable();
-- the floor list changes only with a migration
CREATE TRIGGER tfai_exception_floor_immutable BEFORE UPDATE OR DELETE ON public.tfai_exception_floor
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_immutable();

-- every trigger exists: no role executes the new trigger functions directly
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_exception_risk(), public.tfai_statement_gap_fill(),
  public.tfai_exception_immutable() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 8. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('exception_threshold_set', 'tfai_tool_exception_threshold_set', 'DENY_EXCEPTION_THRESHOLD', NULL, NULL, false,
   'MANAGE_SETTINGS', false, false, '{code,risk,reason}',
   'Set the selected company''s business risk threshold for one exception code: exceptions of that code are raised at '
   || 'least at this risk. A threshold can never be below the fixed floor of the code (a balance failure, a receipt '
   || 'conflict and a cross-company reference are at least HIGH).'),
  ('exception_disposition', 'tfai_tool_exception_disposition', 'DENY_EXCEPTION_DISPOSITION', 'exception',
   'exception_id', false, 'RESOLVE_EXCEPTION_HIGH', false, true, '{exception_id,disposition,note}',
   'Record that the source statement (or document) of a balance or total exception is defective, with a note. The '
   || 'exception leaves the open items but is not resolved: what depends on it stays blocked and incomplete.'),
  ('statement_balance_confirm', 'tfai_tool_statement_balance_confirm', 'DENY_BALANCE_CONFIRM', 'statement',
   'statement_id', false, 'RESOLVE_EXCEPTION_HIGH', false, false, '{statement_id,value_id}',
   'Resolve the balance failure of a statement with the closing balance confirmed by the institution: a confirmed '
   || 'closing_balance value read from the institution''s confirmation, registered as its own source, that equals the '
   || 'statement''s opening balance plus its lines.');

-- the R0 exception tools' descriptions follow their WP-03 behaviour
UPDATE public.tfai_tool SET description = 'Raise an exception with a note: a catalogue code on a source, or '
   || 'REVIEW_REQUIRED on a source, statement, transaction line, extracted value or proposal with a risk (default '
   || 'MEDIUM). Returns the review date and what depends on the subject.' WHERE name = 'exception_raise';
UPDATE public.tfai_tool SET description = 'List exceptions of the company (status OPEN, DISPOSITIONED, RESOLVED or '
   || 'ALL), overdue first, with their owner and next review date, the fixed risk floors and the company''s thresholds.'
 WHERE name = 'exception_list';

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 14
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 14;
UPDATE public.tfai_instance SET schema_head = 14;
