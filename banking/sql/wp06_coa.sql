-- WP-06 increment B, K3: the account map from the chart of accounts (FSD 1.0 Part B FU-18 §21; LED-009, YIN-007;
-- decision TFAI-DEC-R1B-001).
--
--   account map              the company's account map is the newest CHART_OF_ACCOUNTS report (increment A): every
--                            account with code, name, type, active and GIFI code. The GIFI code of an account is the
--                            user's latest setting (coa_gifi_set, with a reason; basis USER), else the export's
--                            (basis EXPORT), else none. Settings are versions; nothing is rewritten
--   coverage                 coa_map_get: the accounts, the snapshot they come from (as-of, age, source) and the
--                            GIFI coverage: how many accounts have a GIFI code and which do not
--   account check            a proposal version may name only accounts of the map that are active (by code, by name
--                            when exactly one account has it, or as "code name"): otherwise E-ACCOUNT-UNMAPPED with
--                            the accounts named, and nothing is created (a trigger on the proposal version, so every
--                            way of creating or revising a proposal is covered). An empty account stays allowed in a
--                            draft (R0: ACCOUNT_MISSING keeps it not actionable). Posting instructions are refused the
--                            same way when an account left the map or became inactive after the proposal was made.
--                            R1B-REV-005: the check fails closed. Before the first chart-of-accounts import there is no
--                            authoritative map, so every named account is refused (E-ACCOUNT-UNMAPPED, rule
--                            NO_CHART_OF_ACCOUNTS); the chart-of-accounts import itself stays available
--   supplier documents       WP-05 supplier proposals use the map (tfai_supdoc_account_known); no map refuses
--   tools                    coa_map_get, coa_gifi_set (R1B-REV-012: a GIFI code is the user's decision, confirmed in
--                            the web app; over MCP it awaits that confirmation)
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 29.
-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_coa_gifi (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  account_code text NOT NULL CHECK (length(btrim(account_code)) BETWEEN 1 AND 120),
  version_no integer NOT NULL CHECK (version_no > 0),
  gifi_code text CHECK (gifi_code IS NULL OR gifi_code ~ '^[0-9]{4}$'),  -- NULL: the user cleared it
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  report_id uuid NOT NULL,  -- the chart of accounts the user saw
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, account_code, version_no),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_coa_gifi', 'BUSINESS_HISTORY', NULL);

ALTER TABLE public.tfai_coa_gifi ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_coa_gifi FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_coa_gifi_svc_all ON public.tfai_coa_gifi FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_coa_gifi FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_coa_gifi TO tfai_svc;
GRANT DELETE ON public.tfai_coa_gifi TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the account map: the accounts of the newest chart of accounts, with the GIFI code in effect (LED-009)
CREATE FUNCTION public.tfai_coa_map(p_company uuid)
  RETURNS TABLE (account_code text, account_name text, account_type text, active boolean, gifi_code text,
                 gifi_basis text, line_no integer, report_id uuid)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT * FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) WHERE id IS NOT NULL)
  SELECT l.account_code, l.account_name, l.account_type, l.active,
         CASE WHEN g.version_no IS NOT NULL THEN g.gifi_code ELSE l.gifi_code END,
         CASE WHEN g.version_no IS NOT NULL THEN CASE WHEN g.gifi_code IS NULL THEN NULL ELSE 'USER' END
              WHEN l.gifi_code IS NOT NULL THEN 'EXPORT' END,
         l.line_no, r.id
    FROM r JOIN public.tfai_coa_line l ON l.company_id = p_company AND l.report_id = r.id
    LEFT JOIN LATERAL (SELECT x.version_no, x.gifi_code FROM public.tfai_coa_gifi x
                        WHERE x.company_id = p_company AND x.account_code = l.account_code
                        ORDER BY x.version_no DESC LIMIT 1) g ON true
$fn$;

