-- Reverse of wp03_extraction.sql: no extraction tables, tools or value guards; the R0 workpaper source check and
-- proposal content as before; schema head 10. Refused while any extraction record exists (product rule 5: the
-- schema never drops business history; only the Owner's reset clears a company, after its verified backup).
SET LOCAL ROLE tfai_svc;  -- forced RLS: the extraction tables are visible to the K3 role only
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_extraction_record) THEN
    RAISE EXCEPTION 'E-EXTRACTION-HISTORY: extraction records exist; the WP-03 migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name IN ('extraction_submit', 'extraction_confirm', 'extraction_get');
DROP TRIGGER tfai_workpaper_line_value_guard ON public.tfai_workpaper_line;
DROP TRIGGER tfai_proposal_version_value_guard ON public.tfai_proposal_version;
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_wp_source_exists(p_type text, p_id uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_type
    WHEN 'SOURCE' THEN EXISTS (SELECT 1 FROM public.tfai_source_record WHERE id = p_id)
    WHEN 'TXN_LINE' THEN EXISTS (SELECT 1 FROM public.tfai_txn_line WHERE id = p_id)
    WHEN 'MANUAL_RECORD' THEN EXISTS (SELECT 1 FROM public.tfai_manual_record WHERE id = p_id)
    WHEN 'PROPOSAL' THEN EXISTS (SELECT 1 FROM public.tfai_proposal WHERE id = p_id)
    ELSE false END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_content_from_input(p jsonb, p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  out_lines jsonb := '[]'::jsonb;
  v_date date;
BEGIN
  IF jsonb_typeof(p) <> 'object' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  BEGIN
    v_date := (p->>'entry_date')::date;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END;
  IF v_date IS NULL THEN RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'lines' AND jsonb_typeof(p->'lines') <> 'array' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) LOOP
    IF coalesce(x->>'side', '') NOT IN ('DEBIT', 'CREDIT') THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
    out_lines := out_lines || jsonb_build_object(
      'account', left(btrim(coalesce(x->>'account', '')), 60), 'side', x->>'side',
      'amount_minor', abs(public.tfai_parse_minor(x->>'amount', coalesce(x->>'currency', ''))),
      'currency', x->>'currency', 'tax_code', left(coalesce(x->>'tax_code', ''), 30));
  END LOOP;
  IF p ? 'source_ids' AND jsonb_typeof(p->'source_ids') <> 'array' THEN RAISE EXCEPTION 'E-INPUT-CONTENT' USING ERRCODE = 'TFA01'; END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'source_ids', '[]'::jsonb)) LOOP
    PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(x #>> '{}');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  END LOOP;
  RETURN jsonb_build_object('entry_date', v_date, 'memo', left(public.tfai_mask_digits(coalesce(p->>'memo', '')), 500),
                            'lines', out_lines, 'source_ids', coalesce(p->'source_ids', '[]'::jsonb),
                            'unpaid_evidence_source_id', p->'unpaid_evidence_source_id');
END
$fn$;

DROP FUNCTION public.tfai_tool_extraction_submit(jsonb), public.tfai_tool_extraction_confirm(jsonb),
  public.tfai_tool_extraction_get(jsonb), public.tfai_extraction_get_do(uuid, jsonb),
  public.tfai_extraction_confirm_do(uuid, bigint, jsonb), public.tfai_extraction_submit_do(uuid, bigint, jsonb),
  public.tfai_extraction_json(uuid), public.tfai_extract_opt(jsonb, text, text, text),
  public.tfai_extract_binding(uuid, uuid, text, text, text, text), public.tfai_extract_validate(text, text, jsonb),
  public.tfai_extract_locator(jsonb), public.tfai_extract_key_type(text), public.tfai_extract_field_rule(text);
RESET ROLE;
DROP TABLE public.tfai_extracted_value;
DROP TABLE public.tfai_extraction_record;
REVOKE SELECT ON public.tfai_currency FROM tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_workpaper_line_value_guard(), public.tfai_proposal_version_value_guard(),
  public.tfai_extracted_value_guard(), public.tfai_extracted_value_insert(), public.tfai_extraction_record_guard(),
  public.tfai_value_usable_in(uuid, uuid), public.tfai_values_sha256(jsonb), public.tfai_value_exists(uuid),
  public.tfai_value_usable(uuid), public.tfai_mask_keys_deep(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_extraction_record', 'tfai_extracted_value');
DELETE FROM public.tfai_evidence_ref_key WHERE key = 'record_id';
ALTER TABLE public.tfai_workpaper_line DROP CONSTRAINT tfai_workpaper_line_source_type_check;
ALTER TABLE public.tfai_workpaper_line ADD CONSTRAINT tfai_workpaper_line_source_type_check
  CHECK (source_type IN ('SOURCE', 'TXN_LINE', 'MANUAL_RECORD', 'PROPOSAL'));
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 10;
UPDATE public.tfai_instance SET schema_head = 10;
