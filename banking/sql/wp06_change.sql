-- WP-06 increment D, K3: ledger correction requests (FSD 1.0 Part B FU-18 §21; LED-008, LED-005, BNK-014;
-- decision TFAI-DEC-R1B-001).
--
--   ledger_change_request    CREATE: the exact change the user is to make in the ledger: the entry (a new one, or the
--                            existing entry target_entry_key to change), its date, currency and lines (account, side,
--                            amount; balanced; accounts mapped and active once a map exists), a reason and optionally the
--                            reconciliation item it corrects (a match difference, bank-only or ledger-only item that is
--                            still open; one live request per item). It gets a memo token TFAI-<8 letters> (letters
--                            only, so that the masking of digits never touches it) and the instructions: "make this
--                            entry and put the token in its memo". States, as versions: OPEN → INSTRUCTED (at creation,
--                            with the instructions) → OBSERVED → VERIFIED_IN_LEDGER or MISMATCH, or CANCELLED (the
--                            user, with a reason, while not verified)
--   in ledger_compare        an added or changed entry whose memo carries the token of a live request is OBSERVED for
--                            it. It is VERIFIED_IN_LEDGER only when the entry is exactly the requested one: the same
--                            lines (account by the snapshot's account rule, debit, credit, currency), the same date and,
--                            when one was named, the same entry. The difference is then explained (CORRECTION_REQUEST).
--                            Any other entry carrying the token is a MISMATCH: exception CORRECTION_MISMATCH (MEDIUM) on
--                            the difference. A MISMATCH is corrected by a later export; a change the request did not ask
--                            for, in the same export, stays UNEXPECTED_LEDGER_CHANGE (increment C)
--   the discrepancy          the reconciliation item a request corrects stays open until the request is
--                            VERIFIED_IN_LEDGER: the month's report lists its correction requests and is not COMPLETE
--                            while one is live (CORRECTION_REQUEST_OPEN). On VERIFIED_IN_LEDGER the item, if still open,
--                            is dispositioned with the comparison and the difference as its evidence
--   tools                    ledger_change_request (CREATE, CANCEL), ledger_change_list
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 31.
-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_ledger_change_request (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  token text NOT NULL CHECK (token ~ '^TFAI-[A-Z]{8}$'),
  origin_kind text NOT NULL CHECK (origin_kind IN ('RECONCILIATION_ITEM', 'CPA_ADJUSTMENT', 'USER')),  -- E: CPA
  origin_item_id uuid,
  target_entry_key text CHECK (target_entry_key ~ '^[GK]:.{1,120}$'),
  entry_date date NOT NULL,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  lines jsonb NOT NULL CHECK (jsonb_typeof(lines) = 'array' AND jsonb_array_length(lines) BETWEEN 1 AND 50),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  created_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, token),
  FOREIGN KEY (company_id, origin_item_id) REFERENCES public.tfai_recon_item (company_id, id),
  CHECK ((origin_kind = 'RECONCILIATION_ITEM') = (origin_item_id IS NOT NULL))
);
CREATE TABLE public.tfai_ledger_change_state (
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  state text NOT NULL CHECK (state IN ('OPEN', 'INSTRUCTED', 'OBSERVED', 'VERIFIED_IN_LEDGER', 'MISMATCH', 'CANCELLED')),
  compare_id uuid,
  difference_id uuid,
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, request_id, version_no),
  FOREIGN KEY (company_id, request_id) REFERENCES public.tfai_ledger_change_request (company_id, id),
  FOREIGN KEY (company_id, compare_id) REFERENCES public.tfai_ledger_compare (company_id, id),
  FOREIGN KEY (company_id, difference_id) REFERENCES public.tfai_ledger_difference (company_id, id),
  CHECK ((state IN ('OBSERVED', 'VERIFIED_IN_LEDGER', 'MISMATCH')) = (difference_id IS NOT NULL)),
  CHECK ((compare_id IS NULL) = (difference_id IS NULL))
);

