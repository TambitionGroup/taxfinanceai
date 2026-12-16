-- WP-01 company settings (FSD 1.0 FU-4, FU-28, FU-35; SET-004, SET-005, SET-006, SET-008, GATE-006, NFR-017).
--
-- A settings version holds the whole company settings content, keyed by field rule IDs in sections: profile (S02),
-- tax (S03), fiscal (S04: year end, first intake year, period history), accounts (S05 company sources), ledger (S08),
-- skills and reports (SET-008 lists, kept by their own confirming tools) and notes (non-material, F-029).
-- States: PENDING_CONFIRMATION, ACCEPTED, SUPERSEDED (nothing is deleted). Materiality is computed against the
-- ACCEPTED version; the first version is always pending; at most one pending version; a stale base gives
-- E-SETTINGS-STALE. Acceptance applies the version to the R0 consumers in the same transaction: the R0 profile
-- (tfai_profile_version, through tfai_profile_write, which keeps the R0 re-confirmation of approved proposals), the
-- ledger designation (the R0 designation function) and the accounts.
-- Control model: the one user confirms a version (settings_confirm, bound to its number and content hash); there is
-- no second approver and no approval level (CORE-015, SET-001). Versions are superseded, never removed (NFR-013 (a)).
-- Value provenance per path: ENTERED (default), USER_CONFIRMED (the user's confirmation), SOURCE_VERIFIED and
-- CPA_CONFIRMED (the value found in the verified extracted text of a registered source the user marked VERIFIED, with
-- the document reference; the WP-03 extraction records add the per-value match). E-SETTING-UNCONFIRMED guards
-- computations that need a confirmed value.
-- Executed by tfai_migrator; functions owned by tfai_svc.

CREATE TABLE public.tfai_settings_version (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no > 0),
  state text NOT NULL CHECK (state IN ('PENDING_CONFIRMATION', 'ACCEPTED', 'SUPERSEDED')),
  base_version_no integer,  -- the latest version it was edited from (E-SETTINGS-STALE otherwise)
  accepted_base_no integer,  -- the ACCEPTED version its materiality and impact list were computed against
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  content_sha256 text NOT NULL CHECK (content_sha256 = encode(sha256(convert_to(content::text, 'UTF8')), 'hex')),
  material_sha256 text NOT NULL CHECK (material_sha256 ~ '^[0-9a-f]{64}$'),
  unresolved text[] NOT NULL DEFAULT '{}',
  provenance jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(provenance) = 'object'),
  origin text NOT NULL CHECK (origin ~ '^[A-Z0-9_]{2,40}$'),
  impact jsonb,
  created_by bigint REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  accepted_by bigint REFERENCES public.auth_user (id),
  accepted_at timestamptz,
  superseded_at timestamptz,
  applied jsonb,
  PRIMARY KEY (company_id, version_no),
  CHECK ((state = 'PENDING_CONFIRMATION') = (accepted_at IS NULL) OR state = 'SUPERSEDED'),
  CHECK ((state = 'SUPERSEDED') = (superseded_at IS NOT NULL))
);
CREATE UNIQUE INDEX tfai_settings_one_accepted ON public.tfai_settings_version (company_id) WHERE state = 'ACCEPTED';
CREATE UNIQUE INDEX tfai_settings_one_pending ON public.tfai_settings_version (company_id)
  WHERE state = 'PENDING_CONFIRMATION';
ALTER TABLE public.tfai_settings_version ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_settings_version FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_settings_version_app_select ON public.tfai_settings_version FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_settings_version_app_insert ON public.tfai_settings_version FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND created_by = (SELECT public.tfai_ctx_user_id()));
CREATE POLICY tfai_settings_version_app_update ON public.tfai_settings_version FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
REVOKE ALL ON public.tfai_settings_version FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_settings_version TO tfai_app;
GRANT UPDATE (state, accepted_by, accepted_at, superseded_at, applied, provenance) ON public.tfai_settings_version TO tfai_app;

-- Values unique in the installation (F-012 short code, F-013 business number): one row per company and kind holds
-- the value of the company's latest submitted version; the unique index sees every company, RLS hides other rows.
CREATE TABLE public.tfai_company_key (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  kind text NOT NULL CHECK (kind IN ('SHORT_CODE', 'BN9')),
  value text,
  PRIMARY KEY (company_id, kind),
  UNIQUE (kind, value)
);
ALTER TABLE public.tfai_company_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_company_key FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_company_key_app_select ON public.tfai_company_key FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_company_key_app_insert ON public.tfai_company_key FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_company_key_app_update ON public.tfai_company_key FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
REVOKE ALL ON public.tfai_company_key FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_company_key TO tfai_app;
GRANT UPDATE (value) ON public.tfai_company_key TO tfai_app;

-- SET-006: an approved and posted proposal prepared under settings that changed is APPROVED_STALE, with its
-- correction draft (an ADJUSTMENT proposal) when one could be prepared. Until the WP-03 dependency graph (FU-15).
CREATE TABLE public.tfai_settings_stale (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  proposal_id uuid NOT NULL,
  settings_version_no integer NOT NULL,
  status_at_flag text NOT NULL,
  correction_proposal_id uuid,
  correction_note text,
  flagged_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, proposal_id, settings_version_no),
  FOREIGN KEY (company_id, settings_version_no) REFERENCES public.tfai_settings_version (company_id, version_no)
);
ALTER TABLE public.tfai_settings_stale ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_settings_stale FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_settings_stale_app_select ON public.tfai_settings_stale FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_settings_stale_app_insert ON public.tfai_settings_stale FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
REVOKE ALL ON public.tfai_settings_stale FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_settings_stale TO tfai_app;

-- Accounts: alias and institution of an existing account follow an accepted settings version (S05)
GRANT UPDATE (display_name, institution) ON public.tfai_account TO tfai_app;
CREATE POLICY tfai_account_app_update ON public.tfai_account FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- The R0 implementations stay, renamed, for the parts the settings acceptance reuses and for the reverse migration
ALTER FUNCTION public.tfai_tool_profile_set(jsonb) RENAME TO tfai_r0_profile_set;
ALTER FUNCTION public.tfai_tool_profile_get(jsonb) RENAME TO tfai_r0_profile_get;
ALTER FUNCTION public.tfai_tool_account_register(jsonb) RENAME TO tfai_r0_account_register;
ALTER FUNCTION public.tfai_tool_ledger_designate(jsonb) RENAME TO tfai_r0_ledger_designate;
ALTER FUNCTION public.tfai_tool_skill_activate(jsonb) RENAME TO tfai_r0_skill_activate;
ALTER FUNCTION public.tfai_tool_workpaper_template_activate(jsonb) RENAME TO tfai_r0_workpaper_template_activate;
ALTER FUNCTION public.tfai_tool_checklist_ontario(jsonb) RENAME TO tfai_r0_checklist_ontario;
ALTER FUNCTION public.tfai_tool_settings_change_list(jsonb) RENAME TO tfai_r0_settings_change_list;
ALTER FUNCTION public.tfai_tool_worklist(jsonb) RENAME TO tfai_r0_worklist;

-- ------------------------------------------------------------------------------------------------ content model
-- Every leaf of a content: its path and value. Periods are kept sorted by start date, so an added later period keeps
-- the paths (and the provenance) of the earlier ones.
CREATE FUNCTION public.tfai_settings_flat(c jsonb) RETURNS TABLE (path text, value jsonb)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s || '/' || k, v FROM jsonb_each(c) sec(s, o), LATERAL jsonb_each(o) f(k, v)
   WHERE s IN ('profile', 'tax', 'ledger', 'notes') AND jsonb_typeof(o) = 'object'
  UNION ALL
  SELECT 'fiscal/' || k, v FROM jsonb_each(CASE WHEN jsonb_typeof(c->'fiscal') = 'object' THEN c->'fiscal' ELSE '{}' END) f(k, v)
   WHERE k <> 'periods'
  UNION ALL
  SELECT 'fiscal/periods/' || (i - 1) || '/' || k, v
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(c->'fiscal'->'periods') = 'array' THEN c->'fiscal'->'periods' ELSE '[]' END)
         WITH ORDINALITY p(o, i), LATERAL jsonb_each(CASE WHEN jsonb_typeof(o) = 'object' THEN o ELSE '{}' END) f(k, v)
  UNION ALL
  SELECT 'accounts/' || coalesce(o->>'account_id', '?') || '/' || k, v
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(c->'accounts') = 'array' THEN c->'accounts' ELSE '[]' END) a(o),
         LATERAL jsonb_each(CASE WHEN jsonb_typeof(o) = 'object' THEN o ELSE '{}' END) f(k, v)
   WHERE k <> 'account_id'
  UNION ALL
  SELECT s || '/' || (i - 1), v FROM (VALUES ('skills'), ('reports')) l(s),
         LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(c->s) = 'array' THEN c->s ELSE '[]' END) WITH ORDINALITY e(v, i)
$fn$;

