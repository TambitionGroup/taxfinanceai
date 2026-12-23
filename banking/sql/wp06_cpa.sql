-- WP-06 increment E, K3: CPA adjustments and the ledger items of the close checklist (FSD 1.0 Part B FU-18 §21, FU-16
-- §19; LED-004, CLS-001; decision TFAI-DEC-R1B-001).
--
--   CPA adjustments          tfai_cpa_adjustment: one per adjustment of a CPA report, taken from the confirmed reading
--                            of that report (an ACTIVE, BOUND extraction record): the adjustment is named by its
--                            locator, the prefix of its values (aje_1.date, aje_1.line.1.account_code, .debit, .credit;
--                            for a tax-only one aje_3.date, aje_3.amount, aje_3.description). Every value used must be
--                            confirmed (E-VALUE-UNCONFIRMED naming the keys); the date names the fiscal period (not a
--                            FINALIZED one). Kind BOOK (the user's classification): it must be made in the ledger, so
--                            it produces a ledger correction request (increment D, origin CPA_ADJUSTMENT) with the
--                            adjustment's lines; it is IDENTIFIED until that request is VERIFIED_IN_LEDGER
--                            (R1B-REV-009: a cancelled request leaves it unresolved, REQUEST_CANCELLED). Kind
--                            TAX_ONLY: never booked; it becomes a line of the tax workpaper the user names (R0
--                            workpaper, category BOOK_TAX_DIFFERENCE, sourced to the CPA's report) and is
--                            IN_TAX_WORKPAPER. The same adjustment again: UNCHANGED
--   withdrawal, none         R1B-REV-009, the user's recorded decisions with a reason and evidence (a description of
--                            the document, optionally its source record): WITHDRAW an adjustment the CPA withdrew or
--                            that does not apply (IDENTIFIED or REQUEST_CANCELLED; its live request is cancelled with
--                            it) → WITHDRAWN; DECLARE_NONE for a period with no adjustment (refused while one that is
--                            not withdrawn exists) → tfai_cpa_none, versioned
--   decisions                R1B-REV-012: every action of cpa_adjustment_record (the kind BOOK or TAX_ONLY, a
--                            withdrawal, a declaration of none) is the user's decision, confirmed in the web app
--   close checklist          the year's AR_AGING and AP_AGING items from the year-end slots of the ledger exports
--                            (received, not applicable or missing); CPA_ADJUSTMENTS: SATISFIED when the period has
--                            adjustments, each VERIFIED_IN_LEDGER, IN_TAX_WORKPAPER or WITHDRAWN and not all
--                            withdrawn, or when the user declared none; otherwise UNSATISFIED (NONE_RECORDED, NOT_VERIFIED_IN_LEDGER,
--                            REQUEST_CANCELLED) naming each adjustment, its request and the declaration
--   tools                    cpa_adjustment_record, cpa_adjustment_list
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 32.
-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_cpa_adjustment (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  period_id uuid NOT NULL,
  record_id uuid NOT NULL,
  source_id uuid NOT NULL,
  locator text NOT NULL CHECK (locator ~ '^[a-z][a-z0-9_]{0,39}$'),
  kind text NOT NULL CHECK (kind IN ('BOOK', 'TAX_ONLY')),
  entry_date date NOT NULL,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  lines jsonb CHECK (lines IS NULL OR jsonb_typeof(lines) = 'array'),
  amount_minor bigint CHECK (abs(amount_minor) <= 1000000000000000),
  description text NOT NULL DEFAULT '' CHECK (length(description) <= 400),
  value_ids uuid[] NOT NULL CHECK (cardinality(value_ids) BETWEEN 1 AND 200),
  change_request_id uuid,
  workpaper_id uuid,
  created_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, record_id, locator),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, record_id) REFERENCES public.tfai_extraction_record (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, change_request_id) REFERENCES public.tfai_ledger_change_request (company_id, id),
  FOREIGN KEY (company_id, workpaper_id) REFERENCES public.tfai_workpaper (company_id, id),
  CHECK ((kind = 'BOOK') = (change_request_id IS NOT NULL AND lines IS NOT NULL)),
  CHECK ((kind = 'TAX_ONLY') = (workpaper_id IS NOT NULL AND amount_minor IS NOT NULL))
);
CREATE INDEX tfai_cpa_adjustment_period ON public.tfai_cpa_adjustment (company_id, period_id);
CREATE TABLE public.tfai_cpa_adjustment_state (
  company_id uuid NOT NULL,
  adjustment_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  state text NOT NULL CHECK (state IN ('IDENTIFIED', 'IN_TAX_WORKPAPER', 'WITHDRAWN')),
  workpaper_line_id uuid,
  reason text CHECK (reason IS NULL OR length(btrim(reason)) BETWEEN 3 AND 400),        -- R1B-REV-009
  evidence text CHECK (evidence IS NULL OR length(btrim(evidence)) BETWEEN 3 AND 400),  -- R1B-REV-009
  evidence_source_id uuid,
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, adjustment_id, version_no),
  FOREIGN KEY (company_id, adjustment_id) REFERENCES public.tfai_cpa_adjustment (company_id, id),
  FOREIGN KEY (company_id, workpaper_line_id) REFERENCES public.tfai_workpaper_line (company_id, id),
  FOREIGN KEY (company_id, evidence_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((state = 'IN_TAX_WORKPAPER') = (workpaper_line_id IS NOT NULL)),
  CHECK ((state = 'WITHDRAWN') = (reason IS NOT NULL AND evidence IS NOT NULL))
);
-- R1B-REV-009: the user's declaration that a period has no CPA adjustment (versions; the newest counts)
CREATE TABLE public.tfai_cpa_none (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  period_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  evidence text NOT NULL CHECK (length(btrim(evidence)) BETWEEN 3 AND 400),
  evidence_source_id uuid,
  declared_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  declared_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, period_id, version_no),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, evidence_source_id) REFERENCES public.tfai_source_record (company_id, id)
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_cpa_adjustment', 'BUSINESS_HISTORY', NULL),
  ('tfai_cpa_adjustment_state', 'BUSINESS_HISTORY', NULL), ('tfai_cpa_none', 'BUSINESS_HISTORY', NULL);

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_cpa_adjustment', 'tfai_cpa_adjustment_state', 'tfai_cpa_none'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
  END LOOP;
