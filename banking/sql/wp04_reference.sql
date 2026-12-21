-- WP-04 increment D, K3: reference documents of filed years, trial balance reports and the opening baseline (FSD 1.0
-- Part B FU-16, FU-20; Annex B §19, §23; SET-011, LED-003, TAX-003, TAX-025, YIN-004; decision TFAI-DEC-R1B-001).
--
--   extraction kinds         WP-03 extraction records gain TAX_RETURN, ASSESSMENT_NOTICE and CPA_FINAL_STATEMENTS:
--                            filed returns, notices of assessment or reassessment and CPA-final statements are read
--                            like any other document (host path, values confirmed by the user)
--   reference documents      tfai_reference_document: one per registered source, of type TAX_RETURN, ASSESSMENT,
--                            REASSESSMENT or CPA_FINAL_STATEMENTS, bound to the ACTIVE, BOUND extraction record it was
--                            registered with and attributed to the fiscal period of its own period_end value (never a
--                            folder or file name). Immutable: registering the same source again changes nothing
--                            (outcome UNCHANGED); nothing ever rewrites it (TAX-003, TAX-025)
--   links                    tfai_reference_link, recorded by the user: an assessment ASSESSES its return, a
--                            reassessment REASSESSES the assessment (or reassessment) it replaces; same fiscal period.
--                            Derived, not stored: the CPA-final statements of a year are the BASELINE of the next year's
--                            opening baseline, and the carryforward values of a year's return or notices are the
--                            CARRYFORWARD references of the next year, each with its source
--   filed values             a superseding extraction of a reference document of a FINALIZED period is refused with
--                            E-PERIOD-FINALIZED; a different reading of such a document (the FU-5 fact conflict) also
--                            raises POST_FINALIZATION_CHANGE (HIGH) on the period; nothing recomputes a filed figure
--   trial balance            tfai_ledger_report of kind TRIAL_BALANCE (WP-06 adds the other report kinds): the
--                            ledger's trial balance as of a date, parsed from a registered LEDGER_SNAPSHOT CSV with
--                            the columns the call names; immutable. A second trial balance of the same date inside a
--                            FINALIZED period with other figures raises POST_FINALIZATION_CHANGE
--   opening baseline         tfai_opening_baseline: per account code, the CPA-final side (confirmed values of the prior
--                            year's CPA-final statements) against the ledger side (the trial balance as of the day
--                            before the period starts): AGREED, DIFFERENCE (one HIGH exception OPENING_DIFFERENCE with
--                            both values and both sources, raised once), UNVERIFIED (one side missing, with the
--                            reason). Evaluated by the tool and when an intake run of an OPEN period closes; an
--                            evaluation that finds the same result adds no row and no exception
--   coverage                 TRIAL_BALANCE, CPA_FINAL_STATEMENTS and T2_RETURN slots are now delivered; the coverage
--                            report shows the accounts whose baseline date falls after the period start (before
--                            baseline: backfill required or incompleteness disclosed) and the opening baseline
--   tools                    trial_balance_import, reference_register, reference_link_record, reference_list,
--                            opening_baseline_evaluate, opening_baseline_get
--
-- Earlier functions are changed by exact text patches (each anchor must occur exactly once); the reverse migration
-- applies the inverse patches. Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row.
-- Schema head 20.

-- ---------------------------------------------------------------------------- 1. registries and extraction kinds
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('account_code'), ('cpa_final_minor'), ('ledger_opening_minor'),
  ('reference_id'), ('trial_balance_id'), ('previous_trial_balance_id');

ALTER TABLE public.tfai_extraction_record DROP CONSTRAINT tfai_extraction_record_kind_check;
ALTER TABLE public.tfai_extraction_record ADD CONSTRAINT tfai_extraction_record_kind_check CHECK (kind IN (
  'BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT', 'LEDGER_EXPORT', 'INVOICE', 'BILL', 'RECEIPT', 'OTHER',
  'UNCLASSIFIED', 'TAX_RETURN', 'ASSESSMENT_NOTICE', 'CPA_FINAL_STATEMENTS'));

-- ---------------------------------------------------------------------------- 2. tables
-- a ledger report (WP-04: the trial balance); one per source and kind; immutable
CREATE TABLE public.tfai_ledger_report (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  seq bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  kind text NOT NULL CHECK (kind IN ('TRIAL_BALANCE')),
  source_id uuid NOT NULL,
  as_of date NOT NULL,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  columns jsonb NOT NULL CHECK (jsonb_typeof(columns) = 'object'),
  row_count integer NOT NULL CHECK (row_count >= 0),
  lines_sha256 text NOT NULL CHECK (lines_sha256 ~ '^[0-9a-f]{64}$'),
  imported_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  imported_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, source_id, kind),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id)
);
CREATE INDEX tfai_ledger_report_as_of ON public.tfai_ledger_report (company_id, kind, as_of);
CREATE TABLE public.tfai_ledger_report_line (
  company_id uuid NOT NULL,
  report_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  source_row integer NOT NULL CHECK (source_row > 0),
  account_code text NOT NULL CHECK (length(btrim(account_code)) BETWEEN 1 AND 120),
  account_name text NOT NULL DEFAULT '' CHECK (length(account_name) <= 200),
  debit_minor bigint NOT NULL CHECK (debit_minor BETWEEN 0 AND 1000000000000000),
  credit_minor bigint NOT NULL CHECK (credit_minor BETWEEN 0 AND 1000000000000000),
  PRIMARY KEY (company_id, report_id, line_no),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);

-- a filed-year document registered as a reference (FU-20); immutable
CREATE TABLE public.tfai_reference_document (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  document_type text NOT NULL
    CHECK (document_type IN ('TAX_RETURN', 'ASSESSMENT', 'REASSESSMENT', 'CPA_FINAL_STATEMENTS')),
  source_id uuid NOT NULL,
  record_id uuid NOT NULL,
  values_sha256 text NOT NULL CHECK (values_sha256 ~ '^[0-9a-f]{64}$'),
  period_id uuid NOT NULL,
  period_end date NOT NULL,
  registered_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  registered_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, source_id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, record_id) REFERENCES public.tfai_extraction_record (company_id, id),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id)
);
CREATE INDEX tfai_reference_document_period ON public.tfai_reference_document (company_id, period_id, document_type);
CREATE INDEX tfai_reference_document_record ON public.tfai_reference_document (company_id, record_id);

-- return <- assessment <- reassessment, recorded by the user; one outgoing link per document; immutable
CREATE TABLE public.tfai_reference_link (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  link_kind text NOT NULL CHECK (link_kind IN ('ASSESSES', 'REASSESSES')),
  from_reference_id uuid NOT NULL,
  to_reference_id uuid NOT NULL,
  recorded_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  recorded_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, from_reference_id),
  FOREIGN KEY (company_id, from_reference_id) REFERENCES public.tfai_reference_document (company_id, id),
  FOREIGN KEY (company_id, to_reference_id) REFERENCES public.tfai_reference_document (company_id, id),
  CHECK (from_reference_id <> to_reference_id)
);

