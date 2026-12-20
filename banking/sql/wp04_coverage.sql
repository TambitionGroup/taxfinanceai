-- WP-04 increment C, K3: expected documents, coverage report, pipeline counts and company knowledge (FSD 1.0 Part B
-- FU-5, FU-16; Annex B §6, §19; YIN-002, YIN-005; decision TFAI-DEC-R1B-001).
--
--   expected documents       tfai_expected_document(company, period): derived, never stored, from the ACCEPTED company
--                            settings (S05 accounts with their statement frequency F-067 and opening baseline date
--                            F-065; S08 ledger; S03 payroll account F-041) and the fiscal period (increment A): one
--                            STATEMENT slot per account and calendar month (MONTHLY), fiscal quarter (QUARTERLY) or
--                            period (OTHER), from the account's baseline date on; one slot per year for each ledger
--                            export (GL detail, trial balance, AR and AP aging, chart of accounts) when a ledger is
--                            designated; CPA-final statements and the T2 return for a FINALIZED (filed) year; payroll
--                            documents where a payroll account is active
--   slot states              RECEIVED (registered statements of the account cover the slot), MISSING (none, or only
--                            part of it), DUPLICATE (two statements of the account for the same dates), OVERLAP (two
--                            statements whose dates overlap otherwise), NOT_APPLICABLE (the user's mark with a reason,
--                            tfai_expected_mark), CAPABILITY_NOT_DELIVERED (a kind whose receipt this release cannot
--                            tell yet: tfai_expected_kinds says which packet delivers it)
--   gaps                     MISSING, DUPLICATE and OVERLAP slots: each one local exception DOCUMENT_MISSING,
--                            DOCUMENT_DUPLICATE or DOCUMENT_OVERLAP (MEDIUM) on the fiscal period, raised when an
--                            intake run closes or a slot is marked, and resolved by the same evaluation once the slot is
--                            RECEIVED, NOT_APPLICABLE or no longer expected
--   coverage report          tool coverage_report (extends R0 statement_coverage): slots, counts per kind, the YIN-005
--                            pipeline counts, the open gap and statement-check exceptions (FU-25 BALANCE_MISMATCH,
--                            CONTINUITY_GAP; R0 COVERAGE_GAP, COVERAGE_OVERLAP), complete only when every slot is
--                            RECEIVED or NOT_APPLICABLE
--   company knowledge        tfai_company_knowledge: a deterministic summary of one company's own evidence (accounts,
--                            periods, expected-document profile, recurring counterparties of confirmed statement
--                            lines) with its SHA-256; a regeneration with the same evidence returns the same version
--   tools                    coverage_report, expected_document_mark, knowledge_regenerate, knowledge_get
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 19.

-- ---------------------------------------------------------------------------- 1. registries
INSERT INTO public.tfai_exception_subject (type) VALUES ('FISCAL_PERIOD');
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('expected_kind'), ('account_id');

-- ---------------------------------------------------------------------------- 2. tables
-- the user's NOT_APPLICABLE mark on one expected slot (FU-16: "operator marks with reason"); a mark is withdrawn, never
-- changed or deleted
CREATE TABLE public.tfai_expected_mark (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  period_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind ~ '^[A-Z][A-Z0-9_]{1,39}$'),
  account_id uuid,
  slot_start date NOT NULL,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  marked_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  marked_at timestamptz NOT NULL,
  withdrawn_by_id bigint REFERENCES public.auth_user (id),
  withdrawn_at timestamptz,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_account (company_id, id),
  CHECK ((withdrawn_at IS NULL) = (withdrawn_by_id IS NULL))
);
CREATE UNIQUE INDEX tfai_expected_mark_live ON public.tfai_expected_mark
  (company_id, period_id, kind, coalesce(account_id, '00000000-0000-0000-0000-000000000000'::uuid), slot_start)
  WHERE withdrawn_at IS NULL;

-- company knowledge (YIN-005): one row per distinct content; append-only
CREATE TABLE public.tfai_company_knowledge (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no > 0),
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  content_sha256 text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
  generated_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  generated_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, version_no),
  CHECK (content_sha256 = encode(sha256(convert_to(content::text, 'UTF8')), 'hex'))
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_expected_mark', 'BUSINESS_HISTORY', NULL),
  ('tfai_company_knowledge', 'BUSINESS_HISTORY', NULL);

-- forced RLS: read and written only by the K3 definer functions; the runtime has no grant
ALTER TABLE public.tfai_expected_mark ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_expected_mark FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_expected_mark_svc_all ON public.tfai_expected_mark FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_expected_mark FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_expected_mark TO tfai_svc;
GRANT UPDATE (withdrawn_by_id, withdrawn_at) ON public.tfai_expected_mark TO tfai_svc;
GRANT DELETE ON public.tfai_expected_mark TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