END
$do$;

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the state of an adjustment: WITHDRAWN once the user withdrew it; else a BOOK one follows its correction request (a
-- cancelled request leaves it unresolved: REQUEST_CANCELLED, R1B-REV-009), a TAX_ONLY one its own versions
CREATE FUNCTION public.tfai_cpa_adjustment_state_of(a public.tfai_cpa_adjustment) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN w.state = 'WITHDRAWN' THEN 'WITHDRAWN'
              WHEN a.kind = 'BOOK' THEN
                CASE public.tfai_ledger_change_state_of(a.company_id, a.change_request_id)
                  WHEN 'VERIFIED_IN_LEDGER' THEN 'VERIFIED_IN_LEDGER' WHEN 'CANCELLED' THEN 'REQUEST_CANCELLED'
                  ELSE 'IDENTIFIED' END
              ELSE w.state END
    FROM (SELECT (SELECT s.state FROM public.tfai_cpa_adjustment_state s
                   WHERE s.company_id = a.company_id AND s.adjustment_id = a.id
                   ORDER BY s.version_no DESC LIMIT 1) AS state) w
$fn$;

CREATE FUNCTION public.tfai_cpa_adjustment_json(a public.tfai_cpa_adjustment) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'adjustment_id', a.id, 'period', (SELECT f.label FROM public.tfai_fiscal_period f
                                       WHERE f.company_id = a.company_id AND f.id = a.period_id),
    'record_id', a.record_id, 'source_id', a.source_id, 'locator', a.locator, 'kind', a.kind,
    'state', public.tfai_cpa_adjustment_state_of(a), 'entry_date', a.entry_date, 'currency', a.currency,
    'description', nullif(a.description, ''),
    'lines', (SELECT jsonb_agg(jsonb_build_object(
                'account', l ->> 'account',
                'side', CASE WHEN (l ->> 'debit_minor')::bigint > 0 THEN 'DEBIT' ELSE 'CREDIT' END,
                'amount', public.tfai_minor_decimal(greatest((l ->> 'debit_minor')::bigint,
                                                             (l ->> 'credit_minor')::bigint), a.currency))
                ORDER BY o) FROM jsonb_array_elements(a.lines) WITH ORDINALITY AS x(l, o)),
    'amount', CASE WHEN a.amount_minor IS NOT NULL THEN public.tfai_minor_decimal(a.amount_minor, a.currency) END,
    'value_ids', to_jsonb(a.value_ids),
    'correction', (SELECT jsonb_build_object('request_id', c.id, 'token', c.token,
                                             'state', public.tfai_ledger_change_state_of(c.company_id, c.id))
                     FROM public.tfai_ledger_change_request c
                    WHERE c.company_id = a.company_id AND c.id = a.change_request_id),
    'workpaper', CASE WHEN a.workpaper_id IS NOT NULL THEN jsonb_build_object(
                   'workpaper_id', a.workpaper_id,
                   'line_id', (SELECT s.workpaper_line_id FROM public.tfai_cpa_adjustment_state s
                                WHERE s.company_id = a.company_id AND s.adjustment_id = a.id
                                  AND s.workpaper_line_id IS NOT NULL ORDER BY s.version_no DESC LIMIT 1)) END,
    'withdrawal', (SELECT jsonb_strip_nulls(jsonb_build_object('reason', s.reason, 'evidence', s.evidence,
                                                               'evidence_source_id', s.evidence_source_id, 'at', s.set_at))
                     FROM public.tfai_cpa_adjustment_state s
                    WHERE s.company_id = a.company_id AND s.adjustment_id = a.id AND s.state = 'WITHDRAWN'
                    ORDER BY s.version_no DESC LIMIT 1),
    'created_at', a.created_at))
