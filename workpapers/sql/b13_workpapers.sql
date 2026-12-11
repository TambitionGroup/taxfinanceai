-- B-13 workpapers (FSD 0.3 FC-07.01–07.05) as Architecture H-1 tables and tool functions.
-- Not financially posting: RLS, immutable lines (status only through a CPA conclusion), source check.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

CREATE TABLE public.tfai_product_template (
  id text PRIMARY KEY CHECK (id ~ '^[A-Z][A-Z0-9_]{2,40}$'),
  kind text NOT NULL CHECK (kind IN ('WORKPAPER')),
  version integer NOT NULL CHECK (version > 0),
  spec jsonb NOT NULL,
  sha256 text NOT NULL CHECK (sha256 = encode(sha256(convert_to(spec::text, 'UTF8')), 'hex')),
  enabled boolean NOT NULL
);
REVOKE ALL ON public.tfai_product_template FROM PUBLIC;
GRANT SELECT ON public.tfai_product_template TO tfai_app, tfai_svc;
INSERT INTO public.tfai_product_template (id, kind, version, spec, sha256, enabled)
SELECT i, 'WORKPAPER', 1, s, encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), e FROM (VALUES
  ('GENERIC_DRAFT_V1', '{"id": "GENERIC_DRAFT_V1", "purpose": "Generic draft workpaper: categorized lines, each linked to a source or flagged as an assumption, for CPA review.", "line_fields": ["category", "description", "amount", "currency", "source", "assumption", "tax_status"], "label": "DRAFT"}'::jsonb, true),
  ('ONTARIO_CCPC_T2_V1', '{"id": "ONTARIO_CCPC_T2_V1", "purpose": "Domain template: disabled in the MVP."}'::jsonb, false),
  ('HST_RETURN_V1', '{"id": "HST_RETURN_V1", "purpose": "Domain template: disabled in the MVP."}'::jsonb, false)) t(i, s, e);

CREATE TABLE public.tfai_template_activation (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  template_id text NOT NULL REFERENCES public.tfai_product_template (id),
  template_sha256 text NOT NULL,
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, template_id, template_sha256)
);
CREATE TABLE public.tfai_workpaper (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  template_id text NOT NULL,
  template_sha256 text NOT NULL,
  profile_version_no integer NOT NULL,
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  period_start date NOT NULL,
  period_end date NOT NULL,
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, template_id, template_sha256)
    REFERENCES public.tfai_template_activation (company_id, template_id, template_sha256),
  FOREIGN KEY (company_id, profile_version_no) REFERENCES public.tfai_profile_version (company_id, version_no),
  CHECK (period_start <= period_end)
);
CREATE TABLE public.tfai_workpaper_line (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  workpaper_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  category text NOT NULL CHECK (length(category) BETWEEN 1 AND 80),
  description text NOT NULL CHECK (length(description) <= 500),
  amount_minor bigint NOT NULL CHECK (abs(amount_minor) <= 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  source_type text CHECK (source_type IN ('SOURCE', 'TXN_LINE', 'MANUAL_RECORD', 'PROPOSAL')),
  source_id uuid,
  is_assumption boolean NOT NULL DEFAULT false,
  assumption_text text NOT NULL DEFAULT '' CHECK (length(assumption_text) <= 1000),
  tax_status text NOT NULL DEFAULT 'DRAFT' CHECK (tax_status IN ('DRAFT', 'CPA_CONFIRMATION_REQUIRED', 'CPA_CONFIRMED')),
  supersedes_id uuid,
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, workpaper_id, line_no),
  FOREIGN KEY (company_id, workpaper_id) REFERENCES public.tfai_workpaper (company_id, id),
  FOREIGN KEY (company_id, supersedes_id) REFERENCES public.tfai_workpaper_line (company_id, id),
  CHECK ((source_type IS NULL) = (source_id IS NULL)),
  CHECK (source_id IS NOT NULL OR is_assumption),                      -- E-WP-UNSOURCED
  CHECK (is_assumption = (assumption_text <> ''))
);
CREATE UNIQUE INDEX tfai_workpaper_line_one_successor ON public.tfai_workpaper_line (company_id, supersedes_id)
  WHERE supersedes_id IS NOT NULL;