-- the opening baseline of a period, one row per account code and evaluation; a new evaluation number only when the
-- result changes; append-only
CREATE TABLE public.tfai_opening_baseline (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  period_id uuid NOT NULL,
  evaluation_no integer NOT NULL CHECK (evaluation_no > 0),
  account_code text NOT NULL CHECK (length(account_code) BETWEEN 1 AND 120),
  account_name text NOT NULL DEFAULT '' CHECK (length(account_name) <= 200),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  cpa_final_minor bigint,
  cpa_reference_id uuid,
  cpa_value_id uuid,
  ledger_opening_minor bigint,
  ledger_report_id uuid,
  difference_minor bigint,
  state text NOT NULL CHECK (state IN ('AGREED', 'DIFFERENCE', 'UNVERIFIED')),
  reason text CHECK (reason ~ '^[A-Z][A-Z_]{1,40}$'),
  exception_id uuid,
  evaluated_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  evaluated_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, period_id, evaluation_no, account_code),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, cpa_reference_id) REFERENCES public.tfai_reference_document (company_id, id),
  FOREIGN KEY (company_id, ledger_report_id) REFERENCES public.tfai_ledger_report (company_id, id),
  CHECK (state <> 'AGREED' OR (cpa_final_minor IS NOT NULL AND cpa_final_minor = ledger_opening_minor)),
  CHECK ((state = 'DIFFERENCE') = (difference_minor IS NOT NULL)),
  CHECK (difference_minor IS NULL OR (difference_minor <> 0 AND difference_minor = cpa_final_minor - ledger_opening_minor)),
  CHECK ((state = 'UNVERIFIED') = (reason IS NOT NULL)),
  CHECK ((state = 'DIFFERENCE') = (exception_id IS NOT NULL))
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_ledger_report', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_report_line', 'BUSINESS_HISTORY', NULL), ('tfai_reference_document', 'BUSINESS_HISTORY', NULL),
  ('tfai_reference_link', 'BUSINESS_HISTORY', NULL), ('tfai_opening_baseline', 'BUSINESS_HISTORY', NULL);

-- forced RLS: read and written only by the K3 definer functions; the runtime has no grant
DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_report', 'tfai_ledger_report_line', 'tfai_reference_document',
                           'tfai_reference_link', 'tfai_opening_baseline'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)',
                   t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
  END LOOP;
END
$rls$;

-- ---------------------------------------------------------------------------- 3. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- nothing in these tables changes; no delete except the Owner's reset
CREATE FUNCTION public.tfai_reference_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- a reference document of a FINALIZED period is never superseded: its filed values cannot be edited (TAX-003)
CREATE FUNCTION public.tfai_reference_supersede_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_label text;
BEGIN
  SELECT f.label INTO v_label FROM public.tfai_reference_document d
    JOIN public.tfai_fiscal_period f ON f.company_id = d.company_id AND f.id = d.period_id
   WHERE d.company_id = NEW.company_id AND d.record_id = NEW.supersedes_id AND f.status = 'FINALIZED'
   LIMIT 1;
  IF v_label IS NOT NULL THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('period', v_label, 'record_id', NEW.supersedes_id)::text;
  END IF;
  RETURN NEW;
END
$fn$;

-- a different reading of a reference document of a FINALIZED period: the filed figures stay; the difference is raised
CREATE FUNCTION public.tfai_reference_post_final(p_company uuid, p_source uuid, p_existing text, p_new_sha256 text)
  RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_reference_document;
BEGIN
  SELECT r.* INTO d FROM public.tfai_reference_document r
    JOIN public.tfai_fiscal_period f ON f.company_id = r.company_id AND f.id = r.period_id
   WHERE r.company_id = p_company AND r.source_id = p_source AND f.status = 'FINALIZED';
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN public.tfai_intake_raise(p_company, 'POST_FINALIZATION_CHANGE', 'HIGH', 'FISCAL_PERIOD', d.period_id,
                                  jsonb_build_object('reference_id', d.id, 'record_id', p_existing,
                                                     'new_values_sha256', p_new_sha256));
END
$fn$;

-- one value of an extraction record, with its usability
CREATE FUNCTION public.tfai_reference_value(p_company uuid, p_record uuid, p_key text)
  RETURNS TABLE (value_id uuid, value text, usable boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v.id, v.value, public.tfai_value_usable_in(p_company, v.id)
    FROM public.tfai_extracted_value v
   WHERE v.company_id = p_company AND v.record_id = p_record AND v.key = p_key AND v.present
$fn$;

CREATE FUNCTION public.tfai_reference_json(d public.tfai_reference_document) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('reference_id', d.id, 'document_type', d.document_type, 'source_id', d.source_id,
                            'record_id', d.record_id,
                            'values_sha256', d.values_sha256, 'period_id', d.period_id, 'period_end', d.period_end,
                            'registered_by', d.registered_by_id, 'registered_at', d.registered_at)
$fn$;

-- reference_register: a filed-year document becomes a reference record of the period of its own period_end
CREATE FUNCTION public.tfai_reference_register_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_type text := p ->> 'document_type';
  rec public.tfai_extraction_record;
  d public.tfai_reference_document;
  per public.tfai_fiscal_period;
  v_end date;
  v_val text;
  v_kind text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF v_type IS NULL OR v_type NOT IN ('TAX_RETURN', 'ASSESSMENT', 'REASSESSMENT', 'CPA_FINAL_STATEMENTS') THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "document_type"}';
  END IF;
  SELECT * INTO rec FROM public.tfai_extraction_record
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "record_id"}'; END IF;
  v_kind := CASE v_type WHEN 'TAX_RETURN' THEN 'TAX_RETURN' WHEN 'CPA_FINAL_STATEMENTS' THEN 'CPA_FINAL_STATEMENTS'
                        ELSE 'ASSESSMENT_NOTICE' END;
  IF rec.kind <> v_kind THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('record_kind', rec.kind, 'document_type', v_type)::text;
  END IF;
  -- the same source registered before: the same registration is a no-op, any other is refused
  SELECT * INTO d FROM public.tfai_reference_document WHERE company_id = p_company AND source_id = rec.source_id;
  IF FOUND THEN
    IF d.record_id = rec.id AND d.document_type = v_type THEN
      RETURN public.tfai_reference_json(d) || jsonb_build_object('outcome', 'UNCHANGED');
    END IF;
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('reference_id', d.id)::text;
  END IF;
  IF rec.state <> 'ACTIVE' OR rec.binding <> 'BOUND' THEN
    RAISE EXCEPTION 'E-REFERENCE-RECORD' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('state', rec.state, 'binding', rec.binding)::text;
  END IF;
  -- attribution by the document's own date (TAX-002), never by a folder or file name
  SELECT x.value INTO v_val FROM public.tfai_reference_value(p_company, rec.id, 'period_end') x;
  v_end := public.tfai_iso_date(v_val);
  IF v_end IS NULL THEN
    RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_end"}';
  END IF;
  per := public.tfai_fiscal_period_at(p_company, v_end);
  IF per.id IS NULL THEN
    RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('date', v_end)::text;
  END IF;
  INSERT INTO public.tfai_reference_document (company_id, document_type, source_id, record_id, values_sha256, period_id,
                                              period_end, registered_by_id, registered_at)
  VALUES (p_company, v_type, rec.source_id, rec.id, rec.values_sha256, per.id, v_end, p_user, public.tfai_clock())
  RETURNING * INTO d;
  PERFORM public.tfai_audit(p_company, p_user, 'REFERENCE_REGISTERED', 'reference:' || d.id,
                            jsonb_build_object('document_type', v_type, 'source_id', d.source_id, 'record_id', d.record_id,
                                               'period', per.label));
  RETURN public.tfai_reference_json(d) || jsonb_build_object('outcome', 'RECORDED', 'period', per.label);
END
$fn$;