$fn$;

-- cpa_adjustment_record: one adjustment of a CPA report from the confirmed values of its reading
CREATE FUNCTION public.tfai_cpa_adjustment_record_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_loc text := p ->> 'locator';
  v_kind text := p ->> 'kind';
  v_key text := nullif(btrim(coalesce(p ->> 'target_entry_key', '')), '');
  rec public.tfai_extraction_record;
  a public.tfai_cpa_adjustment;
  per public.tfai_fiscal_period;
  c public.tfai_ledger_change_request;
  v record;
  v_ids uuid[] := '{}';
  v_unconf text[] := '{}';
  v_missing text[] := '{}';
  v_vals jsonb := '{}';
  v_date date;
  v_lines jsonb := '[]';
  v_n int;
  v_dr bigint;
  v_cr bigint;
  v_tdr bigint := 0;
  v_tcr bigint := 0;
  v_amt bigint;
  v_desc text;
  k text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_kind IS NULL OR v_kind NOT IN ('BOOK', 'TAX_ONLY') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind'));
  END IF;
  IF v_loc IS NULL OR v_loc !~ '^[a-z][a-z0-9_]{0,39}$' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'locator'));
  END IF;
  IF v_key IS NOT NULL AND (v_kind <> 'BOOK' OR v_key !~ '^[GK]:.{1,120}$') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'target_entry_key'));
  END IF;
  IF v_kind = 'TAX_ONLY' AND public.tfai_uuid(p ->> 'workpaper_id') IS NULL THEN
    PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'workpaper_id'));
  END IF;
  IF v_kind = 'BOOK' AND p ? 'workpaper_id' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'workpaper_id'));
  END IF;
  SELECT * INTO rec FROM public.tfai_extraction_record
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "record_id"}'; END IF;
  -- the same adjustment again: UNCHANGED; another kind for it is refused
  SELECT * INTO a FROM public.tfai_cpa_adjustment WHERE company_id = p_company AND record_id = rec.id AND locator = v_loc;
  IF FOUND THEN
    IF a.kind = v_kind THEN RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'UNCHANGED'); END IF;
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'kind')::text;
  END IF;
  IF rec.state <> 'ACTIVE' OR rec.binding <> 'BOUND' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'record_id', 'rule', 'RECORD_NOT_ACTIVE'));
  END IF;
  -- the values of the adjustment: present ones only; every one used must be confirmed
  FOR v IN SELECT x.key, x.id, x.value, public.tfai_value_usable_in(p_company, x.id) AS usable
             FROM public.tfai_extracted_value x
            WHERE x.company_id = p_company AND x.record_id = rec.id AND x.present
              AND (x.key = v_loc || '.date' OR x.key = v_loc || '.description'
                   OR (v_kind = 'TAX_ONLY' AND x.key = v_loc || '.amount')
                   OR (v_kind = 'BOOK' AND x.key ~ ('^' || v_loc || '\.line\.[0-9]{1,2}\.(account_code|debit|credit)$')))
            ORDER BY x.ord LOOP
    v_ids := v_ids || v.id;
    v_vals := v_vals || jsonb_build_object(v.key, btrim(v.value));
    IF NOT v.usable THEN v_unconf := v_unconf || v.key; END IF;
  END LOOP;
  FOREACH k IN ARRAY CASE v_kind WHEN 'BOOK' THEN ARRAY['date', 'line.1.account_code']
                                 ELSE ARRAY['date', 'amount', 'description'] END LOOP
    IF NOT v_vals ? (v_loc || '.' || k) THEN v_missing := v_missing || (v_loc || '.' || k); END IF;
  END LOOP;
  IF cardinality(v_missing) > 0 THEN
    PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'locator', 'fields', to_jsonb(v_missing)));
  END IF;
  IF cardinality(v_unconf) > 0 THEN
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id', 'fields',
                                                                         to_jsonb(v_unconf)));
  END IF;
  v_date := public.tfai_iso_date(v_vals ->> (v_loc || '.date'));
  IF v_date IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_loc || '.date')); END IF;
  per := public.tfai_fiscal_period_at(p_company, v_date);
  IF per.id IS NULL THEN
    RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('date', v_date)::text;
  END IF;
  IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;
  v_desc := left(coalesce(v_vals ->> (v_loc || '.description'), ''), 400);
  IF v_kind = 'BOOK' THEN
    FOR v_n IN 1 .. 50 LOOP
      EXIT WHEN NOT v_vals ? (v_loc || '.line.' || v_n || '.account_code');
      BEGIN
        v_dr := CASE WHEN coalesce(v_vals ->> (v_loc || '.line.' || v_n || '.debit'), '') = '' THEN 0
                     ELSE public.tfai_parse_minor(v_vals ->> (v_loc || '.line.' || v_n || '.debit'), rec.currency) END;
        v_cr := CASE WHEN coalesce(v_vals ->> (v_loc || '.line.' || v_n || '.credit'), '') = '' THEN 0
                     ELSE public.tfai_parse_minor(v_vals ->> (v_loc || '.line.' || v_n || '.credit'), rec.currency) END;
      EXCEPTION WHEN sqlstate 'TFA01' THEN
        v_dr := NULL;
      END;
      IF v_dr IS NULL OR v_dr < 0 OR v_cr < 0 OR (v_dr > 0) = (v_cr > 0) THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_loc || '.line.' || v_n));
      END IF;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'account', left(v_vals ->> (v_loc || '.line.' || v_n || '.account_code'), 120),
        'debit_minor', v_dr, 'credit_minor', v_cr));
      v_tdr := v_tdr + v_dr;
      v_tcr := v_tcr + v_cr;
    END LOOP;
    IF v_tdr <> v_tcr THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'locator', 'rule', 'BALANCED'));
    END IF;
    c := public.tfai_ledger_change_create(p_company, p_user, 'CPA_ADJUSTMENT', NULL, v_key, v_date, rec.currency, v_lines,
                                          left('CPA adjustment ' || v_loc || CASE WHEN v_desc <> '' THEN ': ' || v_desc
                                                                                  ELSE '' END, 400));
  ELSE
    BEGIN
      v_amt := public.tfai_parse_minor(v_vals ->> (v_loc || '.amount'), rec.currency);
    EXCEPTION WHEN sqlstate 'TFA01' THEN
      v_amt := NULL;
    END;
    IF v_amt IS NULL OR v_amt = 0 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_loc || '.amount'));
    END IF;
  END IF;
  INSERT INTO public.tfai_cpa_adjustment (company_id, id, period_id, record_id, source_id, locator, kind, entry_date,
                                          currency, lines, amount_minor, description, value_ids, change_request_id,
                                          workpaper_id, created_by_id, created_at)
  VALUES (p_company, gen_random_uuid(), per.id, rec.id, rec.source_id, v_loc, v_kind, v_date, rec.currency,
          CASE WHEN v_kind = 'BOOK' THEN v_lines END, v_amt, public.tfai_mask_digits(v_desc), v_ids, c.id,
          CASE WHEN v_kind = 'TAX_ONLY' THEN public.tfai_uuid(p ->> 'workpaper_id') END, p_user, public.tfai_clock())
  RETURNING * INTO a;
  INSERT INTO public.tfai_cpa_adjustment_state (company_id, adjustment_id, version_no, state, set_by_id, set_at)
  VALUES (p_company, a.id, 1, 'IDENTIFIED', p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADJUSTMENT_RECORDED', 'cpa_adjustment:' || a.id,
                            jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'locator', v_loc, 'record_id', rec.id,
                                                                 'period', per.label, 'request_id', c.id)));
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED');
END
$fn$;

