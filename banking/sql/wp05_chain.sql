-- WP-05 increment A, K3: reconciliation rules and the statement chain (FSD 1.0 Part B FU-17, Annex B §20; BNK-002,
-- BNK-004; decision TFAI-DEC-R1B-001).
--
--   reconciliation rules     tfai_recon_rules: the company's versioned reconciliation rules, set by the user with a
--                            reason, never changed: tolerance per currency (default 0), the materiality threshold in
--                            the functional currency, the confirmed FX rate rules (currency, rate, rate date, source)
--                            and the designated ledger account code of each bank and card account. Each
--                            reconciliation names the version it used. (Builder choice, WP-05 plan point 1: the
--                            field rule table has no rows for these, so they are a rules record, not settings fields)
--   statement chain          a statement whose account already has a statement for the same period from other bytes
--                            raises STATEMENT_CHANGED (MEDIUM, both versions kept); one whose period overlaps another
--                            statement of the account raises STATEMENT_OVERLAP (MEDIUM). Each clears only by the user's
--                            disposition (exception_resolve with a reason); while one is open the reconciliation of
--                            the account and month cannot be COMPLETE (increment E). MEDIUM, as the R0 coverage
--                            exceptions: several R0 statements of one account and month stay valid inputs, and a HIGH
--                            exception would refuse every proposal built on them (OPEN_HIGH_EXCEPTION)
--   statement from a reading a confirmed (or parser-validated) reading of a PDF bank or card statement becomes a
--                            statement with its lines (statement_import with record_id), so PDF statements reconcile
--                            like CSV statements; every value of the reading must be usable
--   incomplete statement     an import without a closing balance is held: no statement is recorded, the source gets
--                            INCOMPLETE_STATEMENT (HIGH) and nothing of it can be reconciled
--   tools                    reconciliation_rules_set, reconciliation_rules_get; statement_import extended (record_id)
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 23.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_recon_rules (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no >= 1),
  tolerances jsonb NOT NULL CHECK (jsonb_typeof(tolerances) = 'object'),        -- currency -> minor units
  materiality_minor bigint CHECK (materiality_minor BETWEEN 0 AND 1000000000000000),
  fx_rates jsonb NOT NULL CHECK (jsonb_typeof(fx_rates) = 'array'),
  ledger_accounts jsonb NOT NULL CHECK (jsonb_typeof(ledger_accounts) = 'object'),  -- account id -> ledger code
  rules_sha256 text NOT NULL CHECK (rules_sha256 ~ '^[0-9a-f]{64}$'),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, version_no)
);

ALTER TABLE public.tfai_statement ALTER COLUMN mapping_id DROP NOT NULL;
ALTER TABLE public.tfai_statement ADD COLUMN record_id uuid;
ALTER TABLE public.tfai_statement ADD CONSTRAINT tfai_statement_record_fk
  FOREIGN KEY (company_id, record_id) REFERENCES public.tfai_extraction_record (company_id, id);
ALTER TABLE public.tfai_statement ADD CONSTRAINT tfai_statement_one_origin
  CHECK ((mapping_id IS NULL) <> (record_id IS NULL));

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_recon_rules', 'BUSINESS_HISTORY', NULL);
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('missing'), ('overlap_from'), ('overlap_to');

ALTER TABLE public.tfai_recon_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_recon_rules FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_recon_rules_svc_all ON public.tfai_recon_rules FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_recon_rules FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_recon_rules TO tfai_svc;
GRANT DELETE ON public.tfai_recon_rules TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- an exception raised by a WP-05 check: one open exception per subject, code and evidence
CREATE FUNCTION public.tfai_recon_raise(p_company uuid, p_code text, p_risk text, p_subject_type text, p_subject uuid,
                                        p_refs jsonb) RETURNS uuid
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
          jsonb_build_object('code', p_code, 'risk', p_risk, 'origin', 'RECONCILIATION',
                             'subject', lower(p_subject_type) || ':' || p_subject));
  RETURN v_id;
END
$fn$;

-- the current reconciliation rules of a company (version 0: tolerance 0, no materiality, no rate rule, no account)
CREATE FUNCTION public.tfai_recon_rules_current(p_company uuid) RETURNS public.tfai_recon_rules
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(
    (SELECT r FROM public.tfai_recon_rules r WHERE r.company_id = p_company ORDER BY r.version_no DESC LIMIT 1),
    ROW(p_company, 0, '{}'::jsonb, NULL::bigint, '[]'::jsonb, '{}'::jsonb, repeat('0', 64), 'default', 0,
        'epoch'::timestamptz)::public.tfai_recon_rules)