-- reference_link_record: an assessment ASSESSES its return; a reassessment REASSESSES the notice it replaces
CREATE FUNCTION public.tfai_reference_link_record_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_reference_document;
  b public.tfai_reference_document;
  l public.tfai_reference_link;
  v_kind text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO a FROM public.tfai_reference_document
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'from_reference_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "from_reference_id"}'; END IF;
  SELECT * INTO b FROM public.tfai_reference_document
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'to_reference_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "to_reference_id"}'; END IF;
  v_kind := CASE WHEN a.document_type = 'ASSESSMENT' AND b.document_type = 'TAX_RETURN' THEN 'ASSESSES'
                 WHEN a.document_type = 'REASSESSMENT' AND b.document_type IN ('ASSESSMENT', 'REASSESSMENT')
                      AND a.id <> b.id
                   THEN 'REASSESSES' END;
  IF v_kind IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-LINK' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('from_type', a.document_type, 'to_type', b.document_type)::text;
  END IF;
  IF a.period_id <> b.period_id THEN
    RAISE EXCEPTION 'E-CROSS-PERIOD' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('from_period_end', a.period_end, 'to_period_end', b.period_end)::text;
  END IF;
  SELECT * INTO l FROM public.tfai_reference_link WHERE company_id = p_company AND from_reference_id = a.id;
  IF FOUND THEN
    IF l.to_reference_id = b.id THEN
      RETURN jsonb_build_object('link_id', l.id, 'link_kind', l.link_kind, 'from_reference_id', a.id,
                                'to_reference_id', b.id, 'outcome', 'UNCHANGED');
    END IF;
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('link_id', l.id)::text;
  END IF;
  -- no cycle: the target never leads back to the source
  IF EXISTS (WITH RECURSIVE up(id) AS (SELECT b.id
               UNION SELECT k.to_reference_id FROM public.tfai_reference_link k JOIN up ON k.from_reference_id = up.id
                        WHERE k.company_id = p_company)
             SELECT 1 FROM up WHERE id = a.id) THEN
    RAISE EXCEPTION 'E-INPUT-LINK' USING ERRCODE = 'TFA01', DETAIL = '{"reason": "cycle"}';
  END IF;
  INSERT INTO public.tfai_reference_link (company_id, link_kind, from_reference_id, to_reference_id, recorded_by_id,
                                          recorded_at)
  VALUES (p_company, v_kind, a.id, b.id, p_user, public.tfai_clock()) RETURNING * INTO l;
  PERFORM public.tfai_audit(p_company, p_user, 'REFERENCE_LINKED', 'reference_link:' || l.id,
                            jsonb_build_object('link_kind', v_kind, 'from', a.id, 'to', b.id));
  RETURN jsonb_build_object('link_id', l.id, 'link_kind', v_kind, 'from_reference_id', a.id, 'to_reference_id', b.id,
                            'outcome', 'RECORDED');
END
$fn$;

-- the period before a period (its end is the day before the start)
CREATE FUNCTION public.tfai_fiscal_period_prior(p_company uuid, per public.tfai_fiscal_period)
  RETURNS public.tfai_fiscal_period
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT f.* FROM public.tfai_fiscal_period f
   WHERE f.company_id = p_company AND f.end_date = per.start_date - 1 AND f.status <> 'WITHDRAWN'
$fn$;

-- the carryforward values of a period's return and notices (keys carryforward.<n>.kind and carryforward.<n>.amount),
-- each with its source; they are references for the next year and never computed
CREATE FUNCTION public.tfai_carryforwards(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'reference_id', d.id, 'document_type', d.document_type, 'source_id', d.source_id, 'record_id', d.record_id,
           'item', split_part(a.key, '.', 2)::int,
           'kind', (SELECT k.value FROM public.tfai_extracted_value k
                     WHERE k.company_id = a.company_id AND k.record_id = a.record_id
                       AND k.key = 'carryforward.' || split_part(a.key, '.', 2) || '.kind'),
           'amount', a.value, 'value_id', a.id, 'usable', public.tfai_value_usable_in(p_company, a.id))
           ORDER BY d.period_end, d.document_type, d.registered_at, split_part(a.key, '.', 2)::int), '[]'::jsonb)
    FROM public.tfai_reference_document d
    JOIN public.tfai_extracted_value a ON a.company_id = d.company_id AND a.record_id = d.record_id
   WHERE d.company_id = p_company AND d.period_id = p_period AND d.document_type <> 'CPA_FINAL_STATEMENTS'
     AND a.key ~ '^carryforward\.[0-9]{1,4}\.amount$' AND a.present
$fn$;

-- reference_list: the reference documents of a period with their links, the carryforwards that come into it from the
-- prior year and the CPA-final statements its opening baseline is based on
CREATE FUNCTION public.tfai_reference_list_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  prior public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  per := public.tfai_period_of_input(p_company, p);
  prior := public.tfai_fiscal_period_prior(p_company, per);
  RETURN jsonb_build_object(
    'period', public.tfai_fiscal_period_json(per),
    'references', coalesce((SELECT jsonb_agg(public.tfai_reference_json(d) || jsonb_build_object(
        'links_to', (SELECT jsonb_build_object('link_id', l.id, 'link_kind', l.link_kind,
                                               'to_reference_id', l.to_reference_id)
                       FROM public.tfai_reference_link l WHERE l.company_id = p_company AND l.from_reference_id = d.id),
        'linked_from', (SELECT coalesce(jsonb_agg(jsonb_build_object('link_id', l.id, 'link_kind', l.link_kind,
                                                                     'from_reference_id', l.from_reference_id)
                                                  ORDER BY l.recorded_at, l.id), '[]'::jsonb)
                          FROM public.tfai_reference_link l WHERE l.company_id = p_company AND l.to_reference_id = d.id))
        ORDER BY d.document_type, d.registered_at, d.id)
       FROM public.tfai_reference_document d WHERE d.company_id = p_company AND d.period_id = per.id), '[]'::jsonb),
    'carryforwards', public.tfai_carryforwards(p_company, per.id),
    'carryforwards_in', CASE WHEN prior.id IS NULL THEN '[]'::jsonb ELSE public.tfai_carryforwards(p_company, prior.id) END,
    'baseline_from', coalesce((SELECT jsonb_agg(jsonb_build_object('link_kind', 'BASELINE', 'reference_id', d.id,
                                                                   'source_id', d.source_id, 'period_end', d.period_end)
                                                ORDER BY d.registered_at, d.id)
                                 FROM public.tfai_reference_document d
                                WHERE d.company_id = p_company AND d.period_id = prior.id
                                  AND d.document_type = 'CPA_FINAL_STATEMENTS'), '[]'::jsonb));
END
$fn$;

-- the amount of a money cell of a CSV report: empty is zero; a currency sign and thousands separators are dropped
CREATE FUNCTION public.tfai_report_minor(p_text text, p_currency text) RETURNS bigint
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v text := replace(replace(btrim(coalesce(p_text, '')), '$', ''), ',', '');
BEGIN
  IF v = '' THEN RETURN 0; END IF;
  IF v ~ '^\(.*\)$' THEN v := '-' || btrim(v, '()'); END IF;
  RETURN public.tfai_parse_minor(v, p_currency);
EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('value', left(p_text, 40))::text;
END
$fn$;