-- one account named by a proposal line: OK, UNMAPPED, INACTIVE, or NO_MAP before the first chart of accounts
CREATE FUNCTION public.tfai_coa_account_state(p_company uuid, p_account text) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_any boolean;
  v_active boolean;
BEGIN
  IF (public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL)).id IS NULL THEN RETURN 'NO_MAP'; END IF;
  -- by code; else by name when exactly one account has it
  SELECT true, bool_or(m.active) INTO v_any, v_active FROM public.tfai_coa_map(p_company) m
   WHERE m.account_code = btrim(p_account)
    HAVING count(*) > 0;
  IF v_any IS NULL THEN
    SELECT true, bool_or(m.active) INTO v_any, v_active FROM public.tfai_coa_map(p_company) m
     WHERE lower(m.account_name) = lower(btrim(p_account))
    HAVING count(*) = 1;
  END IF;
  -- "<code> <name>", as posting instructions show an account
  IF v_any IS NULL THEN
    SELECT true, bool_or(m.active) INTO v_any, v_active FROM public.tfai_coa_map(p_company) m
     WHERE lower(m.account_code || ' ' || m.account_name) = lower(regexp_replace(btrim(p_account), '\s+', ' ', 'g'))
    HAVING count(*) > 0;
  END IF;
  RETURN CASE WHEN v_any IS NULL THEN 'UNMAPPED' WHEN v_active THEN 'OK' ELSE 'INACTIVE' END;
END
$fn$;

-- the accounts of a proposal's lines that the map refuses: every named account when there is no map (R1B-REV-005: fail
-- closed), else those not mapped or not active (empty when all are mapped and active)
CREATE FUNCTION public.tfai_coa_refused(p_company uuid, p_lines jsonb) RETURNS text[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT left(btrim(x ->> 'account'), 60) ORDER BY left(btrim(x ->> 'account'), 60)), '{}')
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_lines) = 'array' THEN p_lines ELSE '[]'::jsonb END) x
   WHERE btrim(coalesce(x ->> 'account', '')) <> ''
     AND public.tfai_coa_account_state(p_company, x ->> 'account') IN ('UNMAPPED', 'INACTIVE', 'NO_MAP')
$fn$;

-- the refusal's detail: the accounts, and rule NO_CHART_OF_ACCOUNTS when the company has no map yet (R1B-REV-005)
CREATE FUNCTION public.tfai_coa_refusal(p_company uuid, p_accounts text[]) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('field', 'lines', 'fields', to_jsonb(p_accounts))
         || CASE WHEN (public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL)).id IS NULL
                 THEN jsonb_build_object('rule', 'NO_CHART_OF_ACCOUNTS') ELSE '{}'::jsonb END
$fn$;

-- the check itself: E-ACCOUNT-UNMAPPED naming the accounts (definer: the map is read by the K3 role whoever writes the
-- proposal; it only reads and refuses)
CREATE FUNCTION public.tfai_coa_check(p_company uuid, p_lines jsonb) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text[];
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001: only inside the verified call of that company
  v := public.tfai_coa_refused(p_company, p_lines);
  IF cardinality(v) > 0 THEN
    PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', public.tfai_coa_refusal(p_company, v));
  END IF;
END
$fn$;

-- every proposal version: the trigger (nothing is created when it refuses)
CREATE FUNCTION public.tfai_proposal_version_coa() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text[];
BEGIN
  -- not through tfai_coa_check: a proposal version is also written by the run-result core outside a verified tool
  -- call (D15 R14-B01), where tfai_call_guard refuses; the trigger only reads the map and refuses
  v := public.tfai_coa_refused(NEW.company_id, NEW.content -> 'lines');
  IF cardinality(v) > 0 THEN
    PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', public.tfai_coa_refusal(NEW.company_id, v));
  END IF;
  RETURN NEW;
END
$fn$;

