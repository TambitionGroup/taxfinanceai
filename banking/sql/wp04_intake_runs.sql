-- WP-04 increment B, K3: Yearly-Intake runs, modes, retrieval window and reruns (FSD 1.0 Part B FU-5, FU-16; Annex B
-- §6, §19; YIN-001, YIN-003, YIN-010; decision TFAI-DEC-R1B-001).
--
--   public.tfai_intake_run       one run of the Yearly-Intake pipeline for one fiscal period of a company: the mode
--                                (HISTORICAL_FILED, CURRENT_YEAR, INCREMENTAL, RE_INTAKE), the retrieval window
--                                (retrieve_from may be before the period start, YIN-010; the window and attribution are
--                                separate), the WP-02 intake request it drives when the company has an agent, the run
--                                it repeats (RE_INTAKE) and, once closed, the summary as it stood
--   document date                tfai_source_document_date: the date a document is attributed by, from its own
--                                content only: the statement period of an imported statement, else the values of its
--                                ACTIVE extraction record (period end, issue date, date); never a folder or file name
--                                (TAX-002). A document without one is UNDATED and never attributed
--   run summary                  documents in the window with their date, basis and period (this period, an earlier or
--                                a later one, none), and the counts YIN-001 names: registered, extracted, skipped as
--                                duplicates, exceptions open; domains the release does not deliver are listed as
--                                INCOMPLETE_CAPABILITY_NOT_DELIVERED and never as complete
--   reruns (FU-5)                a fact's key is (company, source SHA-256, locator). A second reading of a source that
--                                has an ACTIVE reading, with the same values, is a no-op that returns the existing
--                                record (outcome UNCHANGED); with different values nothing is recorded (outcome
--                                CONFLICT, code E-FACT-CONFLICT, returned rather than raised so that the exception
--                                stays), the existing reading is kept and a local exception FACT_CONFLICT names both
--                                values hashes. A correction goes through supersedes_record_id, as in WP-03
--   tools                        intake_run_start, intake_run_status, intake_run_close
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 18.

-- ---------------------------------------------------------------------------- 1. table
-- the evidence keys of the FACT_CONFLICT exception (registry of B-12)
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('existing_values_sha256'), ('new_values_sha256');

CREATE TABLE public.tfai_intake_run (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  period_id uuid NOT NULL,
  mode text NOT NULL CHECK (mode IN ('HISTORICAL_FILED', 'CURRENT_YEAR', 'INCREMENTAL', 'RE_INTAKE')),
  retrieve_from date NOT NULL,
  retrieve_to date NOT NULL,
  request_id uuid,
  repeats_run_id uuid,
  state text NOT NULL CHECK (state IN ('OPEN', 'CLOSED')),
  started_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  started_at timestamptz NOT NULL,
  closed_by_id bigint REFERENCES public.auth_user (id),
  closed_at timestamptz,
  summary jsonb,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, request_id) REFERENCES public.tfai_intake_request (company_id, id),
  FOREIGN KEY (company_id, repeats_run_id) REFERENCES public.tfai_intake_run (company_id, id),
  CHECK (retrieve_from <= retrieve_to),  -- no fixed lookback limit (OD-038; R1B-REV-008)
  CHECK ((mode = 'RE_INTAKE') = (repeats_run_id IS NOT NULL)),
  CHECK ((state = 'CLOSED') = (closed_at IS NOT NULL AND closed_by_id IS NOT NULL AND summary IS NOT NULL))
);
-- one open run per company and period: a second start of the same mode joins it
CREATE UNIQUE INDEX tfai_intake_run_open ON public.tfai_intake_run (company_id, period_id) WHERE state = 'OPEN';

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_intake_run', 'BUSINESS_HISTORY', NULL);

