-- WP-01 CPA authorization record (FSD 1.0 FU-23, FU-35; OD-052, OD-070; SET-013, SET-014, GATE-006).
--
-- The authorization is a company record, not a control. Each record holds the signed document's source reference (a
-- registered source of the company), a reference text, the effective dates and a note; replacing a record adds a new
-- version and keeps every earlier one. No approval, activation or scope check exists, nothing waits for a record, and
-- no K3 function or tool other than the record and list tools reads the table (asserted by tests/test_wp01_cpa.py).
-- The draft tool fills the product's authorization template with the accepted company settings and the CPA values
-- the user gives; it stores nothing and needs no approval or signature step.
-- Executed by tfai_migrator; functions owned by tfai_svc.

CREATE TABLE public.tfai_cpa_authorization (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  authorization_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  document_source_id uuid NOT NULL,
  reference text NOT NULL CHECK (length(reference) BETWEEN 1 AND 120),
  effective_from date NOT NULL,
  effective_to date CHECK (effective_to IS NULL OR effective_to > effective_from),
  note text CHECK (note IS NULL OR length(note) <= 500),
  recorded_by bigint NOT NULL REFERENCES public.auth_user (id),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, authorization_id, version_no),
  FOREIGN KEY (company_id, document_source_id) REFERENCES public.tfai_source_record (company_id, id)
);
ALTER TABLE public.tfai_cpa_authorization ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_cpa_authorization FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_cpa_authorization_app_select ON public.tfai_cpa_authorization FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_cpa_authorization_app_insert ON public.tfai_cpa_authorization FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND recorded_by = (SELECT public.tfai_ctx_user_id()));
REVOKE ALL ON public.tfai_cpa_authorization FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_cpa_authorization TO tfai_app;  -- no UPDATE or DELETE: versions are history

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- One version as the tools show it
CREATE FUNCTION public.tfai_cpa_authorization_json(a public.tfai_cpa_authorization) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('authorization_id', a.authorization_id, 'version_no', a.version_no,
                            'document_source_id', a.document_source_id, 'reference', a.reference,
                            'effective_from', a.effective_from, 'effective_to', a.effective_to, 'note', a.note,
                            'recorded_by', a.recorded_by, 'recorded_at', a.recorded_at)
$fn$;