ALTER TABLE public.tfai_company_knowledge ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_company_knowledge FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_company_knowledge_svc_all ON public.tfai_company_knowledge FOR ALL TO tfai_svc
  USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_company_knowledge FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_company_knowledge TO tfai_svc;
GRANT DELETE ON public.tfai_company_knowledge TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

-- ---------------------------------------------------------------------------- 3. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- a mark is withdrawn once; nothing else changes; no delete except the Owner's reset; the knowledge is append-only
CREATE FUNCTION public.tfai_expected_mark_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.withdrawn_at IS NOT NULL
     OR ROW(NEW.company_id, NEW.id, NEW.period_id, NEW.kind, NEW.account_id, NEW.slot_start, NEW.reason,
            NEW.marked_by_id, NEW.marked_at)
        IS DISTINCT FROM ROW(OLD.company_id, OLD.id, OLD.period_id, OLD.kind, OLD.account_id, OLD.slot_start,
                             OLD.reason, OLD.marked_by_id, OLD.marked_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_company_knowledge_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- an exception about a fiscal period names a period of its company
CREATE FUNCTION public.tfai_exception_period_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'FISCAL_PERIOD' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = NEW.company_id AND f.id = NEW.subject_id) THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the kinds of expected document; delivered says whether this release can tell that one is received (YIN-006: a kind
-- it cannot is CAPABILITY_NOT_DELIVERED, never MISSING and never complete). Later increments and packets replace this
-- function: the trial balance and the filed-year references (WP-04 increment D), the other ledger exports (WP-06)
CREATE FUNCTION public.tfai_expected_kinds() RETURNS TABLE (kind text, scope text, delivered boolean, delivered_by text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('STATEMENT', 'ACCOUNT', true, 'R0 statement_import'),
         ('GL_DETAIL', 'LEDGER', false, 'WP-06'),
         ('TRIAL_BALANCE', 'LEDGER', false, 'WP-04 increment D'),
         ('AR_AGING', 'LEDGER', false, 'WP-06'),
         ('AP_AGING', 'LEDGER', false, 'WP-06'),
         ('CHART_OF_ACCOUNTS', 'LEDGER', false, 'WP-06'),
         ('CPA_FINAL_STATEMENTS', 'FILED_YEAR', false, 'WP-04 increment D'),
         ('T2_RETURN', 'FILED_YEAR', false, 'WP-04 increment D'),
         ('PAYROLL', 'PAYROLL', false, 'R5')
$fn$;

-- the expected documents of one fiscal period of a company, from its ACCEPTED settings
CREATE FUNCTION public.tfai_expected_document(p_company uuid, p_period uuid)
  RETURNS TABLE (kind text, account_id uuid, account_kind text, frequency text, slot_start date, slot_end date,
                 due_rule text)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  c jsonb;
  a jsonb;
  k record;
  v_freq text;
  v_from date;
  m date;
  v_step interval;
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period;
  IF NOT FOUND OR per.status = 'WITHDRAWN' THEN RETURN; END IF;
  c := coalesce((public.tfai_settings_accepted(p_company)).content, '{}'::jsonb);
  -- statements: one slot per account and month, fiscal quarter or period, from the account's baseline date on
  FOR a IN SELECT o FROM jsonb_array_elements(CASE WHEN jsonb_typeof(c -> 'accounts') = 'array' THEN c -> 'accounts'
                                                   ELSE '[]'::jsonb END) o
            ORDER BY o ->> 'account_id' LOOP
    CONTINUE WHEN public.tfai_uuid(a ->> 'account_id') IS NULL;
    v_freq := coalesce(a ->> 'F-067', 'MONTHLY');
    v_from := greatest(per.start_date, coalesce(public.tfai_iso_date(a ->> 'F-065'), per.start_date));
    CONTINUE WHEN v_from > per.end_date;
    kind := 'STATEMENT';
    account_id := (a ->> 'account_id')::uuid;
    account_kind := a ->> 'F-061';
    frequency := v_freq;
    IF v_freq = 'OTHER' THEN
      slot_start := v_from;
      slot_end := per.end_date;
      due_rule := 'AS_ISSUED';
      RETURN NEXT;
      CONTINUE;
    END IF;
    IF v_freq = 'QUARTERLY' THEN
      m := per.start_date;
      v_step := interval '3 months';
      due_rule := 'FISCAL_QUARTER';
    ELSE
      m := date_trunc('month', per.start_date)::date;
      v_step := interval '1 month';
      due_rule := 'CALENDAR_MONTH';
    END IF;
    WHILE m <= per.end_date LOOP
      slot_start := greatest(m, v_from);
      slot_end := least((m + v_step)::date - 1, per.end_date);
      IF slot_start <= slot_end THEN RETURN NEXT; END IF;
      m := (m + v_step)::date;
    END LOOP;
  END LOOP;
  -- one slot per year: ledger exports (a ledger is designated), filed-year documents, payroll
  FOR k IN SELECT x.kind, x.scope FROM public.tfai_expected_kinds() x WHERE x.scope <> 'ACCOUNT' LOOP
    CONTINUE WHEN k.scope = 'LEDGER' AND jsonb_typeof(c -> 'ledger') IS DISTINCT FROM 'object';
    CONTINUE WHEN k.scope = 'FILED_YEAR' AND per.status <> 'FINALIZED';
    CONTINUE WHEN k.scope = 'PAYROLL' AND (c -> 'tax' -> 'F-041') IS DISTINCT FROM 'true'::jsonb;
    kind := k.kind;
    account_id := NULL;
    account_kind := NULL;
    frequency := 'YEARLY';
    slot_start := per.start_date;
    slot_end := per.end_date;
    due_rule := CASE k.scope WHEN 'LEDGER' THEN 'LEDGER_EXPORT_AT_YEAR_END' WHEN 'FILED_YEAR' THEN 'FILED_YEAR'
                             ELSE 'PAYROLL_YEAR' END;
    RETURN NEXT;
  END LOOP;
END
$fn$;

-- the state of one expected slot, with the documents that matched it
CREATE FUNCTION public.tfai_expected_slot(p_company uuid, p_period uuid, p_kind text, p_account uuid,
                                          p_frequency text, p_start date, p_end date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  mk public.tfai_expected_mark;
  s record;
  v_state text;
  v_detail text;
  v_docs jsonb := '[]'::jsonb;
  v_cur date := p_start;
  v_prev_end date;
  v_dup boolean := false;
  v_ovl boolean := false;
  v_delivered boolean;
BEGIN
  SELECT * INTO mk FROM public.tfai_expected_mark m
   WHERE m.company_id = p_company AND m.period_id = p_period AND m.kind = p_kind
     AND m.account_id IS NOT DISTINCT FROM p_account AND m.slot_start = p_start AND m.withdrawn_at IS NULL;
  SELECT x.delivered INTO v_delivered FROM public.tfai_expected_kinds() x WHERE x.kind = p_kind;
  IF NOT coalesce(v_delivered, false) THEN
    v_state := 'CAPABILITY_NOT_DELIVERED';
  ELSIF p_kind = 'STATEMENT' THEN
    FOR s IN SELECT st.id, st.source_id, st.period_start, st.period_end, sr.blob_sha256 AS sha256
               FROM public.tfai_statement st
               JOIN public.tfai_source_record sr ON sr.company_id = st.company_id AND sr.id = st.source_id
              WHERE st.company_id = p_company AND st.account_id = p_account
                AND st.period_start <= p_end AND st.period_end >= p_start
              ORDER BY st.period_start, st.period_end, st.imported_at, st.id LOOP
      v_docs := v_docs || jsonb_build_object('statement_id', s.id, 'source_id', s.source_id,
                                             'period_start', s.period_start, 'period_end', s.period_end,
                                             'sha256', s.sha256);
      IF EXISTS (SELECT 1 FROM public.tfai_statement o
                  WHERE o.company_id = p_company AND o.account_id = p_account AND o.id <> s.id
                    AND o.period_start = s.period_start AND o.period_end = s.period_end) THEN
        v_dup := true;
      ELSIF v_prev_end IS NOT NULL AND s.period_start <= v_prev_end THEN
        v_ovl := true;
      END IF;
      IF s.period_start > v_cur AND v_cur <= p_end THEN
        v_detail := 'PARTIAL';
      END IF;
      v_cur := greatest(v_cur, s.period_end + 1);
      v_prev_end := greatest(coalesce(v_prev_end, s.period_end), s.period_end);
    END LOOP;
    v_state := CASE WHEN jsonb_array_length(v_docs) = 0 THEN 'MISSING'
                    WHEN v_dup THEN 'DUPLICATE'
                    WHEN v_ovl THEN 'OVERLAP'
                    WHEN p_frequency = 'OTHER' THEN 'RECEIVED'  -- as issued: any statement of the account
                    WHEN v_detail IS NULL AND v_cur > p_end THEN 'RECEIVED'
                    ELSE 'MISSING' END;
    IF v_state = 'MISSING' AND jsonb_array_length(v_docs) > 0 THEN v_detail := 'PARTIAL'; END IF;
    IF v_state <> 'MISSING' THEN v_detail := NULL; END IF;
  ELSE
    v_state := 'CAPABILITY_NOT_DELIVERED';
  END IF;
  RETURN jsonb_build_object('kind', p_kind, 'account_id', p_account, 'frequency', p_frequency,
                            'slot_start', p_start, 'slot_end', p_end,
                            'state', CASE WHEN mk.id IS NOT NULL THEN 'NOT_APPLICABLE' ELSE v_state END,
                            'found', v_state, 'detail', v_detail, 'documents', v_docs,
                            'mark', CASE WHEN mk.id IS NULL THEN NULL
                                         ELSE jsonb_build_object('mark_id', mk.id, 'reason', mk.reason,
                                                                 'marked_at', mk.marked_at) END);
END
$fn$;

-- the slots of one period with their states
CREATE FUNCTION public.tfai_expected_slots(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_expected_slot(p_company, p_period, d.kind, d.account_id, d.frequency,
                                                      d.slot_start, d.slot_end)
                            || jsonb_build_object('account_kind', d.account_kind, 'due_rule', d.due_rule)
                            ORDER BY d.kind = 'STATEMENT' DESC, d.account_id, d.slot_start, d.kind), '[]'::jsonb)
    FROM public.tfai_expected_document(p_company, p_period) d
$fn$;

-- the code of a gap state
CREATE FUNCTION public.tfai_expected_gap_code(p_state text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_state WHEN 'MISSING' THEN 'DOCUMENT_MISSING' WHEN 'DUPLICATE' THEN 'DOCUMENT_DUPLICATE'
                      WHEN 'OVERLAP' THEN 'DOCUMENT_OVERLAP' END
$fn$;

-- the evidence of a slot's gap exception
CREATE FUNCTION public.tfai_expected_refs(p_slot jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('expected_kind', p_slot ->> 'kind', 'account_id', p_slot ->> 'account_id',
                                              'period_from', p_slot ->> 'slot_start', 'period_to', p_slot ->> 'slot_end'))
$fn$;

-- the YIN-005 pipeline counts of one period: each item is attributed by its own date (TAX-002)
CREATE FUNCTION public.tfai_pipeline_counts(p_company uuid, per public.tfai_fiscal_period, p_slots jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_docs uuid[];
  v_status text[];
BEGIN
  SELECT coalesce(array_agg(sr.id), '{}') INTO v_docs FROM public.tfai_source_record sr
   WHERE sr.company_id = p_company
     AND public.tfai_iso_date(public.tfai_source_document_date(p_company, sr.id) ->> 'date')
         BETWEEN per.start_date AND per.end_date;
  SELECT coalesce(array_agg(p.status), '{}') INTO v_status FROM public.tfai_proposal p
    JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                                       AND v.version_no = p.current_version_no
   WHERE p.company_id = p_company
     AND public.tfai_iso_date(v.content ->> 'entry_date') BETWEEN per.start_date AND per.end_date;
  RETURN jsonb_build_object(
    'documents_received', cardinality(v_docs),
    'statements_expected', (SELECT count(*) FROM jsonb_array_elements(p_slots) s WHERE s ->> 'kind' = 'STATEMENT'),
    'statements_complete', (SELECT count(*) FROM jsonb_array_elements(p_slots) s
                             WHERE s ->> 'kind' = 'STATEMENT' AND s ->> 'state' IN ('RECEIVED', 'NOT_APPLICABLE')),
    'extractions_confirmed', (SELECT count(*) FROM public.tfai_extraction_record r
                               WHERE r.company_id = p_company AND r.source_id = ANY (v_docs) AND r.state = 'ACTIVE'
                                 AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                                              WHERE v.company_id = r.company_id AND v.record_id = r.id)
                                 AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                                                  WHERE v.company_id = r.company_id AND v.record_id = r.id
                                                    AND NOT public.tfai_value_usable(v.id))),
    'proposals', cardinality(v_status),
    'proposals_approved', (SELECT count(*) FROM unnest(v_status) s
                            WHERE s IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED',
                                        'RECONCILED')),
    'proposals_posted', (SELECT count(*) FROM unnest(v_status) s
                          WHERE s IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED')),
    'proposals_verified', (SELECT count(*) FROM unnest(v_status) s WHERE s IN ('VERIFIED_POSTED', 'RECONCILED')),
    'workpapers', (SELECT count(*) FROM public.tfai_workpaper w
                    WHERE w.company_id = p_company AND w.period_start >= per.start_date
                      AND w.period_end <= per.end_date),
    -- filled by later packets; until then the count is not available and the year cannot pass the items that need it
    'reconciliations_complete', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-05'),
    'cpa_package', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-06'));
END
$fn$;

-- the coverage report of one period (FU-16, YIN-002, YIN-005)
CREATE FUNCTION public.tfai_coverage_json(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_slots jsonb := public.tfai_expected_slots(p_company, per.id);
BEGIN
  RETURN jsonb_build_object(
    'period', public.tfai_fiscal_period_json(per),
    'as_of', public.tfai_clock(),
    'slots', v_slots,
    'kinds', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'kind', x.kind, 'delivered', x.delivered, 'delivered_by', x.delivered_by,
        'expected', (SELECT count(*) FROM jsonb_array_elements(v_slots) s WHERE s ->> 'kind' = x.kind),
        'received', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                      WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'RECEIVED'),
        'missing', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                     WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'MISSING'),
        'duplicate', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                       WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'DUPLICATE'),
        'overlap', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                     WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'OVERLAP'),
        'not_applicable', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                            WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'NOT_APPLICABLE'),
        'not_delivered', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
                           WHERE s ->> 'kind' = x.kind AND s ->> 'state' = 'CAPABILITY_NOT_DELIVERED'),
        'complete', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_slots) s
                                 WHERE s ->> 'kind' = x.kind AND s ->> 'state' NOT IN ('RECEIVED', 'NOT_APPLICABLE')))
        ORDER BY x.kind) FROM public.tfai_expected_kinds() x
       WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(v_slots) s WHERE s ->> 'kind' = x.kind)), '[]'::jsonb),
    'gaps', (SELECT count(*) FROM jsonb_array_elements(v_slots) s
              WHERE s ->> 'state' IN ('MISSING', 'DUPLICATE', 'OVERLAP')),
    'complete', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_slots) s
                             WHERE s ->> 'state' NOT IN ('RECEIVED', 'NOT_APPLICABLE')),
    'pipeline', public.tfai_pipeline_counts(p_company, per, v_slots),
    'exceptions_open', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'exception_id', e.id, 'code', e.code, 'risk', e.risk, 'subject_type', e.subject_type,
        'subject_id', e.subject_id, 'evidence_refs', e.evidence_refs) ORDER BY e.raised_at, e.id)
       FROM public.tfai_exception e
      WHERE e.company_id = p_company AND e.status = 'OPEN'
        AND ((e.subject_type = 'FISCAL_PERIOD' AND e.subject_id = per.id AND e.code LIKE 'DOCUMENT\_%')
             OR (e.subject_type = 'STATEMENT'
                 AND e.code IN ('BALANCE_MISMATCH', 'CONTINUITY_GAP', 'COVERAGE_GAP', 'COVERAGE_OVERLAP')
                 AND EXISTS (SELECT 1 FROM public.tfai_statement st
                              WHERE st.company_id = p_company AND st.id = e.subject_id
                                AND st.period_start <= per.end_date AND st.period_end >= per.start_date)))),
      '[]'::jsonb));