ALTER TABLE public.tfai_ledger_difference ADD COLUMN change_request_id uuid;
ALTER TABLE public.tfai_ledger_difference ADD CONSTRAINT tfai_ledger_difference_request_fk
  FOREIGN KEY (company_id, change_request_id) REFERENCES public.tfai_ledger_change_request (company_id, id);
ALTER TABLE public.tfai_ledger_difference DROP CONSTRAINT tfai_ledger_difference_basis_check;
ALTER TABLE public.tfai_ledger_difference ADD CONSTRAINT tfai_ledger_difference_basis_check
  CHECK (basis IN ('ATTESTATION', 'UNEXPECTED', 'CORRECTION_REQUEST'));
ALTER TABLE public.tfai_ledger_difference ADD CONSTRAINT tfai_ledger_difference_request_check
  CHECK (basis <> 'CORRECTION_REQUEST' OR change_request_id IS NOT NULL);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_ledger_change_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_change_state', 'BUSINESS_HISTORY', NULL);

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_change_request', 'tfai_ledger_change_state'] LOOP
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

-- the current state of a request
CREATE FUNCTION public.tfai_ledger_change_state_of(p_company uuid, p_request uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s.state FROM public.tfai_ledger_change_state s WHERE s.company_id = p_company AND s.request_id = p_request
   ORDER BY s.version_no DESC LIMIT 1
$fn$;

-- a new state version of a request
CREATE FUNCTION public.tfai_ledger_change_set(p_company uuid, p_request uuid, p_state text, p_compare uuid,
                                              p_difference uuid, p_note text, p_user bigint) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_ledger_change_state (company_id, request_id, version_no, state, compare_id, difference_id,
                                               note, set_by_id, set_at)
  SELECT p_company, p_request, coalesce(max(s.version_no), 0) + 1, p_state, p_compare, p_difference,
         left(coalesce(p_note, ''), 400), p_user, public.tfai_clock()
    FROM public.tfai_ledger_change_state s WHERE s.company_id = p_company AND s.request_id = p_request
$fn$;

-- a request as the caller sees it: its instructions and its states
CREATE FUNCTION public.tfai_ledger_change_json(c public.tfai_ledger_change_request) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'request_id', c.id, 'token', c.token, 'state', public.tfai_ledger_change_state_of(c.company_id, c.id),
    'origin', jsonb_build_object('kind', c.origin_kind, 'item_id', c.origin_item_id), 'reason', c.reason,
    'instructions', jsonb_build_object(
      'action', CASE WHEN c.target_entry_key IS NULL THEN 'ADD_ENTRY' ELSE 'CHANGE_ENTRY' END,
      'target_entry_key', c.target_entry_key, 'entry_date', c.entry_date, 'currency', c.currency,
      'lines', (SELECT jsonb_agg(jsonb_build_object(
                  'account', l ->> 'account',
                  'side', CASE WHEN (l ->> 'debit_minor')::bigint > 0 THEN 'DEBIT' ELSE 'CREDIT' END,
                  'amount', public.tfai_minor_decimal(greatest((l ->> 'debit_minor')::bigint,
                                                               (l ->> 'credit_minor')::bigint), c.currency))
                  ORDER BY ord) FROM jsonb_array_elements(c.lines) WITH ORDINALITY AS x(l, ord)),
      'memo', 'Put ' || c.token || ' in the memo of the entry; the next ledger export is compared with this request.'),
    'history', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                  'version_no', s.version_no, 'state', s.state, 'compare_id', s.compare_id,
                  'difference_id', s.difference_id, 'note', nullif(s.note, ''), 'at', s.set_at)) ORDER BY s.version_no)
                  FROM public.tfai_ledger_change_state s WHERE s.company_id = c.company_id AND s.request_id = c.id),
    'created_at', c.created_at))
$fn$;