-- trial_balance_import: the ledger's trial balance as of a date, from a registered LEDGER_SNAPSHOT CSV; the call names
-- the header of the account code column and either the debit and credit columns or one signed balance column
CREATE FUNCTION public.tfai_trial_balance_import_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  src record;
  v_cols jsonb := p -> 'columns';
  v_asof date := public.tfai_intake_run_date(p, 'as_of');
  v_cur text := upper(coalesce(p ->> 'currency', 'CAD'));
  v_lines text[];
  v_head text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  k text;
  i int;
  n int := 0;
  v_id uuid := gen_random_uuid();
  v_acct text;
  v_bal bigint;
  v_dr bigint;
  v_cr bigint;
  v_sha text;
  per public.tfai_fiscal_period;
  prev public.tfai_ledger_report;
  v_exc uuid;
  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF v_asof IS NULL THEN RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "as_of"}'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_currency WHERE code = v_cur) THEN
    RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01';
  END IF;
  IF jsonb_typeof(v_cols) IS DISTINCT FROM 'object' OR jsonb_typeof(v_cols -> 'account') IS DISTINCT FROM 'string'
     OR NOT ((v_cols ? 'debit' AND v_cols ? 'credit' AND NOT v_cols ? 'balance')
             OR (v_cols ? 'balance' AND NOT v_cols ? 'debit' AND NOT v_cols ? 'credit'))
     OR EXISTS (SELECT 1 FROM jsonb_each(v_cols) e
                 WHERE e.key NOT IN ('account', 'name', 'debit', 'credit', 'balance')
                    OR jsonb_typeof(e.value) <> 'string' OR length(e.value #>> '{}') NOT BETWEEN 1 AND 80) THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "columns"}';
  END IF;
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.company_id = p_company AND s.id = public.tfai_uuid(p ->> 'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "source_id"}'; END IF;
  IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_ledger_report
   WHERE company_id = p_company AND source_id = src.id AND kind = 'TRIAL_BALANCE';
  IF FOUND THEN
    IF r.as_of = v_asof AND r.columns = v_cols AND r.currency = v_cur THEN
      RETURN jsonb_build_object('trial_balance_id', r.id, 'as_of', r.as_of, 'row_count', r.row_count,
                                'lines_sha256', r.lines_sha256, 'outcome', 'UNCHANGED');
    END IF;
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('trial_balance_id', r.id)::text;
  END IF;
  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05: verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  i := 1;
  WHILE i <= cardinality(v_lines) AND btrim(v_lines[i]) = '' LOOP i := i + 1; END LOOP;
  IF i > cardinality(v_lines) THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  v_head := public.tfai_csv_fields(v_lines[i], ',');
  FOR n IN 1 .. cardinality(v_head) LOOP
    col := col || jsonb_build_object(lower(btrim(v_head[n])), n);
  END LOOP;
  FOR k IN SELECT e.value #>> '{}' FROM jsonb_each(v_cols) e LOOP
    IF NOT col ? lower(btrim(k)) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('column', k)::text;
    END IF;
  END LOOP;
  INSERT INTO public.tfai_ledger_report (company_id, id, kind, source_id, as_of, currency, columns, row_count,
                                         lines_sha256, imported_by_id, imported_at)
  VALUES (p_company, v_id, 'TRIAL_BALANCE', src.id, v_asof, v_cur, v_cols, 0, repeat('0', 64), p_user,
          public.tfai_clock());
  n := 0;
  FOR i IN i + 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], ',');
    IF cardinality(v_f) < cardinality(v_head) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('row', i)::text;
    END IF;
    v_acct := btrim(v_f[(col ->> lower(btrim(v_cols ->> 'account')))::int]);
    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
    IF length(v_acct) > 120 THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    IF v_cols ? 'balance' THEN
      v_bal := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int], v_cur);
      v_dr := greatest(v_bal, 0);
      v_cr := greatest(-v_bal, 0);
    ELSE
      v_dr := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'debit')))::int], v_cur);
      v_cr := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'credit')))::int], v_cur);
      IF v_dr < 0 OR v_cr < 0 THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
    END IF;
    n := n + 1;
    INSERT INTO public.tfai_ledger_report_line (company_id, report_id, line_no, source_row, account_code, account_name,
                                                debit_minor, credit_minor)
    VALUES (p_company, v_id, n, i, v_acct,
            CASE WHEN v_cols ? 'name'
                 THEN left(public.tfai_mask_digits(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'name')))::int])), 200)
                 ELSE '' END,
            v_dr, v_cr);
  END LOOP;
  SELECT encode(sha256(convert_to(coalesce(string_agg(upper(btrim(l.account_code)) || '|' || l.debit_minor || '|'
                                                        || l.credit_minor, E'\n' ORDER BY upper(btrim(l.account_code)),
                                                        l.debit_minor, l.credit_minor), ''), 'UTF8')), 'hex')
    INTO v_sha FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = v_id;
  -- the header row was written first so that the lines can name it; its counts are set here, once, by the migrator's
  -- own path: the table is otherwise immutable (the guard allows only this one completion of a fresh row)
  UPDATE public.tfai_ledger_report SET row_count = n, lines_sha256 = v_sha
   WHERE company_id = p_company AND id = v_id AND lines_sha256 = repeat('0', 64);
  SELECT * INTO r FROM public.tfai_ledger_report WHERE company_id = p_company AND id = v_id;
  -- a changed trial balance of a date inside a FINALIZED period: the filed year stays as filed; the change is raised
  per := public.tfai_fiscal_period_at(p_company, v_asof);
  IF per.status = 'FINALIZED' THEN
    SELECT * INTO prev FROM public.tfai_ledger_report x
     WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of = v_asof AND x.id <> v_id
     ORDER BY x.seq DESC LIMIT 1;
    IF prev.id IS NOT NULL AND prev.lines_sha256 <> v_sha THEN
      v_exc := public.tfai_intake_raise(p_company, 'POST_FINALIZATION_CHANGE', 'HIGH', 'FISCAL_PERIOD', per.id,
                                        jsonb_build_object('trial_balance_id', v_id,
                                                           'previous_trial_balance_id', prev.id));
    END IF;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'TRIAL_BALANCE_IMPORTED', 'ledger_report:' || v_id,
                            jsonb_build_object('source_id', src.id, 'as_of', v_asof, 'rows', n, 'lines_sha256', v_sha));
  RETURN jsonb_build_object('trial_balance_id', v_id, 'as_of', v_asof, 'row_count', n, 'lines_sha256', v_sha,
                            'period', per.label, 'post_finalization_exception_id', v_exc, 'outcome', 'RECORDED');
END
$fn$;

-- the ledger report guard: lines never change; a report row changes once, from its placeholder counts to its own
CREATE FUNCTION public.tfai_ledger_report_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'UPDATE' AND TG_TABLE_NAME = 'tfai_ledger_report' AND OLD.lines_sha256 = repeat('0', 64)
     AND OLD.row_count = 0
     AND ROW(NEW.company_id, NEW.id, NEW.seq, NEW.kind, NEW.source_id, NEW.as_of, NEW.currency, NEW.columns,
             NEW.imported_by_id, NEW.imported_at)
         IS NOT DISTINCT FROM ROW(OLD.company_id, OLD.id, OLD.seq, OLD.kind, OLD.source_id, OLD.as_of, OLD.currency,
                                  OLD.columns, OLD.imported_by_id, OLD.imported_at) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- the CPA-final side of a period's opening baseline: the account lines of the prior year's CPA-final statements
