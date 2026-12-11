-- B-16 Skill v2 (FSD 0.3 FC-08.01–08.04): a version may narrow the template's data categories as well
-- as its providers and budget, so a later version can add (or remove) categories and providers and the
-- Owner sees the exact delta. Never wider than the shipped template.
-- Executed by tfai_migrator; functions owned by tfai_svc.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_tool_skill_draft(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  tpl public.tfai_skill_template;
  v_spec jsonb;
  v_prov text[];
  v_cats text[];
  v_no int;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  SELECT * INTO tpl FROM public.tfai_skill_template WHERE key = coalesce(p->>'template_key', '') AND enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01'; END IF;
  v_spec := tpl.spec;
  IF p ? 'providers' THEN
    IF jsonb_typeof(p->'providers') <> 'array' THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01'; END IF;
    v_prov := public.tfai_text_set(p->'providers');
    IF cardinality(v_prov) = 0 OR NOT v_prov <@ public.tfai_text_set(tpl.spec->'providers') THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{providers}', to_jsonb(v_prov));
  END IF;
  IF p ? 'data_categories' THEN  -- B-16: narrowing within the template, never widening beyond it
    IF jsonb_typeof(p->'data_categories') <> 'array' THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01'; END IF;
    v_cats := public.tfai_text_set(p->'data_categories');
    IF cardinality(v_cats) = 0 OR NOT v_cats <@ public.tfai_text_set(tpl.spec->'data_categories') THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{data_categories}', to_jsonb(v_cats));
  END IF;
  IF p ? 'max_calls' THEN
    IF coalesce(p->>'max_calls', '') !~ '^[0-9]{1,3}$' OR (p->>'max_calls')::int < 1
       OR (p->>'max_calls')::int > (tpl.spec#>>'{budget,max_calls}')::int THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{budget,max_calls}', to_jsonb((p->>'max_calls')::int));
  END IF;
  IF p ? 'max_items' THEN
    IF coalesce(p->>'max_items', '') !~ '^[0-9]{1,4}$' OR (p->>'max_items')::int < 1
       OR (p->>'max_items')::int > (tpl.spec#>>'{inputs,0,max_items}')::int THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{inputs,0,max_items}', to_jsonb((p->>'max_items')::int));
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_skill_version WHERE skill_key = tpl.key;
  INSERT INTO public.tfai_skill_version (company_id, template_key, skill_key, version_no, spec, spec_sha256, status, created_by)
  VALUES (public.tfai_ctx_company_id(), tpl.key, tpl.key, v_no, v_spec, encode(sha256(convert_to(v_spec::text, 'UTF8')), 'hex'),
          'DRAFT', public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('SKILL_DRAFTED', 'skill_version:' || v_id, jsonb_build_object('key', tpl.key, 'version_no', v_no));
  RETURN (SELECT jsonb_build_object('skill_version_id', id, 'skill_key', skill_key, 'version_no', version_no, 'status', status,
                                    'spec', spec, 'spec_sha256', spec_sha256) FROM public.tfai_skill_version WHERE id = v_id);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_tool_skill_draft(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_tool_skill_draft(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description =
  'Draft a company Skill version from an enabled template, optionally narrowed (providers, data categories, budget, items).'
 WHERE name = 'skill_draft';