-- coa_map_get: the map, its snapshot and the GIFI coverage
CREATE FUNCTION public.tfai_coa_map_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_ledger_report;
  v_accts jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  r := public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL);
  IF r.id IS NULL THEN
    RETURN jsonb_build_object('map', NULL, 'accounts', '[]'::jsonb, 'coverage', NULL,
                              'state', 'NO_CHART_OF_ACCOUNTS');
  END IF;
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'account_code', m.account_code, 'account_name', m.account_name, 'account_type', m.account_type,
           'active', m.active, 'gifi_code', m.gifi_code, 'gifi_basis', m.gifi_basis)) ORDER BY m.line_no)
    INTO v_accts FROM public.tfai_coa_map(p_company) m;
  RETURN jsonb_build_object(
    'state', 'MAPPED', 'map', public.tfai_ledger_report_json(r), 'accounts', coalesce(v_accts, '[]'::jsonb),
    'coverage', (SELECT jsonb_build_object(
                   'accounts', count(*), 'active', count(*) FILTER (WHERE m.active),
                   'with_gifi', count(*) FILTER (WHERE m.gifi_code IS NOT NULL),
                   'without_gifi', coalesce(jsonb_agg(m.account_code ORDER BY m.line_no)
                                              FILTER (WHERE m.gifi_code IS NULL), '[]'::jsonb))
                   FROM public.tfai_coa_map(p_company) m));
END
$fn$;

-- coa_gifi_set: the user's GIFI code of one account of the map, with a reason (a new version)
CREATE FUNCTION public.tfai_coa_gifi_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_code text := btrim(coalesce(p ->> 'account_code', ''));
  v_gifi text := nullif(btrim(coalesce(p ->> 'gifi_code', '')), '');
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  r public.tfai_ledger_report;
  m record;
  v_no integer;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'gifi_code' AND jsonb_typeof(p -> 'gifi_code') NOT IN ('string', 'null') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'gifi_code'));
  END IF;
  IF NOT p ? 'gifi_code' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'gifi_code')); END IF;
  IF v_gifi IS NOT NULL AND v_gifi !~ '^[0-9]{4}$' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'gifi_code'));
  END IF;
  IF length(v_reason) NOT BETWEEN 1 AND 500 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason'));
  END IF;
  r := public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL);
  IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  SELECT * INTO m FROM public.tfai_coa_map(p_company) x WHERE x.account_code = v_code;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  IF m.gifi_code IS NOT DISTINCT FROM v_gifi THEN
    RETURN jsonb_build_object('account_code', v_code, 'gifi_code', v_gifi, 'gifi_basis', m.gifi_basis,
                              'outcome', 'UNCHANGED');
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_coa_gifi
   WHERE company_id = p_company AND account_code = v_code;
  INSERT INTO public.tfai_coa_gifi (company_id, account_code, version_no, gifi_code, reason, report_id, set_by_id, set_at)
  VALUES (p_company, v_code, v_no, v_gifi, v_reason, r.id, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'COA_GIFI_SET', 'coa_account:' || v_code,
                            jsonb_build_object('version_no', v_no, 'gifi_code', v_gifi, 'previous', m.gifi_code,
                                               'report_id', r.id));
  RETURN jsonb_build_object('account_code', v_code, 'gifi_code', v_gifi, 'gifi_basis',
                            CASE WHEN v_gifi IS NOT NULL THEN 'USER' END, 'version_no', v_no, 'outcome', 'RECORDED');
END
$fn$;