-- (keys line.<n>.account_code, line.<n>.account_name, line.<n>.amount; debit positive, credit negative)
CREATE FUNCTION public.tfai_baseline_cpa_lines(p_company uuid, d public.tfai_reference_document)
  RETURNS TABLE (account_code text, account_name text, amount_minor bigint, value_id uuid, usable boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT upper(btrim(c.value)),
         coalesce((SELECT left(nm.value, 200) FROM public.tfai_extracted_value nm
                    WHERE nm.company_id = p_company AND nm.record_id = d.record_id
                      AND nm.key = 'line.' || split_part(c.key, '.', 2) || '.account_name' AND nm.present), ''),
         CASE WHEN a.value ~ '^-?[0-9]{1,13}(\.[0-9]{1,2})?$'
              THEN public.tfai_parse_minor(a.value, (SELECT r.currency FROM public.tfai_extraction_record r
                                                      WHERE r.company_id = p_company AND r.id = d.record_id)) END,
         a.id,
         public.tfai_value_usable_in(p_company, a.id) AND public.tfai_value_usable_in(p_company, c.id)
    FROM public.tfai_extracted_value c
    JOIN public.tfai_extracted_value a ON a.company_id = c.company_id AND a.record_id = c.record_id
         AND a.key = 'line.' || split_part(c.key, '.', 2) || '.amount' AND a.present
   WHERE c.company_id = p_company AND c.record_id = d.record_id AND c.key ~ '^line\.[0-9]{1,4}\.account_code$'
     AND c.present AND btrim(c.value) <> ''
$fn$;

-- the opening baseline of one OPEN period as it is now (not stored): one row per account code
CREATE FUNCTION public.tfai_opening_baseline_compute(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  prior public.tfai_fiscal_period := public.tfai_fiscal_period_prior(p_company, per);
  cpa public.tfai_reference_document;
  tb public.tfai_ledger_report;
  v_ncpa int := 0;
  v_cur text;
  v_rows jsonb := '[]'::jsonb;
  x record;
  v_reason text;
BEGIN
  IF prior.id IS NOT NULL THEN
    SELECT count(*) INTO v_ncpa FROM public.tfai_reference_document d
     WHERE d.company_id = p_company AND d.period_id = prior.id AND d.document_type = 'CPA_FINAL_STATEMENTS';
    SELECT * INTO cpa FROM public.tfai_reference_document d
     WHERE d.company_id = p_company AND d.period_id = prior.id AND d.document_type = 'CPA_FINAL_STATEMENTS'
     ORDER BY d.registered_at DESC, d.id LIMIT 1;
  END IF;
  SELECT * INTO tb FROM public.tfai_ledger_report t
   WHERE t.company_id = p_company AND t.kind = 'TRIAL_BALANCE' AND t.as_of = per.start_date - 1
   ORDER BY t.seq DESC LIMIT 1;
  v_cur := coalesce(tb.currency, (SELECT r.currency FROM public.tfai_extraction_record r
                                   WHERE r.company_id = p_company AND r.id = cpa.record_id), 'CAD');
  FOR x IN
    WITH c AS (SELECT l.account_code, min(l.account_name) AS account_name, sum(l.amount_minor)::bigint AS amount,
                      min(l.value_id::text)::uuid AS value_id, bool_and(l.usable AND l.amount_minor IS NOT NULL) AS ok
                 FROM public.tfai_baseline_cpa_lines(p_company, cpa) l WHERE cpa.id IS NOT NULL
                GROUP BY l.account_code),
         g AS (SELECT upper(btrim(l.account_code)) AS account_code, min(l.account_name) AS account_name,
                      sum(l.debit_minor - l.credit_minor)::bigint AS amount
                 FROM public.tfai_ledger_report_line l
                WHERE l.company_id = p_company AND l.report_id = tb.id
                GROUP BY upper(btrim(l.account_code)))
    SELECT coalesce(c.account_code, g.account_code) AS account_code,
           coalesce(nullif(c.account_name, ''), g.account_name, '') AS account_name,
           c.amount AS cpa_amount, c.value_id, c.ok AS cpa_ok, c.account_code IS NOT NULL AS has_cpa,
           g.amount AS ledger_amount, g.account_code IS NOT NULL AS has_ledger
      FROM c FULL JOIN g ON g.account_code = c.account_code
     ORDER BY 1
  LOOP
    -- an account the ledger shows at zero with nothing on the CPA side needs no verification
    CONTINUE WHEN NOT x.has_cpa AND x.ledger_amount = 0;
    v_reason := CASE WHEN v_ncpa > 1 THEN 'MORE_THAN_ONE_CPA_FINAL'
                     WHEN NOT x.has_cpa THEN 'NO_CPA_FINAL_LINE'
                     WHEN NOT x.cpa_ok THEN 'CPA_VALUE_UNCONFIRMED'
                     WHEN tb.id IS NULL THEN 'NO_OPENING_TRIAL_BALANCE'
                     WHEN NOT x.has_ledger THEN 'NO_LEDGER_ROW'
                     WHEN (SELECT r.currency FROM public.tfai_extraction_record r
                            WHERE r.company_id = p_company AND r.id = cpa.record_id) <> tb.currency THEN 'CURRENCY_DIFFERS'
                END;
    v_rows := v_rows || jsonb_build_object(
      'account_code', x.account_code, 'account_name', left(x.account_name, 200), 'currency', v_cur,
      'cpa_final_minor', CASE WHEN x.has_cpa AND x.cpa_ok THEN x.cpa_amount END,
      'cpa_reference_id', CASE WHEN x.has_cpa THEN cpa.id END, 'cpa_value_id', x.value_id,
      'ledger_opening_minor', CASE WHEN x.has_ledger THEN x.ledger_amount END,
      'ledger_report_id', CASE WHEN x.has_ledger THEN tb.id END,
      'difference_minor', CASE WHEN v_reason IS NULL AND x.cpa_amount <> x.ledger_amount
                               THEN x.cpa_amount - x.ledger_amount END,
      'state', CASE WHEN v_reason IS NOT NULL THEN 'UNVERIFIED'
                    WHEN x.cpa_amount = x.ledger_amount THEN 'AGREED' ELSE 'DIFFERENCE' END,
      'reason', v_reason);
  END LOOP;
  -- nothing on either side: the whole baseline is unverified, with the reason
  IF jsonb_array_length(v_rows) = 0 THEN
    RETURN jsonb_build_object('rows', '[]'::jsonb, 'cpa_reference_id', cpa.id, 'trial_balance_id', tb.id,
                              'prior_period', CASE WHEN prior.id IS NULL THEN NULL ELSE prior.label END,
                              'missing', CASE WHEN cpa.id IS NULL AND tb.id IS NULL THEN 'BOTH'
                                              WHEN cpa.id IS NULL THEN 'CPA_FINAL_STATEMENTS'
                                              WHEN tb.id IS NULL THEN 'OPENING_TRIAL_BALANCE' END);
  END IF;
  RETURN jsonb_build_object('rows', v_rows, 'cpa_reference_id', cpa.id, 'trial_balance_id', tb.id,
                            'prior_period', CASE WHEN prior.id IS NULL THEN NULL ELSE prior.label END,
                            'missing', CASE WHEN cpa.id IS NULL AND tb.id IS NULL THEN 'BOTH'
                                            WHEN cpa.id IS NULL THEN 'CPA_FINAL_STATEMENTS'
                                            WHEN tb.id IS NULL THEN 'OPENING_TRIAL_BALANCE' END);
END
$fn$;

-- the stored rows of the latest evaluation of a period
CREATE FUNCTION public.tfai_opening_baseline_rows(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'account_code', b.account_code, 'account_name', b.account_name, 'currency', b.currency,
           'cpa_final_minor', b.cpa_final_minor, 'cpa_reference_id', b.cpa_reference_id,
           'cpa_source_id', (SELECT d.source_id FROM public.tfai_reference_document d
                              WHERE d.company_id = b.company_id AND d.id = b.cpa_reference_id),
           'cpa_value_id', b.cpa_value_id, 'ledger_opening_minor', b.ledger_opening_minor,
           'ledger_report_id', b.ledger_report_id,
           'ledger_source_id', (SELECT t.source_id FROM public.tfai_ledger_report t
                                 WHERE t.company_id = b.company_id AND t.id = b.ledger_report_id),
           'difference_minor', b.difference_minor, 'state', b.state, 'reason', b.reason,
           'exception_id', b.exception_id) ORDER BY b.account_code), '[]'::jsonb)
    FROM public.tfai_opening_baseline b
   WHERE b.company_id = p_company AND b.period_id = p_period
     AND b.evaluation_no = (SELECT max(x.evaluation_no) FROM public.tfai_opening_baseline x
                             WHERE x.company_id = p_company AND x.period_id = p_period)