-- the live request whose token an entry of a snapshot carries, and whether the entry is exactly the requested one
CREATE FUNCTION public.tfai_ledger_change_match(p_company uuid, p_snapshot uuid, p_key text)
  RETURNS TABLE (request_id uuid, exact boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH s AS (SELECT * FROM public.tfai_ledger_snapshot WHERE company_id = p_company AND id = p_snapshot),
  r AS (SELECT x.*, s.account_code_rule FROM public.tfai_ledger_row x JOIN s ON s.company_id = x.company_id AND s.id = x.snapshot_id
         WHERE CASE s.entry_identity WHEN 'GROUP_COLUMN' THEN 'G:' || x.entry_group_key ELSE 'K:' || x.external_key END = p_key),
  t AS (SELECT DISTINCT m[2] AS token FROM r,
               regexp_matches(r.memo, '(^|[^A-Za-z0-9_-])(TFAI-[A-Z]{8})(?![A-Za-z0-9_-])', 'g') m),
  q AS (SELECT c.* FROM public.tfai_ledger_change_request c JOIN t ON t.token = c.token
         WHERE c.company_id = p_company
           AND public.tfai_ledger_change_state_of(c.company_id, c.id) IN ('INSTRUCTED', 'OBSERVED', 'MISMATCH', 'VERIFIED_IN_LEDGER')
         ORDER BY c.created_at, c.id LIMIT 1),
  got AS (SELECT array_agg(v ORDER BY v) AS a FROM (
            SELECT concat_ws('|', public.tfai_account_canon(r.account_code, r.account_code_rule),
                             coalesce(r.debit_minor, 0), coalesce(r.credit_minor, 0), r.currency, r.entry_date) AS v
              FROM r) z),
  want AS (SELECT array_agg(v ORDER BY v) AS a FROM (
             SELECT concat_ws('|', public.tfai_account_canon(l ->> 'account', s.account_code_rule),
                              (l ->> 'debit_minor')::bigint, (l ->> 'credit_minor')::bigint, q.currency, q.entry_date) AS v
               FROM q, s, jsonb_array_elements(q.lines) l) z)
  SELECT q.id, (q.target_entry_key IS NULL OR q.target_entry_key = p_key) AND got.a = want.a
    FROM q, got, want
$fn$;

-- what a comparison found for a request: OBSERVED, then VERIFIED_IN_LEDGER or MISMATCH (a verified or cancelled
-- request is not changed again); on VERIFIED_IN_LEDGER the reconciliation item it corrects is dispositioned with the
-- comparison as its evidence, if it is still open
CREATE FUNCTION public.tfai_ledger_change_observed(p_company uuid, p_user bigint, p_request uuid, p_compare uuid,
                                                   p_difference uuid, p_exact boolean) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c public.tfai_ledger_change_request;
  it public.tfai_recon_item;
BEGIN
  SELECT * INTO c FROM public.tfai_ledger_change_request WHERE company_id = p_company AND id = p_request;
  IF public.tfai_ledger_change_state_of(p_company, p_request) IN ('VERIFIED_IN_LEDGER', 'CANCELLED') THEN RETURN; END IF;
  PERFORM public.tfai_ledger_change_set(p_company, p_request, 'OBSERVED', p_compare, p_difference, '', p_user);
  PERFORM public.tfai_ledger_change_set(p_company, p_request, CASE WHEN p_exact THEN 'VERIFIED_IN_LEDGER' ELSE 'MISMATCH' END,
                                        p_compare, p_difference, '', p_user);
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN p_exact THEN 'LEDGER_CHANGE_VERIFIED' ELSE 'LEDGER_CHANGE_MISMATCH' END,
                            'ledger_change:' || p_request,
                            jsonb_build_object('token', c.token, 'compare_id', p_compare, 'difference_id', p_difference));
  IF p_exact AND c.origin_item_id IS NOT NULL THEN
    SELECT * INTO it FROM public.tfai_recon_item WHERE company_id = p_company AND id = c.origin_item_id;
    IF public.tfai_recon_item_state(p_company, it.id, it.class) = 'OPEN' THEN
      INSERT INTO public.tfai_recon_decision (company_id, item_id, decision_no, decision, reason, evidence,
                                              decided_by_id, decided_at)
      VALUES (p_company, it.id, coalesce((SELECT max(d.decision_no) FROM public.tfai_recon_decision d
                                           WHERE d.company_id = p_company AND d.item_id = it.id), 0) + 1,
              'DISPOSITION', 'Corrected in the ledger: ' || c.token,
              'ledger_compare ' || p_compare || ' difference ' || p_difference, p_user, now());
      PERFORM public.tfai_audit(p_company, p_user, 'RECONCILIATION_ITEM_DISPOSITION', 'recon_item:' || it.id,
                                jsonb_build_object('class', it.class, 'difference_minor', it.difference_minor,
                                                   'request_id', p_request));
    END IF;
  END IF;