-- The field rule of a path (NULL for a path that is not a settings field)
CREATE FUNCTION public.tfai_settings_rule(p_path text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_path ~ '^profile/F-0(1[0-9]|2[0-8])$' THEN split_part(p_path, '/', 2)
    WHEN p_path ~ '^tax/F-0(3[0-9]|4[0-3])$' THEN split_part(p_path, '/', 2)
    WHEN p_path ~ '^fiscal/F-05[015]$' THEN split_part(p_path, '/', 2)
    WHEN p_path ~ '^fiscal/periods/[0-9]+/F-05[2346]$' THEN split_part(p_path, '/', 4)
    WHEN p_path ~ '^accounts/[0-9a-f-]{36}/F-06[0-7]$' THEN split_part(p_path, '/', 3)
    WHEN p_path ~ '^ledger/F-09[0678]$' THEN split_part(p_path, '/', 2)
    WHEN p_path ~ '^skills/[0-9]+$' THEN 'F-068'
    WHEN p_path ~ '^reports/[0-9]+$' THEN 'F-069'
    WHEN p_path = 'notes/F-029' THEN 'F-029'
  END
$fn$;

-- Credential-shaped values are refused in any field (FU-4; the allowed-key list is the main control)
CREATE FUNCTION public.tfai_settings_credential(v text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v ~* '-----BEGIN [A-Z ]*PRIVATE KEY|\mnpg_[A-Za-z0-9]{8,}|\mya29\.[A-Za-z0-9_-]{10,}|\mgh[pousr]_[A-Za-z0-9]{20,}|\mxox[abpr]-[A-Za-z0-9-]{10,}|\msk-[A-Za-z0-9_-]{16,}|\mAKIA[0-9A-Z]{16}\M|postgres(ql)?://[^ ]*:[^ ]*@|\mbearer +[A-Za-z0-9._~+/-]{16,}'
$fn$;

-- Validates a content and its unresolved list; returns the normalized content (periods sorted by start).
-- Refusals: E-SETTINGS-KEY (unknown key or shape, with the field), E-SETTINGS-CREDENTIAL (field),
-- E-FIELD-RULE (rule and field: format, presence, cross-field rules).
CREATE FUNCTION public.tfai_settings_check(p_content jsonb, p_unresolved text[]) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c jsonb := coalesce(p_content, '{}'::jsonb);
  u text[] := coalesce(p_unresolved, '{}');
  k text;
  r record;
  rid text;
  pr jsonb; tx jsonb; fi jsonb; ld jsonb;
  periods jsonb;
  p jsonb;
  prev jsonb;
  i int;
  a jsonb;
  v_first date;
  v_inc date;
  ids text[] := '{}';
  aliases text[] := '{}';
  ul text;
BEGIN
  IF jsonb_typeof(c) <> 'object' THEN
    PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', ''));
  END IF;
  FOR k IN SELECT jsonb_object_keys(c) LOOP
    IF k NOT IN ('profile', 'tax', 'fiscal', 'accounts', 'ledger', 'skills', 'reports', 'notes') THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', left(k, 64)));
    END IF;
    IF jsonb_typeof(c->k) <> (CASE WHEN k IN ('accounts', 'skills', 'reports') THEN 'array' ELSE 'object' END) THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', k));
    END IF;
  END LOOP;
  IF c ? 'fiscal' THEN
    FOR k IN SELECT jsonb_object_keys(c->'fiscal') LOOP
      IF k NOT IN ('F-050', 'F-051', 'F-055', 'periods') THEN
        PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'fiscal/' || left(k, 48)));
      END IF;
    END LOOP;
    IF c->'fiscal' ? 'periods' AND jsonb_typeof(c->'fiscal'->'periods') <> 'array' THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'fiscal/periods'));
    END IF;
    -- normalize: periods sorted by start date (an invalid start is refused below by its rule)
    IF jsonb_typeof(c->'fiscal'->'periods') = 'array' THEN
      SELECT coalesce(jsonb_agg(o ORDER BY o->>'F-052', o->>'F-053'), '[]') INTO periods
        FROM jsonb_array_elements(c->'fiscal'->'periods') o;
      c := jsonb_set(c, '{fiscal,periods}', periods);
    END IF;
  END IF;
  FOR a IN SELECT * FROM jsonb_array_elements(coalesce(c->'accounts', '[]')) LOOP
    IF jsonb_typeof(a) <> 'object' OR coalesce(a->>'account_id', '') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'accounts/account_id'));
    END IF;
    IF a->>'account_id' = ANY (ids) THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'accounts/' || (a->>'account_id')));
    END IF;
    ids := ids || (a->>'account_id');
  END LOOP;
  FOR p IN SELECT * FROM jsonb_array_elements(coalesce(c->'fiscal'->'periods', '[]')) LOOP
    IF jsonb_typeof(p) <> 'object' THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'fiscal/periods'));
    END IF;
  END LOOP;
  -- every leaf: a known field, not also unresolved, no credential, valid for its rule
  FOR r IN SELECT * FROM public.tfai_settings_flat(c) LOOP
    rid := public.tfai_settings_rule(r.path);
    IF rid IS NULL THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', left(r.path, 64)));
    END IF;
    IF r.path = ANY (u) THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', rid, 'field', r.path));
    END IF;
    IF jsonb_typeof(r.value) = 'string' AND public.tfai_settings_credential(r.value #>> '{}') THEN
      PERFORM public.tfai_refuse('E-SETTINGS-CREDENTIAL', jsonb_build_object('field', r.path));
    END IF;
    -- the SET-008 lists are checked for existence by their activation tools; a later superseded version stays listed
    IF (CASE WHEN rid IN ('F-068', 'F-069') THEN coalesce(public.tfai_field_scalar(r.value), '') !~ (
                  SELECT fr.spec->>'pattern' FROM public.tfai_field_rule fr WHERE fr.rule_id = rid)
             ELSE NOT public.tfai_field_valid(rid, r.value) END) THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', rid, 'field', r.path));
    END IF;
  END LOOP;
  -- unresolved entries: a required field path of this content, without a value
  FOREACH ul IN ARRAY u LOOP
    rid := public.tfai_settings_rule(ul);
    IF rid IS NULL AND ul <> 'fiscal/periods' THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', left(ul, 64)));
    END IF;
  END LOOP;
  pr := coalesce(c->'profile', '{}'); tx := coalesce(c->'tax', '{}'); fi := coalesce(c->'fiscal', '{}');
  ld := coalesce(c->'ledger', '{}');
  -- presence: required fields have a value or are listed as unresolved
  PERFORM public.tfai_settings_need(pr, 'profile/', q.f, u)
     FROM unnest(ARRAY['F-010', 'F-012', 'F-013', 'F-015', 'F-016', 'F-017', 'F-018', 'F-019', 'F-020', 'F-021',
                       'F-023', 'F-024', 'F-025', 'F-026', 'F-027']) q(f);
  PERFORM public.tfai_settings_need(tx, 'tax/', q.f, u)
     FROM unnest(ARRAY['F-030', 'F-032', 'F-035', 'F-036', 'F-041', 'F-043']) q(f);
  PERFORM public.tfai_settings_need(fi, 'fiscal/', q.f, u) FROM unnest(ARRAY['F-050', 'F-051', 'F-055']) q(f);
  PERFORM public.tfai_settings_need(ld, 'ledger/', q.f, u) FROM unnest(ARRAY['F-090', 'F-096', 'F-097', 'F-098']) q(f);
  -- S02 cross-field rules
  IF pr ? 'F-014' AND NOT pr ? 'F-013' THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-014', 'field', 'profile/F-014'));
  END IF;
  IF pr ? 'F-013' THEN PERFORM public.tfai_settings_need(pr, 'profile/', 'F-014', u); END IF;
  IF pr ? 'F-019' AND pr ? 'F-020' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_field_rule fr,
              jsonb_array_elements_text(fr.spec->'first_letter'->left(pr->>'F-020', 1)) prov
        WHERE fr.rule_id = 'F-020' AND prov = pr->>'F-019') THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-019', 'field', 'profile/F-019'));
  END IF;
  -- S03 cross-field rules
  IF tx ? 'F-030' THEN
    IF (tx->>'F-030')::boolean THEN
      PERFORM public.tfai_settings_need(tx, 'tax/', q.f, u) FROM unnest(ARRAY['F-031', 'F-033', 'F-034']) q(f);
    ELSE
      PERFORM public.tfai_settings_forbid(tx, 'tax/', q.f) FROM unnest(ARRAY['F-031', 'F-033', 'F-034']) q(f);
      IF tx->>'F-035' = 'QUARTERLY' THEN
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-035', 'field', 'tax/F-035'));
      END IF;
    END IF;
  END IF;
  IF tx ? 'F-036' THEN
    IF (tx->>'F-036')::boolean THEN
      PERFORM public.tfai_settings_need(tx, 'tax/', q.f, u) FROM unnest(ARRAY['F-037', 'F-038', 'F-039']) q(f);
    ELSE
      PERFORM public.tfai_settings_forbid(tx, 'tax/', q.f) FROM unnest(ARRAY['F-037', 'F-038', 'F-039', 'F-040']) q(f);
    END IF;
  END IF;
  IF tx->>'F-039' = 'ANNUAL' THEN
    PERFORM public.tfai_settings_need(tx, 'tax/', 'F-040', u);
  ELSE
    PERFORM public.tfai_settings_forbid(tx, 'tax/', 'F-040');
  END IF;
  IF tx ? 'F-041' THEN
    IF (tx->>'F-041')::boolean THEN
      PERFORM public.tfai_settings_need(tx, 'tax/', 'F-042', u);
    ELSE
      PERFORM public.tfai_settings_forbid(tx, 'tax/', 'F-042');
    END IF;
  END IF;
  FOREACH k IN ARRAY ARRAY['F-037', 'F-042'] LOOP  -- program accounts need the business number
    IF tx ? k AND NOT pr ? 'F-013' THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', k, 'field', 'tax/' || k));
    END IF;
  END LOOP;
  v_inc := (pr->>'F-016')::date;
  IF tx ? 'F-038' AND v_inc IS NOT NULL AND (tx->>'F-038')::date < v_inc THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-038', 'field', 'tax/F-038'));
  END IF;
  -- S04: year-end day valid for the month (February: 29 = the last day of February); period history
  IF fi ? 'F-050' AND fi ? 'F-051'
     AND (fi->>'F-051')::int > (CASE (fi->>'F-050')::int WHEN 2 THEN 29 WHEN 4 THEN 30 WHEN 6 THEN 30 WHEN 9 THEN 30
                                                            WHEN 11 THEN 30 ELSE 31 END) THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-051', 'field', 'fiscal/F-051'));
  END IF;
  periods := coalesce(fi->'periods', '[]');
  IF jsonb_array_length(periods) = 0 AND NOT 'fiscal/periods' = ANY (u) THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-052', 'field', 'fiscal/periods'));
  END IF;
  i := 0;
  prev := NULL;
  FOR p IN SELECT * FROM jsonb_array_elements(periods) LOOP
    PERFORM public.tfai_settings_need(p, 'fiscal/periods/' || i || '/', q.f, u)
       FROM unnest(ARRAY['F-052', 'F-053', 'F-054', 'F-056']) q(f);
    IF p ? 'F-052' AND p ? 'F-053' THEN
      IF (p->>'F-053')::date <= (p->>'F-052')::date
         OR (p->>'F-053')::date - (p->>'F-052')::date + 1 > 371 THEN  -- CRA: at most 53 weeks (371 days)
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-053', 'field',
                                   'fiscal/periods/' || i || '/F-053'));
      END IF;
      IF prev IS NOT NULL AND (p->>'F-052')::date <= (prev->>'F-053')::date THEN  -- no overlap
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-052', 'field',
                                   'fiscal/periods/' || i || '/F-052'));
      END IF;
      IF p->>'F-054' = 'REGULAR' AND prev IS NOT NULL AND (p->>'F-052')::date <> (prev->>'F-053')::date + 1 THEN
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-052', 'field',
                                   'fiscal/periods/' || i || '/F-052'));  -- REGULAR: the day after the previous end
      END IF;
      -- month-end rule except SPECIAL (FU-5), read as: the latest period, if OPEN and REGULAR or SHORT, ends on the
      -- company's fiscal year end now in force (F-050/F-051; February 29 = the last day of February). Earlier periods
      -- keep their recorded dates (an earlier year end, a FINALIZED year).
      IF i = jsonb_array_length(periods) - 1 AND p->>'F-056' = 'OPEN' AND p->>'F-054' IN ('REGULAR', 'SHORT')
         AND fi ? 'F-050' AND fi ? 'F-051'
         AND (p->>'F-053')::date IS DISTINCT FROM public.tfai_fiscal_period_end((p->>'F-052')::date,
               lpad(fi->>'F-050', 2, '0') || '-' || lpad(fi->>'F-051', 2, '0')) THEN
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-053', 'field',
                                   'fiscal/periods/' || i || '/F-053'));
      END IF;
      v_first := least(coalesce(v_first, (p->>'F-052')::date), (p->>'F-052')::date);
      prev := p;
    END IF;
    i := i + 1;
  END LOOP;
  IF v_inc IS NOT NULL AND v_first IS NOT NULL AND v_inc > v_first THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-016', 'field', 'profile/F-016'));
  END IF;
  IF fi ? 'F-055' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(periods) o
                                   WHERE extract(year FROM (o->>'F-053')::date) = (fi->>'F-055')::int) THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-055', 'field', 'fiscal/F-055'));
  END IF;
  -- S05: every account field is required; the alias is unique in the company
  FOR a IN SELECT * FROM jsonb_array_elements(coalesce(c->'accounts', '[]')) LOOP
    PERFORM public.tfai_settings_need(a, 'accounts/' || (a->>'account_id') || '/', q.f, u)
       FROM unnest(ARRAY['F-060', 'F-061', 'F-062', 'F-063', 'F-064', 'F-065', 'F-066', 'F-067']) q(f);
    IF lower(a->>'F-060') = ANY (aliases)
       OR public.tfai_mask_digits(a->>'F-060') <> a->>'F-060' THEN  -- NFR-020: never an account number in an alias
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-060', 'field',
                                 'accounts/' || (a->>'account_id') || '/F-060'));
    END IF;
    IF a ? 'F-060' THEN aliases := aliases || lower(a->>'F-060'); END IF;
  END LOOP;
  -- one stored form per type, whatever the client sent: whole numbers as JSON numbers, amounts as decimal text
  FOREACH k IN ARRAY ARRAY['F-050', 'F-051', 'F-055'] LOOP
    IF c->'fiscal' ? k THEN
      c := jsonb_set(c, ARRAY['fiscal', k], to_jsonb(public.tfai_field_scalar(c->'fiscal'->k)::int));
    END IF;
  END LOOP;
  FOREACH k IN ARRAY ARRAY['F-033', 'F-034'] LOOP
    IF c->'tax' ? k THEN c := jsonb_set(c, ARRAY['tax', k], to_jsonb(public.tfai_field_scalar(c->'tax'->k))); END IF;
  END LOOP;
  IF c ? 'accounts' THEN
    c := jsonb_set(c, '{accounts}', (SELECT coalesce(jsonb_agg(CASE WHEN o ? 'F-066'
           THEN jsonb_set(o, '{F-066}', to_jsonb(public.tfai_field_scalar(o->'F-066'))) ELSE o END ORDER BY n), '[]')
           FROM jsonb_array_elements(c->'accounts') WITH ORDINALITY q(o, n)));
  END IF;
  -- NFR-020 (FU-3 item 5): the note passes the masking step (a run of 8 or more digits keeps its last four)
  IF jsonb_typeof(c->'notes'->'F-029') = 'string' THEN
    c := jsonb_set(c, '{notes,F-029}', to_jsonb(public.tfai_mask_digits(c->'notes'->>'F-029')));
  END IF;
  RETURN c;
