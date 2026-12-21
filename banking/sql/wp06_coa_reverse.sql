-- Reverse of wp06_coa.sql: no account map; schema head 28. Refused once a GIFI code was set by the user (product rule
-- 5: the schema never drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_coa_gifi) THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: GIFI codes set by the user exist; the WP-06 increment B migration is not reversed';
  END IF;
END
$chk$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_tool_posting_instructions(jsonb)'::regprocedure);
  v_new text := $a$  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$;
  v_old text := $a$  PERFORM public.tfai_coa_check(public.tfai_ctx_company_id(),  -- WP-06 B (LED-009)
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
CREATE OR REPLACE FUNCTION public.tfai_supdoc_account_known(p_company uuid, p_code text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((
    SELECT EXISTS (SELECT 1 FROM public.tfai_ledger_report_line ln
                    WHERE ln.company_id = r.company_id AND ln.report_id = r.id AND btrim(ln.account_code) = p_code)
      FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'TRIAL_BALANCE'
     ORDER BY r.as_of DESC, r.seq DESC LIMIT 1), false)
$fn$;
RESET ROLE;
DROP TRIGGER tfai_proposal_version_coa ON public.tfai_proposal_version;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_tool_coa_gifi_set(jsonb), public.tfai_tool_coa_map_get(jsonb),
  public.tfai_coa_gifi_set_do(uuid, bigint, jsonb), public.tfai_coa_map_get_do(uuid, jsonb),
  public.tfai_proposal_version_coa(), public.tfai_coa_check(uuid, jsonb), public.tfai_coa_refusal(uuid, text[]),
  public.tfai_coa_refused(uuid, jsonb),
  public.tfai_coa_account_state(uuid, text), public.tfai_coa_map(uuid), public.tfai_decision_subject_coa_gifi(uuid, jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool = 'coa_gifi_set';  -- R1B-REV-012
DELETE FROM public.tfai_tool WHERE name IN ('coa_map_get', 'coa_gifi_set');
DROP TABLE public.tfai_coa_gifi;
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_coa_gifi';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 28;
UPDATE public.tfai_instance SET schema_head = 28;
