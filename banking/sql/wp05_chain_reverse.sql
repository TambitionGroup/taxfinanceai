-- Reverse of wp05_chain.sql: no reconciliation rules, no chain exceptions, no statement from a reading, no held
-- import; schema head 22. Refused once rules or a statement from a reading exist (product rule 5: the schema never
-- drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_recon_rules) OR EXISTS (SELECT 1 FROM public.tfai_user_decision
                                                                  WHERE tool = 'reconciliation_rules_set') OR EXISTS (SELECT 1 FROM public.tfai_statement WHERE record_id IS NOT NULL) THEN
    RAISE EXCEPTION 'E-RECON-HISTORY: reconciliation rules or statements from readings exist; the WP-05 increment A migration is not reversed';
  END IF;
END
$chk$;
CREATE OR REPLACE FUNCTION public.tfai_tool_statement_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ids uuid[];
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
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
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool = 'reconciliation_rules_set';
DELETE FROM public.tfai_tool WHERE name IN ('reconciliation_rules_set', 'reconciliation_rules_get');
UPDATE public.tfai_tool SET description = replace(description, ' A confirmed reading of a PDF bank or card statement is imported with record_id. '
                     || 'An import without a closing balance is held (INCOMPLETE_STATEMENT) and records nothing.', '')
 WHERE name = 'statement_import';
DROP TRIGGER tfai_statement_chain ON public.tfai_statement;
DROP FUNCTION public.tfai_statement_chain_check(), public.tfai_statement_chain(uuid, uuid),
  public.tfai_tool_reconciliation_rules_set(jsonb), public.tfai_tool_reconciliation_rules_get(jsonb),
  public.tfai_decision_subject_recon_rules(uuid, jsonb),
  public.tfai_statement_from_reading(jsonb), public.tfai_reading_minor(text, text),
  public.tfai_statement_reading_do(uuid, uuid), public.tfai_statement_hold_do(uuid, uuid, jsonb),
  public.tfai_recon_rules_set_do(uuid, bigint, jsonb),
  public.tfai_recon_rules_get_do(uuid), public.tfai_recon_rules_json(public.tfai_recon_rules),
  public.tfai_recon_rules_current(uuid), public.tfai_recon_raise(uuid, text, text, text, uuid, jsonb);
ALTER TABLE public.tfai_statement DROP CONSTRAINT tfai_statement_one_origin;
ALTER TABLE public.tfai_statement DROP CONSTRAINT tfai_statement_record_fk;
ALTER TABLE public.tfai_statement DROP COLUMN record_id;
ALTER TABLE public.tfai_statement ALTER COLUMN mapping_id SET NOT NULL;
DROP TABLE public.tfai_recon_rules;
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_recon_rules';
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('missing', 'overlap_from', 'overlap_to');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 22;
UPDATE public.tfai_instance SET schema_head = 22;