-- a TAX_ONLY adjustment's line in the tax workpaper (written by the tool, as the runtime)
CREATE FUNCTION public.tfai_cpa_adjustment_tax_line_do(p_company uuid, p_user bigint, p_adjustment uuid, p_line uuid)
  RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a public.tfai_cpa_adjustment;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO a FROM public.tfai_cpa_adjustment WHERE company_id = p_company AND id = p_adjustment;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF a.kind <> 'TAX_ONLY' OR public.tfai_cpa_adjustment_state_of(a) <> 'IDENTIFIED' THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_cpa_adjustment_state (company_id, adjustment_id, version_no, state, workpaper_line_id,
                                                set_by_id, set_at)
  VALUES (p_company, a.id, 2, 'IN_TAX_WORKPAPER', p_line, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADJUSTMENT_IN_TAX_WORKPAPER', 'cpa_adjustment:' || a.id,
                            jsonb_build_object('workpaper_id', a.workpaper_id, 'line_id', p_line));
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED');
END
$fn$;

-- R1B-REV-009: a reason and evidence (a description of the document, optionally its source record of the company)
CREATE FUNCTION public.tfai_cpa_decision_basis(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  v_evidence text := btrim(coalesce(p ->> 'evidence', ''));
  v_src uuid;
BEGIN
  IF length(v_reason) NOT BETWEEN 3 AND 400 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason'));
  END IF;
  IF length(v_evidence) NOT BETWEEN 3 AND 400 THEN
    PERFORM public.tfai_refuse(CASE WHEN v_evidence = '' THEN 'E-INPUT-MISSING' ELSE 'E-INPUT' END,
                               jsonb_build_object('field', 'evidence'));
  END IF;
  IF nullif(p -> 'evidence_source_id', 'null'::jsonb) IS NOT NULL THEN
    SELECT x.id INTO v_src FROM public.tfai_source_record x
     WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'evidence_source_id');
    IF v_src IS NULL THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "evidence_source_id"}';
    END IF;
  END IF;
  RETURN jsonb_build_object('reason', public.tfai_mask_digits(v_reason), 'evidence', v_evidence,
                            'evidence_source_id', v_src);