END
$fn$;

-- the gap evaluation of one period: raises one exception per gap slot, resolves the period's gap exceptions whose slot
-- is no longer that gap (received, marked, another state, or no longer expected). The acting user resolves.
CREATE FUNCTION public.tfai_coverage_evaluate(p_company uuid, p_period uuid, p_user bigint, p_evidence text)
  RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_slots jsonb;
  s jsonb;
  e record;
  v_raised jsonb := '[]'::jsonb;
  v_resolved jsonb := '[]'::jsonb;
  v_now text;
BEGIN
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period;
  v_slots := public.tfai_expected_slots(p_company, p_period);
  FOR e IN SELECT x.id, x.code, x.evidence_refs FROM public.tfai_exception x
            WHERE x.company_id = p_company AND x.subject_type = 'FISCAL_PERIOD' AND x.subject_id = p_period
              AND x.status = 'OPEN' AND x.code IN ('DOCUMENT_MISSING', 'DOCUMENT_DUPLICATE', 'DOCUMENT_OVERLAP')
            ORDER BY x.raised_at, x.id LOOP
    v_now := (SELECT t ->> 'state' FROM jsonb_array_elements(v_slots) t
               WHERE public.tfai_expected_refs(t) = e.evidence_refs LIMIT 1);
    CONTINUE WHEN public.tfai_expected_gap_code(v_now) = e.code;
    IF public.tfai_exc_resolve_system(p_company, e.id, p_user,
         'Coverage evaluation: the slot is ' || coalesce(v_now, 'no longer expected'), p_evidence) THEN
      v_resolved := v_resolved || to_jsonb(e.id);
    END IF;
  END LOOP;
  FOR s IN SELECT t FROM jsonb_array_elements(v_slots) t WHERE t ->> 'state' IN ('MISSING', 'DUPLICATE', 'OVERLAP') LOOP
    v_raised := v_raised || to_jsonb(public.tfai_intake_raise(p_company, public.tfai_expected_gap_code(s ->> 'state'),
                                                             'MEDIUM', 'FISCAL_PERIOD', p_period,
                                                             public.tfai_expected_refs(s)));
  END LOOP;
  RETURN jsonb_build_object('complete', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_slots) t
                                                     WHERE t ->> 'state' NOT IN ('RECEIVED', 'NOT_APPLICABLE')),
                            'gaps', jsonb_array_length(v_raised), 'gap_exceptions', v_raised, 'resolved', v_resolved);