$fn$;

CREATE FUNCTION public.tfai_opening_baseline_summary(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT e FROM jsonb_array_elements(public.tfai_opening_baseline_rows(p_company, p_period)) e)
  SELECT jsonb_build_object(
    'evaluation_no', (SELECT max(x.evaluation_no) FROM public.tfai_opening_baseline x
                       WHERE x.company_id = p_company AND x.period_id = p_period),
    'agreed', (SELECT count(*) FROM r WHERE e ->> 'state' = 'AGREED'),
    'difference', (SELECT count(*) FROM r WHERE e ->> 'state' = 'DIFFERENCE'),
    'unverified', (SELECT count(*) FROM r WHERE e ->> 'state' = 'UNVERIFIED'),
    'differences_open', (SELECT count(*) FROM r JOIN public.tfai_exception x
                                ON x.company_id = p_company AND x.id = (e ->> 'exception_id')::uuid
                          WHERE x.status = 'OPEN'))
$fn$;

-- evaluate a period's opening baseline: a new evaluation only when the result differs from the latest one; each
-- DIFFERENCE raises (or keeps) one HIGH exception OPENING_DIFFERENCE; one that no longer holds is resolved
CREATE FUNCTION public.tfai_opening_baseline_evaluate(p_company uuid, p_period uuid, p_user bigint, p_evidence text)
  RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_now jsonb;
  v_rows jsonb;
  v_last jsonb;
  v_no integer;
  e jsonb;
  x record;
  v_exc uuid;
  v_raised jsonb := '[]'::jsonb;
  v_map jsonb := '{}'::jsonb;
  v_refs jsonb;
  v_resolved jsonb := '[]'::jsonb;
  v_changed boolean;
  v_at timestamptz := public.tfai_clock();
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period;
  IF per.status = 'FINALIZED' THEN  -- a FINALIZED period is never recomputed (FU-15)
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;
  v_now := public.tfai_opening_baseline_compute(p_company, per);
  v_rows := v_now -> 'rows';
  -- the exceptions: one per DIFFERENCE, with both values and both sources. The same difference is reported once: an
  -- open exception with the same evidence is kept, and so is one the user resolved (the difference explained); only
  -- one this evaluation resolved because the difference had gone is raised again when the difference comes back
  FOR e IN SELECT t FROM jsonb_array_elements(v_rows) t WHERE t ->> 'state' = 'DIFFERENCE' LOOP
    v_refs := jsonb_build_object('account_code', e ->> 'account_code',
                                 'cpa_final_minor', (e ->> 'cpa_final_minor')::bigint,
                                 'ledger_opening_minor', (e ->> 'ledger_opening_minor')::bigint,
                                 'difference_minor', (e ->> 'difference_minor')::bigint,
                                 'reference_id', e ->> 'cpa_reference_id',
                                 'trial_balance_id', e ->> 'ledger_report_id');
    v_exc := NULL;
    SELECT q.id INTO v_exc FROM public.tfai_exception q
     WHERE q.company_id = p_company AND q.subject_type = 'FISCAL_PERIOD' AND q.subject_id = per.id
       AND q.code = 'OPENING_DIFFERENCE' AND q.evidence_refs = v_refs
       AND (q.status = 'OPEN' OR q.resolution_reason NOT LIKE 'Opening baseline evaluation:%')
     ORDER BY q.raised_at DESC, q.id LIMIT 1;
    IF v_exc IS NULL THEN
      v_exc := public.tfai_intake_raise(p_company, 'OPENING_DIFFERENCE', 'HIGH', 'FISCAL_PERIOD', per.id, v_refs);
    END IF;
    v_raised := v_raised || to_jsonb(v_exc);
    v_map := v_map || jsonb_build_object(e ->> 'account_code', v_exc);
  END LOOP;
  FOR x IN SELECT q.id FROM public.tfai_exception q
            WHERE q.company_id = p_company AND q.subject_type = 'FISCAL_PERIOD' AND q.subject_id = per.id
              AND q.code = 'OPENING_DIFFERENCE' AND q.status = 'OPEN' AND NOT (to_jsonb(q.id) <@ v_raised)
            ORDER BY q.raised_at, q.id LOOP
    IF public.tfai_exc_resolve_system(p_company, x.id, p_user,
         'Opening baseline evaluation: the difference no longer holds', p_evidence) THEN
      v_resolved := v_resolved || to_jsonb(x.id);
    END IF;
  END LOOP;
  -- the stored evaluation: unchanged result, no new row
  SELECT max(b.evaluation_no) INTO v_no FROM public.tfai_opening_baseline b
   WHERE b.company_id = p_company AND b.period_id = per.id;
  v_last := (SELECT coalesce(jsonb_agg(r - 'cpa_source_id' - 'ledger_source_id' - 'exception_id'
                                       ORDER BY r ->> 'account_code'), '[]'::jsonb)
               FROM jsonb_array_elements(public.tfai_opening_baseline_rows(p_company, per.id)) r);
  v_changed := v_no IS NULL OR v_last IS DISTINCT FROM (SELECT coalesce(jsonb_agg(r ORDER BY r ->> 'account_code'),
                                                                        '[]'::jsonb)
                                                          FROM jsonb_array_elements(v_rows) r);
  IF v_changed AND jsonb_array_length(v_rows) > 0 THEN
    v_no := coalesce(v_no, 0) + 1;
    INSERT INTO public.tfai_opening_baseline (company_id, period_id, evaluation_no, account_code, account_name, currency,
      cpa_final_minor, cpa_reference_id, cpa_value_id, ledger_opening_minor, ledger_report_id, difference_minor,
      state, reason, exception_id, evaluated_by_id, evaluated_at)
    SELECT p_company, per.id, v_no, r ->> 'account_code', r ->> 'account_name', r ->> 'currency',
           (r ->> 'cpa_final_minor')::bigint, (r ->> 'cpa_reference_id')::uuid, (r ->> 'cpa_value_id')::uuid,
           (r ->> 'ledger_opening_minor')::bigint, (r ->> 'ledger_report_id')::uuid, (r ->> 'difference_minor')::bigint,
           r ->> 'state', r ->> 'reason',
           (v_map ->> (r ->> 'account_code'))::uuid,
           p_user, v_at
      FROM jsonb_array_elements(v_rows) r;
    PERFORM public.tfai_audit(p_company, p_user, 'OPENING_BASELINE_EVALUATED', 'fiscal_period:' || per.id,
                              jsonb_build_object('period', per.label, 'evaluation_no', v_no,
                                                 'summary', public.tfai_opening_baseline_summary(p_company, per.id)));
  ELSE
    v_changed := false;
  END IF;
  RETURN jsonb_build_object('period', per.label, 'evaluation_no', v_no, 'changed', v_changed,
                            'prior_period', v_now -> 'prior_period', 'missing', v_now -> 'missing',
                            'summary', public.tfai_opening_baseline_summary(p_company, per.id),
                            'difference_exceptions', v_raised, 'resolved', v_resolved);