END
$fn$;

CREATE FUNCTION public.tfai_settings_need(o jsonb, p_prefix text, p_rule text, p_unresolved text[]) RETURNS void
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT o ? p_rule AND NOT (p_prefix || p_rule) = ANY (p_unresolved) THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', p_rule, 'field', p_prefix || p_rule));
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_settings_forbid(o jsonb, p_prefix text, p_rule text) RETURNS void
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF o ? p_rule THEN  -- a field shown only under a condition that does not hold (for example F-031 when F-030 = No)
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', p_rule, 'field', p_prefix || p_rule));
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_settings_sha(c jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(c::text, 'UTF8')), 'hex')
$fn$;

-- FU-4 impact classes: everything is material except the note (F-029)
CREATE FUNCTION public.tfai_settings_material(c jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_settings_sha(c - 'notes')
$fn$;

-- The R0 profile fields an accepted content gives (FC-01.10 consumers): the current period (the earliest OPEN period):
-- its start, and the year end it ends on (the company's F-050/F-051 when the period ends there, else the period's own
-- end: a year-end change for a later period leaves the current period of the R0 consumers as it is, SET-006).
-- NULL while the content cannot give a complete profile.
CREATE FUNCTION public.tfai_settings_projection(c jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN per IS NULL OR c->'profile'->>'F-023' IS NULL OR c->'fiscal'->>'F-050' IS NULL
              OR c->'fiscal'->>'F-051' IS NULL THEN NULL ELSE
    jsonb_build_object('fiscal_year_end', CASE
                         WHEN public.tfai_fiscal_period_end((per->>'F-052')::date, fye) = (per->>'F-053')::date THEN fye
                         ELSE to_char((per->>'F-053')::date, 'MM-DD') END,
                       'fiscal_period_start', per->>'F-052',
                       'functional_currency', c->'profile'->>'F-023',
                       'tax_registrations', to_jsonb(array_remove(ARRAY[
                          CASE WHEN (c->'tax'->>'F-036')::boolean THEN 'GST_HST' END,
                          CASE WHEN (c->'tax'->>'F-041')::boolean THEN 'PAYROLL' END], NULL)),
                       'legal_name', coalesce(c->'profile'->>'F-010', '')) END
    FROM (SELECT (SELECT o FROM jsonb_array_elements(coalesce(c->'fiscal'->'periods', '[]')) o
                   WHERE o->>'F-056' = 'OPEN' AND o ? 'F-052' AND o ? 'F-053' ORDER BY o->>'F-052' LIMIT 1) per,
                 lpad(c->'fiscal'->>'F-050', 2, '0') || '-' || lpad(c->'fiscal'->>'F-051', 2, '0') fye) x
$fn$;

CREATE FUNCTION public.tfai_settings_accepted(p_company uuid) RETURNS public.tfai_settings_version
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_settings_version WHERE company_id = p_company AND state = 'ACCEPTED'
$fn$;

-- The current version: the pending one if there is one, else the accepted one (the base a new submission names)
CREATE FUNCTION public.tfai_settings_latest(p_company uuid) RETURNS public.tfai_settings_version
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_settings_version WHERE company_id = p_company AND state <> 'SUPERSEDED'
   ORDER BY version_no DESC LIMIT 1
$fn$;

-- NFR-017: a books-and-records location outside Canada needs a recorded CRA arrangement or permission (F-028)
CREATE FUNCTION public.tfai_settings_records_arrangement(c jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM unnest(ARRAY['F-024', 'F-025', 'F-026', 'F-027']) k
                  WHERE c->'profile'->>k = 'OUTSIDE_CANADA')
         AND coalesce(c->'profile'->>'F-028', '') = ''
$fn$;

CREATE FUNCTION public.tfai_settings_json(v public.tfai_settings_version) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN v.version_no IS NULL THEN NULL ELSE jsonb_build_object(
    'version_no', v.version_no, 'state', v.state, 'base_version_no', v.base_version_no, 'content', v.content,
    'content_sha256', v.content_sha256, 'unresolved', to_jsonb(v.unresolved),
    'provenance', (SELECT coalesce(jsonb_object_agg(f.path, coalesce(v.provenance->f.path, '{"state": "ENTERED"}')), '{}')
                     FROM public.tfai_settings_flat(v.content) f),
    'origin', v.origin, 'impact', v.impact, 'created_at', v.created_at, 'accepted_at', v.accepted_at,
    'applied', v.applied, 'records_arrangement_required', public.tfai_settings_records_arrangement(v.content)) END
$fn$;

-- Paths whose value differs between two contents (added, changed or removed)
CREATE FUNCTION public.tfai_settings_changed(a jsonb, b jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(path ORDER BY path), '{}') FROM (
    SELECT coalesce(x.path, y.path) AS path FROM public.tfai_settings_flat(coalesce(a, '{}')) x
      FULL JOIN public.tfai_settings_flat(coalesce(b, '{}')) y ON x.path = y.path
     WHERE x.value IS DISTINCT FROM y.value) d
$fn$;

-- SET-006: what a change from the accepted content to p_new affects, with each consumer's state now and after.
-- Proposals and workpapers are affected when the material hash of the R0 profile in force (FC-01.10) would change or
-- the ledger section changes;
-- a consumer whose date lies in a FINALIZED period is not affected (and such a period cannot change).
CREATE FUNCTION public.tfai_settings_impact(p_company uuid, p_old jsonb, p_new jsonb, p_redesignate boolean)
RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_changed text[] := public.tfai_settings_changed(p_old, p_new);
  v_old jsonb := (public.tfai_profile_current(p_company)).fields;  -- what the R0 consumers use now
  v_new jsonb := public.tfai_settings_projection(p_new);
  v_desig uuid := (SELECT id FROM public.tfai_ledger_designation WHERE company_id = p_company AND superseded_at IS NULL);
  v_global boolean;
  v_final jsonb;
BEGIN
  v_global := public.tfai_material_hash(coalesce(v_old, '{}'), v_desig) IS DISTINCT FROM public.tfai_material_hash(coalesce(v_new, '{}'), v_desig)
              OR EXISTS (SELECT 1 FROM unnest(v_changed) c WHERE c LIKE 'ledger/%') OR p_redesignate;
  SELECT coalesce(jsonb_agg(o), '[]') INTO v_final FROM jsonb_array_elements(coalesce(p_new->'fiscal'->'periods', '[]')) o
   WHERE o->>'F-056' = 'FINALIZED';
  RETURN jsonb_build_object(
    'changed', to_jsonb(v_changed), 'redesignation', p_redesignate,
    'material', public.tfai_settings_material(coalesce(p_old, '{}')) <> public.tfai_settings_material(p_new),
    'periods', (SELECT coalesce(jsonb_agg(jsonb_build_object('start', o->>'F-052', 'end', o->>'F-053', 'kind', o->>'F-054',
                  'status', o->>'F-056', 'effect', CASE WHEN EXISTS (SELECT 1 FROM unnest(v_changed) c
                     WHERE c LIKE 'fiscal/periods/' || (i - 1) || '/%') THEN 'CHANGED' WHEN v_global AND o->>'F-056' = 'OPEN'
                     THEN 'STALE' ELSE 'UNCHANGED' END) ORDER BY i), '[]')
                  FROM jsonb_array_elements(coalesce(p_new->'fiscal'->'periods', '[]')) WITH ORDINALITY q(o, i)),
    'proposals', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', pr.id, 'kind', pr.kind, 'status', pr.status,
                    'entry_date', pv.content->>'entry_date',
                    'effect', CASE WHEN pr.status IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL') THEN 'STALE'
                                   WHEN pr.status = 'APPROVED_PENDING_POSTING' THEN 'RECONFIRMATION_REQUIRED'
                                   ELSE 'APPROVED_STALE' END) ORDER BY pr.id), '[]')
                    FROM public.tfai_proposal pr
                    JOIN public.tfai_proposal_version pv ON pv.proposal_id = pr.id AND pv.version_no = pr.current_version_no
                   WHERE v_global AND pr.company_id = p_company AND pr.status NOT IN ('REJECTED', 'WITHDRAWN')
                     AND NOT public.tfai_settings_in_finalized(v_final, pv.content->>'entry_date')),
    'workpapers', (SELECT coalesce(jsonb_agg(jsonb_build_object('workpaper_id', w.id, 'template_id', w.template_id,
                     'period_start', w.period_start, 'period_end', w.period_end, 'effect', 'STALE') ORDER BY w.id), '[]')
                     FROM public.tfai_workpaper w WHERE v_global AND w.company_id = p_company
                      AND NOT public.tfai_settings_in_finalized(v_final, w.period_end::text)),
    'checklists', CASE WHEN v_global AND v_new IS NOT NULL THEN jsonb_build_array(jsonb_build_object(
                     'checklist', 'ONTARIO_YEAR_END', 'effect', 'RECOMPUTED')) ELSE '[]'::jsonb END,
    'reports', '[]'::jsonb);  -- no R1a report is delivered from settings; delivered reports keep their version