ALTER TABLE public.tfai_intake_run ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_intake_run FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_intake_run_svc_all ON public.tfai_intake_run FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_intake_run FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_intake_run TO tfai_svc;
GRANT UPDATE (state, closed_by_id, closed_at, summary) ON public.tfai_intake_run TO tfai_svc;
GRANT DELETE ON public.tfai_intake_run TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- a run's identity, period, mode and window never change; it closes once
CREATE FUNCTION public.tfai_intake_run_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.state = 'CLOSED'
     OR ROW(NEW.company_id, NEW.id, NEW.period_id, NEW.mode, NEW.retrieve_from, NEW.retrieve_to, NEW.request_id,
            NEW.repeats_run_id, NEW.started_by_id, NEW.started_at)
        IS DISTINCT FROM ROW(OLD.company_id, OLD.id, OLD.period_id, OLD.mode, OLD.retrieve_from, OLD.retrieve_to,
                             OLD.request_id, OLD.repeats_run_id, OLD.started_by_id, OLD.started_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the date a document is attributed by, from its own content (TAX-002): {date, start, basis}; basis NONE without one
CREATE FUNCTION public.tfai_source_document_date(p_company uuid, p_source uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  v_rec uuid;
  v_end date;
  v_start date;
  v_issue date;
  v_date date;
BEGIN
  SELECT period_start, period_end INTO s FROM public.tfai_statement WHERE company_id = p_company AND source_id = p_source;
  IF FOUND THEN
    RETURN jsonb_build_object('date', s.period_end, 'start', s.period_start, 'basis', 'STATEMENT_PERIOD');
  END IF;
  SELECT r.id INTO v_rec FROM public.tfai_extraction_record r
   WHERE r.company_id = p_company AND r.source_id = p_source AND r.state = 'ACTIVE'
   ORDER BY r.created_at DESC, r.seq DESC LIMIT 1;
  IF v_rec IS NOT NULL THEN
    SELECT public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_end')),
           public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_start')),
           public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'issue_date')),
           public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'date'))
      INTO v_end, v_start, v_issue, v_date
      FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = v_rec AND v.present AND v.state <> 'REJECTED';
    IF v_end IS NOT NULL THEN
      RETURN jsonb_build_object('date', v_end, 'start', v_start, 'basis', 'EXTRACTED_PERIOD');
    ELSIF v_issue IS NOT NULL THEN
      RETURN jsonb_build_object('date', v_issue, 'start', NULL, 'basis', 'EXTRACTED_ISSUE_DATE');
    ELSIF v_date IS NOT NULL THEN
      RETURN jsonb_build_object('date', v_date, 'start', NULL, 'basis', 'EXTRACTED_DATE');
    END IF;
  END IF;
  RETURN jsonb_build_object('date', NULL, 'start', NULL, 'basis', 'NONE');
END
$fn$;

-- what the release delivers per domain (YIN-001): a domain outside R1 is never reported complete
CREATE FUNCTION public.tfai_intake_capabilities() RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'BANK_AND_CARD_STATEMENTS', 'DELIVERED',
    'LEDGER_EXPORTS', 'DELIVERED',
    'SUPPLIER_AND_CUSTOMER_DOCUMENTS', 'DELIVERED',
    'FILED_RETURNS_AND_CPA_STATEMENTS', 'DELIVERED',
    'PAYROLL', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED',
    'GST_HST_RETURNS', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED',
    'T2_COMPUTATION', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED',
    'INVESTMENTS', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED')
$fn$;

