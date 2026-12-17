-- WP-01 company settings rendition (FSD 1.0 FU-28, FU-4; OPS-014).
--
-- K3 builds the rendition text of the company's ACCEPTED settings version; the Owner-run Operator command
-- tfai_settings_render writes it as a Google Doc (application/vnd.google-apps.document) into the company's EXPORTS
-- root through the drive.file export writer, the read-only verifier observes it, and tfai_op_settings_rendition_commit
-- records the Doc id with the version number. A pending version produces no rendition. The Doc is an output only: no
-- function or command reads it back, so a hand edit changes nothing in K3 (the settings change only through a
-- confirmed settings version). There is no YAML settings import.
-- Executed by tfai_migrator; functions owned by tfai_svc.

CREATE TABLE public.tfai_settings_rendition (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL,
  text_sha256 text NOT NULL CHECK (text_sha256 ~ '^[0-9a-f]{64}$'),
  doc_id text NOT NULL CHECK (doc_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  doc_name text NOT NULL CHECK (length(doc_name) BETWEEN 1 AND 200),
  mime_type text NOT NULL CHECK (mime_type = 'application/vnd.google-apps.document'),
  exports_root_version integer NOT NULL,
  written_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (company_id, version_no),
  UNIQUE (doc_id),
  FOREIGN KEY (company_id, version_no) REFERENCES public.tfai_settings_version (company_id, version_no)
);
ALTER TABLE public.tfai_settings_rendition ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_settings_rendition FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_settings_rendition_app_select ON public.tfai_settings_rendition FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_settings_rendition_svc_all ON public.tfai_settings_rendition FOR ALL TO tfai_svc
  USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_settings_rendition FROM PUBLIC;
GRANT SELECT ON public.tfai_settings_rendition TO tfai_app;
GRANT SELECT, INSERT ON public.tfai_settings_rendition TO tfai_svc;  -- no UPDATE or DELETE: one row per version

-- the Operator functions read the settings versions of any company (definer rights of tfai_svc)
CREATE POLICY tfai_settings_version_svc_select ON public.tfai_settings_version FOR SELECT TO tfai_svc USING (true);
GRANT SELECT ON public.tfai_settings_version TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- One value as the rendition shows it
CREATE FUNCTION public.tfai_settings_rendition_value(v jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE jsonb_typeof(v) WHEN 'boolean' THEN CASE WHEN v::text = 'true' THEN 'Yes' ELSE 'No' END
                              WHEN 'null' THEN '(none)'
                              WHEN 'string' THEN v #>> '{}'
                              ELSE v::text END
$fn$;

-- The rendition text of one settings version: every value of the content with its field name and rule, in the
-- order of the screens, and the version number and content hash it renders.
CREATE FUNCTION public.tfai_settings_rendition_text(v public.tfai_settings_version) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH f AS (
    SELECT x.path, x.value, public.tfai_settings_rule(x.path) AS rule,
           split_part(x.path, '/', 1) AS section,
           CASE WHEN x.path LIKE 'fiscal/periods/%' THEN split_part(x.path, '/', 3)::integer END AS period,
           CASE WHEN x.path LIKE 'accounts/%' THEN split_part(x.path, '/', 2) END AS account
      FROM public.tfai_settings_flat(v.content) x),
  l AS (
    SELECT f.*, coalesce(r.spec->>'field', f.path) AS label,
           array_position(ARRAY['profile', 'tax', 'fiscal', 'accounts', 'ledger', 'skills', 'reports', 'notes'],
                          f.section) AS s_order
      FROM f LEFT JOIN public.tfai_field_rule r ON r.rule_id = f.rule)
  SELECT concat_ws(E'\n',
    'TaxFinanceAI company settings',
    'Company: ' || coalesce(v.content->'profile'->>'F-010', '(legal name not set)')
      || coalesce(' (' || (v.content->'profile'->>'F-012') || ')', ''),
    'Settings version: ' || v.version_no || ', accepted ' || to_char(v.accepted_at AT TIME ZONE 'America/Toronto',
                                                                    'YYYY-MM-DD HH24:MI') || ' (Toronto time)',
    'Content SHA-256: ' || v.content_sha256,
    'This Google Doc is a rendition of the accepted settings version above. TaxFinanceAI does not read it: an edit '
      || 'here changes nothing. Change the settings in the Settings view and confirm the new version.',
    (SELECT string_agg(block, E'\n' ORDER BY s_order)
       FROM (SELECT s_order, E'\n' || CASE section WHEN 'profile' THEN 'S02 Company profile'
                                                   WHEN 'tax' THEN 'S03 Tax registration'
                                                   WHEN 'fiscal' THEN 'S04 Fiscal periods'
                                                   WHEN 'accounts' THEN 'S05 Accounts'
                                                   WHEN 'ledger' THEN 'S08 Designated ledger'
                                                   WHEN 'skills' THEN 'Active Skills'
                                                   WHEN 'reports' THEN 'Report choices'
                                                   ELSE 'Notes' END
                    || E'\n' || string_agg(
                         '- ' || CASE WHEN period IS NOT NULL THEN 'Period ' || (period + 1) || ': '
                                      WHEN account IS NOT NULL THEN 'Account ' || account || ': ' ELSE '' END
                         || label || coalesce(' (' || rule || ')', '') || ': '
                         || public.tfai_settings_rendition_value(value),
                         E'\n' ORDER BY account NULLS FIRST, period NULLS FIRST, path) AS block
               FROM l GROUP BY section, s_order) b),
    '',
    CASE WHEN cardinality(v.unresolved) > 0
         THEN 'Unresolved fields: ' || array_to_string(v.unresolved, ', ') ELSE 'Unresolved fields: none' END)
$fn$;

-- Operator: what the render command writes for a company now (only the ACCEPTED version)
CREATE FUNCTION public.tfai_op_settings_rendition_due(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v public.tfai_settings_version;
  t text;
BEGIN
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO v FROM public.tfai_settings_version WHERE company_id = v_cid AND state = 'ACCEPTED';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('company_id', v_cid, 'version_no', NULL);
  END IF;
  t := public.tfai_settings_rendition_text(v);
  RETURN jsonb_build_object(
    'company_id', v_cid, 'version_no', v.version_no, 'content_sha256', v.content_sha256,
    'text', t, 'text_sha256', encode(sha256(convert_to(t, 'UTF8')), 'hex'),
    'name', 'TaxFinanceAI settings ' || coalesce(v.content->'profile'->>'F-012', v_cid::text) || ' v' || v.version_no,
    'exports_root', (SELECT jsonb_build_object('folder_id', d.folder_id, 'root_version', d.root_version)
                       FROM public.tfai_drive_root d WHERE d.company_id = v_cid AND d.role = 'EXPORTS'
                        AND d.valid_to IS NULL),
    'rendition', (SELECT jsonb_build_object('doc_id', r.doc_id, 'version_no', r.version_no, 'written_at', r.written_at)
                    FROM public.tfai_settings_rendition r WHERE r.company_id = v_cid AND r.version_no = v.version_no));
END
$fn$;

-- Operator: record the Doc written for a version, after the verifier observed it in the EXPORTS root
CREATE FUNCTION public.tfai_op_settings_rendition_commit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v public.tfai_settings_version;
  d public.tfai_drive_root;
  o jsonb := coalesce(p->'observed', '{}'::jsonb);
  t text;
BEGIN
  SELECT * INTO v FROM public.tfai_settings_version
   WHERE company_id = v_cid AND version_no::text = coalesce(p->>'version_no', '');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  -- H-2 §8: the writer and the verifier paths of a bound Operator operation of this company, as for an export entry
  PERFORM public.tfai_compliance_require('VERIFIER', v_cid);
  PERFORM public.tfai_op_operation_require('VERIFIER', v_cid);
  PERFORM public.tfai_compliance_require('EXPORT_WRITER', v_cid);
  PERFORM public.tfai_op_operation_require('EXPORT_WRITER', v_cid);
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());  -- the EXPORTS root stays as observed
  IF v.state = 'PENDING_CONFIRMATION' THEN  -- never: a pending version has no rendition
    RAISE EXCEPTION 'E-SETTINGS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  t := public.tfai_settings_rendition_text(v);
  IF coalesce(p->>'text_sha256', '') <> encode(sha256(convert_to(t, 'UTF8')), 'hex') THEN
    RAISE EXCEPTION 'E-RENDITION-TEXT' USING ERRCODE = 'TFA01';  -- not the text K3 builds for this version
  END IF;
  SELECT * INTO d FROM public.tfai_drive_root WHERE company_id = v_cid AND role = 'EXPORTS' AND valid_to IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-ROOT-MISSING' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'doc_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
     OR coalesce(o->>'mime_type', '') <> 'application/vnd.google-apps.document'
     OR coalesce(o->>'trashed', '') <> 'false' OR o->'parents' IS DISTINCT FROM jsonb_build_array(d.folder_id) THEN
    RAISE EXCEPTION 'E-RENDITION-OBSERVED' USING ERRCODE = 'TFA01';  -- not a Google Doc in the EXPORTS root
  END IF;
  BEGIN  -- one rendition per version: a second Doc for the same version (a rerun after an interruption) is not recorded
    INSERT INTO public.tfai_settings_rendition (company_id, version_no, text_sha256, doc_id, doc_name, mime_type,
                                               exports_root_version)
    VALUES (v_cid, v.version_no, p->>'text_sha256', p->>'doc_id', left(coalesce(p->>'doc_name', 'settings'), 200),
            o->>'mime_type', d.root_version);
  EXCEPTION WHEN unique_violation THEN
    RETURN jsonb_build_object('company_id', v_cid, 'version_no', v.version_no, 'recorded', false);
  END;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'OPERATOR', 'SETTINGS_RENDITION_WRITTEN', 'settings_version:' || v.version_no,
          jsonb_build_object('version_no', v.version_no, 'text_sha256', p->>'text_sha256'));
  RETURN jsonb_build_object('company_id', v_cid, 'version_no', v.version_no, 'recorded', true);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_settings_rendition_value(jsonb),
  public.tfai_settings_rendition_text(public.tfai_settings_version), public.tfai_op_settings_rendition_due(jsonb),
  public.tfai_op_settings_rendition_commit(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_settings_rendition_value(jsonb),
  public.tfai_settings_rendition_text(public.tfai_settings_version) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_op_settings_rendition_due(jsonb), public.tfai_op_settings_rendition_commit(jsonb)
  TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