END
$fn$;

CREATE FUNCTION public.tfai_settings_in_finalized(p_final jsonb, p_date text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT p_date IS NOT NULL AND p_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_final) o WHERE p_date::date BETWEEN (o->>'F-052')::date AND (o->>'F-053')::date)
$fn$;

-- The R0 designation refusals, at submission (they are checked again when the version is accepted):
-- E-LEDGER-PENDING while a proposal is approved and not yet read back; E-MAP-INVALID for a mapping whose entry
-- identity is EXTERNAL_KEY with a readback key other than LEDGER_ENTRY_ID (D2-R)
CREATE FUNCTION public.tfai_settings_ledger_check(l jsonb) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')) THEN
    RAISE EXCEPTION 'E-LEDGER-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF l ? 'F-098' AND EXISTS (SELECT 1 FROM public.tfai_csv_mapping m WHERE m.id = (l->>'F-098')::uuid
                               AND m.spec->>'entry_identity' = 'EXTERNAL_KEY')
     AND l->>'F-097' IS DISTINCT FROM 'LEDGER_ENTRY_ID' THEN
    PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('rule', 'F-097', 'field', 'ledger/F-097'));
  END IF;
END
$fn$;

-- Installation-unique values of the latest submitted version (F-012, F-013); a clash names the rule
CREATE FUNCTION public.tfai_settings_claim_keys(c jsonb) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k record;
BEGIN
  FOR k IN SELECT * FROM (VALUES ('SHORT_CODE', 'F-012'), ('BN9', 'F-013')) x(kind, rule) LOOP
    BEGIN
      INSERT INTO public.tfai_company_key (company_id, kind, value)
      VALUES (public.tfai_ctx_company_id(), k.kind, c->'profile'->>k.rule)
      ON CONFLICT (company_id, kind) DO UPDATE SET value = EXCLUDED.value;
    EXCEPTION WHEN unique_violation THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', k.rule, 'field', 'profile/' || k.rule));
    END;
  END LOOP;
END
$fn$;

-- ------------------------------------------------------------------------------------------------ submission
-- A new version from p_base (the current version number, or NULL/0 for the first). Returns the version as JSON.
CREATE FUNCTION public.tfai_settings_create(p_base integer, p_content jsonb, p_unresolved text[], p_origin text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  acc public.tfai_settings_version;
  cur public.tfai_settings_version;
  c jsonb;
  u text[];
  v_no integer;
  v_state text;
  v_prov jsonb := '{}';
  v_impact jsonb;
  r record;
  a record;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(v_cid));  -- S03R-02: one settings writer at a time
  acc := public.tfai_settings_accepted(v_cid);
  cur := public.tfai_settings_latest(v_cid);
  IF coalesce(p_base, 0) <> coalesce(cur.version_no, 0) THEN
    RAISE EXCEPTION 'E-SETTINGS-STALE' USING ERRCODE = 'TFA01';
  END IF;
  SELECT coalesce(array_agg(DISTINCT x ORDER BY x), '{}') INTO u FROM unnest(coalesce(p_unresolved, '{}')) x;
  c := public.tfai_settings_check(p_content, u);
  -- the SET-008 lists are kept by their own confirming tools (skill_activate, workpaper_template_activate)
  IF p_origin NOT IN ('SKILL_ACTIVATE', 'TEMPLATE_ACTIVATE')
     AND (c->'skills' IS DISTINCT FROM acc.content->'skills' OR c->'reports' IS DISTINCT FROM acc.content->'reports') THEN
    PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field',
      CASE WHEN c->'skills' IS DISTINCT FROM acc.content->'skills' THEN 'skills' ELSE 'reports' END));
  END IF;
  -- S05: an account of the accepted version is never removed, and its kind, currency and last four never change
  FOR a IN SELECT o FROM jsonb_array_elements(coalesce(acc.content->'accounts', '[]')) o LOOP
    SELECT n INTO r FROM jsonb_array_elements(coalesce(c->'accounts', '[]')) n WHERE n->>'account_id' = a.o->>'account_id';
    IF NOT FOUND THEN
      PERFORM public.tfai_refuse('E-ACCOUNT-REMOVED', jsonb_build_object('field', 'accounts/' || (a.o->>'account_id')));
    END IF;
  END LOOP;
  FOR a IN SELECT x.o AS old, y.n AS new FROM jsonb_array_elements(coalesce(acc.content->'accounts', '[]')) x(o)
             JOIN jsonb_array_elements(c->'accounts') y(n) ON y.n->>'account_id' = x.o->>'account_id' LOOP
    FOR r IN SELECT k FROM unnest(ARRAY['F-061', 'F-063', 'F-064']) k WHERE a.old ? k AND a.old->k IS DISTINCT FROM a.new->k LOOP
      PERFORM public.tfai_refuse('E-ACCOUNT-IMMUTABLE', jsonb_build_object('rule', r.k,
                                 'field', 'accounts/' || (a.new->>'account_id') || '/' || r.k));
    END LOOP;
  END LOOP;
  -- SET-006: a FINALIZED period of the accepted version cannot change or disappear
  FOR r IN SELECT o FROM jsonb_array_elements(coalesce(acc.content->'fiscal'->'periods', '[]')) o
            WHERE o->>'F-056' = 'FINALIZED' LOOP
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(c->'fiscal'->'periods', '[]')) n WHERE n = r.o) THEN
      RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01',
        DETAIL = jsonb_build_object('field', 'fiscal/periods', 'rule', 'F-056')::text;
    END IF;
  END LOOP;
  -- the same content again: nothing to version, unless its pending impact list changed since (shown again, SET-006)
  IF cur.version_no IS NOT NULL AND c = cur.content AND u = cur.unresolved AND p_origin <> 'LEDGER_REDESIGNATE'
     AND (cur.state = 'ACCEPTED' OR cur.impact IS NOT DISTINCT FROM
          public.tfai_settings_impact(v_cid, acc.content, c, cur.origin = 'LEDGER_REDESIGNATE')) THEN
    RETURN public.tfai_settings_json(cur) || jsonb_build_object('unchanged', true);
  END IF;
  -- S05: a new account is created on acceptance, so its identifying fields cannot stay unresolved
  FOR a IN SELECT n AS new FROM jsonb_array_elements(coalesce(c->'accounts', '[]')) n
            WHERE NOT EXISTS (SELECT 1 FROM public.tfai_account t WHERE t.id = (n->>'account_id')::uuid) LOOP
    FOR r IN SELECT k FROM unnest(ARRAY['F-060', 'F-061', 'F-062', 'F-063', 'F-064']) k WHERE NOT a.new ? k LOOP
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', r.k,
                                 'field', 'accounts/' || (a.new->>'account_id') || '/' || r.k));
    END LOOP;
  END LOOP;
  IF c->'ledger' IS DISTINCT FROM acc.content->'ledger' OR p_origin = 'LEDGER_REDESIGNATE' THEN
    PERFORM public.tfai_settings_ledger_check(c->'ledger');
  END IF;
  -- B-19 §4.11: a quarantined company may only set its first ledger designation
  IF public.tfai_company_quarantined(v_cid) AND (
       EXISTS (SELECT 1 FROM unnest(public.tfai_settings_changed(acc.content, c)) x WHERE x NOT LIKE 'ledger/%')
       OR EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE superseded_at IS NULL)) THEN
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_settings_claim_keys(c);
  -- provenance: an unchanged value keeps the accepted provenance; a changed value is ENTERED
  IF acc.version_no IS NOT NULL THEN
    SELECT coalesce(jsonb_object_agg(n.path, acc.provenance->n.path), '{}') INTO v_prov
      FROM public.tfai_settings_flat(c) n JOIN public.tfai_settings_flat(acc.content) o ON o.path = n.path AND o.value = n.value
     WHERE acc.provenance ? n.path;
  END IF;
  -- materiality against the ACCEPTED version only; the first version is always pending
  v_state := CASE WHEN acc.version_no IS NOT NULL AND public.tfai_settings_material(c) = acc.material_sha256
                   AND u = acc.unresolved AND p_origin <> 'LEDGER_REDESIGNATE' THEN 'ACCEPTED'
                   ELSE 'PENDING_CONFIRMATION' END;
  v_impact := public.tfai_settings_impact(v_cid, acc.content, c, p_origin = 'LEDGER_REDESIGNATE');
  IF cur.state = 'PENDING_CONFIRMATION' THEN  -- replaced by this version (its base): kept as history
    UPDATE public.tfai_settings_version SET state = 'SUPERSEDED', superseded_at = now()
     WHERE company_id = v_cid AND version_no = cur.version_no;
  END IF;
  v_no := coalesce((SELECT max(version_no) FROM public.tfai_settings_version WHERE company_id = v_cid), 0) + 1;
  IF v_state = 'ACCEPTED' THEN  -- non-material only: takes effect now, nothing to apply
    UPDATE public.tfai_settings_version SET state = 'SUPERSEDED', superseded_at = now()
     WHERE company_id = v_cid AND version_no = acc.version_no;
  END IF;
  INSERT INTO public.tfai_settings_version (company_id, version_no, state, base_version_no, accepted_base_no, content,
                                           content_sha256, material_sha256, unresolved, provenance, origin, impact,
                                           created_by, accepted_by, accepted_at, applied)
  VALUES (v_cid, v_no, v_state, cur.version_no, acc.version_no, c, public.tfai_settings_sha(c), public.tfai_settings_material(c), u,
          v_prov, p_origin, v_impact, public.tfai_ctx_user_id(),
          CASE WHEN v_state = 'ACCEPTED' THEN public.tfai_ctx_user_id() END, CASE WHEN v_state = 'ACCEPTED' THEN now() END,
          CASE WHEN v_state = 'ACCEPTED' THEN acc.applied END);
  PERFORM public.tfai_audit('SETTINGS_VERSION_CREATED', 'company:' || v_cid, jsonb_build_object(
    'version_no', v_no, 'state', v_state, 'origin', p_origin, 'changed', to_jsonb(v_impact->'changed')));
  RETURN public.tfai_settings_json((SELECT s FROM public.tfai_settings_version s WHERE company_id = v_cid AND version_no = v_no));
END
$fn$;