END
$fn$;

-- WITHDRAW: the user's withdrawal of an adjustment that is not resolved (the CPA withdrew it, or it does not apply);
-- its live correction request is cancelled with it
CREATE FUNCTION public.tfai_cpa_adjustment_withdraw_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_cpa_adjustment;
  per public.tfai_fiscal_period;
  b jsonb;
  v_state text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one CPA decision at a time
  SELECT * INTO a FROM public.tfai_cpa_adjustment
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'adjustment_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "adjustment_id"}'; END IF;
  b := public.tfai_cpa_decision_basis(p_company, p);
  v_state := public.tfai_cpa_adjustment_state_of(a);
  IF v_state NOT IN ('IDENTIFIED', 'REQUEST_CANCELLED') THEN
    PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'adjustment_id', 'rule', v_state));
  END IF;
  SELECT * INTO per FROM public.tfai_fiscal_period WHERE company_id = p_company AND id = a.period_id;
  IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;
  IF a.kind = 'BOOK'
     AND public.tfai_ledger_change_state_of(p_company, a.change_request_id) NOT IN ('VERIFIED_IN_LEDGER', 'CANCELLED') THEN
    PERFORM public.tfai_ledger_change_set(p_company, a.change_request_id, 'CANCELLED', NULL, NULL,
                                          'CPA adjustment withdrawn: ' || (b ->> 'reason'), p_user);
    PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_CHANGE_CANCELLED', 'ledger_change:' || a.change_request_id,
                              jsonb_build_object('adjustment_id', a.id));
  END IF;
  INSERT INTO public.tfai_cpa_adjustment_state (company_id, adjustment_id, version_no, state, reason, evidence,
                                                evidence_source_id, set_by_id, set_at)
  SELECT p_company, a.id, max(s.version_no) + 1, 'WITHDRAWN', b ->> 'reason', b ->> 'evidence',
         public.tfai_uuid(b ->> 'evidence_source_id'), p_user, public.tfai_clock()
    FROM public.tfai_cpa_adjustment_state s WHERE s.company_id = p_company AND s.adjustment_id = a.id;
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADJUSTMENT_WITHDRAWN', 'cpa_adjustment:' || a.id,
                            jsonb_strip_nulls(jsonb_build_object('from', v_state, 'evidence_source_id',
                                                                 b ->> 'evidence_source_id')));
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'WITHDRAWN');
END
$fn$;

-- the newest declaration of no adjustment of a period, or NULL
CREATE FUNCTION public.tfai_cpa_none_of(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('version_no', n.version_no, 'reason', n.reason, 'evidence', n.evidence,
                                              'evidence_source_id', n.evidence_source_id, 'declared_at', n.declared_at))
    FROM public.tfai_cpa_none n WHERE n.company_id = p_company AND n.period_id = p_period
   ORDER BY n.version_no DESC LIMIT 1
$fn$;

-- DECLARE_NONE: the user's declaration that a period has no CPA adjustment (refused while one not withdrawn exists)
CREATE FUNCTION public.tfai_cpa_none_declare_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  b jsonb;
  v_no integer;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_period_of_input(p_company, p);
  b := public.tfai_cpa_decision_basis(p_company, p);
  IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one CPA decision at a time
  IF EXISTS (SELECT 1 FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id
                AND public.tfai_cpa_adjustment_state_of(a) <> 'WITHDRAWN') THEN
    PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'period_id',
                                                                        'rule', 'ADJUSTMENTS_RECORDED'));
  END IF;
  SELECT coalesce(max(n.version_no), 0) + 1 INTO v_no FROM public.tfai_cpa_none n
   WHERE n.company_id = p_company AND n.period_id = per.id;
  INSERT INTO public.tfai_cpa_none (company_id, period_id, version_no, reason, evidence, evidence_source_id,
                                    declared_by_id, declared_at)
  VALUES (p_company, per.id, v_no, b ->> 'reason', b ->> 'evidence', public.tfai_uuid(b ->> 'evidence_source_id'), p_user,
          public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADJUSTMENTS_NONE_DECLARED', 'fiscal_period:' || per.id,
                            jsonb_strip_nulls(jsonb_build_object('version_no', v_no, 'period', per.label,
                                                                 'evidence_source_id', b ->> 'evidence_source_id')));
  RETURN jsonb_build_object('period', per.label, 'none_declared', public.tfai_cpa_none_of(p_company, per.id),
                            'outcome', 'DECLARED');