CREATE TABLE public.tfai_cpa_conclusion (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  line_id uuid NOT NULL,
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  note text NOT NULL CHECK (length(note) BETWEEN 1 AND 2000),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_workpaper_line (company_id, id)
);

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_template_activation', 'tfai_workpaper', 'tfai_workpaper_line', 'tfai_cpa_conclusion'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_workpaper', 'tfai_workpaper_line'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
  END LOOP;
END
$do$;
CREATE POLICY tfai_template_activation_app_insert ON public.tfai_template_activation FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
CREATE POLICY tfai_cpa_conclusion_app_insert ON public.tfai_cpa_conclusion FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'CPA'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
CREATE POLICY tfai_workpaper_line_app_update ON public.tfai_workpaper_line FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
GRANT UPDATE (tax_status) ON public.tfai_workpaper_line TO tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the line's source exists in the same company (polymorphic reference)
CREATE FUNCTION public.tfai_wp_source_exists(p_type text, p_id uuid) RETURNS boolean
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

CREATE FUNCTION public.tfai_wp_current(p_line uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT NOT EXISTS (SELECT 1 FROM public.tfai_workpaper_line WHERE supersedes_id = p_line)
$fn$;

CREATE FUNCTION public.tfai_wp_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT', 'title', w.title, 'template_id', w.template_id,
    'template_sha256', w.template_sha256, 'profile_version_no', w.profile_version_no,
    'stale', w.profile_version_no < coalesce((public.tfai_profile_current(w.company_id)).version_no, 0),
    'period_start', w.period_start, 'period_end', w.period_end, 'created_by', w.created_by, 'created_at', w.created_at,
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', l.id, 'line_no', l.line_no, 'category', l.category,
                'description', l.description, 'amount_minor', l.amount_minor, 'currency', l.currency,
                'source_type', l.source_type, 'source_id', l.source_id, 'is_assumption', l.is_assumption,
                'assumption_text', l.assumption_text, 'tax_status', l.tax_status, 'supersedes_id', l.supersedes_id,
                'conclusions', (SELECT coalesce(jsonb_agg(jsonb_build_object('actor_id', c.actor_id, 'note', c.note, 'at', c.at)
                                  ORDER BY c.at), '[]') FROM public.tfai_cpa_conclusion c WHERE c.line_id = l.id))
                ORDER BY l.line_no), '[]')
                FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)))
    FROM public.tfai_workpaper w WHERE w.id = p_id
$fn$;