-- the summary of a run as the data stands now
CREATE FUNCTION public.tfai_intake_run_summary(r public.tfai_intake_run) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_docs jsonb;
  v_dup integer := 0;
  v_req_regs uuid[] := '{}';
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period WHERE company_id = r.company_id AND id = r.period_id;
  IF r.request_id IS NOT NULL THEN
    SELECT count(*) FILTER (WHERE outcome = 'DUPLICATE'),
           coalesce(array_agg(source_id) FILTER (WHERE outcome = 'REGISTERED' AND source_id IS NOT NULL), '{}')
      INTO v_dup, v_req_regs
      FROM public.tfai_intake_item WHERE company_id = r.company_id AND request_id = r.request_id;
  END IF;
  WITH d AS (
    SELECT s.id, s.blob_sha256, coalesce(st.id IS NOT NULL, false) AS has_statement,
           public.tfai_source_document_date(r.company_id, s.id) AS dd
      FROM public.tfai_source_record s
      LEFT JOIN public.tfai_statement st ON st.company_id = s.company_id AND st.source_id = s.id
     WHERE s.company_id = r.company_id AND s.integrity_state = 'VERIFIED'
  ), w AS (
    SELECT d.*, (d.dd ->> 'date')::date AS dt, (d.dd ->> 'start')::date AS st,
           public.tfai_fiscal_period_at(r.company_id, (d.dd ->> 'date')::date) AS p
      FROM d
     WHERE ((d.dd ->> 'date')::date BETWEEN r.retrieve_from AND r.retrieve_to)
        OR ((d.dd ->> 'start')::date BETWEEN r.retrieve_from AND r.retrieve_to)
        OR (d.dd ->> 'date' IS NULL AND d.id = ANY (v_req_regs))
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'source_id', w.id, 'date', w.dt, 'start', w.st, 'basis', w.dd ->> 'basis',
           'period', (w.p).label,
           'attribution', CASE WHEN w.dt IS NULL THEN 'UNDATED'
                               WHEN (w.p).id IS NULL THEN 'NO_PERIOD'
                               WHEN (w.p).id = r.period_id THEN 'THIS_PERIOD'
                               WHEN (w.p).end_date < per.start_date THEN 'EARLIER_PERIOD'
                               ELSE 'LATER_PERIOD' END,
           'extracted', w.has_statement OR EXISTS (
             SELECT 1 FROM public.tfai_extraction_record x JOIN public.tfai_extracted_value v
                 ON v.company_id = x.company_id AND v.record_id = x.id
              WHERE x.company_id = r.company_id AND x.source_id = w.id AND x.state = 'ACTIVE'
                AND public.tfai_value_usable(v.id)),
           'exceptions_open', (SELECT count(*) FROM public.tfai_exception e
                                WHERE e.company_id = r.company_id AND e.subject_type = 'SOURCE' AND e.subject_id = w.id
                                  AND e.status = 'OPEN'))
         ORDER BY w.dt NULLS LAST, w.id), '[]'::jsonb)
    INTO v_docs FROM w;
  RETURN jsonb_build_object(
    'run_id', r.id, 'mode', r.mode, 'state', r.state, 'period', per.label, 'period_start', per.start_date,
    'period_end', per.end_date, 'period_status', per.status, 'retrieve_from', r.retrieve_from,
    'retrieve_to', r.retrieve_to, 'request_id', r.request_id, 'repeats_run_id', r.repeats_run_id,
    'documents', v_docs,
    'counts', jsonb_build_object(
      'registered', jsonb_array_length(v_docs),
      'this_period', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE e ->> 'attribution' = 'THIS_PERIOD'),
      'earlier_period', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE e ->> 'attribution' = 'EARLIER_PERIOD'),
      'later_period', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE e ->> 'attribution' = 'LATER_PERIOD'),
      'no_period', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE e ->> 'attribution' = 'NO_PERIOD'),
      'undated', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE e ->> 'attribution' = 'UNDATED'),
      'extracted', (SELECT count(*) FROM jsonb_array_elements(v_docs) e WHERE (e ->> 'extracted')::boolean),
      'skipped_duplicates', v_dup,
      'exceptions_open', (SELECT coalesce(sum((e ->> 'exceptions_open')::int), 0) FROM jsonb_array_elements(v_docs) e)),
    'capabilities', public.tfai_intake_capabilities(),
    'complete', false,  -- completeness is the coverage report's (expected documents, increment C), never the run's
    'started_at', r.started_at, 'closed_at', r.closed_at);
END
$fn$;

CREATE FUNCTION public.tfai_intake_run_date(p jsonb, p_key text) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v date;
BEGIN
  IF NOT p ? p_key THEN RETURN NULL; END IF;
  v := public.tfai_iso_date(p ->> p_key);
  IF v IS NULL THEN RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', p_key)::text; END IF;
  RETURN v;
END
$fn$;