-- ------------------------------------------------------------------------------------------------ acceptance
-- The user confirms the exact pending version (number and content hash). p_confirm: the paths the user confirms as
-- correct (USER_CONFIRMED); NULL = every value shown. The version is applied to the R0 consumers in this transaction.
CREATE FUNCTION public.tfai_settings_accept(p_version integer, p_sha text, p_confirm text[]) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v public.tfai_settings_version;
  acc public.tfai_settings_version;
  v_proj jsonb;
  v_applied jsonb := '{}';
  v_prov jsonb;
  v_res jsonb;
  v_desig_before uuid;
  v_prof_before integer;
  a jsonb;
  x jsonb;
  bad text;
  r record;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(v_cid));
  SELECT * INTO v FROM public.tfai_settings_version WHERE company_id = v_cid AND version_no = p_version FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF v.state <> 'PENDING_CONFIRMATION' THEN RAISE EXCEPTION 'E-SETTINGS-STALE' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p_sha, '') <> v.content_sha256 THEN RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01'; END IF;
  acc := public.tfai_settings_accepted(v_cid);
  IF coalesce(v.accepted_base_no, 0) <> coalesce(acc.version_no, 0) THEN  -- the accepted version moved since
    RAISE EXCEPTION 'E-SETTINGS-STALE' USING ERRCODE = 'TFA01';
  END IF;
  -- SET-006: the user confirms the impact list shown with this version; when the company changed since (a proposal
  -- approved or posted, a workpaper added), the list is shown again first: E-SETTINGS-STALE (field impact)
  IF public.tfai_settings_impact(v_cid, acc.content, v.content, v.origin = 'LEDGER_REDESIGNATE') IS DISTINCT FROM v.impact THEN
    PERFORM public.tfai_refuse('E-SETTINGS-STALE', jsonb_build_object('field', 'impact', 'version_no', v.version_no));
  END IF;
  SELECT y.path INTO bad FROM unnest(coalesce(p_confirm, '{}')) y(path)
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_settings_flat(v.content) f WHERE f.path = y.path) LIMIT 1;
  IF bad IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', left(bad, 64)));
  END IF;
  -- B-19 §4.11: a quarantined company may only set its first ledger designation
  IF public.tfai_company_quarantined(v_cid) AND (
       EXISTS (SELECT 1 FROM unnest(public.tfai_settings_changed(acc.content, v.content)) c WHERE c NOT LIKE 'ledger/%')
       OR EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE company_id = v_cid AND superseded_at IS NULL)) THEN
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';
  END IF;
  v_desig_before := (SELECT id FROM public.tfai_ledger_designation WHERE company_id = v_cid AND superseded_at IS NULL);
  v_prof_before := (public.tfai_profile_current(v_cid)).version_no;
  -- 1. accounts (S05): new accounts with their reserved id; alias and institution of existing ones
  FOR a IN SELECT o FROM jsonb_array_elements(coalesce(v.content->'accounts', '[]')) o LOOP
    IF EXISTS (SELECT 1 FROM public.tfai_account WHERE id = (a->>'account_id')::uuid) THEN
      UPDATE public.tfai_account SET display_name = coalesce(a->>'F-060', display_name),
                                     institution = coalesce(a->>'F-062', institution)
       WHERE id = (a->>'account_id')::uuid
         AND (display_name IS DISTINCT FROM coalesce(a->>'F-060', display_name)
              OR institution IS DISTINCT FROM coalesce(a->>'F-062', institution));
    ELSE
      INSERT INTO public.tfai_account (company_id, id, kind, currency, institution, display_name, masked_identifier,
                                       created_by)
      VALUES (v_cid, (a->>'account_id')::uuid,
              CASE a->>'F-061' WHEN 'CREDIT_CARD' THEN 'CARD' WHEN 'LINE_OF_CREDIT' THEN 'OTHER_LIABILITY'
                               WHEN 'LOAN' THEN 'OTHER_LIABILITY' WHEN 'INVESTMENT' THEN 'OTHER_ASSET' ELSE 'BANK' END,
              a->>'F-063', a->>'F-062', a->>'F-060', '****' || (a->>'F-064'), public.tfai_ctx_user_id());
      PERFORM public.tfai_audit('ACCOUNT_REGISTERED', 'account:' || (a->>'account_id'),
                                jsonb_build_object('kind', a->>'F-061', 'settings_version_no', v.version_no));
      v_applied := jsonb_set(v_applied, '{accounts}', coalesce(v_applied->'accounts', '[]') || to_jsonb(a->>'account_id'));
    END IF;
  END LOOP;
  -- 2. the R0 profile projection (keeps the R0 re-confirmation of approved proposals on a material change)
  v_proj := public.tfai_settings_projection(v.content);
  IF v_proj IS NOT NULL AND v_proj IS DISTINCT FROM (public.tfai_profile_current(v_cid)).fields THEN
    PERFORM public.tfai_profile_write(v_proj);
  END IF;
  -- 3. the ledger designation through the R0 function (its refusals hold: E-PROFILE-MISSING, E-LEDGER-PENDING, mapping)
  IF (v.content->'ledger' IS DISTINCT FROM acc.content->'ledger' OR v.origin = 'LEDGER_REDESIGNATE')
     AND v.content->'ledger' ? 'F-090'
     AND v.content->'ledger' ? 'F-096' AND v.content->'ledger' ? 'F-097' THEN
    v_res := public.tfai_r0_ledger_designate(jsonb_build_object('system_name', v.content->'ledger'->>'F-090',
               'ledger_identity', v.content->'ledger'->>'F-096', 'readback_key', v.content->'ledger'->>'F-097',
               'snapshot_mapping_id', v.content->'ledger'->>'F-098'));
    v_applied := v_applied || jsonb_build_object('designation_id', v_res->>'designation_id');
  END IF;
  v_applied := v_applied || jsonb_build_object('profile_version_no', (public.tfai_profile_current(v_cid)).version_no);
  -- 4. SET-006: posted proposals prepared under the changed settings are APPROVED_STALE with a correction draft
  IF jsonb_array_length(coalesce(v.impact->'proposals', '[]')) > 0 THEN
    PERFORM public.tfai_settings_flag_stale(v.version_no, v.impact->'proposals');
  END IF;
  -- provenance: the confirmed values that were ENTERED are USER_CONFIRMED by this user now; a value carried over
  -- unchanged keeps its SOURCE_VERIFIED or CPA_CONFIRMED state
  SELECT v.provenance || coalesce(jsonb_object_agg(f.path, jsonb_build_object('state', 'USER_CONFIRMED',
           'by', public.tfai_ctx_user_id(), 'at', now(), 'settings_version_no', v.version_no)), '{}')
    INTO v_prov FROM public.tfai_settings_flat(v.content) f
   WHERE (p_confirm IS NULL OR f.path = ANY (p_confirm))
     AND coalesce(v.provenance->f.path->>'state', 'ENTERED') = 'ENTERED';
  UPDATE public.tfai_settings_version SET state = 'SUPERSEDED', superseded_at = now()
   WHERE company_id = v_cid AND state = 'ACCEPTED';
  UPDATE public.tfai_settings_version SET state = 'ACCEPTED', accepted_by = public.tfai_ctx_user_id(), accepted_at = now(),
         applied = v_applied, provenance = v_prov
   WHERE company_id = v_cid AND version_no = v.version_no;
  PERFORM public.tfai_audit('SETTINGS_VERSION_ACCEPTED', 'company:' || v_cid, jsonb_build_object(
    'version_no', v.version_no, 'content_sha256', v.content_sha256, 'applied', v_applied,
    'confirmed', CASE WHEN p_confirm IS NULL THEN '"ALL"'::jsonb ELSE to_jsonb(p_confirm) END));
  RETURN jsonb_build_object('version_no', v.version_no, 'state', 'ACCEPTED', 'content_sha256', v.content_sha256,
                            'applied', v_applied);
END
$fn$;

-- SET-006 posted proposals: flag APPROVED_STALE and prepare one correction draft (an ADJUSTMENT with the original entry
-- date and sources; the user enters the correcting lines: K3 does not compute them) unless an open adjustment exists or
-- the draft cannot be prepared (the reason is recorded).
CREATE FUNCTION public.tfai_settings_flag_stale(p_version integer, p_list jsonb) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  v_corr uuid;
  v_note text;
  v_res jsonb;
BEGIN
  FOR x IN SELECT o FROM jsonb_array_elements(p_list) o WHERE o->>'effect' = 'APPROVED_STALE' LOOP
    v_corr := NULL; v_note := NULL;
    BEGIN
      v_res := public.tfai_tool_proposal_create(jsonb_build_object('kind', 'ADJUSTMENT',
                 'adjusts_proposal_id', x->>'proposal_id',
                 'content', (SELECT jsonb_build_object('entry_date', pv.content->>'entry_date',
                               'memo', 'Correction draft: company settings version ' || p_version || ' changed after approval',
                               'source_ids', coalesce(pv.content->'source_ids', '[]'), 'lines', '[]'::jsonb)
                               FROM public.tfai_proposal pr JOIN public.tfai_proposal_version pv
                                 ON pv.proposal_id = pr.id AND pv.version_no = pr.current_version_no
                              WHERE pr.id = (x->>'proposal_id')::uuid)));
      v_corr := (v_res->>'proposal_id')::uuid;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_note = MESSAGE_TEXT;  -- for example E-ADJ-OPEN: an open adjustment already exists
    END;
    INSERT INTO public.tfai_settings_stale (company_id, proposal_id, settings_version_no, status_at_flag,
                                           correction_proposal_id, correction_note)
    VALUES (public.tfai_ctx_company_id(), (x->>'proposal_id')::uuid, p_version, x->>'status', v_corr, v_note)
    ON CONFLICT DO NOTHING;
    PERFORM public.tfai_audit('PROPOSAL_APPROVED_STALE', 'proposal:' || (x->>'proposal_id'), jsonb_build_object(
      'settings_version_no', p_version, 'correction_proposal_id', v_corr, 'note', v_note));
  END LOOP;
END
$fn$;

-- SET-005: the provenance of one value of the accepted version; E-SETTING-UNCONFIRMED names an ENTERED-only field
CREATE FUNCTION public.tfai_settings_require_confirmed(p_company uuid, p_paths text[]) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  acc public.tfai_settings_version := public.tfai_settings_accepted(p_company);
  x text;
BEGIN
  IF acc.version_no IS NULL THEN RETURN; END IF;  -- no settings: the R0 refusal of the computation applies
  FOREACH x IN ARRAY p_paths LOOP
    IF coalesce(acc.provenance->x->>'state', 'ENTERED') = 'ENTERED' THEN
      PERFORM public.tfai_refuse('E-SETTING-UNCONFIRMED', jsonb_build_object('field', x, 'rule',
                                 public.tfai_settings_rule(x)));
    END IF;
  END LOOP;
END
$fn$;

-- ------------------------------------------------------------------------------------------------ tools
CREATE FUNCTION public.tfai_tool_settings_get(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'accepted', public.tfai_settings_json(public.tfai_settings_accepted(public.tfai_ctx_company_id())),
    'pending', (SELECT public.tfai_settings_json(s) FROM public.tfai_settings_version s
                 WHERE s.company_id = public.tfai_ctx_company_id() AND s.state = 'PENDING_CONFIRMATION'),
    'current_version_no', (public.tfai_settings_latest(public.tfai_ctx_company_id())).version_no,
    'rule_file_sha256', (SELECT min(file_sha256) FROM public.tfai_field_rule),
    'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('version_no', version_no, 'state', state, 'origin', origin,
                  'created_at', created_at, 'accepted_at', accepted_at) ORDER BY version_no DESC), '[]')
                  FROM public.tfai_settings_version WHERE company_id = public.tfai_ctx_company_id()))
$fn$;