$fn$;

CREATE FUNCTION public.tfai_recon_rules_json(r public.tfai_recon_rules) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'version_no', r.version_no,
    'tolerances', coalesce((SELECT jsonb_object_agg(k, public.tfai_minor_decimal((r.tolerances ->> k)::bigint, k))
                              FROM jsonb_object_keys(r.tolerances) k), '{}'::jsonb),
    'materiality', CASE WHEN r.materiality_minor IS NOT NULL THEN public.tfai_minor_decimal(r.materiality_minor, 'CAD') END,
    'fx_rates', r.fx_rates, 'ledger_accounts', r.ledger_accounts, 'rules_sha256', r.rules_sha256,
    'reason', CASE WHEN r.version_no > 0 THEN r.reason END,
    'set_at', CASE WHEN r.version_no > 0 THEN r.set_at END)
$fn$;

CREATE FUNCTION public.tfai_recon_rules_get_do(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN public.tfai_recon_rules_json(public.tfai_recon_rules_current(p_company));
END
$fn$;

-- reconciliation_rules_set: the complete rules, validated, as a new version with the user's reason
CREATE FUNCTION public.tfai_recon_rules_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  ru jsonb := p -> 'rules';
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  k text;
  x jsonb;
  v_tol jsonb := '{}'::jsonb;
  v_mat bigint;
  v_fx jsonb := '[]'::jsonb;
  v_acc jsonb := '{}'::jsonb;
  v_minor bigint;
  v_date date;
  v_func text;
  v_seen text[] := '{}';
  cur public.tfai_recon_rules;
  v_sha text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF jsonb_typeof(ru) IS DISTINCT FROM 'object' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules'));
  END IF;
  FOR k IN SELECT jsonb_object_keys(ru) LOOP
    IF k NOT IN ('tolerances', 'materiality', 'fx_rates', 'ledger_accounts') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.' || left(k, 40)));
    END IF;
  END LOOP;
  IF length(v_reason) NOT BETWEEN 3 AND 400 THEN
    PERFORM public.tfai_refuse('E-INPUT-REASON', jsonb_build_object('field', 'reason'));
  END IF;
  v_func := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  -- tolerances: currency -> amount, never negative
  IF ru ? 'tolerances' THEN
    IF jsonb_typeof(ru -> 'tolerances') <> 'object' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.tolerances'));
    END IF;
    FOR k, x IN SELECT key, value FROM jsonb_each(ru -> 'tolerances') LOOP
      PERFORM 1 FROM public.tfai_currency WHERE code = k;
      IF NOT FOUND OR jsonb_typeof(x) <> 'string' THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.tolerances.' || left(k, 8)));
      END IF;
      BEGIN
        v_minor := public.tfai_parse_minor(x #>> '{}', k);
      EXCEPTION WHEN OTHERS THEN v_minor := -1;
      END;
      IF v_minor < 0 THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.tolerances.' || k));
      END IF;
      v_tol := v_tol || jsonb_build_object(k, v_minor);
    END LOOP;
  END IF;
  -- materiality: an amount in the functional currency; a difference above it is never matched by tolerance
  IF ru ? 'materiality' THEN
    BEGIN
      v_mat := public.tfai_parse_minor(ru ->> 'materiality', v_func);
    EXCEPTION WHEN OTHERS THEN v_mat := -1;
    END;
    IF jsonb_typeof(ru -> 'materiality') <> 'string' OR v_mat < 0 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.materiality'));
    END IF;
  END IF;
  -- FX rate rules: a foreign currency, a positive rate to the functional currency, its date and its source
  IF ru ? 'fx_rates' THEN
    IF jsonb_typeof(ru -> 'fx_rates') <> 'array' OR jsonb_array_length(ru -> 'fx_rates') > 100 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates'));
    END IF;
    FOR x IN SELECT value FROM jsonb_array_elements(ru -> 'fx_rates') LOOP
      v_date := CASE WHEN jsonb_typeof(x) = 'object' THEN public.tfai_iso_date(x ->> 'rate_date') END;
      IF jsonb_typeof(x) <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(x) q
                                          WHERE q NOT IN ('currency', 'rate', 'rate_date', 'source')) > 0
         OR NOT EXISTS (SELECT 1 FROM public.tfai_currency c WHERE c.code = x ->> 'currency')
         OR x ->> 'currency' = v_func
         OR coalesce(x ->> 'rate', '') !~ '^[0-9]{1,6}(\.[0-9]{1,10})?$' OR (x ->> 'rate')::numeric <= 0
         OR v_date IS NULL OR length(btrim(coalesce(x ->> 'source', ''))) NOT BETWEEN 3 AND 120
         OR (x ->> 'currency') || '|' || v_date = ANY (v_seen) THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.fx_rates'));
      END IF;
      v_seen := v_seen || ((x ->> 'currency') || '|' || v_date);
      v_fx := v_fx || jsonb_build_object('currency', x ->> 'currency', 'rate', x ->> 'rate', 'rate_date', v_date,
                                         'source', btrim(x ->> 'source'));
    END LOOP;
    SELECT coalesce(jsonb_agg(e ORDER BY e ->> 'currency', e ->> 'rate_date'), '[]') INTO v_fx
      FROM jsonb_array_elements(v_fx) e;
  END IF;
  -- each bank and card account's ledger account code (the rows a reconciliation of the account compares with)
  IF ru ? 'ledger_accounts' THEN
    IF jsonb_typeof(ru -> 'ledger_accounts') <> 'object' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.ledger_accounts'));
    END IF;
    FOR k, x IN SELECT key, value FROM jsonb_each(ru -> 'ledger_accounts') LOOP
      IF NOT EXISTS (SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(k))
         OR jsonb_typeof(x) <> 'string' OR length(btrim(x #>> '{}')) NOT BETWEEN 1 AND 120 THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules.ledger_accounts'));
      END IF;
      v_acc := v_acc || jsonb_build_object(public.tfai_uuid(k)::text, btrim(x #>> '{}'));
    END LOOP;
  END IF;
  cur := public.tfai_recon_rules_current(p_company);
  v_sha := encode(sha256(convert_to(jsonb_build_object('tolerances', v_tol, 'materiality_minor', v_mat,
                                                       'fx_rates', v_fx, 'ledger_accounts', v_acc)::text, 'UTF8')),
                  'hex');
  INSERT INTO public.tfai_recon_rules (company_id, version_no, tolerances, materiality_minor, fx_rates, ledger_accounts,
                                       rules_sha256, reason, set_by_id, set_at)
  VALUES (p_company, cur.version_no + 1, v_tol, v_mat, v_fx, v_acc, v_sha, v_reason, p_user, now())
  RETURNING * INTO cur;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'RECON_RULES_SET', 'recon_rules:' || cur.version_no,
          jsonb_build_object('version_no', cur.version_no, 'rules_sha256', v_sha));
  RETURN public.tfai_recon_rules_json(cur);
END
$fn$;

-- BNK-004 (trigger tfai_statement_chain): a statement against the account's other statements. Same period from other bytes -> STATEMENT_CHANGED;
-- an overlapping period -> STATEMENT_OVERLAP. Both raised on the newer statement; the earlier one stays as it was.
CREATE FUNCTION public.tfai_statement_chain(p_company uuid, p_statement uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  st public.tfai_statement;
  o record;
  v_blob text;
  v_out jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO st FROM public.tfai_statement WHERE company_id = p_company AND id = p_statement;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT s.blob_sha256 INTO v_blob FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = st.source_id;
  FOR o IN SELECT m.id, m.period_start, m.period_end, src.blob_sha256
             FROM public.tfai_statement m
             JOIN public.tfai_source_record src ON src.company_id = m.company_id AND src.id = m.source_id
            WHERE m.company_id = p_company AND m.account_id = st.account_id AND m.id <> st.id
              AND daterange(m.period_start, m.period_end, '[]') && daterange(st.period_start, st.period_end, '[]')
            ORDER BY m.imported_at, m.id LOOP
    IF o.period_start = st.period_start AND o.period_end = st.period_end THEN
      IF o.blob_sha256 IS DISTINCT FROM v_blob THEN
        PERFORM public.tfai_recon_raise(p_company, 'STATEMENT_CHANGED', 'MEDIUM', 'STATEMENT', st.id,
          jsonb_build_object('other_statement_id', o.id, 'period_from', st.period_start, 'period_to', st.period_end));
        v_out := v_out || jsonb_build_object('code', 'STATEMENT_CHANGED', 'other_statement_id', o.id);
      END IF;
    ELSE
      PERFORM public.tfai_recon_raise(p_company, 'STATEMENT_OVERLAP', 'MEDIUM', 'STATEMENT', st.id,
        jsonb_build_object('other_statement_id', o.id, 'overlap_from', greatest(o.period_start, st.period_start),
                           'overlap_to', least(o.period_end, st.period_end)));
      v_out := v_out || jsonb_build_object('code', 'STATEMENT_OVERLAP', 'other_statement_id', o.id);
    END IF;
  END LOOP;
  RETURN v_out;
END
$fn$;

-- every statement, however it is imported (CSV, reading), is checked against the account's other statements
CREATE FUNCTION public.tfai_statement_chain_check() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_statement_chain(NEW.company_id, NEW.id);
  RETURN NEW;
END
$fn$;

-- BNK-002: a held import (no closing balance): the source gets INCOMPLETE_STATEMENT, nothing is recorded
CREATE FUNCTION public.tfai_statement_hold_do(p_company uuid, p_source uuid, p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  PERFORM 1 FROM public.tfai_source_record WHERE company_id = p_company AND id = p_source;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_recon_raise(p_company, 'INCOMPLETE_STATEMENT', 'HIGH', 'SOURCE', p_source, p_refs);
END
$fn$;

-- the reading of a PDF bank or card statement, for statement_import: its kind, source, currency and last four digits,
-- and its values when every present value is usable (CONFIRMED, or VALIDATED by the parser); NULL values otherwise
CREATE FUNCTION public.tfai_statement_reading_do(p_company uuid, p_record uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_extraction_record;
  v_vals jsonb;
  v_all boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = p_record;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT coalesce(jsonb_object_agg(v.key, v.value) FILTER (WHERE v.present), '{}'::jsonb),
         coalesce(bool_and(public.tfai_value_usable(v.id)) FILTER (WHERE v.present), false)
    INTO v_vals, v_all
    FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id;
  RETURN jsonb_build_object('record_id', r.id, 'source_id', r.source_id, 'kind', r.kind, 'state', r.state,
                            'method', r.method, 'currency', r.currency, 'account_last4', r.account_last4,
                            'statement_id', r.statement_id, 'usable', v_all AND r.state = 'ACTIVE',
                            'values', CASE WHEN v_all AND r.state = 'ACTIVE' THEN v_vals END,
                            'keys', (SELECT coalesce(jsonb_agg(k ORDER BY k), '[]') FROM jsonb_object_keys(v_vals) k));
END
$fn$;

-- an amount of a reading (decimal text, statement view) in minor units of its currency
CREATE FUNCTION public.tfai_reading_minor(p_text text, p_currency text) RETURNS bigint
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_exp int;
  n numeric;
BEGIN
  SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = p_currency;
  IF v_exp IS NULL OR p_text IS NULL OR btrim(p_text) !~ '^-?[0-9]{1,15}(\.[0-9]{1,4})?$' THEN
    RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01';
  END IF;
  n := btrim(p_text)::numeric * (10::numeric ^ v_exp);
  IF n <> trunc(n) OR abs(n) > 1000000000000000 THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
  RETURN n::bigint;
END
$fn$;

-- statement_import from a reading (runs as the caller, like the R0 import: the statement and its lines are written
-- under the caller's row security). Lines are line.<n>.date, line.<n>.amount (signed: positive raises the statement
-- balance), line.<n>.description and optionally line.<n>.reference, in line order.
CREATE FUNCTION public.tfai_statement_from_reading(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  rd jsonb;
  vals jsonb;
  acct public.tfai_account;
  v_ids uuid[];
  v_start date;
  v_end date;
  v_open bigint;
  v_close bigint;
  v_sum bigint := 0;
  v_state text;
  v_sid uuid;
  v_lid uuid;
  v_hold uuid;
  n text;
  i int := 0;
  v_amt bigint;
  v_date date;
  v_desc text;
  v_ref text;
  v_chk jsonb;
  v_chain jsonb;
  v_func text;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  rd := public.tfai_statement_reading_do(v_cid, public.tfai_uuid(p ->> 'record_id'));
  IF rd ->> 'kind' NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  IF rd ->> 'state' <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF rd ->> 'statement_id' IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.source_id = (rd ->> 'source_id')::uuid) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- the source already has its statement
  END IF;
  -- BNK-002: no closing balance -> held, nothing recorded
  IF NOT rd -> 'keys' ? 'closing_balance' THEN
    v_hold := public.tfai_statement_hold_do(v_cid, (rd ->> 'source_id')::uuid,
                jsonb_build_object('record_id', rd ->> 'record_id', 'missing', 'closing_balance'));
    RETURN jsonb_build_object('held', 'INCOMPLETE_STATEMENT', 'exception_id', v_hold, 'statement_id', NULL);
  END IF;
  IF NOT (rd ->> 'usable')::boolean THEN
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));
  END IF;
  vals := rd -> 'values';
  -- the account: by id, else by the reading's (or the given) last four digits and optionally the institution
  IF p ? 'account_id' THEN
    SELECT * INTO acct FROM public.tfai_account WHERE id = public.tfai_uuid(p ->> 'account_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  ELSE
    SELECT coalesce(array_agg(a.id ORDER BY a.created_at), '{}') INTO v_ids FROM public.tfai_account a
     WHERE a.company_id = v_cid AND a.status = 'ACTIVE'
       AND right(a.masked_identifier, 4) = coalesce(p ->> 'account_last4', rd ->> 'account_last4')
       AND (NOT p ? 'institution' OR lower(a.institution) = lower(p ->> 'institution'));
    IF cardinality(v_ids) = 0 THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF cardinality(v_ids) > 1 THEN
      PERFORM public.tfai_refuse('E-ACCOUNT-AMBIGUOUS', jsonb_build_object('field', 'account_last4'));
    END IF;
    SELECT * INTO acct FROM public.tfai_account WHERE id = v_ids[1];
  END IF;
  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  IF rd ->> 'currency' <> acct.currency THEN RAISE EXCEPTION 'E-CURRENCY-MIX' USING ERRCODE = 'TFA01'; END IF;
  v_start := public.tfai_iso_date(vals ->> 'period_start');
  v_end := public.tfai_iso_date(vals ->> 'period_end');
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end THEN
    RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  v_open := public.tfai_reading_minor(vals ->> 'opening_balance', acct.currency);
  v_close := public.tfai_reading_minor(vals ->> 'closing_balance', acct.currency);
  FOR n IN SELECT DISTINCT substring(k FROM '^line\.([^.]+)\.amount$') FROM jsonb_object_keys(vals) k
            WHERE k ~ '^line\.[^.]+\.amount$' LOOP
    v_sum := v_sum + public.tfai_reading_minor(vals ->> ('line.' || n || '.amount'), acct.currency);
  END LOOP;
  v_state := CASE WHEN v_open + v_sum = v_close THEN 'BALANCED' ELSE 'BALANCE_FAILED' END;
  INSERT INTO public.tfai_statement (company_id, account_id, source_id, mapping_id, record_id, period_start, period_end,
                                     opening_minor, closing_minor, computed_closing_minor, currency, balance_state,
                                     imported_by)
  VALUES (v_cid, acct.id, (rd ->> 'source_id')::uuid, NULL, (rd ->> 'record_id')::uuid, v_start, v_end, v_open,
          v_close, v_open + v_sum, acct.currency, v_state, public.tfai_ctx_user_id())
  RETURNING id INTO v_sid;
  FOR n IN SELECT q.n FROM (SELECT DISTINCT substring(k FROM '^line\.([^.]+)\.amount$') AS n
                              FROM jsonb_object_keys(vals) k WHERE k ~ '^line\.[^.]+\.amount$') q
            ORDER BY CASE WHEN q.n ~ '^[0-9]{1,9}$' THEN q.n::int END NULLS LAST, q.n LOOP
    i := i + 1;
    v_amt := public.tfai_reading_minor(vals ->> ('line.' || n || '.amount'), acct.currency);
    v_date := public.tfai_iso_date(vals ->> ('line.' || n || '.date'));
    IF v_date IS NULL THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01'; END IF;
    CONTINUE WHEN v_amt = 0;
    v_desc := left(public.tfai_mask_digits(btrim(coalesce(vals ->> ('line.' || n || '.description'), ''))), 500);
    v_ref := left(public.tfai_mask_digits(btrim(coalesce(vals ->> ('line.' || n || '.reference'), ''))), 120);
    INSERT INTO public.tfai_txn_line (company_id, statement_id, account_id, source_id, line_no, posted_on, effect,
                                      amount_minor, currency, description, external_ref, identity_sha256)
    VALUES (v_cid, v_sid, acct.id, (rd ->> 'source_id')::uuid, i, v_date,
            CASE WHEN v_amt > 0 THEN 'INCREASE' ELSE 'DECREASE' END, abs(v_amt), acct.currency, v_desc, v_ref,
            encode(sha256(convert_to(concat_ws('|', 'tfai-line-v3', v_cid, acct.id, v_date, sign(v_amt), abs(v_amt),
                                               acct.currency, v_desc, v_ref, rd ->> 'record_id', n), 'UTF8')), 'hex'))
    RETURNING id INTO v_lid;
  END LOOP;
  IF v_state = 'BALANCE_FAILED' THEN
    PERFORM public.tfai_exc_raise_system('BALANCE_MISMATCH', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('check', 'TOTALS', 'computed_closing_minor', v_open + v_sum, 'closing_minor', v_close,
                         'difference_minor', v_close - (v_open + v_sum)));
  END IF;
  v_func := (public.tfai_profile_current(v_cid)).fields ->> 'functional_currency';
  IF acct.currency <> v_func THEN  -- FC-03.08, as the CSV import
    FOR v_lid IN SELECT id FROM public.tfai_txn_line WHERE statement_id = v_sid LOOP
      PERFORM public.tfai_exc_raise_system('FX_UNSUPPORTED', 'MEDIUM', 'TXN_LINE', v_lid,
                                           jsonb_build_object('currency', acct.currency));
    END LOOP;
  END IF;
  v_chain := (SELECT coalesce(jsonb_agg(jsonb_build_object('code', e.code, 'other_statement_id',
                                                           e.evidence_refs ->> 'other_statement_id') ORDER BY e.code), '[]')
                FROM public.tfai_exception e
               WHERE e.company_id = v_cid AND e.subject_type = 'STATEMENT' AND e.subject_id = v_sid
                 AND e.code IN ('STATEMENT_CHANGED', 'STATEMENT_OVERLAP'));
  v_chk := public.tfai_statement_verify_do(v_cid, v_sid, true);
  PERFORM public.tfai_audit('STATEMENT_IMPORTED', 'statement:' || v_sid,
    jsonb_build_object('source_id', rd ->> 'source_id', 'account_id', acct.id, 'lines', i, 'balance_state', v_state,
                       'record_id', rd ->> 'record_id'));
  RETURN jsonb_build_object('statement_id', v_sid, 'balance_state', v_state, 'computed_closing_minor', v_open + v_sum,
                            'lines', (SELECT count(*) FROM public.tfai_txn_line WHERE statement_id = v_sid),
                            'checks', v_chk, 'chain', v_chain, 'record_id', rd ->> 'record_id');
END
$fn$;
-- statement_import: a CSV statement (R0, with the WP-01 last-four lookup), or a PDF statement's reading (record_id);
-- a CSV import without a closing balance is held (BNK-002)
CREATE OR REPLACE FUNCTION public.tfai_tool_statement_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ids uuid[];
  v_hold uuid;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF p ? 'record_id' THEN  -- WP-05 A
    IF p ? 'source_id' OR p ? 'mapping_id' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'record_id'));
    END IF;
    RETURN public.tfai_statement_from_reading(p);
  END IF;
  IF NOT p ? 'source_id' THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(btrim(p ->> 'closing'), '') = '' THEN  -- WP-05 A (BNK-002): no closing balance, held
    PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(p ->> 'source_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    v_hold := public.tfai_statement_hold_do(public.tfai_ctx_company_id(), public.tfai_uuid(p ->> 'source_id'),
                                            jsonb_build_object('missing', 'closing_balance'));
    RETURN jsonb_build_object('held', 'INCOMPLETE_STATEMENT', 'exception_id', v_hold, 'statement_id', NULL);
  END IF;
  IF NOT p ? 'account_id' AND p ? 'account_last4' THEN
    IF NOT public.tfai_field_valid('F-064', p->'account_last4') THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-064', 'field', 'account_last4'));
    END IF;
    IF p ? 'institution' AND NOT public.tfai_field_valid('F-062', p->'institution') THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-062', 'field', 'institution'));
    END IF;
    SELECT coalesce(array_agg(a.id ORDER BY a.created_at), '{}') INTO v_ids FROM public.tfai_account a
     WHERE a.company_id = public.tfai_ctx_company_id() AND a.status = 'ACTIVE'
       AND right(a.masked_identifier, 4) = p->>'account_last4'  -- R0 rows keep a star per hidden character
       AND (NOT p ? 'institution' OR lower(a.institution) = lower(p->>'institution'));
    IF cardinality(v_ids) = 0 THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    IF cardinality(v_ids) > 1 THEN  -- held: nothing imported; the user names the account (by id or institution)
      PERFORM public.tfai_refuse('E-ACCOUNT-AMBIGUOUS', jsonb_build_object('field', 'account_last4'));
    END IF;
    RETURN public.tfai_r0_statement_import((p - 'account_last4' - 'institution')
                                           || jsonb_build_object('account_id', v_ids[1]));
  END IF;
  RETURN public.tfai_r0_statement_import(p);
END
$fn$;

-- R1B-REV-012: the rules (tolerances, materiality, FX rate rules, ledger account codes) are the user's decision
CREATE FUNCTION public.tfai_decision_subject_recon_rules(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('rules_version', r.version_no, 'rules_sha256', r.rules_sha256)
    FROM (SELECT (public.tfai_recon_rules_current(p_company)).*) r
$fn$;

CREATE FUNCTION public.tfai_tool_reconciliation_rules_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  v := public.tfai_user_act('reconciliation_rules_set', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_recon_rules_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reconciliation_rules_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_recon_rules_get_do(public.tfai_ctx_company_id());
END
$fn$;


REVOKE ALL ON FUNCTION public.tfai_recon_raise(uuid, text, text, text, uuid, jsonb),
  public.tfai_recon_rules_current(uuid), public.tfai_recon_rules_json(public.tfai_recon_rules),
  public.tfai_recon_rules_get_do(uuid), public.tfai_recon_rules_set_do(uuid, bigint, jsonb),
  public.tfai_statement_chain(uuid, uuid), public.tfai_statement_chain_check(), public.tfai_statement_hold_do(uuid, uuid, jsonb),
  public.tfai_statement_reading_do(uuid, uuid), public.tfai_reading_minor(text, text),
  public.tfai_statement_from_reading(jsonb), public.tfai_tool_reconciliation_rules_set(jsonb),
  public.tfai_tool_reconciliation_rules_get(jsonb), public.tfai_decision_subject_recon_rules(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_recon_rules_get_do(uuid), public.tfai_recon_rules_set_do(uuid, bigint, jsonb),
  public.tfai_statement_hold_do(uuid, uuid, jsonb),
  public.tfai_statement_reading_do(uuid, uuid), public.tfai_reading_minor(text, text),
  public.tfai_statement_from_reading(jsonb), public.tfai_tool_reconciliation_rules_set(jsonb),
  public.tfai_tool_reconciliation_rules_get(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_statement_chain_check() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;

CREATE TRIGGER tfai_statement_chain AFTER INSERT ON public.tfai_statement
  FOR EACH ROW EXECUTE FUNCTION public.tfai_statement_chain_check();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_statement_chain_check() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('reconciliation_rules_set', 'tfai_tool_reconciliation_rules_set', 'DENY_RECON_RULES', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{rules,reason}',
   'Record a new version of the company''s reconciliation rules with a reason: tolerance per currency (default 0), '
   || 'the materiality threshold, the confirmed FX rate rules (currency, rate, rate date, source) and the ledger '
   || 'account code of each bank and card account. Earlier versions stay readable.'),
  ('reconciliation_rules_get', 'tfai_tool_reconciliation_rules_get', 'DENY_RECON_READ', NULL, NULL, true,
   'IMPORT_SOURCES', false, true, '{}',
   'The company''s current reconciliation rules with their version, reason and hash.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('reconciliation_rules_set', 'tfai_decision_subject_recon_rules', 'WP-05');
UPDATE public.tfai_tool SET description = description || ' A confirmed reading of a PDF bank or card statement is imported with record_id. '
                     || 'An import without a closing balance is held (INCOMPLETE_STATEMENT) and records nothing.'
 WHERE name = 'statement_import';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 23;
UPDATE public.tfai_instance SET schema_head = 23;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