-- intake_run_start: one run of one fiscal period (YIN-001). The period is named by its id or by a date inside it.
CREATE FUNCTION public.tfai_intake_run_start_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  r public.tfai_intake_run;
  prev public.tfai_intake_run;
  v_mode text := p ->> 'mode';
  v_from date;
  v_to date;
  v_req uuid;
  v_today date := public.tfai_clock()::date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF v_mode IS NULL OR v_mode NOT IN ('HISTORICAL_FILED', 'CURRENT_YEAR', 'INCREMENTAL', 'RE_INTAKE') THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "mode"}';
  END IF;
  -- a run needs a designated fiscal period (YIN-001 negative)
  IF p ? 'period_id' THEN
    SELECT * INTO per FROM public.tfai_fiscal_period
     WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'period_id') AND status <> 'WITHDRAWN';
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_id"}'; END IF;
  ELSIF p ? 'period_date' THEN
    per := public.tfai_fiscal_period_at(p_company, public.tfai_intake_run_date(p, 'period_date'));
    IF per.id IS NULL THEN
      RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01',
        DETAIL = jsonb_build_object('date', p ->> 'period_date')::text;
    END IF;
  ELSE
    RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_id"}';
  END IF;
  -- the retrieval window (YIN-010: it may start before the period; window and attribution stay separate)
  v_from := coalesce(public.tfai_intake_run_date(p, 'retrieve_from'), per.start_date);
  v_to := coalesce(public.tfai_intake_run_date(p, 'retrieve_to'), per.end_date);
  -- OD-038 (R1B-REV-008): no fixed lookback limit; the window only has to meet the period
  IF v_from > v_to OR v_to < per.start_date OR v_from > per.end_date THEN
    RAISE EXCEPTION 'E-INPUT-WINDOW' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('retrieve_from', v_from, 'retrieve_to', v_to, 'period', per.label)::text;
  END IF;
  -- the mode fits the period (FU-16 Modes)
  IF v_mode = 'HISTORICAL_FILED' AND per.end_date >= v_today THEN
    RAISE EXCEPTION 'E-INTAKE-MODE' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('mode', v_mode, 'period', per.label, 'reason', 'PERIOD_NOT_ENDED')::text;
  END IF;
  IF v_mode IN ('CURRENT_YEAR', 'INCREMENTAL') AND per.status <> 'OPEN' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('period', per.label, 'mode', v_mode)::text;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-run:' || p_company, 0));
  SELECT * INTO r FROM public.tfai_intake_run WHERE company_id = p_company AND period_id = per.id AND state = 'OPEN';
  IF FOUND THEN
    IF r.mode <> v_mode OR r.retrieve_from <> v_from OR r.retrieve_to <> v_to THEN
      RAISE EXCEPTION 'E-INTAKE-RUN-OPEN' USING ERRCODE = 'TFA01',
        DETAIL = jsonb_build_object('run_id', r.id, 'mode', r.mode)::text;
    END IF;
    RETURN public.tfai_intake_run_summary(r) || jsonb_build_object('coalesced', true);
  END IF;
  IF v_mode = 'RE_INTAKE' THEN
    SELECT * INTO prev FROM public.tfai_intake_run
     WHERE company_id = p_company AND period_id = per.id AND state = 'CLOSED' ORDER BY closed_at DESC LIMIT 1;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'E-INTAKE-MODE' USING ERRCODE = 'TFA01',
        DETAIL = jsonb_build_object('mode', v_mode, 'period', per.label, 'reason', 'NO_PREVIOUS_RUN')::text;
    END IF;
  END IF;
  -- the agent registers the Inbox for the year (WP-02 request, coalesced with an open one); without an agent the run
  -- reads what is registered already
  IF EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN
    v_req := (public.tfai_intake_request_do(p_company, p_user,
               jsonb_build_object('scope', 'YEARLY:' || to_char(per.end_date, 'YYYY'))) ->> 'request_id')::uuid;
  END IF;
  INSERT INTO public.tfai_intake_run (company_id, period_id, mode, retrieve_from, retrieve_to, request_id,
                                      repeats_run_id, state, started_by_id, started_at)
  VALUES (p_company, per.id, v_mode, v_from, v_to, v_req, prev.id, 'OPEN', p_user, public.tfai_clock())
  RETURNING * INTO r;
  PERFORM public.tfai_audit(p_company, p_user, 'INTAKE_RUN_STARTED', 'intake_run:' || r.id,
                            jsonb_build_object('period', per.label, 'mode', v_mode, 'retrieve_from', v_from,
                                               'retrieve_to', v_to, 'request_id', v_req));
  RETURN public.tfai_intake_run_summary(r) || jsonb_build_object('coalesced', false);
END
$fn$;

-- intake_run_status: the run named, or the open or last run of the period of a date
CREATE FUNCTION public.tfai_intake_run_status_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_intake_run;
  per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p ? 'run_id' THEN
    SELECT * INTO r FROM public.tfai_intake_run WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'run_id');
  ELSIF p ? 'period_date' THEN
    per := public.tfai_fiscal_period_at(p_company, public.tfai_intake_run_date(p, 'period_date'));
    SELECT * INTO r FROM public.tfai_intake_run WHERE company_id = p_company AND period_id = per.id
     ORDER BY (state = 'OPEN') DESC, started_at DESC LIMIT 1;
  ELSE
    SELECT * INTO r FROM public.tfai_intake_run WHERE company_id = p_company
     ORDER BY (state = 'OPEN') DESC, started_at DESC LIMIT 1;
  END IF;
  IF r.id IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state = 'CLOSED' THEN
    RETURN r.summary || jsonb_build_object('now', public.tfai_intake_run_summary(r) -> 'counts');
  END IF;
  RETURN public.tfai_intake_run_summary(r);
