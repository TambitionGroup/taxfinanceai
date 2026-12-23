-- Reverse of wp05_match.sql: no reconciliation runs, items or decisions; match_resolve as in R0; schema head 24.
-- Refused once a reconciliation run exists (product rule 5: the schema never drops business history; only the
-- Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_recon_run) OR EXISTS (SELECT 1 FROM public.tfai_line_fx)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision WHERE tool IN ('line_fx_record', 'match_resolve')) THEN
    RAISE EXCEPTION 'E-RECON-HISTORY: reconciliation runs exist; the WP-05 increment C migration is not reversed';
  END IF;
END
$chk$;
CREATE OR REPLACE FUNCTION public.tfai_tool_match_resolve(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  mm record;
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_evidence text := btrim(coalesce(p->>'evidence', ''));
BEGIN
  PERFORM public.tfai_require('RESOLVE_MATCH_DIFFERENCE');
  SELECT * INTO mm FROM public.tfai_manual_match WHERE id = public.tfai_uuid(p->>'match_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF mm.state <> 'UNRESOLVED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF v_reason = '' THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
  IF v_evidence = '' THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_manual_match SET state = 'RESOLVED_DIFFERENCE', resolution_reason = left(v_reason, 2000),
         resolution_evidence = left(v_evidence, 2000), resolved_by = public.tfai_ctx_user_id() WHERE id = mm.id;
  UPDATE public.tfai_txn_line SET match_state = 'RESOLVED_DIFFERENCE'
   WHERE id IN (CASE WHEN mm.left_type = 'TXN_LINE' THEN mm.left_id END,
                CASE WHEN mm.right_type = 'TXN_LINE' THEN mm.right_id END);
  UPDATE public.tfai_exception SET status = 'RESOLVED', resolved_by_id = public.tfai_ctx_user_id(),
         resolution_reason = left(v_reason, 2000), resolution_evidence = left(v_evidence, 2000)
   WHERE subject_type = 'MATCH' AND subject_id = mm.id AND status = 'OPEN';
  PERFORM public.tfai_audit('MATCH_DIFFERENCE_RESOLVED', 'match:' || mm.id, jsonb_build_object('difference_minor', mm.difference_minor));
  RETURN jsonb_build_object('match_id', mm.id, 'state', 'RESOLVED_DIFFERENCE');
END
$fn$;
DROP FUNCTION public.tfai_tool_line_fx_record(jsonb), public.tfai_line_fx_record_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_line_fx(uuid, jsonb), public.tfai_decision_subject_recon_items(uuid, jsonb),
  public.tfai_recon_run_current(uuid, uuid), public.tfai_recon_material_sha(text, integer, text, jsonb, jsonb, jsonb),
  public.tfai_recon_fx(uuid, uuid, text, jsonb),
  public.tfai_tool_reconciliation_run(jsonb), public.tfai_recon_resolve_do(uuid, bigint, jsonb),
  public.tfai_recon_run_do(uuid, bigint, jsonb), public.tfai_recon_input_sha(jsonb),
  public.tfai_recon_inputs(uuid, uuid, date), public.tfai_recon_run_json(uuid, uuid), public.tfai_recon_item_json(uuid, uuid),
  public.tfai_recon_taken(uuid, uuid, date), public.tfai_recon_item_state(uuid, uuid, text),
  public.tfai_recon_latest(uuid, uuid, date), public.tfai_recon_statements(uuid, uuid),
  public.tfai_recon_rows(uuid, uuid, text, text), public.tfai_recon_ledger_signed(text, bigint, bigint),
  public.tfai_recon_refs(text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool IN ('line_fx_record', 'match_resolve');
DELETE FROM public.tfai_tool WHERE name IN ('reconciliation_run', 'line_fx_record');
UPDATE public.tfai_tool SET description = split_part(description, ' Reconciliation items (item_id', 1) WHERE name = 'match_resolve';
DROP TABLE public.tfai_recon_decision;
DROP TABLE public.tfai_recon_member;
DROP TABLE public.tfai_recon_item;
DROP TABLE public.tfai_recon_run;
DROP TABLE public.tfai_line_fx;
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('rate', 'rate_date', 'rate_source');
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_line_fx', 'tfai_recon_run', 'tfai_recon_item', 'tfai_recon_member', 'tfai_recon_decision');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 24;
UPDATE public.tfai_instance SET schema_head = 24;