CREATE FUNCTION public.tfai_tool_settings_submit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  u text[];
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  IF p ? 'unresolved' AND jsonb_typeof(p->'unresolved') <> 'array' THEN
    PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'unresolved'));
  END IF;
  IF p ? 'base_version_no' AND public.tfai_field_scalar(p->'base_version_no') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-SETTINGS-STALE' USING ERRCODE = 'TFA01';
  END IF;
  SELECT coalesce(array_agg(x), '{}') INTO u FROM jsonb_array_elements_text(coalesce(p->'unresolved', '[]')) x;
  RETURN jsonb_build_object('settings', public.tfai_settings_create((p->>'base_version_no')::integer,
                                                                    coalesce(p->'content', '{}'), u, 'SETTINGS_SUBMIT'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_settings_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f text[];
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  IF public.tfai_field_scalar(p->'version_no') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF p ? 'confirm_fields' THEN
    IF jsonb_typeof(p->'confirm_fields') <> 'array' THEN
      PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', 'confirm_fields'));
    END IF;
    SELECT coalesce(array_agg(x), '{}') INTO f FROM jsonb_array_elements_text(p->'confirm_fields') x;
  END IF;
  RETURN public.tfai_settings_accept((p->>'version_no')::integer, p->>'content_sha256', f);
END
$fn$;

-- SET-005: the value appears in the extracted text of a registered source of the company whose custody is verified and
-- whose evidence the user marked VERIFIED (source_transition). Case and runs of white space are ignored; the value
-- must stand as a whole token (not inside a longer number or word).
CREATE FUNCTION public.tfai_settings_source_match(p_source text, p_value jsonb) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (
    SELECT 1 FROM public.tfai_source_record s
      JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
     WHERE s.company_id = public.tfai_ctx_company_id() AND s.id::text = p_source
       AND s.integrity_state = 'VERIFIED' AND s.evidence_state = 'VERIFIED'
       AND public.tfai_field_scalar(p_value) IS NOT NULL AND length(public.tfai_field_scalar(p_value)) > 0
       AND position(' ' || lower(regexp_replace(public.tfai_field_scalar(p_value), '\s+', ' ', 'g')) || ' ' IN
                    ' ' || lower(regexp_replace(t.body, '[\s,;:()]+', ' ', 'g')) || ' ') > 0)
$fn$;

-- SET-005: confirm one accepted value: the user's confirmation (USER_CONFIRMED), its match to a registered source
-- (SOURCE_VERIFIED) or to a CPA-prepared document of the company (CPA_CONFIRMED, with the document reference)
CREATE FUNCTION public.tfai_tool_settings_value_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  acc public.tfai_settings_version;
  v_path text := coalesce(p->>'field', '');
  v_val jsonb;
  v_prov jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(v_cid));
  acc := public.tfai_settings_accepted(v_cid);
  IF acc.version_no IS NULL OR coalesce(public.tfai_field_scalar(p->'version_no'), '') <> acc.version_no::text THEN
    RAISE EXCEPTION 'E-SETTINGS-STALE' USING ERRCODE = 'TFA01';
  END IF;
  SELECT value INTO v_val FROM public.tfai_settings_flat(acc.content) WHERE path = v_path;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-SETTINGS-KEY', jsonb_build_object('field', left(v_path, 64))); END IF;
  IF p->'value' IS DISTINCT FROM v_val THEN  -- the value the user saw and confirms
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'basis', 'USER') = 'USER' THEN
    v_prov := jsonb_build_object('state', 'USER_CONFIRMED', 'by', public.tfai_ctx_user_id(), 'at', now());
  ELSIF p->>'basis' IN ('SOURCE', 'CPA_DOCUMENT') THEN
    PERFORM public.tfai_field_require('F-153', p->'document_source_id');  -- a registered source of the company
    IF NOT public.tfai_settings_source_match(p->>'document_source_id', v_val) THEN
      PERFORM public.tfai_refuse('E-SETTINGS-NO-MATCH', jsonb_build_object('field', v_path));
    END IF;
    v_prov := jsonb_build_object('state', CASE p->>'basis' WHEN 'SOURCE' THEN 'SOURCE_VERIFIED' ELSE 'CPA_CONFIRMED' END,
                                 'by', public.tfai_ctx_user_id(), 'at', now(),
                                 'document_source_id', p->>'document_source_id');
  ELSE
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  UPDATE public.tfai_settings_version SET provenance = provenance || jsonb_build_object(v_path, v_prov)
   WHERE company_id = v_cid AND version_no = acc.version_no;
  PERFORM public.tfai_audit('SETTINGS_VALUE_CONFIRMED', 'company:' || v_cid, jsonb_build_object(
    'version_no', acc.version_no, 'field', v_path, 'provenance', v_prov->>'state',
    'document_source_id', v_prov->>'document_source_id'));
  RETURN jsonb_build_object('version_no', acc.version_no, 'field', v_path, 'provenance', v_prov);
END
$fn$;

-- ---------------------------------------------------------------------------- R0 tools as settings submissions
-- The base for a tool that changes one section: the current content (pending if there is one, else accepted)
CREATE FUNCTION public.tfai_settings_base() RETURNS public.tfai_settings_version
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_settings_latest(public.tfai_ctx_company_id())
$fn$;

-- The required paths of a content that have no value: an R0 tool lists them as unresolved (SET-004)
CREATE FUNCTION public.tfai_settings_missing(c jsonb) RETURNS text[]
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  out text[] := '{}';
  k text;
  i int := 0;
  p jsonb;
  a jsonb;
BEGIN
  FOREACH k IN ARRAY ARRAY['F-010', 'F-012', 'F-013', 'F-015', 'F-016', 'F-017', 'F-018', 'F-019', 'F-020', 'F-021',
                           'F-023', 'F-024', 'F-025', 'F-026', 'F-027'] LOOP
    IF NOT coalesce(c->'profile', '{}') ? k THEN out := out || ('profile/' || k); END IF;
  END LOOP;
  IF c->'profile' ? 'F-013' AND NOT c->'profile' ? 'F-014' THEN out := out || 'profile/F-014'::text; END IF;
  FOREACH k IN ARRAY ARRAY['F-030', 'F-032', 'F-035', 'F-036', 'F-041', 'F-043'] LOOP
    IF NOT coalesce(c->'tax', '{}') ? k THEN out := out || ('tax/' || k); END IF;
  END LOOP;
  IF (c->'tax'->>'F-030')::boolean THEN
    out := out || ARRAY(SELECT 'tax/' || q.f FROM unnest(ARRAY['F-031', 'F-033', 'F-034']) q(f) WHERE NOT c->'tax' ? q.f);
  END IF;
  IF (c->'tax'->>'F-036')::boolean THEN
    out := out || ARRAY(SELECT 'tax/' || q.f FROM unnest(ARRAY['F-037', 'F-038', 'F-039']) q(f) WHERE NOT c->'tax' ? q.f);
  END IF;
  IF c->'tax'->>'F-039' = 'ANNUAL' AND NOT c->'tax' ? 'F-040' THEN out := out || 'tax/F-040'::text; END IF;
  IF (c->'tax'->>'F-041')::boolean AND NOT c->'tax' ? 'F-042' THEN out := out || 'tax/F-042'::text; END IF;
  FOREACH k IN ARRAY ARRAY['F-050', 'F-051', 'F-055'] LOOP
    IF NOT coalesce(c->'fiscal', '{}') ? k THEN out := out || ('fiscal/' || k); END IF;
  END LOOP;
  IF jsonb_array_length(coalesce(c->'fiscal'->'periods', '[]')) = 0 THEN out := out || 'fiscal/periods'::text; END IF;
  FOR p IN SELECT * FROM jsonb_array_elements(coalesce(c->'fiscal'->'periods', '[]')) LOOP
    out := out || ARRAY(SELECT 'fiscal/periods/' || i || '/' || q.f FROM unnest(ARRAY['F-052', 'F-053', 'F-054', 'F-056']) q(f)
                         WHERE NOT p ? q.f);
    i := i + 1;
  END LOOP;
  FOR a IN SELECT * FROM jsonb_array_elements(coalesce(c->'accounts', '[]')) LOOP
    out := out || ARRAY(SELECT 'accounts/' || (a->>'account_id') || '/' || q.f
                          FROM unnest(ARRAY['F-060', 'F-061', 'F-062', 'F-063', 'F-064', 'F-065', 'F-066', 'F-067']) q(f)
                         WHERE NOT a ? q.f);
  END LOOP;
  FOREACH k IN ARRAY ARRAY['F-090', 'F-096', 'F-097', 'F-098'] LOOP
    IF NOT coalesce(c->'ledger', '{}') ? k THEN out := out || ('ledger/' || k); END IF;
  END LOOP;
  RETURN out;
END
$fn$;

-- profile_set (R0 parameters, kept for the AI hosts): legal name F-010, functional currency F-023, fiscal year end
-- F-050/F-051, current period from fiscal_period_start (its end from the year end; REGULAR when a full year, else
-- SHORT; OPEN), tax registrations GST_HST (F-036) and PAYROLL (F-041). FINALIZED periods are kept; the OPEN periods
-- are replaced by the new current period. Returns the settings version (pending until confirmed).
CREATE FUNCTION public.tfai_tool_profile_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_settings_version;
  c jsonb;
  v_start date;
  v_end date;
  v_fye text := coalesce(p->>'fiscal_year_end', '');
  v_regs jsonb;
  x text;
  u text[];
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));
  b := public.tfai_settings_base();
  c := coalesce(b.content, '{}');
  v_start := public.tfai_iso_date(p->>'fiscal_period_start');
  IF v_start IS NULL THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-052', 'field', 'fiscal_period_start'));
  END IF;
  IF v_fye !~ '^(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-051', 'field', 'fiscal_year_end'));
  END IF;
  PERFORM public.tfai_field_require('F-023', coalesce(p->'functional_currency', 'null'));
  v_end := public.tfai_fiscal_period_end(v_start, v_fye);
  c := jsonb_set(c, '{profile}', coalesce(c->'profile', '{}') || jsonb_build_object('F-023', p->>'functional_currency'));
  IF coalesce(p->>'legal_name', '') <> '' THEN
    c := jsonb_set(c, '{profile}', c->'profile' || jsonb_build_object('F-010', p->>'legal_name'));
  END IF;
  c := jsonb_set(c, '{fiscal}', coalesce(c->'fiscal', '{}') || jsonb_build_object(
         'F-050', split_part(v_fye, '-', 1)::int, 'F-051', split_part(v_fye, '-', 2)::int,
         'F-055', coalesce((c->'fiscal'->>'F-055')::int, extract(year FROM v_end)::int),
         'periods', coalesce((SELECT jsonb_agg(o) FROM jsonb_array_elements(coalesce(c->'fiscal'->'periods', '[]')) o
                               WHERE o->>'F-056' = 'FINALIZED'), '[]') || jsonb_build_array(jsonb_build_object(
           'F-052', v_start, 'F-053', v_end, 'F-056', 'OPEN',
           'F-054', CASE WHEN v_end = (v_start + interval '1 year' - interval '1 day')::date THEN 'REGULAR' ELSE 'SHORT' END))));
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(c->'fiscal'->'periods') o
                  WHERE extract(year FROM (o->>'F-053')::date) = (c->'fiscal'->>'F-055')::int) THEN
    c := jsonb_set(c, '{fiscal,F-055}', to_jsonb(extract(year FROM v_end)::int));
  END IF;
  IF p ? 'tax_registrations' THEN
    v_regs := p->'tax_registrations';
    IF jsonb_typeof(v_regs) <> 'array' THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-036', 'field', 'tax_registrations'));
    END IF;
    FOR x IN SELECT jsonb_array_elements_text(v_regs) LOOP
      IF x NOT IN ('GST_HST', 'PAYROLL') THEN
        PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-036', 'field', 'tax_registrations'));
      END IF;
    END LOOP;
    c := jsonb_set(c, '{tax}', coalesce(c->'tax', '{}') || jsonb_build_object('F-036', v_regs ? 'GST_HST',
                                                                             'F-041', v_regs ? 'PAYROLL'));
    IF NOT v_regs ? 'GST_HST' THEN c := c #- '{tax,F-037}' #- '{tax,F-038}' #- '{tax,F-039}' #- '{tax,F-040}'; END IF;
    IF NOT v_regs ? 'PAYROLL' THEN c := c #- '{tax,F-042}'; END IF;
  END IF;
  -- other required fields without a value are listed as unresolved (shown in the profile view and the worklist)
  u := public.tfai_settings_missing(c);
  RETURN jsonb_build_object('settings', public.tfai_settings_create(b.version_no, c, u, 'PROFILE_SET'));