END
$fn$;

-- intake_run_close: the summary is kept as it stands; a RE_INTAKE run reports what changed against the run it repeats
-- (YIN-003: a second run of the same year adds no source, fact or proposal)
CREATE FUNCTION public.tfai_intake_run_close_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_intake_run;
  prev public.tfai_intake_run;
  v_sum jsonb;
  v_new jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO r FROM public.tfai_intake_run
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'run_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state <> 'OPEN' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  v_sum := public.tfai_intake_run_summary(r);
  IF r.repeats_run_id IS NOT NULL THEN
    SELECT * INTO prev FROM public.tfai_intake_run WHERE company_id = p_company AND id = r.repeats_run_id;
    SELECT coalesce(jsonb_agg(d ORDER BY d ->> 'source_id'), '[]'::jsonb) INTO v_new
      FROM jsonb_array_elements(v_sum -> 'documents') d
     WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(prev.summary -> 'documents') o
                        WHERE o ->> 'source_id' = d ->> 'source_id');
    v_sum := v_sum || jsonb_build_object('against_run', jsonb_build_object(
      'run_id', prev.id, 'new_documents', v_new,
      'counts_before', prev.summary -> 'counts', 'no_new_facts', jsonb_array_length(v_new) = 0
        AND (v_sum -> 'counts' -> 'extracted') = (prev.summary -> 'counts' -> 'extracted')));
  END IF;
  r.closed_at := public.tfai_clock();
  v_sum := v_sum || jsonb_build_object('state', 'CLOSED', 'closed_at', r.closed_at);
  UPDATE public.tfai_intake_run SET state = 'CLOSED', closed_by_id = p_user, closed_at = r.closed_at, summary = v_sum
   WHERE company_id = p_company AND id = r.id;
  PERFORM public.tfai_audit(p_company, p_user, 'INTAKE_RUN_CLOSED', 'intake_run:' || r.id,
                            jsonb_build_object('counts', v_sum -> 'counts', 'against_run', v_sum -> 'against_run'));
  RETURN v_sum;
END
$fn$;