END
$fn$;

-- the period a tool names by its id or by a date inside it
CREATE FUNCTION public.tfai_period_of_input(p_company uuid, p jsonb) RETURNS public.tfai_fiscal_period
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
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
  RETURN per;
END
$fn$;

-- coverage_report: read only; the gap exceptions are those of the last evaluation
CREATE FUNCTION public.tfai_coverage_report_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN public.tfai_coverage_json(p_company, public.tfai_period_of_input(p_company, p));
END
$fn$;

-- expected_document_mark: the user marks one expected slot NOT_APPLICABLE with a reason, or clears the mark; the
-- period's gaps are evaluated again in the same transaction
CREATE FUNCTION public.tfai_expected_document_mark_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_kind text := p ->> 'kind';
  v_acct uuid;
  v_start date;
  v_action text := coalesce(p ->> 'action', 'NOT_APPLICABLE');
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  mk public.tfai_expected_mark;
  v_eval jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  per := public.tfai_period_of_input(p_company, p);
  IF v_action NOT IN ('NOT_APPLICABLE', 'CLEAR') THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "action"}';
  END IF;
  IF p ? 'account_id' THEN
    v_acct := public.tfai_uuid(p ->> 'account_id');
    IF v_acct IS NULL THEN RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "account_id"}'; END IF;
  END IF;
  v_start := coalesce(public.tfai_intake_run_date(p, 'slot_start'), per.start_date);
  IF NOT EXISTS (SELECT 1 FROM public.tfai_expected_document(p_company, per.id) d
                  WHERE d.kind = v_kind AND d.account_id IS NOT DISTINCT FROM v_acct AND d.slot_start = v_start) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object(
      'field', 'slot', 'kind', v_kind, 'account_id', v_acct, 'slot_start', v_start)::text;
  END IF;
  IF per.status = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;
  SELECT * INTO mk FROM public.tfai_expected_mark m
   WHERE m.company_id = p_company AND m.period_id = per.id AND m.kind = v_kind
     AND m.account_id IS NOT DISTINCT FROM v_acct AND m.slot_start = v_start AND m.withdrawn_at IS NULL FOR UPDATE;
  IF v_action = 'NOT_APPLICABLE' THEN
    IF v_reason = '' OR length(v_reason) > 500 THEN
      RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "reason"}';
    END IF;
    IF mk.id IS NOT NULL AND mk.reason <> v_reason THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('mark_id', mk.id)::text;
    END IF;
    IF mk.id IS NULL THEN
      INSERT INTO public.tfai_expected_mark (company_id, period_id, kind, account_id, slot_start, reason, marked_by_id,
                                             marked_at)
      VALUES (p_company, per.id, v_kind, v_acct, v_start, v_reason, p_user, public.tfai_clock())
      RETURNING * INTO mk;
      PERFORM public.tfai_audit(p_company, p_user, 'EXPECTED_DOCUMENT_MARKED', 'expected_mark:' || mk.id,
                                jsonb_build_object('period', per.label, 'kind', v_kind, 'account_id', v_acct,
                                                   'slot_start', v_start, 'reason', v_reason));
    END IF;
  ELSE
    IF mk.id IS NULL THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
    UPDATE public.tfai_expected_mark SET withdrawn_by_id = p_user, withdrawn_at = public.tfai_clock()
     WHERE company_id = p_company AND id = mk.id;
    PERFORM public.tfai_audit(p_company, p_user, 'EXPECTED_DOCUMENT_MARK_CLEARED', 'expected_mark:' || mk.id,
                              jsonb_build_object('period', per.label, 'kind', v_kind, 'account_id', v_acct,
                                                 'slot_start', v_start));
  END IF;
  v_eval := public.tfai_coverage_evaluate(p_company, per.id, p_user, 'expected_document_mark ' || mk.id);
  RETURN jsonb_build_object('mark_id', mk.id, 'action', v_action,
                            'slot', public.tfai_expected_slot(p_company, per.id, v_kind, v_acct,
                                      (SELECT d.frequency FROM public.tfai_expected_document(p_company, per.id) d
                                        WHERE d.kind = v_kind AND d.account_id IS NOT DISTINCT FROM v_acct
                                          AND d.slot_start = v_start),
                                      v_start, (SELECT d.slot_end FROM public.tfai_expected_document(p_company, per.id) d
                                                 WHERE d.kind = v_kind AND d.account_id IS NOT DISTINCT FROM v_acct
                                                   AND d.slot_start = v_start)),
                            'evaluation', v_eval);