END
$fn$;

-- the requests that correct items of an account and month (any run), and whether one of them is still live
CREATE FUNCTION public.tfai_ledger_change_of_month(p_company uuid, p_account uuid, p_month date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'request_id', c.id, 'token', c.token, 'item_id', c.origin_item_id,
           'state', public.tfai_ledger_change_state_of(c.company_id, c.id),
           'evidence', (SELECT jsonb_build_object('compare_id', s.compare_id, 'difference_id', s.difference_id)
                          FROM public.tfai_ledger_change_state s
                         WHERE s.company_id = c.company_id AND s.request_id = c.id AND s.state = 'VERIFIED_IN_LEDGER'))
           ORDER BY c.created_at, c.id), '[]')
    FROM public.tfai_ledger_change_request c
    JOIN public.tfai_recon_item it ON it.company_id = c.company_id AND it.id = c.origin_item_id
    JOIN public.tfai_recon_run r ON r.company_id = it.company_id AND r.id = it.run_id
   WHERE c.company_id = p_company AND r.account_id = p_account AND r.month = p_month
$fn$;

CREATE FUNCTION public.tfai_ledger_change_open(p_company uuid, p_account uuid, p_month date) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(public.tfai_ledger_change_of_month(p_company, p_account, p_month)) x
                  WHERE x ->> 'state' NOT IN ('VERIFIED_IN_LEDGER', 'CANCELLED'))
$fn$;

-- a new request: accounts checked against the map, a fresh token, OPEN then INSTRUCTED (the lines are normalized:
-- account, debit_minor, credit_minor, balanced; the callers validate them)
CREATE FUNCTION public.tfai_ledger_change_create(p_company uuid, p_user bigint, p_origin text, p_item uuid, p_key text,
                                                 p_date date, p_cur text, p_lines jsonb, p_reason text)
  RETURNS public.tfai_ledger_change_request
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c public.tfai_ledger_change_request;
  v_id uuid := gen_random_uuid();
  v_token text;
  v_bad text[] := public.tfai_coa_refused(p_company, p_lines);  -- LED-009: only mapped, active accounts once a map exists
BEGIN
  IF cardinality(v_bad) > 0 THEN
    PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'lines', 'fields', to_jsonb(v_bad)));
  END IF;
  LOOP  -- letters only: the masking of digits never touches the token
    v_token := 'TFAI-' || translate(upper(left(replace(gen_random_uuid()::text, '-', ''), 8)), '0123456789',
                                    'GHJKMNPQRS');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.tfai_ledger_change_request x
                           WHERE x.company_id = p_company AND x.token = v_token);
  END LOOP;
  INSERT INTO public.tfai_ledger_change_request (company_id, id, token, origin_kind, origin_item_id, target_entry_key,
                                                 entry_date, currency, lines, reason, created_by_id, created_at)
  VALUES (p_company, v_id, v_token, p_origin, p_item, p_key, p_date, p_cur, p_lines, public.tfai_mask_digits(p_reason),
          p_user, public.tfai_clock())
  RETURNING * INTO c;
  PERFORM public.tfai_ledger_change_set(p_company, v_id, 'OPEN', NULL, NULL, '', p_user);
  PERFORM public.tfai_ledger_change_set(p_company, v_id, 'INSTRUCTED', NULL, NULL, '', p_user);
  PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_CHANGE_REQUESTED', 'ledger_change:' || v_id,
                            jsonb_strip_nulls(jsonb_build_object('token', v_token, 'origin', p_origin, 'item_id', p_item)));
  RETURN c;