-- SET-013: register a record, or replace one (a new version from the version shown; history kept)
CREATE FUNCTION public.tfai_tool_cpa_authorization_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_id uuid;
  v_latest integer;
  r public.tfai_cpa_authorization;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM public.tfai_field_require('F-153', p->'document_source_id');
  PERFORM public.tfai_field_require('F-150', p->'reference');
  IF public.tfai_mask_digits(p->>'reference') <> p->>'reference' THEN  -- NFR-020: never an account number
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-150'));
  END IF;
  PERFORM public.tfai_field_require('F-151', p->'effective_from');
  IF p ? 'effective_to' AND p->'effective_to' <> 'null'::jsonb THEN
    PERFORM public.tfai_field_require('F-152', p->'effective_to');
    IF public.tfai_iso_date(p->>'effective_to') <= public.tfai_iso_date(p->>'effective_from') THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-152'));  -- after the effective date
    END IF;
  END IF;
  IF p ? 'note' AND p->'note' <> 'null'::jsonb THEN
    PERFORM public.tfai_field_require('F-154', p->'note');
    IF public.tfai_settings_credential(p->>'note') THEN
      PERFORM public.tfai_refuse('E-SETTINGS-CREDENTIAL', jsonb_build_object('field', 'note'));
    END IF;
    p := p || jsonb_build_object('note', public.tfai_mask_digits(p->>'note'));  -- NFR-020 (FU-3 item 5)
  END IF;
  IF p ? 'authorization_id' THEN  -- a replacement: the record must exist and the version shown must be its latest
    IF public.tfai_field_scalar(p->'authorization_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    v_id := (p->>'authorization_id')::uuid;
    SELECT max(version_no) INTO v_latest FROM public.tfai_cpa_authorization
     WHERE company_id = v_cid AND authorization_id = v_id;
    IF v_latest IS NULL THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    IF coalesce(public.tfai_field_scalar(p->'base_version_no'), '') <> v_latest::text THEN
      RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
    END IF;
  ELSE
    v_id := gen_random_uuid();
    v_latest := 0;
  END IF;
  BEGIN
    INSERT INTO public.tfai_cpa_authorization (company_id, authorization_id, version_no, document_source_id, reference,
                                               effective_from, effective_to, note, recorded_by)
    VALUES (v_cid, v_id, v_latest + 1, (p->>'document_source_id')::uuid, p->>'reference',
            public.tfai_iso_date(p->>'effective_from'), public.tfai_iso_date(p->>'effective_to'),
            nullif(p->>'note', ''), public.tfai_ctx_user_id())
    RETURNING * INTO r;
  EXCEPTION WHEN unique_violation THEN  -- a concurrent replacement of the same version
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END;
  PERFORM public.tfai_audit('CPA_AUTHORIZATION_RECORDED', 'cpa_authorization:' || v_id, jsonb_build_object(
    'version_no', r.version_no, 'document_source_id', r.document_source_id));
  RETURN public.tfai_cpa_authorization_json(r) || jsonb_build_object('replaced_version_no', nullif(v_latest, 0));
END
$fn$;

-- SET-013: every record of the company with its current version and full history. CURRENT, NOT_YET_EFFECTIVE and
-- EXPIRED are shown for the user's information only; nothing in the product reads them.
CREATE FUNCTION public.tfai_tool_cpa_authorization_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('authorizations', coalesce(jsonb_agg(x.j ORDER BY x.first_at, x.authorization_id), '[]'))
    FROM (SELECT a.authorization_id, min(a.recorded_at) AS first_at,
                 jsonb_build_object(
                   'authorization_id', a.authorization_id,
                   'current', (SELECT public.tfai_cpa_authorization_json(c) FROM public.tfai_cpa_authorization c
                                WHERE c.company_id = a.company_id AND c.authorization_id = a.authorization_id
                                ORDER BY c.version_no DESC LIMIT 1),
                   'date_state', (SELECT CASE WHEN c.effective_from > public.tfai_today() THEN 'NOT_YET_EFFECTIVE'
                                         WHEN c.effective_to IS NOT NULL AND c.effective_to <= public.tfai_today()
                                           THEN 'EXPIRED' ELSE 'CURRENT' END
                               FROM public.tfai_cpa_authorization c
                              WHERE c.company_id = a.company_id AND c.authorization_id = a.authorization_id
                              ORDER BY c.version_no DESC LIMIT 1),
                   'versions', jsonb_agg(public.tfai_cpa_authorization_json(a) ORDER BY a.version_no DESC)) AS j
            FROM public.tfai_cpa_authorization a
           WHERE a.company_id = public.tfai_ctx_company_id()
           GROUP BY a.company_id, a.authorization_id) x
$fn$;

-- SET-014: the product's authorization template (FU-23). Placeholders {{name}} are filled from the accepted company
-- settings and the CPA values the user gives; a value not yet set reads "[to be completed]".
CREATE FUNCTION public.tfai_cpa_authorization_template() RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('template_id', 'CPA_AUTHORIZATION_V1', 'version', 1, 'body', concat_ws(E'\n',
    '# Authorization of a CPA (draft)',
    '',
    'DRAFT prepared by TaxFinanceAI from the company settings (version {{settings_version_no}}). Review and complete '
    || 'it before signing. TaxFinanceAI records the signed copy as a company record only; the record grants no access '
    || 'and changes no permission in TaxFinanceAI.',
    '',
    '## Company',
    '',
    '- Legal name: {{legal_name}}',
    '- Operating name: {{operating_name}}',
    '- Business number: {{business_number}}',
    '- Corporate income tax account: {{corporate_account}}',
    '- Address: {{street}}, {{city}}, {{province}} {{postal_code}}',
    '- Fiscal year end (month-day): {{fiscal_year_end}}',
    '',
    '## CPA',
    '',
    '- Name: {{cpa_name}}',
    '- Firm: {{cpa_firm}}',
    '',
    '## Authorization',
    '',
    'The company authorizes the CPA named above to prepare and review its financial statements, working papers and '
    || 'tax returns from the records the company provides, effective from ____________ until ____________ or until '
    || 'withdrawn in writing.',
    '',
    'Signed for the company: ______________________  Date: ____________',
    '',
    'Signed by the CPA: ______________________  Date: ____________'))
$fn$;

CREATE FUNCTION public.tfai_tool_cpa_authorization_draft(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t jsonb := public.tfai_cpa_authorization_template();
  acc public.tfai_settings_version := public.tfai_settings_accepted(public.tfai_ctx_company_id());
  c jsonb;
  v jsonb;
  body text;
  k text;
BEGIN
  PERFORM public.tfai_field_require('F-155', p->'cpa_name');
  IF p ? 'cpa_firm' AND p->'cpa_firm' <> 'null'::jsonb THEN
    PERFORM public.tfai_field_require('F-156', p->'cpa_firm');
  END IF;
  c := coalesce(acc.content, '{}');
  v := jsonb_build_object(
    'settings_version_no', acc.version_no,
    'legal_name', c->'profile'->>'F-010', 'operating_name', c->'profile'->>'F-011',
    'business_number', c->'profile'->>'F-013', 'corporate_account', c->'profile'->>'F-014',
    'street', c->'profile'->>'F-017', 'city', c->'profile'->>'F-018', 'province', c->'profile'->>'F-019',
    'postal_code', c->'profile'->>'F-020',
    'fiscal_year_end', CASE WHEN c->'fiscal' ? 'F-050' AND c->'fiscal' ? 'F-051'
                            THEN lpad(c->'fiscal'->>'F-050', 2, '0') || '-' || lpad(c->'fiscal'->>'F-051', 2, '0') END,
    'cpa_name', p->>'cpa_name', 'cpa_firm', nullif(p->>'cpa_firm', ''));
  body := t->>'body';
  FOR k IN SELECT jsonb_object_keys(v) LOOP
    body := replace(body, '{{' || k || '}}', coalesce(v->>k, '[to be completed]'));
  END LOOP;
  RETURN jsonb_build_object('template_id', t->>'template_id', 'template_version', (t->>'version')::integer,
                            'template_sha256', encode(sha256(convert_to(t::text, 'UTF8')), 'hex'),
                            'settings_version_no', acc.version_no, 'values', v, 'label', 'DRAFT', 'text', body);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_cpa_authorization_json(public.tfai_cpa_authorization),
  public.tfai_tool_cpa_authorization_record(jsonb), public.tfai_tool_cpa_authorization_list(jsonb),
  public.tfai_cpa_authorization_template(), public.tfai_tool_cpa_authorization_draft(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_cpa_authorization_json(public.tfai_cpa_authorization),
  public.tfai_tool_cpa_authorization_record(jsonb), public.tfai_tool_cpa_authorization_list(jsonb),
  public.tfai_cpa_authorization_template(), public.tfai_tool_cpa_authorization_draft(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('cpa_authorization_record', 'tfai_tool_cpa_authorization_record', 'DENY_CPA_AUTHORIZATION_RECORD', NULL, NULL,
   false, 'MANAGE_SETTINGS', false, false,
   '{document_source_id,reference,effective_from,effective_to,note,authorization_id,base_version_no}',
   'Record a signed CPA authorization document of the company (a registered source) with its reference and dates, '
   || 'or replace one as a new version; a company record only, it grants or changes no permission.'),
  ('cpa_authorization_list', 'tfai_tool_cpa_authorization_list', 'DENY_CPA_AUTHORIZATION_LIST', NULL, NULL, true,
   NULL, false, true, '{}', 'CPA authorization records of the company with every version.'),
  ('cpa_authorization_draft', 'tfai_tool_cpa_authorization_draft', 'DENY_CPA_AUTHORIZATION_DRAFT', NULL, NULL, true,
   NULL, false, true, '{cpa_name,cpa_firm}',
   'A draft CPA authorization document from the product template, the accepted company settings and the CPA name and '
   || 'firm given; nothing is stored.');