END
$fn$;

-- the company knowledge (YIN-005): built from this company's rows only, in a fixed order, with no time in it
CREATE FUNCTION public.tfai_company_knowledge_build(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c jsonb := coalesce((public.tfai_settings_accepted(p_company)).content, '{}'::jsonb);
BEGIN
  RETURN jsonb_build_object(
    'basis', 'ACCEPTED_SETTINGS_AND_CONFIRMED_LINES',
    'settings_version_no', (public.tfai_settings_accepted(p_company)).version_no,
    'accounts', coalesce((SELECT jsonb_agg(jsonb_build_object(
        'account_id', a.id, 'kind', a.kind, 'currency', a.currency, 'institution', a.institution,
        'alias', a.display_name, 'masked_identifier', a.masked_identifier,
        'statement_frequency', (SELECT o ->> 'F-067' FROM jsonb_array_elements(
                                  CASE WHEN jsonb_typeof(c -> 'accounts') = 'array' THEN c -> 'accounts'
                                       ELSE '[]'::jsonb END) o WHERE o ->> 'account_id' = a.id::text),
        'statements', (SELECT count(*) FROM public.tfai_statement st
                        WHERE st.company_id = p_company AND st.account_id = a.id))
        ORDER BY a.kind, a.display_name, a.id)
       FROM public.tfai_account a WHERE a.company_id = p_company), '[]'::jsonb),
    'periods', coalesce((SELECT jsonb_agg(jsonb_build_object('label', f.label, 'start', f.start_date, 'end', f.end_date,
                                                             'kind', f.kind, 'status', f.status)
                                          ORDER BY f.start_date)
                          FROM public.tfai_fiscal_period f
                         WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'), '[]'::jsonb),
    'expected_profile', coalesce((SELECT jsonb_object_agg(q.label, q.kinds) FROM (
        SELECT f.label, (SELECT jsonb_object_agg(d.kind, d.n) FROM (
                           SELECT x.kind, count(*) n FROM public.tfai_expected_document(p_company, f.id) x
                            GROUP BY x.kind) d) kinds
          FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN') q
       WHERE q.kinds IS NOT NULL), '{}'::jsonb),
    -- recurring counterparties: descriptions of statement lines the user confirmed into a financial event, normalized
    -- (case, digits and spacing), that occur at least twice
    'recurring_counterparties', coalesce((SELECT jsonb_agg(jsonb_build_object('name', r.name, 'lines', r.n,
                                                                              'first', r.first, 'last', r.last)
                                                          ORDER BY r.n DESC, r.name)
       FROM (SELECT n.name, count(*) n, min(n.posted_on) first, max(n.posted_on) last
               FROM (SELECT btrim(regexp_replace(regexp_replace(upper(l.description), '[0-9#*]+', ' ', 'g'),
                                                 '\s+', ' ', 'g')) name, l.posted_on
                       FROM public.tfai_txn_line l
                      WHERE l.company_id = p_company AND l.economic_event_id IS NOT NULL) n
              WHERE n.name <> '' GROUP BY n.name HAVING count(*) >= 2 ORDER BY count(*) DESC, n.name LIMIT 50) r),
      '[]'::jsonb));
END
$fn$;

CREATE FUNCTION public.tfai_company_knowledge_json(k public.tfai_company_knowledge) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('version_no', k.version_no, 'content_sha256', k.content_sha256, 'content', k.content,
                            'generated_at', k.generated_at)
$fn$;

-- knowledge_regenerate: a new version only when the content differs from the latest one
CREATE FUNCTION public.tfai_knowledge_regenerate_do(p_company uuid, p_user bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_content jsonb;
  v_sha text;
  k public.tfai_company_knowledge;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  v_content := public.tfai_company_knowledge_build(p_company);
  v_sha := encode(sha256(convert_to(v_content::text, 'UTF8')), 'hex');
  SELECT * INTO k FROM public.tfai_company_knowledge WHERE company_id = p_company ORDER BY version_no DESC LIMIT 1;
  IF k.content_sha256 = v_sha THEN
    RETURN public.tfai_company_knowledge_json(k) || jsonb_build_object('changed', false);
  END IF;
  INSERT INTO public.tfai_company_knowledge (company_id, version_no, content, content_sha256, generated_by_id,
                                             generated_at)
  VALUES (p_company, coalesce(k.version_no, 0) + 1, v_content, v_sha, p_user, public.tfai_clock())
  RETURNING * INTO k;
  PERFORM public.tfai_audit(p_company, p_user, 'COMPANY_KNOWLEDGE_REGENERATED', 'knowledge:' || k.version_no,
                            jsonb_build_object('content_sha256', v_sha));
  RETURN public.tfai_company_knowledge_json(k) || jsonb_build_object('changed', true);
END
$fn$;

CREATE FUNCTION public.tfai_knowledge_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k public.tfai_company_knowledge;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p ? 'version_no' AND (jsonb_typeof(p -> 'version_no') <> 'number' OR (p ->> 'version_no') !~ '^[1-9][0-9]{0,8}$') THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "version_no"}';
  END IF;
  SELECT * INTO k FROM public.tfai_company_knowledge
   WHERE company_id = p_company AND (NOT p ? 'version_no' OR version_no = (p ->> 'version_no')::integer)
   ORDER BY version_no DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_company_knowledge_json(k);
END
$fn$;

-- the run's close now evaluates the period's coverage (the rerun of YIN-002 clears the gaps it no longer has)
CREATE OR REPLACE FUNCTION public.tfai_intake_run_close_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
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
  v_sum := v_sum || jsonb_build_object('coverage', public.tfai_coverage_evaluate(p_company, r.period_id, p_user,
                                                                                'intake run ' || r.id));
  r.closed_at := public.tfai_clock();
  v_sum := v_sum || jsonb_build_object('state', 'CLOSED', 'closed_at', r.closed_at);
  UPDATE public.tfai_intake_run SET state = 'CLOSED', closed_by_id = p_user, closed_at = r.closed_at, summary = v_sum
   WHERE company_id = p_company AND id = r.id;
  PERFORM public.tfai_audit(p_company, p_user, 'INTAKE_RUN_CLOSED', 'intake_run:' || r.id,
                            jsonb_build_object('counts', v_sum -> 'counts', 'against_run', v_sum -> 'against_run',
                                               'coverage', v_sum -> 'coverage'));
  RETURN v_sum;
END
$fn$;

-- tool wrappers
CREATE FUNCTION public.tfai_tool_coverage_report(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_coverage_report_do(public.tfai_ctx_company_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_expected_document_mark(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_expected_document_mark_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_knowledge_regenerate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_knowledge_regenerate_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id());
END
$fn$;

CREATE FUNCTION public.tfai_tool_knowledge_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_knowledge_get_do(public.tfai_ctx_company_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_expected_kinds(),
  public.tfai_expected_document(uuid, uuid), public.tfai_expected_slot(uuid, uuid, text, uuid, text, date, date),
  public.tfai_expected_slots(uuid, uuid), public.tfai_expected_gap_code(text), public.tfai_expected_refs(jsonb),
  public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_coverage_json(uuid, public.tfai_fiscal_period), public.tfai_coverage_evaluate(uuid, uuid, bigint, text),
  public.tfai_period_of_input(uuid, jsonb), public.tfai_coverage_report_do(uuid, jsonb),
  public.tfai_expected_document_mark_do(uuid, bigint, jsonb), public.tfai_company_knowledge_build(uuid),
  public.tfai_company_knowledge_json(public.tfai_company_knowledge), public.tfai_knowledge_regenerate_do(uuid, bigint),
  public.tfai_knowledge_get_do(uuid, jsonb), public.tfai_tool_coverage_report(jsonb),
  public.tfai_tool_expected_document_mark(jsonb), public.tfai_tool_knowledge_regenerate(jsonb),
  public.tfai_tool_knowledge_get(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_coverage_report_do(uuid, jsonb),
  public.tfai_expected_document_mark_do(uuid, bigint, jsonb), public.tfai_knowledge_regenerate_do(uuid, bigint),
  public.tfai_knowledge_get_do(uuid, jsonb), public.tfai_tool_coverage_report(jsonb),
  public.tfai_tool_expected_document_mark(jsonb), public.tfai_tool_knowledge_regenerate(jsonb),
  public.tfai_tool_knowledge_get(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_expected_mark_guard BEFORE UPDATE ON public.tfai_expected_mark
  FOR EACH ROW EXECUTE FUNCTION public.tfai_expected_mark_guard();
CREATE TRIGGER tfai_expected_mark_no_delete BEFORE DELETE ON public.tfai_expected_mark
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_expected_mark_guard();
CREATE TRIGGER tfai_company_knowledge_guard BEFORE UPDATE ON public.tfai_company_knowledge
  FOR EACH ROW EXECUTE FUNCTION public.tfai_company_knowledge_guard();
CREATE TRIGGER tfai_company_knowledge_no_delete BEFORE DELETE ON public.tfai_company_knowledge
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id))
  EXECUTE FUNCTION public.tfai_company_knowledge_guard();
CREATE TRIGGER tfai_exception_period_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_period_subject();
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_expected_mark_guard(), public.tfai_company_knowledge_guard(),
  public.tfai_exception_period_subject() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 4. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('coverage_report', 'tfai_tool_coverage_report', 'DENY_COVERAGE_READ', NULL, NULL, true, 'IMPORT_SOURCES', false,
   true, '{period_id,period_date}',
   'The coverage of one fiscal period of the selected company: each expected document (statements per account and '
   || 'month, ledger exports, filed-year documents) with its state, the counts per kind, the pipeline counts and the '
   || 'open gap and statement-check exceptions. Complete only when every expected item is received or not applicable.'),
  ('expected_document_mark', 'tfai_tool_expected_document_mark', 'DENY_EXPECTED_MARK', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{period_id,period_date,kind,account_id,slot_start,action,reason}',
   'Mark one expected document of an open fiscal period NOT_APPLICABLE with a reason, or clear the mark '
   || '(action CLEAR). The period''s gaps are evaluated again.'),
  ('knowledge_regenerate', 'tfai_tool_knowledge_regenerate', 'DENY_KNOWLEDGE', NULL, NULL, false, 'IMPORT_SOURCES',
   false, false, '{}',
   'Regenerate the selected company''s knowledge from its own evidence only (accounts, periods, expected documents, '
   || 'recurring counterparties of confirmed lines). The same evidence gives the same version.'),
  ('knowledge_get', 'tfai_tool_knowledge_get', 'DENY_KNOWLEDGE_READ', NULL, NULL, true, 'IMPORT_SOURCES', false, true,
   '{version_no}', 'The selected company''s knowledge: the latest version, or the version named.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 19;
UPDATE public.tfai_instance SET schema_head = 19;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