END
$fn$;

-- ledger_change_request: CREATE or CANCEL
CREATE FUNCTION public.tfai_ledger_change_request_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_action text := p ->> 'action';
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  c public.tfai_ledger_change_request;
  it public.tfai_recon_item;
  v_date date;
  v_cur text;
  v_key text := nullif(btrim(coalesce(p ->> 'target_entry_key', '')), '');
  v_lines jsonb := '[]';
  l jsonb;
  v_amt bigint;
  v_dr bigint := 0;
  v_cr bigint := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_action IS NULL OR v_action NOT IN ('CREATE', 'CANCEL') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'action'));
  END IF;
  IF length(v_reason) NOT BETWEEN 3 AND 400 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason'));
  END IF;
  IF v_action = 'CANCEL' THEN
    SELECT * INTO c FROM public.tfai_ledger_change_request
     WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'request_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF public.tfai_ledger_change_state_of(p_company, c.id) IN ('VERIFIED_IN_LEDGER', 'CANCELLED') THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
    PERFORM public.tfai_ledger_change_set(p_company, c.id, 'CANCELLED', NULL, NULL, v_reason, p_user);
    PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_CHANGE_CANCELLED', 'ledger_change:' || c.id,
                              jsonb_build_object('token', c.token));
    RETURN public.tfai_ledger_change_json(c);
  END IF;

  IF p ? 'request_id' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'request_id')); END IF;
  IF p ? 'origin_item_id' THEN
    SELECT * INTO it FROM public.tfai_recon_item WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'origin_item_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF it.class NOT IN ('MATCH_DIFFERENCE', 'BANK_ONLY', 'LEDGER_ONLY')
       OR public.tfai_recon_item_state(p_company, it.id, it.class) <> 'OPEN' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_ledger_change_request x WHERE x.company_id = p_company
                  AND x.origin_item_id = it.id
                  AND public.tfai_ledger_change_state_of(p_company, x.id) NOT IN ('VERIFIED_IN_LEDGER', 'CANCELLED')) THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one live request per item
    END IF;
  END IF;
  v_date := public.tfai_iso_date(p ->> 'entry_date');
  IF v_date IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'entry_date')); END IF;
  v_cur := coalesce(p ->> 'currency', it.currency,
                    (public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  IF NOT EXISTS (SELECT 1 FROM public.tfai_currency WHERE code = v_cur) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'currency'));
  END IF;
  IF v_key IS NOT NULL AND v_key !~ '^[GK]:.{1,120}$' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'target_entry_key'));
  END IF;
  IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'lines') NOT BETWEEN 1 AND 50 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines'));
  END IF;
  FOR l IN SELECT x FROM jsonb_array_elements(p -> 'lines') x LOOP
    IF jsonb_typeof(l) IS DISTINCT FROM 'object' OR length(btrim(coalesce(l ->> 'account', ''))) NOT BETWEEN 1 AND 120
       OR coalesce(l ->> 'side', '') NOT IN ('DEBIT', 'CREDIT') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines'));
    END IF;
    BEGIN
      v_amt := public.tfai_parse_minor(l ->> 'amount', v_cur);
    EXCEPTION WHEN sqlstate 'TFA01' THEN
      v_amt := NULL;
    END;
    IF v_amt IS NULL OR v_amt <= 0 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines')); END IF;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account', btrim(l ->> 'account'),
      'debit_minor', CASE WHEN l ->> 'side' = 'DEBIT' THEN v_amt ELSE 0 END,
      'credit_minor', CASE WHEN l ->> 'side' = 'CREDIT' THEN v_amt ELSE 0 END));
    IF l ->> 'side' = 'DEBIT' THEN v_dr := v_dr + v_amt; ELSE v_cr := v_cr + v_amt; END IF;
  END LOOP;
  IF v_dr <> v_cr THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'rule', 'BALANCED'));
  END IF;
  c := public.tfai_ledger_change_create(p_company, p_user, CASE WHEN it.id IS NULL THEN 'USER' ELSE 'RECONCILIATION_ITEM' END,
                                       it.id, v_key, v_date, v_cur, v_lines, v_reason);
  RETURN public.tfai_ledger_change_json(c);