END
$fn$;

CREATE FUNCTION public.tfai_opening_baseline_evaluate_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  per := public.tfai_period_of_input(p_company, p);
  RETURN public.tfai_opening_baseline_evaluate(p_company, per.id, p_user, 'opening_baseline_evaluate');
END
$fn$;

CREATE FUNCTION public.tfai_opening_baseline_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  per := public.tfai_period_of_input(p_company, p);
  RETURN jsonb_build_object('period', public.tfai_fiscal_period_json(per),
                            'summary', public.tfai_opening_baseline_summary(p_company, per.id),
                            'rows', public.tfai_opening_baseline_rows(p_company, per.id),
                            'evaluated_at', (SELECT max(b.evaluated_at) FROM public.tfai_opening_baseline b
                                              WHERE b.company_id = p_company AND b.period_id = per.id));
END
$fn$;

-- the accounts whose baseline date (F-065) falls after the start of the period: their earlier months are not expected
-- and are disclosed as before the baseline (SET-011): backfill required or the incompleteness disclosed
CREATE FUNCTION public.tfai_before_baseline(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'account_id', a ->> 'account_id', 'alias', a ->> 'F-060', 'baseline_date', a ->> 'F-065',
           'from', per.start_date, 'to', least(public.tfai_iso_date(a ->> 'F-065') - 1, per.end_date),
           'state', 'BEFORE_BASELINE',
           'disclosure', 'Statements before the baseline date are not expected: backfill them or disclose the '
                         || 'incompleteness') ORDER BY a ->> 'account_id'), '[]'::jsonb)
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof((public.tfai_settings_accepted(p_company)).content -> 'accounts')
                                        = 'array'
                                   THEN (public.tfai_settings_accepted(p_company)).content -> 'accounts'
                                   ELSE '[]'::jsonb END) a
   WHERE public.tfai_iso_date(a ->> 'F-065') > per.start_date
$fn$;

-- the state of a yearly slot of the kinds this increment delivers
CREATE FUNCTION public.tfai_expected_slot_year(p_company uuid, p_period uuid, p_kind text, p_end date)
  RETURNS TABLE (state text, documents jsonb)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_kind = 'TRIAL_BALANCE' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('trial_balance_id', t.id, 'source_id', t.source_id,
                                                 'as_of', t.as_of, 'sha256', sr.blob_sha256) ORDER BY t.seq), '[]'::jsonb),
           count(DISTINCT sr.blob_sha256)
      INTO documents, state
      FROM public.tfai_ledger_report t
      JOIN public.tfai_source_record sr ON sr.company_id = t.company_id AND sr.id = t.source_id
     WHERE t.company_id = p_company AND t.kind = 'TRIAL_BALANCE' AND t.as_of = p_end;
  ELSIF p_kind IN ('CPA_FINAL_STATEMENTS', 'T2_RETURN') THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('reference_id', d.id, 'source_id', d.source_id,
                                                 'period_end', d.period_end, 'sha256', sr.blob_sha256)
                              ORDER BY d.registered_at, d.id), '[]'::jsonb),
           count(DISTINCT sr.blob_sha256)
      INTO documents, state
      FROM public.tfai_reference_document d
      JOIN public.tfai_source_record sr ON sr.company_id = d.company_id AND sr.id = d.source_id
     WHERE d.company_id = p_company AND d.period_id = p_period
       AND d.document_type = CASE p_kind WHEN 'T2_RETURN' THEN 'TAX_RETURN' ELSE 'CPA_FINAL_STATEMENTS' END;
  ELSE
    state := 'CAPABILITY_NOT_DELIVERED';
    documents := '[]'::jsonb;
    RETURN NEXT;
    RETURN;
  END IF;
  -- state holds the number of distinct documents here
  state := CASE state WHEN '0' THEN 'MISSING' WHEN '1' THEN 'RECEIVED' ELSE 'DUPLICATE' END;
  RETURN NEXT;
END
$fn$;

