-- B-20 full export, offboarding and custody status (FSD 0.3 FC-10.06–10.08, W9) as Architecture H-1
-- tools. The export is returned in the tool result (JSON Lines per table, company, members, README,
-- SHA256SUMS; blob bytes by storage key and hash, fetched through source_download); nothing is
-- stored and no URL exists. Confirmations and activations are flagged non_executable. A secret
-- sentinel and secret patterns are scanned before anything is returned. No deletion anywhere.
-- Executed by tfai_migrator; functions owned by tfai_svc.

-- a random server-side secret that no business row may ever contain (the export refuses if one does)
CREATE TABLE public.tfai_secret_sentinel (
  id smallint PRIMARY KEY CHECK (id = 1),
  value text NOT NULL
);
INSERT INTO public.tfai_secret_sentinel VALUES (1, 'TFAI-SECRET-SENTINEL-' || replace(gen_random_uuid()::text, '-', ''));
REVOKE ALL ON public.tfai_secret_sentinel FROM PUBLIC;
GRANT SELECT ON public.tfai_secret_sentinel TO tfai_svc;

CREATE TABLE public.tfai_offboarding (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  revoked jsonb NOT NULL CHECK (jsonb_typeof(revoked) = 'array'),
  export_sha256 text NOT NULL CHECK (export_sha256 ~ '^[0-9a-f]{64}$'),
  PRIMARY KEY (company_id, id)
);
CREATE TABLE public.tfai_custody_event (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  status text NOT NULL CHECK (status IN ('COMPLETE', 'INCOMPLETE')),
  evidence_source_id uuid,
  gap_text text NOT NULL DEFAULT '' CHECK (length(gap_text) <= 1000),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id),
  FOREIGN KEY (company_id, evidence_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK (status <> 'COMPLETE' OR evidence_source_id IS NOT NULL),
  CHECK (status <> 'INCOMPLETE' OR gap_text <> '')
);
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_offboarding', 'tfai_custody_event'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);  -- append-only
  END LOOP;
END
$do$;
CREATE POLICY tfai_offboarding_app_insert ON public.tfai_offboarding FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
-- COMPLETE only by the Owner; INCOMPLETE by any member (FC-10.08)
CREATE POLICY tfai_custody_event_app_insert ON public.tfai_custody_event FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND actor_id = (SELECT public.tfai_ctx_user_id())
              AND (status = 'INCOMPLETE' OR (SELECT public.tfai_ctx_role()) = 'OWNER'));

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_export_secret_found(p_text text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT strpos(p_text, (SELECT value FROM public.tfai_secret_sentinel WHERE id = 1)) > 0
      OR p_text ~ '(pbkdf2_sha256\$|argon2\$argon2|bcrypt\$|md5\$[A-Za-z0-9]{6,}\$|AGE-SECRET-KEY-1|-----BEGIN [A-Z ]*PRIVATE KEY)'
$fn$;

CREATE FUNCTION public.tfai_sha256_text(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(p, 'UTF8')), 'hex')
$fn$;

-- the company's full export (current company only, through row security)
CREATE FUNCTION public.tfai_full_export() RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  t record;
  v_text text;
  files jsonb := '{}'::jsonb;
  blobs jsonb;
  v_sums text;
  v_label text := CASE WHEN public.tfai_company_quarantined(v_cid) THEN 'FULL EXPORT — QUARANTINED' ELSE 'FULL EXPORT' END;
  v_tables text[] := '{}';