-- spreadsheet-safe CSV cell (quoted; formula prefixes neutralized)
CREATE FUNCTION public.tfai_csv_cell(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT '"' || replace(CASE WHEN coalesce(p, '') ~ '^[=+\-@\t\r]' THEN '''' || p ELSE coalesce(p, '') END, '"', '""') || '"'
$fn$;

CREATE FUNCTION public.tfai_md_cell(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT replace(replace(replace(coalesce(p, ''), '\', '\\'), '|', '\|'), E'\n', ' ')
$fn$;

-- ---------------------------------------------------------------- tools
CREATE FUNCTION public.tfai_tool_workpaper_template_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('templates', coalesce(jsonb_agg(jsonb_build_object('template_id', t.id, 'kind', t.kind,
           'version', t.version, 'sha256', t.sha256, 'enabled', t.enabled, 'spec', t.spec,
           'activated', EXISTS (SELECT 1 FROM public.tfai_template_activation a WHERE a.template_id = t.id
                                  AND a.template_sha256 = t.sha256)) ORDER BY t.enabled DESC, t.id), '[]'))
    FROM public.tfai_product_template t
$fn$;

-- FC-07.02 Owner activation bound to the template hash shown
CREATE FUNCTION public.tfai_tool_workpaper_template_activate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_product_template;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  SELECT * INTO t FROM public.tfai_product_template WHERE id = coalesce(p->>'template_id', '');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT t.enabled THEN RAISE EXCEPTION 'E-TEMPLATE-DISABLED' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'template_sha256', '') <> t.sha256 THEN RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_template_activation (company_id, template_id, template_sha256, actor_id)
  VALUES (public.tfai_ctx_company_id(), t.id, t.sha256, public.tfai_ctx_user_id()) ON CONFLICT DO NOTHING;
  PERFORM public.tfai_audit('TEMPLATE_ACTIVATED', 'template:' || t.id, jsonb_build_object('sha256', t.sha256));
  RETURN jsonb_build_object('template_id', t.id, 'template_sha256', t.sha256, 'activated', true);
END
$fn$;

CREATE FUNCTION public.tfai_tool_workpaper_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_product_template;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
  v_start date;
  v_end date;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  SELECT * INTO t FROM public.tfai_product_template WHERE id = coalesce(p->>'template_id', '');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT t.enabled THEN RAISE EXCEPTION 'E-TEMPLATE-DISABLED' USING ERRCODE = 'TFA01'; END IF;
  PERFORM 1 FROM public.tfai_template_activation WHERE template_id = t.id AND template_sha256 = t.sha256;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-TEMPLATE-INACTIVE' USING ERRCODE = 'TFA01'; END IF;
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  BEGIN
    v_start := (p->>'period_start')::date;
    v_end := (p->>'period_end')::date;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END;
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end THEN RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01'; END IF;
  IF btrim(coalesce(p->>'title', '')) = '' THEN RAISE EXCEPTION 'E-INPUT-TITLE' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_workpaper (company_id, template_id, template_sha256, profile_version_no, title, period_start,
                                     period_end, created_by)
  VALUES (public.tfai_ctx_company_id(), t.id, t.sha256, prof.version_no, left(btrim(p->>'title'), 200), v_start, v_end,
          public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('WORKPAPER_CREATED', 'workpaper:' || v_id, jsonb_build_object('template_id', t.id));
  RETURN public.tfai_wp_json(v_id);
END
$fn$;

-- FC-07.03 source-linked or ASSUMPTION lines; an edit is a superseding line with a reset status
CREATE FUNCTION public.tfai_tool_workpaper_line_add(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  w public.tfai_workpaper;
  v_src uuid := public.tfai_uuid(p->>'source_id');
  v_type text := p->>'source_type';
  v_assume text := left(btrim(coalesce(p->>'assumption_text', '')), 1000);
  v_old uuid := public.tfai_uuid(p->>'supersedes_line_id');
  v_status text := coalesce(p->>'tax_status', 'DRAFT');
  v_cur text := upper(coalesce(p->>'currency', ''));
  v_no int;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  SELECT * INTO w FROM public.tfai_workpaper WHERE id = public.tfai_uuid(p->>'workpaper_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-workpaper:' || w.id, 0));  -- line numbers and successors
  IF v_type IS NULL AND v_assume = '' THEN RAISE EXCEPTION 'E-WP-UNSOURCED' USING ERRCODE = 'TFA01'; END IF;
  IF v_type IS NOT NULL AND (v_src IS NULL OR NOT public.tfai_wp_source_exists(v_type, v_src)) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_status NOT IN ('DRAFT', 'CPA_CONFIRMATION_REQUIRED') THEN RAISE EXCEPTION 'E-INPUT-STATUS' USING ERRCODE = 'TFA01'; END IF;
  IF btrim(coalesce(p->>'category', '')) = '' THEN RAISE EXCEPTION 'E-INPUT-CATEGORY' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'supersedes_line_id' THEN
    PERFORM 1 FROM public.tfai_workpaper_line WHERE id = v_old AND workpaper_id = w.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF NOT public.tfai_wp_current(v_old) THEN RAISE EXCEPTION 'E-WP-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  SELECT coalesce(max(line_no), 0) + 1 INTO v_no FROM public.tfai_workpaper_line WHERE workpaper_id = w.id;
  INSERT INTO public.tfai_workpaper_line (company_id, workpaper_id, line_no, category, description, amount_minor, currency,
                                          source_type, source_id, is_assumption, assumption_text, tax_status, supersedes_id,
                                          created_by)
  VALUES (w.company_id, w.id, v_no, left(btrim(p->>'category'), 80),
          left(public.tfai_mask_digits(btrim(coalesce(p->>'description', ''))), 500),
          public.tfai_parse_minor(p->>'amount', v_cur), v_cur, v_type, CASE WHEN v_type IS NOT NULL THEN v_src END,
          v_assume <> '', v_assume, v_status, v_old, public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('WORKPAPER_LINE_ADDED', 'workpaper:' || w.id,
                            jsonb_build_object('line_id', v_id, 'supersedes', v_old, 'assumption', v_assume <> ''));
  RETURN jsonb_build_object('line_id', v_id, 'line_no', v_no, 'tax_status', v_status);
END
$fn$;

-- FC-07.04 CPA conclusion; grants no Owner authority
CREATE FUNCTION public.tfai_tool_workpaper_conclude(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_workpaper_line;
  v_note text := btrim(coalesce(p->>'note', ''));
BEGIN
  PERFORM public.tfai_require('RECORD_CPA_CONCLUSION');
  SELECT * INTO l FROM public.tfai_workpaper_line WHERE id = public.tfai_uuid(p->>'line_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT public.tfai_wp_current(l.id) THEN RAISE EXCEPTION 'E-WP-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  IF v_note = '' OR length(v_note) > 2000 THEN RAISE EXCEPTION 'E-INPUT-NOTE' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_cpa_conclusion (company_id, line_id, actor_id, note)
  VALUES (l.company_id, l.id, public.tfai_ctx_user_id(), v_note);
  UPDATE public.tfai_workpaper_line SET tax_status = 'CPA_CONFIRMED' WHERE id = l.id AND tax_status <> 'CPA_CONFIRMED';
  PERFORM public.tfai_audit('CPA_CONCLUSION_RECORDED', 'workpaper:' || l.workpaper_id, jsonb_build_object('line_id', l.id));
  RETURN jsonb_build_object('line_id', l.id, 'tax_status', 'CPA_CONFIRMED');
END
$fn$;

CREATE FUNCTION public.tfai_tool_workpaper_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_wp_json(public.tfai_uuid(p->>'workpaper_id'));
BEGIN
  IF v IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_tool_workpaper_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('workpapers', coalesce(jsonb_agg(jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT',
           'title', w.title, 'template_id', w.template_id, 'period_start', w.period_start, 'period_end', w.period_end,
           'stale', w.profile_version_no < coalesce((public.tfai_profile_current(w.company_id)).version_no, 0))
           ORDER BY w.created_at DESC), '[]'))
    FROM public.tfai_workpaper w
$fn$;

-- FC-07.05 draft export: CSV + Markdown text for the current company only; never a stored file
CREATE FUNCTION public.tfai_tool_workpaper_export(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  w public.tfai_workpaper;
  c public.tfai_company;
  v_cur int;
  v_md text;
  v_csv text;
BEGIN
  PERFORM public.tfai_require('DRAFT_EXPORT');
  SELECT * INTO w FROM public.tfai_workpaper WHERE id = public.tfai_uuid(p->>'workpaper_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;
  v_cur := (public.tfai_profile_current(w.company_id)).version_no;
  v_md := '# DRAFT — ' || public.tfai_md_cell(w.title) || E'\n\n**DRAFT — NOT FILED — NOT TAX ADVICE**\n\n'
    || 'Company: ' || public.tfai_md_cell(c.legal_name) || ' (' || c.id || E')\n\n'
    || 'Template: ' || w.template_id || ' (' || w.template_sha256 || E')\n\n'
    || 'Profile version: ' || w.profile_version_no
    || CASE WHEN w.profile_version_no < v_cur THEN ' — STALE: current profile version is ' || v_cur ELSE '' END || E'\n\n'
    || 'Period: ' || w.period_start || ' to ' || w.period_end || E'\n\n## Lines\n\n'
    || E'| # | Category | Description | Amount (minor) | Currency | Source | Tax status |\n|---|---|---|---|---|---|---|\n'
    || coalesce((SELECT string_agg('| ' || l.line_no || ' | ' || public.tfai_md_cell(l.category) || ' | '
         || public.tfai_md_cell(l.description) || ' | ' || l.amount_minor || ' | ' || l.currency || ' | '
         || CASE WHEN l.source_id IS NOT NULL THEN l.source_type || ' ' || l.source_id ELSE 'ASSUMPTION' END || ' | '
         || l.tax_status || ' |', E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)), '')
    || E'\n\n## Assumptions\n\n'
    || coalesce((SELECT string_agg('- Line ' || l.line_no || ': ' || public.tfai_md_cell(l.assumption_text), E'\n'
         ORDER BY l.line_no) FROM public.tfai_workpaper_line l
         WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id) AND l.is_assumption), '- None')
    || E'\n\n## Unresolved\n\n'
    || coalesce((SELECT string_agg('- Line ' || l.line_no || ': ' || l.tax_status, E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l
         WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id) AND l.tax_status <> 'CPA_CONFIRMED'), '- None')
    || E'\n';
  v_csv := E'label,line_no,category,description,amount_minor,currency,source_type,source_id,is_assumption,assumption_text,tax_status\n'
    || coalesce((SELECT string_agg(concat_ws(',', '"DRAFT"', l.line_no, public.tfai_csv_cell(l.category),
         public.tfai_csv_cell(l.description), l.amount_minor, l.currency, public.tfai_csv_cell(l.source_type),
         public.tfai_csv_cell(l.source_id::text), l.is_assumption, public.tfai_csv_cell(l.assumption_text), l.tax_status),
         E'\n' ORDER BY l.line_no)
         FROM public.tfai_workpaper_line l WHERE l.workpaper_id = w.id AND public.tfai_wp_current(l.id)), '') || E'\n';
  RETURN jsonb_build_object('workpaper_id', w.id, 'label', 'DRAFT', 'stale', w.profile_version_no < v_cur,
                            'markdown', v_md, 'csv', v_csv);
END
$fn$;

-- ---------------------------------------------------------------- guards
CREATE FUNCTION public.tfai_workpaper_line_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.source_id IS NOT NULL AND NOT public.tfai_wp_source_exists(NEW.source_type, NEW.source_id) THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.tax_status = 'CPA_CONFIRMED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
    RETURN NEW;
  END IF;
  IF NEW.tax_status <> OLD.tax_status AND NOT (NEW.tax_status = 'CPA_CONFIRMED' AND public.tfai_wp_current(NEW.id)
       AND EXISTS (SELECT 1 FROM public.tfai_cpa_conclusion c WHERE c.company_id = NEW.company_id AND c.line_id = NEW.id)) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- status only through a CPA conclusion
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_wp_source_exists', 'tfai_wp_current', 'tfai_wp_json', 'tfai_csv_cell', 'tfai_md_cell',
                'tfai_tool_workpaper_template_list', 'tfai_tool_workpaper_template_activate', 'tfai_tool_workpaper_create',
                'tfai_tool_workpaper_line_add', 'tfai_tool_workpaper_conclude', 'tfai_tool_workpaper_get',
                'tfai_tool_workpaper_list', 'tfai_tool_workpaper_export') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_workpaper_line_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_workpaper_line_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_workpaper_line_guard BEFORE INSERT OR UPDATE ON public.tfai_workpaper_line
  FOR EACH ROW EXECUTE FUNCTION public.tfai_workpaper_line_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_workpaper_line_guard() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('workpaper_template_list', 'tfai_tool_workpaper_template_list', 'DENY_WORKPAPER_READ', NULL, NULL, true, NULL,
   'Shipped workpaper templates with hash, enabled flag and this company''s activation.'),
  ('workpaper_template_activate', 'tfai_tool_workpaper_template_activate', 'DENY_TEMPLATE_ACTIVATE', NULL, NULL, false,
   'MANAGE_SETTINGS', 'Owner: activate an enabled template, bound to the hash shown (domain templates are disabled).'),
  ('workpaper_create', 'tfai_tool_workpaper_create', 'DENY_WORKPAPER_CREATE', NULL, NULL, false, 'EDIT_DRAFT',
   'Create a DRAFT workpaper from an activated template for a period.'),
  ('workpaper_line_add', 'tfai_tool_workpaper_line_add', 'DENY_WORKPAPER_EDIT', 'workpaper', 'workpaper_id', false,
   'EDIT_DRAFT', 'Add a source-linked or ASSUMPTION line; an edit supersedes the earlier line and resets its status.'),
  ('workpaper_conclude', 'tfai_tool_workpaper_conclude', 'DENY_CPA_CONCLUSION', 'workpaper_line', 'line_id', false,
   'RECORD_CPA_CONCLUSION', 'CPA: record a professional conclusion on a line (CPA_CONFIRMED); grants no Owner authority.'),
  ('workpaper_get', 'tfai_tool_workpaper_get', 'DENY_WORKPAPER_READ', 'workpaper', 'workpaper_id', true, NULL,
   'A workpaper with its current lines, conclusions and stale flag.'),
  ('workpaper_list', 'tfai_tool_workpaper_list', 'DENY_WORKPAPER_READ', NULL, NULL, true, NULL, 'Workpapers of the company.'),
  ('workpaper_export', 'tfai_tool_workpaper_export', 'DENY_DRAFT_EXPORT', 'workpaper', 'workpaper_id', true, 'DRAFT_EXPORT',
   'DRAFT Markdown and CSV of one workpaper: template, profile version, sources, assumptions, unresolved items.');