END
$fn$;

-- R1B-REV-012: what the user's decision on cpa_adjustment_record is about, as it stands
CREATE FUNCTION public.tfai_decision_subject_cpa_adjustment(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_action text := coalesce(p ->> 'action', 'RECORD');
  per public.tfai_fiscal_period;
BEGIN
  IF v_action = 'WITHDRAW' THEN
    RETURN (SELECT jsonb_build_object('adjustment_id', a.id, 'state', public.tfai_cpa_adjustment_state_of(a))
              FROM public.tfai_cpa_adjustment a
             WHERE a.company_id = p_company AND a.id = public.tfai_uuid(p ->> 'adjustment_id'));
  ELSIF v_action = 'DECLARE_NONE' THEN
    per := public.tfai_period_of_input(p_company, p);
    RETURN jsonb_build_object('period_id', per.id,
      'adjustments', (SELECT coalesce(jsonb_agg(jsonb_build_array(a.id, public.tfai_cpa_adjustment_state_of(a))
                                                ORDER BY a.id), '[]'::jsonb)
                        FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id),
      'declared', public.tfai_cpa_none_of(p_company, per.id) -> 'version_no');
  END IF;
  RETURN jsonb_build_object('record_id', p ->> 'record_id', 'locator', p ->> 'locator',
    'record', (SELECT jsonb_build_array(r.state, r.binding) FROM public.tfai_extraction_record r
                WHERE r.company_id = p_company AND r.id = public.tfai_uuid(p ->> 'record_id')),
    'values', (SELECT coalesce(jsonb_agg(jsonb_build_array(x.key, x.id, x.value,
                                                           public.tfai_value_usable_in(p_company, x.id)) ORDER BY x.ord),
                               '[]'::jsonb)
                 FROM public.tfai_extracted_value x
                WHERE x.company_id = p_company AND x.record_id = public.tfai_uuid(p ->> 'record_id') AND x.present
                  AND left(x.key, length(coalesce(p ->> 'locator', '')) + 1) = coalesce(p ->> 'locator', '') || '.'),
    'adjustment', (SELECT jsonb_build_array(a.id, a.kind) FROM public.tfai_cpa_adjustment a
                    WHERE a.company_id = p_company AND a.record_id = public.tfai_uuid(p ->> 'record_id')
                      AND a.locator = p ->> 'locator'));
END
$fn$;

-- the adjustments of a period (or of the company)
CREATE FUNCTION public.tfai_cpa_adjustments_of(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_cpa_adjustment_json(a) ORDER BY a.entry_date, a.locator, a.id), '[]'::jsonb)
    FROM public.tfai_cpa_adjustment a
   WHERE a.company_id = p_company AND (p_period IS NULL OR a.period_id = p_period)
$fn$;

CREATE FUNCTION public.tfai_cpa_adjustment_list_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF p ? 'period_id' OR p ? 'period_date' THEN
    per := public.tfai_period_of_input(p_company, p);
  END IF;
  RETURN jsonb_build_object('period', CASE WHEN per.id IS NOT NULL THEN per.label END,
                            'adjustments', public.tfai_cpa_adjustments_of(p_company, per.id));
END
$fn$;