BEGIN
  FOR t IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname LIKE 'tfai\_%' AND c.relrowsecurity
              AND c.relname NOT IN ('tfai_company', 'tfai_invitation')  -- company row and invitations: below, without token hashes
              AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped)
              AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
                                AND NOT has_column_privilege(c.oid, a.attnum, 'SELECT'))
            ORDER BY c.relname LOOP
    EXECUTE format('SELECT coalesce(string_agg(x::text || E''\n'', '''' ORDER BY x::text), '''') FROM ('
                   'SELECT to_jsonb(r) || %s AS x FROM public.%I r WHERE r.company_id = $1) q',
                   CASE WHEN t.relname IN ('tfai_confirmation', 'tfai_skill_activation', 'tfai_template_activation')
                        THEN '''{"non_executable": true}''::jsonb' ELSE '''{}''::jsonb' END, t.relname)
      INTO v_text USING v_cid;
    files := files || jsonb_build_object('tables/' || t.relname || '.jsonl', v_text);
    v_tables := v_tables || t.relname::text;
  END LOOP;
  files := files || jsonb_build_object(
    'company.json', (SELECT jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'workspace_state',
                       c.workspace_state, 'created_at', c.created_at)::text FROM public.tfai_company c WHERE c.id = v_cid),
    'members.json', public.tfai_tool_member_list('{}'::jsonb)::text);
  SELECT coalesce(jsonb_agg(jsonb_build_object('storage_key', b.storage_key, 'sha256', b.sha256, 'size_bytes', b.size_bytes)
                            ORDER BY b.storage_key), '[]')
    INTO blobs FROM public.tfai_source_blob b WHERE b.company_id = v_cid;
  files := files || jsonb_build_object('README.md',
    '# ' || v_label || E'\n\nCompany: ' || v_cid || E'\nGenerated: ' || now() || E'\n\n'
    || E'- `tables/<table>.jsonl`: every row of this company, one JSON object per line.\n'
    || E'- `company.json`, `members.json`: the company and its memberships and invitations (no token hashes).\n'
    || E'- `blobs/<storage_key>`: source files, listed in SHA256SUMS by hash; fetch each through source_download.\n'
    || E'- Confirmations and activations carry `non_executable: true`: they are history and authorize nothing.\n'
    || E'- Not included: password hashes, sessions, invitation token hashes, connections and other secrets.\n'
    || E'- Nothing was deleted; the export is not stored by the product.\n\nTables: ' || array_to_string(v_tables, ', ')
    || E'\n');
  SELECT string_agg(h || '  ' || n, E'\n' ORDER BY n) || E'\n' INTO v_sums FROM (
    SELECT public.tfai_sha256_text(value) h, key n FROM jsonb_each_text(files)
    UNION ALL SELECT b->>'sha256', 'blobs/' || (b->>'storage_key') FROM jsonb_array_elements(blobs) b) s;
  IF public.tfai_export_secret_found(files::text || v_sums) THEN
    RAISE EXCEPTION 'E-EXPORT-SECRET' USING ERRCODE = 'TFA01';  -- nothing leaves
  END IF;
  RETURN jsonb_build_object('label', v_label, 'company_id', v_cid, 'generated_at', now(), 'files', files,
                            'SHA256SUMS', v_sums, 'blobs', blobs, 'secret_scan', 'CLEAN');
END
$fn$;