-- the kinds of expected document (increment C's list, with this increment's kinds delivered)
CREATE OR REPLACE FUNCTION public.tfai_expected_kinds()
  RETURNS TABLE (kind text, scope text, delivered boolean, delivered_by text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('STATEMENT', 'ACCOUNT', true, 'R0 statement_import'),
         ('GL_DETAIL', 'LEDGER', false, 'WP-06'),
         ('TRIAL_BALANCE', 'LEDGER', true, 'WP-04 trial_balance_import'),
         ('AR_AGING', 'LEDGER', false, 'WP-06'),
         ('AP_AGING', 'LEDGER', false, 'WP-06'),
         ('CHART_OF_ACCOUNTS', 'LEDGER', false, 'WP-06'),
         ('CPA_FINAL_STATEMENTS', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('T2_RETURN', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('PAYROLL', 'PAYROLL', false, 'R5')
$fn$;

-- tool wrappers
CREATE FUNCTION public.tfai_tool_trial_balance_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_trial_balance_import_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reference_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_reference_register_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reference_link_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_reference_link_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reference_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_reference_list_do(public.tfai_ctx_company_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_opening_baseline_evaluate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_opening_baseline_evaluate_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_opening_baseline_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_opening_baseline_get_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. patches of earlier functions
-- WP-03 extraction_submit: the new kinds; WP-04 B keyed reruns: a different reading of a filed reference;
-- WP-04 C slot, coverage report and intake run close: the delivered kinds, before-baseline, the opening baseline
DO $do$
DECLARE
  patches text[] := ARRAY[
    'public.tfai_extraction_submit_do(uuid,bigint,jsonb)',
    $a$'^(BANK_STATEMENT|CARD_STATEMENT|INVESTMENT_STATEMENT|LEDGER_EXPORT|INVOICE|BILL|RECEIPT|OTHER|UNCLASSIFIED)$'$a$,
    $a$'^(BANK_STATEMENT|CARD_STATEMENT|INVESTMENT_STATEMENT|LEDGER_EXPORT|INVOICE|BILL|RECEIPT|OTHER|UNCLASSIFIED|TAX_RETURN|ASSESSMENT_NOTICE|CPA_FINAL_STATEMENTS)$'$a$,
    'public.tfai_extraction_submit_keyed(uuid,bigint,jsonb)',
    $a$      RETURN jsonb_build_object('outcome', 'CONFLICT', 'code', 'E-FACT-CONFLICT', 'record_id', d ->> 'existing',$a$,
    $a$      PERFORM public.tfai_reference_post_final(p_company, (d ->> 'source_id')::uuid, d ->> 'existing',
                                               d ->> 'new_sha256');  -- WP-04 D: a filed reference
      RETURN jsonb_build_object('outcome', 'CONFLICT', 'code', 'E-FACT-CONFLICT', 'record_id', d ->> 'existing',$a$,
    'public.tfai_expected_slot(uuid,uuid,text,uuid,text,date,date)',
    $a$  ELSE
    v_state := 'CAPABILITY_NOT_DELIVERED';
  END IF;$a$,
    $a$  ELSE
    SELECT x.state, x.documents INTO v_state, v_docs
      FROM public.tfai_expected_slot_year(p_company, p_period, p_kind, p_end) x;  -- WP-04 D
  END IF;$a$,
    'public.tfai_coverage_json(uuid,public.tfai_fiscal_period)',
    $a$    'pipeline', public.tfai_pipeline_counts(p_company, per, v_slots),$a$,
    $a$    'before_baseline', public.tfai_before_baseline(p_company, per),  -- WP-04 D (SET-011)
    'opening_baseline', public.tfai_opening_baseline_summary(p_company, per.id),
    'pipeline', public.tfai_pipeline_counts(p_company, per, v_slots),$a$,
    'public.tfai_coverage_json(uuid,public.tfai_fiscal_period)',
    $a$e.code LIKE 'DOCUMENT\_%')$a$,
    $a$(e.code LIKE 'DOCUMENT\_%' OR e.code IN ('OPENING_DIFFERENCE', 'POST_FINALIZATION_CHANGE')))$a$,
    'public.tfai_intake_run_close_do(uuid,bigint,jsonb)',
    $a$  r.closed_at := public.tfai_clock();$a$,
    $a$  IF (SELECT f.status FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = r.period_id) = 'OPEN'
  THEN  -- WP-04 D: the opening baseline of an open year
    v_sum := v_sum || jsonb_build_object('opening_baseline', public.tfai_opening_baseline_evaluate(
                                           p_company, r.period_id, p_user, 'intake run ' || r.id));
  END IF;
  r.closed_at := public.tfai_clock();$a$];
  d text;
  i int;
BEGIN
  FOR i IN 1 .. cardinality(patches) / 3 LOOP
    d := pg_get_functiondef(patches[3 * i - 2]::regprocedure);
    IF (length(d) - length(replace(d, patches[3 * i - 1], ''))) / length(patches[3 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-04 D patch of %: anchor is not found exactly once', patches[3 * i - 2];
    END IF;
    EXECUTE replace(d, patches[3 * i - 1], patches[3 * i]);
  END LOOP;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_reference_post_final(uuid, uuid, text, text), public.tfai_reference_value(uuid, uuid, text),
  public.tfai_reference_json(public.tfai_reference_document), public.tfai_reference_register_do(uuid, bigint, jsonb),
  public.tfai_reference_link_record_do(uuid, bigint, jsonb),
  public.tfai_fiscal_period_prior(uuid, public.tfai_fiscal_period), public.tfai_carryforwards(uuid, uuid),
  public.tfai_reference_list_do(uuid, jsonb), public.tfai_report_minor(text, text),
  public.tfai_trial_balance_import_do(uuid, bigint, jsonb),
  public.tfai_baseline_cpa_lines(uuid, public.tfai_reference_document),
  public.tfai_opening_baseline_compute(uuid, public.tfai_fiscal_period), public.tfai_opening_baseline_rows(uuid, uuid),
  public.tfai_opening_baseline_summary(uuid, uuid), public.tfai_opening_baseline_evaluate(uuid, uuid, bigint, text),
  public.tfai_opening_baseline_evaluate_do(uuid, bigint, jsonb), public.tfai_opening_baseline_get_do(uuid, jsonb),
  public.tfai_before_baseline(uuid, public.tfai_fiscal_period),
  public.tfai_expected_slot_year(uuid, uuid, text, date), public.tfai_tool_trial_balance_import(jsonb),
  public.tfai_tool_reference_register(jsonb), public.tfai_tool_reference_link_record(jsonb),
  public.tfai_tool_reference_list(jsonb), public.tfai_tool_opening_baseline_evaluate(jsonb),
  public.tfai_tool_opening_baseline_get(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_reference_register_do(uuid, bigint, jsonb),
  public.tfai_reference_link_record_do(uuid, bigint, jsonb), public.tfai_reference_list_do(uuid, jsonb),
  public.tfai_trial_balance_import_do(uuid, bigint, jsonb), public.tfai_opening_baseline_evaluate_do(uuid, bigint, jsonb),
  public.tfai_opening_baseline_get_do(uuid, jsonb), public.tfai_tool_trial_balance_import(jsonb),
  public.tfai_tool_reference_register(jsonb), public.tfai_tool_reference_link_record(jsonb),
  public.tfai_tool_reference_list(jsonb), public.tfai_tool_opening_baseline_evaluate(jsonb),
  public.tfai_tool_opening_baseline_get(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DO $trg$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_reference_document', 'tfai_reference_link', 'tfai_opening_baseline',
                           'tfai_ledger_report_line'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_reference_guard()',
                   t || '_guard', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) '
                   'EXECUTE FUNCTION public.tfai_reference_guard()', t || '_no_delete', t);
  END LOOP;
END
$trg$;
GRANT UPDATE (row_count, lines_sha256) ON public.tfai_ledger_report TO tfai_svc;
CREATE TRIGGER tfai_ledger_report_guard BEFORE UPDATE ON public.tfai_ledger_report
  FOR EACH ROW EXECUTE FUNCTION public.tfai_ledger_report_guard();
CREATE TRIGGER tfai_ledger_report_no_delete BEFORE DELETE ON public.tfai_ledger_report
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_reference_guard();
CREATE TRIGGER tfai_reference_supersede_guard BEFORE INSERT ON public.tfai_extraction_record
  FOR EACH ROW WHEN (NEW.supersedes_id IS NOT NULL) EXECUTE FUNCTION public.tfai_reference_supersede_guard();
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_reference_guard(), public.tfai_reference_supersede_guard(),
  public.tfai_ledger_report_guard() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 5. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('trial_balance_import', 'tfai_tool_trial_balance_import', 'DENY_TRIAL_BALANCE_IMPORT', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{source_id,as_of,columns,currency}',
   'Import the ledger''s trial balance as of a date from a registered ledger CSV: columns names the header of the '
   || 'account code column and either the debit and credit columns or one signed balance column (name optional). '
   || 'The trial balance is kept unchanged; it is the ledger side of the next year''s opening baseline.'),
  ('reference_register', 'tfai_tool_reference_register', 'DENY_REFERENCE', NULL, NULL, false, 'IMPORT_SOURCES', false,
   false, '{record_id,document_type}',
   'Register a filed-year document (document_type TAX_RETURN, ASSESSMENT, REASSESSMENT or CPA_FINAL_STATEMENTS) as a '
   || 'reference record of the fiscal period of its own period_end value, from its extraction record. References are '
   || 'never changed; registering the same document again changes nothing.'),
  ('reference_link_record', 'tfai_tool_reference_link_record', 'DENY_REFERENCE_LINK', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{from_reference_id,to_reference_id}',
   'Link a notice of assessment to the return it assesses, or a reassessment to the notice it replaces (same fiscal '
   || 'period).'),
  ('reference_list', 'tfai_tool_reference_list', 'DENY_REFERENCE_READ', NULL, NULL, true, 'IMPORT_SOURCES', false, true,
   '{period_id,period_date}',
   'The reference documents of one fiscal period with their links, its carryforwards, the carryforwards that come '
   || 'into it from the prior year and the CPA-final statements its opening baseline is based on.'),
  ('opening_baseline_evaluate', 'tfai_tool_opening_baseline_evaluate', 'DENY_BASELINE', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{period_id,period_date}',
   'Compare the opening trial balance of an open fiscal period with the prior year''s CPA-final statements, per '
   || 'account: AGREED, DIFFERENCE (one HIGH exception each) or UNVERIFIED (one side missing).'),
  ('opening_baseline_get', 'tfai_tool_opening_baseline_get', 'DENY_BASELINE_READ', NULL, NULL, true, 'IMPORT_SOURCES',
   false, true, '{period_id,period_date}',
   'The latest opening baseline of one fiscal period: per account both values, both sources, the state and the '
   || 'exception of a difference.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 20;
UPDATE public.tfai_instance SET schema_head = 20;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