-- the tool: the adjustment, and for a TAX_ONLY one its line in the tax workpaper (R0 workpaper_line_add, as the
-- runtime: the workpaper tables belong to it), all in one transaction
CREATE FUNCTION public.tfai_tool_cpa_adjustment_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
  w record;
  l jsonb;
  v_action text := coalesce(p ->> 'action', 'RECORD');
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF v_action NOT IN ('RECORD', 'WITHDRAW', 'DECLARE_NONE') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'action'));
  END IF;
  v := public.tfai_user_act('cpa_adjustment_record', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  IF v_action = 'WITHDRAW' THEN  -- R1B-REV-009
    RETURN public.tfai_cpa_adjustment_withdraw_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  ELSIF v_action = 'DECLARE_NONE' THEN
    RETURN public.tfai_cpa_none_declare_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  END IF;
  IF p ->> 'kind' = 'TAX_ONLY' AND public.tfai_uuid(p ->> 'workpaper_id') IS NOT NULL THEN
    SELECT x.id, x.period_start, x.period_end INTO w FROM public.tfai_workpaper x
     WHERE x.company_id = public.tfai_ctx_company_id() AND x.id = public.tfai_uuid(p ->> 'workpaper_id');
    IF NOT FOUND THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "workpaper_id"}';
    END IF;
  END IF;
  v := public.tfai_cpa_adjustment_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  IF v ->> 'kind' = 'TAX_ONLY' AND v ->> 'outcome' = 'RECORDED' THEN
    IF (v ->> 'entry_date')::date NOT BETWEEN w.period_start AND w.period_end THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'workpaper_id', 'rule', 'PERIOD'));
    END IF;
    l := public.tfai_tool_workpaper_line_add(jsonb_build_object(
      'workpaper_id', w.id, 'category', 'BOOK_TAX_DIFFERENCE',
      'description', 'CPA tax-only adjustment ' || (v ->> 'locator') || ': ' || coalesce(v ->> 'description', ''),
      'amount', v ->> 'amount', 'currency', v ->> 'currency', 'source_type', 'SOURCE', 'source_id', v ->> 'source_id',
      'tax_status', 'CPA_CONFIRMATION_REQUIRED'));
    v := public.tfai_cpa_adjustment_tax_line_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(),
                                                (v ->> 'adjustment_id')::uuid, (l ->> 'line_id')::uuid);
  END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_tool_cpa_adjustment_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_cpa_adjustment_list_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- the close checklist (WP-05's): the year's AR and AP aging from the year-end slots, and the CPA adjustments
ALTER FUNCTION public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date)
  RENAME TO tfai_close_checklist_wp05;

CREATE FUNCTION public.tfai_ledger_close_item(p_company uuid, per public.tfai_fiscal_period, p_item jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb;
  v_adj jsonb;
  v_open jsonb;
  v_none jsonb;
BEGIN
  IF p_item ->> 'item' IN ('AR_AGING', 'AP_AGING') THEN
    SELECT x INTO s FROM jsonb_array_elements(public.tfai_expected_slots(p_company, per.id)) x
     WHERE x ->> 'kind' = p_item ->> 'item' AND (x ->> 'slot_end')::date = per.end_date;
    RETURN p_item || jsonb_build_object(
      'state', CASE WHEN s ->> 'state' = 'RECEIVED' THEN 'SATISFIED' WHEN s ->> 'state' = 'NOT_APPLICABLE'
                    THEN 'NOT_APPLICABLE' ELSE 'UNSATISFIED' END,
      'detail', CASE WHEN s IS NULL THEN 'NO_LEDGER_DESIGNATED' WHEN s ->> 'state' IN ('RECEIVED', 'NOT_APPLICABLE')
                     THEN NULL ELSE s ->> 'state' END,
      'delivered_by', NULL,
      'evidence', jsonb_build_object('as_of', per.end_date, 'documents', coalesce(s -> 'documents', '[]'::jsonb)));
  END IF;
  -- CPA_ADJUSTMENTS (R1B-REV-009): every adjustment resolved (verified in the ledger, in the tax workpaper, or
  -- withdrawn by the user with evidence) and at least one not withdrawn, or the user declared none
  v_adj := public.tfai_cpa_adjustments_of(p_company, per.id);
  v_none := public.tfai_cpa_none_of(p_company, per.id);
  SELECT coalesce(jsonb_agg(x ORDER BY o), '[]'::jsonb) INTO v_open
    FROM jsonb_array_elements(v_adj) WITH ORDINALITY t(x, o) WHERE x ->> 'state' IN ('IDENTIFIED', 'REQUEST_CANCELLED');
  RETURN p_item || jsonb_build_object(
    'state', CASE WHEN jsonb_array_length(v_open) > 0 THEN 'UNSATISFIED'
                  WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_adj) x WHERE x ->> 'state' <> 'WITHDRAWN')
                       OR v_none IS NOT NULL THEN 'SATISFIED'
                  ELSE 'UNSATISFIED' END,
    'detail', CASE WHEN jsonb_array_length(v_open) > 0 THEN
                     CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_open) x WHERE x ->> 'state' = 'REQUEST_CANCELLED')
                          THEN 'REQUEST_CANCELLED' ELSE 'NOT_VERIFIED_IN_LEDGER' END
                   WHEN v_none IS NULL AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_adj) x
                                                        WHERE x ->> 'state' <> 'WITHDRAWN')
                     THEN 'NONE_RECORDED' END,  -- none, or every one withdrawn
    'delivered_by', NULL,
    'evidence', jsonb_build_object('none_declared', v_none, 'adjustments', (
      SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'adjustment_id', x ->> 'adjustment_id', 'locator', x ->> 'locator', 'kind', x ->> 'kind',
               'state', x ->> 'state', 'request_id', x -> 'correction' ->> 'request_id',
               'workpaper_line_id', x -> 'workpaper' ->> 'line_id')) ORDER BY o), '[]'::jsonb)
        FROM jsonb_array_elements(v_adj) WITH ORDINALITY t(x, o))));