CREATE FUNCTION public.tfai_tool_full_export(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
BEGIN
  PERFORM public.tfai_require('FULL_EXPORT');
  v := public.tfai_full_export();
  PERFORM public.tfai_audit('FULL_EXPORT', 'company:' || public.tfai_ctx_company_id(),
                            jsonb_build_object('sha256sums', public.tfai_sha256_text(v->>'SHA256SUMS'), 'label', v->>'label'));
  RETURN v;
END
$fn$;

-- FC-10.07 offboarding: revoke non-Owner memberships, export, record; no deletion
CREATE FUNCTION public.tfai_tool_company_offboard(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m record;
  revoked jsonb := '[]'::jsonb;
  v jsonb;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('FULL_EXPORT');
  FOR m IN SELECT id FROM public.tfai_membership WHERE status = 'ACTIVE' AND role <> 'OWNER' ORDER BY id LOOP
    PERFORM public.tfai_change_membership(public.tfai_ctx_company_id(), m.id, 'REVOKE', NULL);
    revoked := revoked || to_jsonb(m.id);
  END LOOP;
  v := public.tfai_full_export();
  INSERT INTO public.tfai_offboarding (company_id, actor_id, revoked, export_sha256)
  VALUES (public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), revoked, public.tfai_sha256_text(v->>'SHA256SUMS'))
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('COMPANY_OFFBOARDED', 'company:' || public.tfai_ctx_company_id(),
                            jsonb_build_object('offboarding_id', v_id, 'revoked', revoked));
  RETURN jsonb_build_object('offboarding_id', v_id, 'revoked', revoked, 'export', v);
END
$fn$;

-- FC-10.08 custody status: append-only events; UNVERIFIED until the first one
CREATE FUNCTION public.tfai_tool_custody_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_status text := coalesce(p->>'status', '');
  v_ev uuid := public.tfai_uuid(p->>'evidence_source_id');
  v_gap text := left(btrim(coalesce(p->>'gap', '')), 1000);
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  IF v_status NOT IN ('COMPLETE', 'INCOMPLETE') THEN RAISE EXCEPTION 'E-INPUT-STATUS' USING ERRCODE = 'TFA01'; END IF;
  IF v_status = 'COMPLETE' THEN
    PERFORM public.tfai_require('MANAGE_SETTINGS');  -- the Owner attests completeness
    PERFORM 1 FROM public.tfai_source_record WHERE id = v_ev;
    IF v_ev IS NULL OR NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  ELSIF v_gap = '' THEN
    RAISE EXCEPTION 'E-INPUT-GAP' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_custody_event (company_id, status, evidence_source_id, gap_text, actor_id)
  VALUES (public.tfai_ctx_company_id(), v_status, CASE WHEN v_status = 'COMPLETE' THEN v_ev END,
          public.tfai_mask_digits(v_gap), public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('CUSTODY_' || v_status, 'company:' || public.tfai_ctx_company_id(),
                            jsonb_build_object('custody_event_id', v_id));
  RETURN jsonb_build_object('custody_event_id', v_id, 'status', v_status);
END
$fn$;

CREATE FUNCTION public.tfai_tool_custody_status(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'status', coalesce((SELECT status FROM public.tfai_custody_event ORDER BY at DESC, id DESC LIMIT 1), 'UNVERIFIED'),
    'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('status', e.status, 'evidence_source_id', e.evidence_source_id,
                  'gap', e.gap_text, 'actor_id', e.actor_id, 'at', e.at) ORDER BY e.at, e.id), '[]')
                  FROM public.tfai_custody_event e))
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_export_secret_found', 'tfai_sha256_text', 'tfai_full_export', 'tfai_tool_full_export',
                'tfai_tool_company_offboard', 'tfai_tool_custody_record', 'tfai_tool_custody_status') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, description) VALUES
  ('full_export', 'tfai_tool_full_export', 'DENY_FULL_EXPORT', NULL, NULL, false, 'FULL_EXPORT', false, true,
   'Owner: the company''s full export in the result (tables as JSON Lines, members, README, SHA256SUMS, source '
   'hashes); approvals marked non-executable; secret scan first; nothing stored.'),
  ('company_offboard', 'tfai_tool_company_offboard', 'DENY_COMPANY_OFFBOARD', NULL, NULL, false, 'FULL_EXPORT', true, false,
   'Owner: revoke every non-Owner membership, produce the full export and keep an offboarding record; no data is erased.'),
  ('custody_record', 'tfai_tool_custody_record', 'DENY_CUSTODY_RECORD', NULL, NULL, false, 'RAISE_EXCEPTION', false, false,
   'Custody status event: the Owner attests COMPLETE with an evidence source; any member records an INCOMPLETE gap.'),
  ('custody_status', 'tfai_tool_custody_status', 'DENY_CUSTODY_READ', NULL, NULL, true, NULL, false, false,
   'Current custody status (UNVERIFIED until the first event) with its full history.');