END
$fn$;

-- account_register (R0 parameters): kind BANK→CHEQUING, CARD→CREDIT_CARD, OTHER_ASSET→INVESTMENT,
-- OTHER_LIABILITY→LOAN; identifier = the last four digits only (F-064: a longer number is refused, never truncated);
-- display_name = alias (F-060). The account id is reserved now and the account exists once the version is accepted.
CREATE FUNCTION public.tfai_tool_account_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_settings_version;
  c jsonb;
  v_id uuid := gen_random_uuid();
  acct jsonb;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');  -- the R0 catalogue action; the settings step requires MANAGE_SETTINGS
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));
  IF coalesce(p->>'kind', '') NOT IN ('BANK', 'CARD', 'OTHER_ASSET', 'OTHER_LIABILITY', 'CHEQUING', 'SAVINGS',
                                      'CREDIT_CARD', 'LINE_OF_CREDIT', 'LOAN', 'INVESTMENT') THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-061', 'field', 'kind'));
  END IF;
  acct := jsonb_strip_nulls(jsonb_build_object('account_id', v_id,
    'F-060', nullif(btrim(coalesce(p->>'display_name', '')), ''), 'F-061', CASE p->>'kind' WHEN 'BANK' THEN 'CHEQUING'
      WHEN 'CARD' THEN 'CREDIT_CARD' WHEN 'OTHER_ASSET' THEN 'INVESTMENT' WHEN 'OTHER_LIABILITY' THEN 'LOAN' ELSE p->>'kind' END,
    'F-062', nullif(btrim(coalesce(p->>'institution', '')), ''), 'F-063', p->'currency', 'F-064', p->'identifier',
    'F-065', p->'baseline_date', 'F-066', p->'baseline_balance', 'F-067', p->'statement_frequency'));
  FOR c IN SELECT jsonb_build_object('rule', k, 'field', f) FROM (VALUES ('F-060', 'display_name'),
             ('F-062', 'institution'), ('F-063', 'currency'), ('F-064', 'identifier'), ('F-065', 'baseline_date'),
             ('F-066', 'baseline_balance'), ('F-067', 'statement_frequency')) x(k, f)
            WHERE (k IN ('F-060', 'F-062', 'F-063', 'F-064') AND NOT acct ? k)
               OR (acct ? k AND NOT public.tfai_field_valid(k, acct->k)) LOOP
    PERFORM public.tfai_refuse('E-FIELD-RULE', c);  -- named by the R0 parameter the caller sent
  END LOOP;
  b := public.tfai_settings_base();
  c := coalesce(b.content, '{}');
  c := jsonb_set(c, '{accounts}', coalesce(c->'accounts', '[]') || jsonb_build_array(acct));
  RETURN jsonb_build_object('account_id', v_id, 'masked_identifier', '****' || (p->>'identifier'),
                            'settings', public.tfai_settings_create(b.version_no, c, public.tfai_settings_missing(c),
                                                                    'ACCOUNT_REGISTER'));
END
$fn$;

-- ledger_designate (R0 parameters): system_name F-090, ledger_identity F-096, readback_key F-097,
-- snapshot_mapping_id F-098. The designation is made when the version is accepted (with the R0 refusals).
CREATE FUNCTION public.tfai_tool_ledger_designate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_settings_version;
  c jsonb;
  l jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));
  b := public.tfai_settings_base();
  IF b.version_no IS NULL OR (public.tfai_profile_current(public.tfai_ctx_company_id())).version_no IS NULL THEN
    RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_company_quarantined(public.tfai_ctx_company_id())
     AND EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE superseded_at IS NULL) THEN
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';  -- §4.11: designation only if none exists
  END IF;
  l := jsonb_strip_nulls(jsonb_build_object('F-090', btrim(coalesce(p->>'system_name', '')),
         'F-096', lower(btrim(coalesce(p->>'ledger_identity', ''))), 'F-097', p->'readback_key',
         'F-098', p->'snapshot_mapping_id'));
  c := jsonb_set(coalesce(b.content, '{}'), '{ledger}', l);
  -- the same ledger again is a re-designation (R0): a new designation row, so exports under the old one stop counting
  RETURN jsonb_build_object('settings', public.tfai_settings_create(b.version_no, c, public.tfai_settings_missing(c),
    CASE WHEN b.state = 'ACCEPTED' AND b.content->'ledger' = l THEN 'LEDGER_REDESIGNATE' ELSE 'LEDGER_DESIGNATE' END));
END
$fn$;

-- profile_get: the R0 profile (what the computations use) with the accepted and pending settings
CREATE FUNCTION public.tfai_tool_profile_get(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_r0_profile_get(p) || jsonb_build_object(
    'settings', public.tfai_tool_settings_get(p),
    'unresolved', to_jsonb(coalesce((public.tfai_settings_accepted(public.tfai_ctx_company_id())).unresolved, '{}')))
$fn$;

-- skill_activate and workpaper_template_activate keep their own confirmation (the delta or template hash shown);
-- each activation is also recorded as an accepted settings version (SET-008). Refused while a version is pending.
CREATE FUNCTION public.tfai_settings_record_list(p_list text, p_value text, p_origin text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  acc public.tfai_settings_version := public.tfai_settings_accepted(v_cid);
  c jsonb;
  v_no integer;
BEGIN
  IF acc.version_no IS NULL THEN RETURN NULL; END IF;  -- no settings yet: the activation stands alone (R0)
  c := jsonb_set(acc.content, ARRAY[p_list], (SELECT coalesce(jsonb_agg(DISTINCT x ORDER BY x), '[]')
         FROM (SELECT jsonb_array_elements_text(coalesce(acc.content->p_list, '[]')) x UNION SELECT p_value) s));
  IF c = acc.content THEN RETURN public.tfai_settings_json(acc); END IF;
  UPDATE public.tfai_settings_version SET state = 'SUPERSEDED', superseded_at = now()
   WHERE company_id = v_cid AND version_no = acc.version_no;
  v_no := (SELECT max(version_no) FROM public.tfai_settings_version WHERE company_id = v_cid) + 1;
  INSERT INTO public.tfai_settings_version (company_id, version_no, state, base_version_no, accepted_base_no, content,
                                           content_sha256, material_sha256, unresolved, provenance, origin, impact,
                                           created_by, accepted_by, accepted_at, applied)
  VALUES (v_cid, v_no, 'ACCEPTED', acc.version_no, acc.version_no, c, public.tfai_settings_sha(c), public.tfai_settings_material(c),
          acc.unresolved, acc.provenance || jsonb_build_object(p_list || '/' || (
            SELECT i - 1 FROM jsonb_array_elements_text(c->p_list) WITH ORDINALITY e(x, i) WHERE x = p_value),
            jsonb_build_object('state', 'USER_CONFIRMED', 'by', public.tfai_ctx_user_id(), 'at', now())),
          p_origin, jsonb_build_object('changed', jsonb_build_array(p_list)), public.tfai_ctx_user_id(),
          public.tfai_ctx_user_id(), now(), acc.applied);
  PERFORM public.tfai_audit('SETTINGS_VERSION_CREATED', 'company:' || v_cid, jsonb_build_object(
    'version_no', v_no, 'state', 'ACCEPTED', 'origin', p_origin, 'changed', jsonb_build_array(p_list)));
  RETURN public.tfai_settings_json((SELECT s FROM public.tfai_settings_version s WHERE company_id = v_cid AND version_no = v_no));
END
$fn$;

CREATE FUNCTION public.tfai_tool_skill_activate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_res jsonb;
BEGIN
  PERFORM public.tfai_require('ACTIVATE_SKILL');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));
  IF EXISTS (SELECT 1 FROM public.tfai_settings_version WHERE company_id = public.tfai_ctx_company_id()
              AND state = 'PENDING_CONFIRMATION') THEN
    RAISE EXCEPTION 'E-SETTINGS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF p ? 'skill_version_id' AND public.tfai_field_scalar(p->'skill_version_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-068', 'field', 'skill_version_id'));
  END IF;
  v_res := public.tfai_r0_skill_activate(p);
  RETURN v_res || jsonb_build_object('settings', public.tfai_settings_record_list('skills', p->>'skill_version_id',
                                                                                 'SKILL_ACTIVATE'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_workpaper_template_activate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_res jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));
  IF EXISTS (SELECT 1 FROM public.tfai_settings_version WHERE company_id = public.tfai_ctx_company_id()
              AND state = 'PENDING_CONFIRMATION') THEN
    RAISE EXCEPTION 'E-SETTINGS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_field_scalar(p->'template_id') !~ '^[A-Z][A-Z0-9_]{2,40}$' THEN
    PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-069', 'field', 'template_id'));
  END IF;
  v_res := public.tfai_r0_workpaper_template_activate(p);
  RETURN v_res || jsonb_build_object('settings', public.tfai_settings_record_list('reports', p->>'template_id',
                                                                                 'TEMPLATE_ACTIVATE'));
END
$fn$;