END
$fn$;

CREATE FUNCTION public.tfai_ledger_change_list_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_state text := p ->> 'state';
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF v_state IS NOT NULL AND v_state NOT IN ('OPEN', 'INSTRUCTED', 'OBSERVED', 'VERIFIED_IN_LEDGER', 'MISMATCH', 'CANCELLED') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'state'));
  END IF;
  RETURN jsonb_build_object('requests', coalesce((
    SELECT jsonb_agg(public.tfai_ledger_change_json(c) ORDER BY c.created_at, c.id)
      FROM public.tfai_ledger_change_request c
     WHERE c.company_id = p_company
       AND (v_state IS NULL OR public.tfai_ledger_change_state_of(c.company_id, c.id) = v_state)), '[]'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_change_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_ledger_change_request_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_change_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_ledger_change_list_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- ledger_compare (increment C): a live request's token in an added or changed entry
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure);
  pairs text[] := ARRAY[
    $a$  v_exc uuid;
$a$,
    $a$  v_exc uuid;
  v_req uuid;  -- WP-06 D
  v_exact boolean;
$a$,
    $a$    IF v_att IS NULL THEN
$a$,
    $a$    v_req := NULL;
    v_exact := NULL;
    IF v_att IS NULL AND x.change <> 'REMOVED' THEN  -- WP-06 D (LED-008): a correction request's token in the entry
      SELECT m.request_id, m.exact INTO v_req, v_exact FROM public.tfai_ledger_change_match(p_company, sn.id, x.k) m;
    END IF;
    IF v_att IS NULL AND v_exact IS NOT TRUE THEN
$a$,
    $a$'UNEXPECTED_LEDGER_CHANGE', 'MEDIUM',$a$,
    $a$CASE WHEN v_req IS NULL THEN 'UNEXPECTED_LEDGER_CHANGE' ELSE 'CORRECTION_MISMATCH' END, 'MEDIUM',$a$,
    $a$'amount_minor', v_amount, 'currency', x.currency));$a$,
    $a$'amount_minor', v_amount, 'currency', x.currency)
                   || CASE WHEN v_req IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('request_id', v_req) END);$a$,
    $a$attestation_id, exception_id)$a$,
    $a$attestation_id, exception_id, change_request_id)$a$,
    $a$            CASE WHEN v_att IS NOT NULL THEN 'ATTESTATION' ELSE 'UNEXPECTED' END, v_att, v_exc);
$a$,
    $a$            CASE WHEN v_att IS NOT NULL THEN 'ATTESTATION' WHEN v_exact THEN 'CORRECTION_REQUEST'
                 ELSE 'UNEXPECTED' END, v_att, v_exc, v_req);
    IF v_req IS NOT NULL THEN
      PERFORM public.tfai_ledger_change_observed(p_company, p_user, v_req, v_cid, v_id, v_exact);
    END IF;
$a$];
  i int;
BEGIN
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_compare_do anchor %', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the difference: CORRECTION_REQUEST, with the request's token and state
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_difference_json(public.tfai_ledger_difference)'::regprocedure);
  v_old text := $a$    'explanation', CASE WHEN d.basis = 'ATTESTATION' THEN 'ATTESTATION'$a$;
  v_new text := $a$    'correction', (SELECT jsonb_build_object('request_id', c.id, 'token', c.token,  -- WP-06 D
                                     'state', public.tfai_ledger_change_state_of(c.company_id, c.id))
                     FROM public.tfai_ledger_change_request c
                    WHERE c.company_id = d.company_id AND c.id = d.change_request_id),
    'explanation', CASE WHEN d.basis = 'ATTESTATION' THEN 'ATTESTATION'
                        WHEN d.basis = 'CORRECTION_REQUEST' THEN 'CORRECTION_REQUEST'$a$;
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_difference_json';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;