END
$fn$;

CREATE FUNCTION public.tfai_close_checklist(p_company uuid, per public.tfai_fiscal_period, p_from date, p_to date)
  RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(CASE WHEN i ->> 'item' IN ('AR_AGING', 'AP_AGING', 'CPA_ADJUSTMENTS')
                                 THEN public.tfai_ledger_close_item(p_company, per, i) ELSE i END ORDER BY o),
                  '[]'::jsonb)
    FROM jsonb_array_elements(public.tfai_close_checklist_wp05(p_company, per, p_from, p_to)) WITH ORDINALITY t(i, o)
$fn$;

REVOKE ALL ON FUNCTION public.tfai_cpa_adjustment_state_of(public.tfai_cpa_adjustment),
  public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment),
  public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb),
  public.tfai_cpa_adjustment_tax_line_do(uuid, bigint, uuid, uuid), public.tfai_cpa_adjustments_of(uuid, uuid),
  public.tfai_cpa_adjustment_list_do(uuid, jsonb), public.tfai_tool_cpa_adjustment_record(jsonb),
  public.tfai_tool_cpa_adjustment_list(jsonb), public.tfai_cpa_decision_basis(uuid, jsonb),
  public.tfai_cpa_adjustment_withdraw_do(uuid, bigint, jsonb), public.tfai_cpa_none_of(uuid, uuid),
  public.tfai_cpa_none_declare_do(uuid, bigint, jsonb), public.tfai_decision_subject_cpa_adjustment(uuid, jsonb),
  public.tfai_ledger_close_item(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb),
  public.tfai_cpa_adjustment_tax_line_do(uuid, bigint, uuid, uuid), public.tfai_cpa_adjustment_list_do(uuid, jsonb),
  public.tfai_tool_cpa_adjustment_record(jsonb), public.tfai_tool_cpa_adjustment_list(jsonb),
  public.tfai_cpa_adjustment_withdraw_do(uuid, bigint, jsonb), public.tfai_cpa_none_declare_do(uuid, bigint, jsonb)
  TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_reference_guard() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_cpa_adjustment', 'tfai_cpa_adjustment_state', 'tfai_cpa_none'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_reference_guard()',
                   t || '_guard', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) '
                   'EXECUTE FUNCTION public.tfai_reference_guard()', t || '_no_delete', t);
  END LOOP;
END
$do$;

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_reference_guard() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('cpa_adjustment_record', 'tfai_tool_cpa_adjustment_record', 'DENY_CPA_ADJUSTMENT_RECORD', NULL, NULL, false,
   'EDIT_DRAFT', false, false,
   '{action,record_id,locator,kind,target_entry_key,workpaper_id,adjustment_id,period_id,period_date,reason,evidence,evidence_source_id}',
   'Record one adjustment of a CPA report from the confirmed reading of the report (record_id), named by its locator '
   || '(the prefix of its values: <locator>.date, <locator>.line.N.account_code, .debit, .credit, or for a tax-only '
   || 'one <locator>.amount and .description). BOOK: a ledger correction request with the adjustment''s lines, '
   || 'IDENTIFIED until the next ledger export shows it exactly (VERIFIED_IN_LEDGER). TAX_ONLY: a line of the tax '
   || 'workpaper workpaper_id (a book-tax difference), never booked. action WITHDRAW (adjustment_id, reason, '
   || 'evidence): the CPA withdrew the adjustment or it does not apply; its live correction request is cancelled. '
   || 'action DECLARE_NONE (period_id or period_date, reason, evidence): the period has no CPA adjustment. Every '
   || 'action is the user''s decision, confirmed in the web app (over MCP it awaits that confirmation). The user '
   || 'makes ledger entries; TaxFinanceAI does not.'),
  ('cpa_adjustment_list', 'tfai_tool_cpa_adjustment_list', 'DENY_CPA_ADJUSTMENT_LIST', NULL, NULL, true,
   'EDIT_DRAFT', false, true, '{period_id,period_date}',
   'The CPA adjustments of the company or of one fiscal period, each with its kind, state, lines or amount, the '
   || 'correction request of a BOOK one and the workpaper line of a TAX_ONLY one.');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('cpa_adjustment_record', 'tfai_decision_subject_cpa_adjustment', 'WP-06');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 32;
UPDATE public.tfai_instance SET schema_head = 32;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
