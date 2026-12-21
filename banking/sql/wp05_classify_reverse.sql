-- Reverse of wp05_classify.sql: no classification rules, no line classes, the worklist without its classification
-- part; schema head 23. Refused once classification rules or line classes exist (product rule 5: the schema never
-- drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_class_rules) OR EXISTS (SELECT 1 FROM public.tfai_line_class)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision WHERE tool IN ('classification_rule_set', 'line_classify')) THEN
    RAISE EXCEPTION 'E-RECON-HISTORY: classification rules or line classes exist; the WP-05 increment B migration is not reversed';
  END IF;
END
$chk$;
CREATE OR REPLACE FUNCTION public.tfai_tool_worklist(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_r0_worklist(p) || public.tfai_exc_worklist(public.tfai_ctx_company_id())  -- WP-03 FU-21
    || jsonb_build_object('settings', (
    SELECT jsonb_build_object(
      'accepted_version_no', a.version_no,
      'pending_version_no', (SELECT s.version_no FROM public.tfai_settings_version s
                              WHERE s.company_id = public.tfai_ctx_company_id() AND s.state = 'PENDING_CONFIRMATION'),
      'unresolved', to_jsonb(coalesce(a.unresolved, '{}')),
      'unconfirmed', (SELECT coalesce(jsonb_agg(f.path ORDER BY f.path), '[]') FROM public.tfai_settings_flat(a.content) f
                       WHERE coalesce(a.provenance->f.path->>'state', 'ENTERED') = 'ENTERED'),
      'records_arrangement_required', coalesce(public.tfai_settings_records_arrangement(a.content), false))
      FROM (SELECT (public.tfai_settings_accepted(public.tfai_ctx_company_id())).*) a))
$fn$;
DROP FUNCTION public.tfai_tool_line_class_history(jsonb), public.tfai_tool_line_classify(jsonb),
  public.tfai_tool_classification_rules_get(jsonb), public.tfai_tool_classification_rule_set(jsonb),
  public.tfai_class_worklist(uuid), public.tfai_line_class_history_do(uuid, uuid),
  public.tfai_line_classify_do(uuid, bigint, jsonb), public.tfai_line_class_apply(uuid, bigint, uuid),
  public.tfai_line_class_target(uuid, uuid, public.tfai_class_rules), public.tfai_line_class_json(public.tfai_line_class),
  public.tfai_class_rules_set_do(uuid, bigint, jsonb), public.tfai_class_rules_get_do(uuid),
  public.tfai_class_rules_current(uuid), public.tfai_line_out(text, text),
  public.tfai_decision_subject_class_rules(uuid, jsonb), public.tfai_decision_subject_line_class(uuid, jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool IN ('classification_rule_set', 'line_classify');
DELETE FROM public.tfai_tool WHERE name IN ('classification_rule_set', 'classification_rules_get', 'line_classify',
                                            'line_class_history');
DROP TABLE public.tfai_line_class;
DROP TABLE public.tfai_class_rules;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_class_rules', 'tfai_line_class');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 23;
UPDATE public.tfai_instance SET schema_head = 23;