-- tool wrappers
CREATE FUNCTION public.tfai_tool_coa_map_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_coa_map_get_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- R1B-REV-012: the account's GIFI code as it stands, and the map it is in
CREATE FUNCTION public.tfai_decision_subject_coa_gifi(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('account_code', p ->> 'account_code',
    'map', (SELECT jsonb_build_array(m.report_id, m.active, m.gifi_code, m.gifi_basis) FROM public.tfai_coa_map(p_company) m
             WHERE m.account_code = btrim(coalesce(p ->> 'account_code', ''))),
    'version', (SELECT max(g.version_no) FROM public.tfai_coa_gifi g
                 WHERE g.company_id = p_company AND g.account_code = btrim(coalesce(p ->> 'account_code', ''))))
$fn$;

CREATE FUNCTION public.tfai_tool_coa_gifi_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  v := public.tfai_user_act('coa_gifi_set', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_coa_gifi_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- WP-05 supplier proposals: the map; no map refuses (R1B-REV-005: the trial balance is not an account map)
CREATE OR REPLACE FUNCTION public.tfai_supdoc_account_known(p_company uuid, p_code text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_coa_account_state(p_company, p_code) = 'OK'
$fn$;

-- posting instructions: refused when an account of the proposal is no longer mapped and active
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_tool_posting_instructions(jsonb)'::regprocedure);
  v_old text := $a$  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$;
  v_new text := $a$  PERFORM public.tfai_coa_check(public.tfai_ctx_company_id(),  -- WP-06 B (LED-009)
                                (SELECT v.content -> 'lines' FROM public.tfai_proposal pr
                                   JOIN public.tfai_proposal_version v ON v.company_id = pr.company_id
                                    AND v.proposal_id = pr.id AND v.version_no = pr.current_version_no
                                  WHERE pr.id = v_id));
  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$;
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_tool_posting_instructions';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_coa_map(uuid), public.tfai_coa_account_state(uuid, text),
  public.tfai_coa_refused(uuid, jsonb), public.tfai_coa_refusal(uuid, text[]), public.tfai_coa_check(uuid, jsonb),
  public.tfai_proposal_version_coa(),
  public.tfai_coa_map_get_do(uuid, jsonb), public.tfai_coa_gifi_set_do(uuid, bigint, jsonb),
  public.tfai_tool_coa_map_get(jsonb), public.tfai_tool_coa_gifi_set(jsonb),
  public.tfai_decision_subject_coa_gifi(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_coa_map_get_do(uuid, jsonb), public.tfai_coa_gifi_set_do(uuid, bigint, jsonb),
  public.tfai_tool_coa_map_get(jsonb), public.tfai_tool_coa_gifi_set(jsonb), public.tfai_coa_check(uuid, jsonb)
  TO tfai_app;  -- the trigger function runs as its owner: no grant to the runtime login
GRANT EXECUTE ON FUNCTION public.tfai_proposal_version_coa(), public.tfai_reference_guard()
  TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;

CREATE TRIGGER tfai_proposal_version_coa BEFORE INSERT ON public.tfai_proposal_version
  FOR EACH ROW EXECUTE FUNCTION public.tfai_proposal_version_coa();
CREATE TRIGGER tfai_coa_gifi_guard BEFORE UPDATE ON public.tfai_coa_gifi
  FOR EACH ROW EXECUTE FUNCTION public.tfai_reference_guard();
CREATE TRIGGER tfai_coa_gifi_no_delete BEFORE DELETE ON public.tfai_coa_gifi
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_reference_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_proposal_version_coa(), public.tfai_reference_guard() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('coa_map_get', 'tfai_tool_coa_map_get', 'DENY_COA_MAP_GET', NULL, NULL, true,
   'IMPORT_SOURCES', false, true, '{}',
   'The account map of the company from its newest chart-of-accounts export: every account with code, name, type, '
   || 'active and GIFI code (and whether the code is the export''s or the user''s), the snapshot it comes from, and '
   || 'the GIFI coverage: how many accounts have a code and which do not.'),
  ('coa_gifi_set', 'tfai_tool_coa_gifi_set', 'DENY_COA_GIFI_SET', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{account_code,gifi_code,reason}',
   'Record the GIFI code (four digits, or null to clear it) of one account of the map, with a reason. Each record is '
   || 'a new version; the ledger''s chart of accounts is not changed. The user''s decision, confirmed in the web app '
   || '(over MCP it awaits that confirmation).');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('coa_gifi_set', 'tfai_decision_subject_coa_gifi', 'WP-06');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 29;
UPDATE public.tfai_instance SET schema_head = 29;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