-- checklist_ontario computes deadlines from the fiscal year end: it needs the year-end values confirmed (SET-005)
CREATE FUNCTION public.tfai_tool_checklist_ontario(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_settings_require_confirmed(public.tfai_ctx_company_id(), ARRAY['fiscal/F-050', 'fiscal/F-051']);
  RETURN public.tfai_r0_checklist_ontario(p);
END
$fn$;

-- worklist: the R0 company home plus the settings state (SET-004: unresolved fields; SET-008: a pending version waits
-- for confirmation; NFR-017: the CRA records arrangement)
CREATE FUNCTION public.tfai_tool_worklist(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_r0_worklist(p) || jsonb_build_object('settings', (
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

-- FC-01.15 after WP-01 (SET-008): the earlier proposals, read only, without the people fields (one user)
CREATE FUNCTION public.tfai_tool_settings_change_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('read_only', true, 'requests', coalesce(jsonb_agg(jsonb_build_object(
           'request_id', r.id, 'kind', r.kind, 'payload', r.payload, 'proposed_at', r.proposed_at, 'status', r.status,
           'decided_at', r.decided_at, 'applied_ref', r.applied_ref) ORDER BY r.proposed_at DESC, r.id)
           FILTER (WHERE p->>'status' IS NULL OR r.status = p->>'status'), '[]'))
    FROM public.tfai_settings_change_request r
$fn$;

-- ---------------------------------------------------------------------------- R0 data: settings version 1
-- Each company with an R0 profile gets an ACCEPTED version 1 built from its current profile, designation and
-- accounts (R0 data was in use). Values are ENTERED (origin R0_PROFILE): the user confirms them in the Settings view;
-- fields R0 never held are UNRESOLVED.
CREATE FUNCTION public.tfai_settings_from_r0(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  prof public.tfai_profile_version := public.tfai_profile_current(p_company);
  d record;
  c jsonb;
  v_start date := (prof.fields->>'fiscal_period_start')::date;
  v_end date;
  v_fye text := prof.fields->>'fiscal_year_end';
BEGIN
  v_end := public.tfai_fiscal_period_end(v_start, v_fye);
  c := jsonb_build_object('profile', jsonb_strip_nulls(jsonb_build_object(
         'F-010', CASE WHEN public.tfai_field_valid('F-010', coalesce(prof.fields->'legal_name', 'null'))
                       THEN prof.fields->>'legal_name' END,
         'F-023', prof.fields->>'functional_currency')),
       'tax', jsonb_build_object('F-036', coalesce(prof.fields->'tax_registrations', '[]') ? 'GST_HST',
                                 'F-041', coalesce(prof.fields->'tax_registrations', '[]') ? 'PAYROLL'),
       'fiscal', jsonb_build_object('F-050', split_part(v_fye, '-', 1)::int, 'F-051', split_part(v_fye, '-', 2)::int,
         'F-055', extract(year FROM v_end)::int,
         'periods', jsonb_build_array(jsonb_build_object('F-052', v_start, 'F-053', v_end, 'F-056', 'OPEN',
           'F-054', CASE WHEN v_end = (v_start + interval '1 year' - interval '1 day')::date THEN 'REGULAR' ELSE 'SHORT' END))),
       'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', a.id,
           'F-060', CASE WHEN public.tfai_field_valid('F-060', to_jsonb(a.display_name)) THEN a.display_name END,
           'F-061', CASE a.kind WHEN 'BANK' THEN 'CHEQUING' WHEN 'CARD' THEN 'CREDIT_CARD'
                                WHEN 'OTHER_ASSET' THEN 'INVESTMENT' ELSE 'LOAN' END,
           'F-062', CASE WHEN public.tfai_field_valid('F-062', to_jsonb(a.institution)) THEN a.institution END,
           'F-063', a.currency,
           'F-064', CASE WHEN right(a.masked_identifier, 4) ~ '^[0-9]{4}$' THEN right(a.masked_identifier, 4) END))
           ORDER BY a.created_at, a.id), '[]') FROM public.tfai_account a WHERE a.company_id = p_company),
       'skills', (SELECT coalesce(jsonb_agg(DISTINCT s.skill_version_id::text), '[]') FROM public.tfai_skill_activation s
                   WHERE s.company_id = p_company),
       'reports', (SELECT coalesce(jsonb_agg(DISTINCT t.template_id), '[]') FROM public.tfai_template_activation t
                    WHERE t.company_id = p_company));
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE company_id = p_company AND superseded_at IS NULL;
  IF FOUND THEN
    c := c || jsonb_build_object('ledger', jsonb_strip_nulls(jsonb_build_object(
           'F-090', CASE WHEN public.tfai_field_valid('F-090', to_jsonb(d.system_name)) THEN d.system_name END,
           'F-096', d.ledger_identity, 'F-097', d.readback_key, 'F-098', d.snapshot_mapping_id)));
  END IF;
  RETURN c;
END
$fn$;

-- The web channel's tool list (REV-024 entry point)
CREATE OR REPLACE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  -- WP-01 (FSD 1.0 FU-11 item 0): the R1a Settings view uses the settings, Skill activation and report choice tools
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  SELECT ws.* INTO s FROM public.tfai_web_session ws
    JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
    JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
    JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
   WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'APP', p_tool, s.user_id, s.connection_id, 'web-app', p_binding, p_token_sha256)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', s.user_id::text,
                                                                   'connection_id', s.connection_id));
END
$function$;


DO $do$
DECLARE
  f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND ((p.proname LIKE 'tfai\_settings\_%'  -- the R0 ones stay as they are
                  AND p.proname NOT IN ('tfai_settings_change_guard', 'tfai_settings_request_json')) OR p.proname IN (
                  'tfai_tool_settings_get', 'tfai_tool_settings_submit', 'tfai_tool_settings_confirm',
                  'tfai_tool_settings_value_confirm', 'tfai_tool_profile_set', 'tfai_tool_profile_get',
                  'tfai_tool_account_register', 'tfai_tool_ledger_designate', 'tfai_tool_skill_activate',
                  'tfai_tool_workpaper_template_activate', 'tfai_tool_checklist_ontario',
                  'tfai_tool_settings_change_list', 'tfai_tool_worklist')) LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ------------------------------------------------------------------------------------------------ catalogue
-- FC-01.15 after WP-01: the propose and decide tools are retired (one user confirms the settings version itself);
-- the list stays, read only. The R0 settings tools keep their names and become settings submissions.
DELETE FROM public.tfai_tool WHERE name IN ('settings_change_propose', 'settings_change_decide');
UPDATE public.tfai_tool SET description = 'Earlier settings change proposals of the company, read only.'
 WHERE name = 'settings_change_list';
UPDATE public.tfai_tool SET description = 'Submit the profile fields (legal name, functional currency, fiscal year end, '
       || 'current period start, GST_HST and PAYROLL registrations) as a settings version; confirm it with settings_confirm.'
 WHERE name = 'profile_set';
UPDATE public.tfai_tool SET description = 'Submit a new bank, card or other account (alias, kind, institution, currency, '
       || 'last four digits only) as a settings version; the account exists once the version is confirmed.'
 WHERE name = 'account_register';
UPDATE public.tfai_tool SET description = 'Submit the designated ledger (name, identity, readback key, snapshot mapping) '
       || 'as a settings version; the designation is made when the version is confirmed.'
 WHERE name = 'ledger_designate';
UPDATE public.tfai_tool SET description = 'Current R0 profile and ledger designation with the accepted and pending '
       || 'company settings.'
 WHERE name = 'profile_get';
-- SET-012 (4): one user, so no tool text mentions roles, invitations or members (FU-35)
UPDATE public.tfai_tool SET description = 'Record that the approved version was posted in the designated ledger '
       || '(consumes the approval).'
 WHERE name = 'posting_attest';
UPDATE public.tfai_tool SET description = 'The caller''s companies (company switcher).' WHERE name = 'company_list';
UPDATE public.tfai_tool SET description = 'Owner: switch an unfinished task to another permitted provider: the running '
       || 'run is rejected as stale, the task pauses with epoch + 1 and a checkpoint; budgets are kept; a new run starts '
       || 'only when the user starts it.'
 WHERE name = 'task_switch_provider';
UPDATE public.tfai_tool SET description = 'Source state change: UNRESOLVED to PROCESSED, or evidence quality, with a '
       || 'reason and the current version.'
 WHERE name = 'source_transition';
UPDATE public.tfai_tool SET description = 'Owner: the company''s full export in the result (tables as JSON Lines, files, '
       || 'README, SHA256SUMS, source hashes); approvals marked non-executable; secret scan first; nothing stored.'
 WHERE name = 'full_export';
UPDATE public.tfai_tool SET description = 'Custody status event: the Owner attests COMPLETE with an evidence source, or '
       || 'records an INCOMPLETE gap.'
 WHERE name = 'custody_record';
UPDATE public.tfai_tool SET description = 'Write the result of a MANUAL run from the JSON response the user uploaded as '
       || 'a source (same guards as task_run_result)'
 WHERE name = 'task_run_result_manual';
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('settings_get', 'tfai_tool_settings_get', 'DENY_SETTINGS_READ', NULL, NULL, true, NULL, false, false, '{}',
   'Company settings: the accepted and pending versions with each value''s provenance, the unresolved fields and the history.'),
  ('settings_submit', 'tfai_tool_settings_submit', 'DENY_SETTINGS_SUBMIT', NULL, NULL, false, 'MANAGE_SETTINGS', false,
   true, '{base_version_no,content,unresolved}',
   'Submit the whole company settings content as a new version from the current one; a material change waits for '
   || 'settings_confirm and lists what it affects.'),
  ('settings_confirm', 'tfai_tool_settings_confirm', 'DENY_SETTINGS_CONFIRM', 'settings_version', 'version_no', false,
   'MANAGE_SETTINGS', false, true, '{version_no,content_sha256,confirm_fields}',
   'Confirm the exact pending settings version (number and content hash shown); it takes effect now.'),
  ('settings_value_confirm', 'tfai_tool_settings_value_confirm', 'DENY_SETTINGS_VALUE_CONFIRM', 'settings_version',
   'version_no', false, 'MANAGE_SETTINGS', false, false, '{version_no,field,value,basis,document_source_id}',
   'Confirm one accepted settings value as correct, or record that it matches a CPA-prepared document of the company.');

-- ---------------------------------------------------------------------------- R0 data: settings version 1
-- Run by tfai_svc (its own functions) through policies that exist only inside this migration's transaction.
CREATE POLICY tfai_wp01_tmp_account ON public.tfai_account FOR SELECT TO tfai_svc USING (true);
CREATE POLICY tfai_wp01_tmp_skill ON public.tfai_skill_activation FOR SELECT TO tfai_svc USING (true);
CREATE POLICY tfai_wp01_tmp_template ON public.tfai_template_activation FOR SELECT TO tfai_svc USING (true);
CREATE POLICY tfai_wp01_tmp_settings ON public.tfai_settings_version FOR INSERT TO tfai_svc WITH CHECK (true);
GRANT SELECT ON public.tfai_account, public.tfai_skill_activation, public.tfai_template_activation TO tfai_svc;
GRANT INSERT ON public.tfai_settings_version TO tfai_svc;
SET LOCAL ROLE tfai_svc;
INSERT INTO public.tfai_settings_version (company_id, version_no, state, content, content_sha256, material_sha256,
                                         unresolved, origin, accepted_at, impact)
SELECT x.company_id, 1, 'ACCEPTED', x.c, public.tfai_settings_sha(x.c), public.tfai_settings_material(x.c),
       ARRAY(SELECT DISTINCT m FROM unnest(public.tfai_settings_missing(x.c)) m ORDER BY m), 'R0_PROFILE', now(),
       jsonb_build_object('changed', '[]'::jsonb, 'note', 'converted from the R0 profile; values to be confirmed')
  FROM (SELECT DISTINCT pv.company_id, public.tfai_settings_from_r0(pv.company_id) AS c
          FROM public.tfai_profile_version pv) x;
RESET ROLE;
REVOKE SELECT ON public.tfai_account, public.tfai_skill_activation, public.tfai_template_activation FROM tfai_svc;
REVOKE INSERT ON public.tfai_settings_version FROM tfai_svc;
DROP POLICY tfai_wp01_tmp_account ON public.tfai_account;
DROP POLICY tfai_wp01_tmp_skill ON public.tfai_skill_activation;
DROP POLICY tfai_wp01_tmp_template ON public.tfai_template_activation;
DROP POLICY tfai_wp01_tmp_settings ON public.tfai_settings_version;

-- ---------------------------------------------------------------------------- schema head 6
-- The tool catalogue changed (settings tools added, the two request tools retired): a Worker build is tested against
-- head 6 (wrangler.toml SCHEMA_HEAD_MIN/MAX).
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 6;
UPDATE public.tfai_instance SET schema_head = 6;