-- the comparison's counts: the corrections
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_json(public.tfai_ledger_compare, text)'::regprocedure);
  v_old text := $a$'accepted', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ACCEPTED'))$a$;
  v_new text := $a$'accepted', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ACCEPTED'),
                 'corrected', count(*) FILTER (WHERE d.j ->> 'explanation' = 'CORRECTION_REQUEST'))$a$;
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_compare_json';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;

-- the reconciliation report (WP-05 E): its correction requests, and not COMPLETE while one is live
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_report_of(uuid, uuid, boolean)'::regprocedure);
  pairs text[] := ARRAY[
    $a$  IF v_unexpl IS NOT NULL AND v_unexpl <> 0 THEN v_reasons := v_reasons || 'UNEXPLAINED_DIFFERENCE'::text; END IF;
$a$,
    $a$  IF v_unexpl IS NOT NULL AND v_unexpl <> 0 THEN v_reasons := v_reasons || 'UNEXPLAINED_DIFFERENCE'::text; END IF;
  IF public.tfai_ledger_change_open(p_company, r.account_id, r.month) THEN  -- WP-06 D (LED-008)
    v_reasons := v_reasons || 'CORRECTION_REQUEST_OPEN'::text;
  END IF;
$a$,
    $a$'correction_requests', '[]'::jsonb, 'correction_requests_delivered_by', 'WP-06');$a$,
    $a$'correction_requests', public.tfai_ledger_change_of_month(p_company, r.account_id, r.month));$a$];
  i int;
BEGIN
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_recon_report_of anchor %', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_ledger_change_state_of(uuid, uuid),
  public.tfai_ledger_change_set(uuid, uuid, text, uuid, uuid, text, bigint),
  public.tfai_ledger_change_json(public.tfai_ledger_change_request), public.tfai_ledger_change_match(uuid, uuid, text),
  public.tfai_ledger_change_observed(uuid, bigint, uuid, uuid, uuid, boolean),
  public.tfai_ledger_change_of_month(uuid, uuid, date), public.tfai_ledger_change_open(uuid, uuid, date),
  public.tfai_ledger_change_create(uuid, bigint, text, uuid, text, date, text, jsonb, text),
  public.tfai_ledger_change_request_do(uuid, bigint, jsonb), public.tfai_ledger_change_list_do(uuid, jsonb),
  public.tfai_tool_ledger_change_request(jsonb), public.tfai_tool_ledger_change_list(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_ledger_change_request_do(uuid, bigint, jsonb),
  public.tfai_ledger_change_list_do(uuid, jsonb), public.tfai_tool_ledger_change_request(jsonb),
  public.tfai_tool_ledger_change_list(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_reference_guard() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_change_request', 'tfai_ledger_change_state'] LOOP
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
  ('ledger_change_request', 'tfai_tool_ledger_change_request', 'DENY_LEDGER_CHANGE_REQUEST', NULL, NULL, false,
   'EDIT_DRAFT', false, false, '{action,request_id,origin_item_id,target_entry_key,entry_date,currency,lines,reason}',
   'CREATE a ledger correction request: the exact entry the user is to make in the ledger (a new one, or the existing '
   || 'entry target_entry_key to change), its date, currency and balanced lines (account, side, amount), a reason and '
   || 'optionally the open reconciliation item it corrects. It returns the instructions and a memo token TFAI-<8 '
   || 'letters> to put in the entry''s memo; ledger_compare of the next export sets VERIFIED_IN_LEDGER only when the '
   || 'entry is exactly the requested one, else MISMATCH. CANCEL a request that is not verified, with a reason. '
   || 'The user makes the entry in the ledger; TaxFinanceAI does not.'),
  ('ledger_change_list', 'tfai_tool_ledger_change_list', 'DENY_LEDGER_CHANGE_LIST', NULL, NULL, true,
   'EDIT_DRAFT', false, true, '{state}',
   'The ledger correction requests of the company (optionally of one state), each with its token, instructions and '
   || 'the history of its states with the comparison that observed it.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 31;
UPDATE public.tfai_instance SET schema_head = 31;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