CREATE FUNCTION public.tfai_tool_intake_run_start(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_intake_run_start_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_intake_run_status(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_intake_run_status_do(public.tfai_ctx_company_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_intake_run_close(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_intake_run_close_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. reruns of a reading (FU-5)
-- The WP-03 tool body stays as it is; the tool now runs it in a subtransaction and compares the new reading with the
-- source's ACTIVE reading it does not supersede. The fact key is (company, source SHA-256, locator): only BOUND
-- readings are keyed, because only a BOUND reading is proven to be of the source's SHA-256; an UNBOUND reading
-- (CONFLICT or UNKNOWN) is recorded as before and never usable without its binding. Same values: the new record is rolled back and the existing one is
-- returned (no-op). Different values: rolled back, E-FACT-CONFLICT returned as the outcome with a local exception
-- FACT_CONFLICT on the source naming both values hashes; the existing reading is kept.
CREATE FUNCTION public.tfai_extraction_submit_keyed(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
  n public.tfai_extraction_record;
  o public.tfai_extraction_record;
  v_exc uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  BEGIN
    v := public.tfai_extraction_submit_do(p_company, p_user, p);
    SELECT * INTO n FROM public.tfai_extraction_record WHERE company_id = p_company AND id = (v ->> 'record_id')::uuid;
    IF n.method <> 'PARSER' AND n.binding = 'BOUND' THEN
      SELECT * INTO o FROM public.tfai_extraction_record x
       WHERE x.company_id = p_company AND x.source_id = n.source_id AND x.id <> n.id AND x.state = 'ACTIVE'
         AND x.method <> 'PARSER' AND x.binding = 'BOUND' AND x.id IS DISTINCT FROM n.supersedes_id
       ORDER BY x.created_at, x.seq LIMIT 1;
      IF o.id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'TFA02', MESSAGE = CASE WHEN o.values_sha256 = n.values_sha256
          THEN 'TFAI-FACT-SAME' ELSE 'TFAI-FACT-CONFLICT' END,
          DETAIL = jsonb_build_object('existing', o.id, 'existing_sha256', o.values_sha256,
                                      'new_sha256', n.values_sha256, 'source_id', n.source_id)::text;
      END IF;
    END IF;
  EXCEPTION WHEN SQLSTATE 'TFA02' THEN
    DECLARE
      m text;
      d jsonb;
    BEGIN
      GET STACKED DIAGNOSTICS m = MESSAGE_TEXT, d = PG_EXCEPTION_DETAIL;
      IF m = 'TFAI-FACT-SAME' THEN
        RETURN public.tfai_extraction_get_do(p_company, jsonb_build_object('record_id', d ->> 'existing')) -> 'records' -> 0
               || jsonb_build_object('outcome', 'UNCHANGED');
      END IF;
      v_exc := public.tfai_intake_raise(p_company, 'FACT_CONFLICT', 'HIGH', 'SOURCE', (d ->> 'source_id')::uuid,
                                        jsonb_build_object('record_id', d ->> 'existing',
                                                           'existing_values_sha256', d ->> 'existing_sha256',
                                                           'new_values_sha256', d ->> 'new_sha256'));
      RETURN jsonb_build_object('outcome', 'CONFLICT', 'code', 'E-FACT-CONFLICT', 'record_id', d ->> 'existing',
                                'existing_values_sha256', d ->> 'existing_sha256',
                                'new_values_sha256', d ->> 'new_sha256', 'exception_id', v_exc,
                                'next', 'a correction names supersedes_record_id and is confirmed by the user');
    END;
  END;
  RETURN v || jsonb_build_object('outcome', 'RECORDED');
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_extraction_submit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_extraction_submit_keyed(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_source_document_date(uuid, uuid),
  public.tfai_intake_capabilities(), public.tfai_intake_run_summary(public.tfai_intake_run),
  public.tfai_intake_run_date(jsonb, text), public.tfai_intake_run_start_do(uuid, bigint, jsonb),
  public.tfai_intake_run_status_do(uuid, jsonb), public.tfai_intake_run_close_do(uuid, bigint, jsonb),
  public.tfai_tool_intake_run_start(jsonb), public.tfai_tool_intake_run_status(jsonb),
  public.tfai_tool_intake_run_close(jsonb), public.tfai_extraction_submit_keyed(uuid, bigint, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_intake_run_start_do(uuid, bigint, jsonb),
  public.tfai_intake_run_status_do(uuid, jsonb), public.tfai_intake_run_close_do(uuid, bigint, jsonb),
  public.tfai_tool_intake_run_start(jsonb), public.tfai_tool_intake_run_status(jsonb),
  public.tfai_tool_intake_run_close(jsonb), public.tfai_extraction_submit_keyed(uuid, bigint, jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_intake_run_guard BEFORE UPDATE ON public.tfai_intake_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_intake_run_guard();
CREATE TRIGGER tfai_intake_run_no_delete BEFORE DELETE ON public.tfai_intake_run
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_intake_run_guard();
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_intake_run_guard() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 4. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('intake_run_start', 'tfai_tool_intake_run_start', 'DENY_INTAKE_RUN', NULL, NULL, false, 'IMPORT_SOURCES', false,
   false, '{period_id,period_date,mode,retrieve_from,retrieve_to}',
   'Start a Yearly-Intake run for one fiscal period of the selected company (mode HISTORICAL_FILED, CURRENT_YEAR, '
   || 'INCREMENTAL or RE_INTAKE; the retrieval window may start before the period). Registration and reading only: '
   || 'nothing is posted, paid or filed.'),
  ('intake_run_status', 'tfai_tool_intake_run_status', 'DENY_INTAKE_READ', NULL, NULL, true, 'IMPORT_SOURCES', false,
   true, '{run_id,period_date}',
   'A Yearly-Intake run: its period, mode, window, the documents in the window with the period each belongs to by its '
   || 'own date, the counts, and the domains this release does not deliver.'),
  ('intake_run_close', 'tfai_tool_intake_run_close', 'DENY_INTAKE_RUN', 'intake_run', 'run_id', false,
   'IMPORT_SOURCES', false, false, '{run_id}',
   'Close a Yearly-Intake run and keep its summary; a RE_INTAKE run shows what changed against the run it repeats.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 18;
UPDATE public.tfai_instance SET schema_head = 18;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
