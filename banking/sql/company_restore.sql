-- Step 6 of the next version (R-222, TFAI-DEC-NEXT-006): one company of a TFAI-BACKUP-3 set restored alone into the installation that made the set, without touching the others.
-- Called only by the Operator command "tfai_recover restore-company" (operations/recover.py) as the owner of the release tables, tfai_migrator, in ONE transaction:
--   company_restore_begin   the checks; every call of the installation waits (the fence of the maintenance mode); the rows of the company are cleared; the digest of all the others
--   company_restore_load    the rows of the company from one part of the set; what was written is compared with the set at once
--   company_restore_finish  counts; the digest of the others is what it was; foreign keys (validated), triggers and row security as before; approvals go back to the review;
--                           every file in the Drive of the platform is looked at again
-- The history of the installation and the present rights stay (company_restore_keeps): missing rows of the set are added there, present ones are never changed.
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
-- everything a set holds that does not belong to this company, whatever row security says
CREATE FUNCTION tfai_bk.others_digest(p_company uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
SET IntervalStyle = 'postgres'
AS $f$
DECLARE r record; v_h text; v_lines text := '';
BEGIN
  FOR r IN SELECT k.tbl, a.attname::text AS col FROM tfai_bk.table_class k JOIN pg_class c ON c.relname::text = k.tbl AND c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
             LEFT JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = CASE k.tbl WHEN 'tfai_company' THEN 'id' ELSE 'company_id' END AND NOT a.attisdropped
            WHERE k.class IN ('BUSINESS_HISTORY', 'REINIT') ORDER BY k.tbl COLLATE "C" LOOP
    EXECUTE format('SELECT count(*) || '' '' || encode(sha256(convert_to(coalesce(string_agg(encode(sha256(convert_to(to_jsonb(t)::text, ''UTF8'')), ''hex''), chr(10) ORDER BY %s), ''''), ''UTF8'')), ''hex'') FROM public.%I t %s',
                   tfai_bk.pk_order(r.tbl, 't'), r.tbl, CASE WHEN r.col IS NOT NULL THEN format('WHERE t.%I IS DISTINCT FROM $1', r.col) ELSE '' END) INTO v_h USING p_company;
    v_lines := v_lines || r.tbl || ' ' || v_h || chr(10);
  END LOOP;
  RETURN encode(sha256(convert_to(v_lines, 'UTF8')), 'hex');
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.others_digest(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.others_digest(uuid) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_validity_invalidate(uuid, text, text, text, bigint, text) TO tfai_migrator;
RESET ROLE;

CREATE FUNCTION tfai_bk.company_restore_keeps(p_tbl text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT p_tbl IN ('tfai_audit_event', 'tfai_event_log', 'tfai_drill_receipt', 'tfai_op_operation',                              -- the history
                   'tfai_membership', 'tfai_client', 'tfai_client_use', 'tfai_client_share', 'tfai_company_holder', 'tfai_holder_offer', 'tfai_cpa_wanted', 'tfai_leave',
                   'tfai_platform_access', 'tfai_platform_view',                                                                   -- who may do what
                   'tfai_store')                                                                                                   -- the place of the files
$f$;

CREATE FUNCTION tfai_bk.company_restore_begin(p_manifest jsonb, p_company uuid, p_unsaved boolean) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE
  i public.tfai_instance; c public.tfai_company; r record; n bigint; v_forced text[]; v_trig jsonb; v_fk jsonb; v_saved bigint; v_new bigint; v_others text; v_schema text;
  v_files jsonb; v_sources bigint; v_cleared bigint := 0;
BEGIN
  IF current_user::text <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid = 'public.tfai_company'::regclass)) THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET: the restore runs as the owner of the release tables (tfai_migrator), not %', current_user;
  END IF;
  PERFORM set_config('lock_timeout', '30s', true);
  BEGIN
    PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
    FOR r IN SELECT relname::text AS t FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' ORDER BY relname::text COLLATE "C" LOOP
      EXECUTE format('LOCK TABLE public.%I IN ACCESS EXCLUSIVE MODE', r.t);
    END LOOP;
  EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET-LOCKED: a backup, a maintenance or a long call holds the database; try again';
  END;
  v_schema := tfai_bk.schema_fingerprint() ->> 'schema_sha256';
  SELECT coalesce(array_agg(relname::text ORDER BY relname::text COLLATE "C"), '{}') INTO v_forced FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND relforcerowsecurity;
  FOR r IN SELECT unnest(v_forced) AS t LOOP EXECUTE format('ALTER TABLE public.%I NO FORCE ROW LEVEL SECURITY', r.t); END LOOP;
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1;
  IF i.instance_uid IS DISTINCT FROM (p_manifest #>> '{instance,instance_uid}')::uuid THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET: % is not the installation the set was taken from; one company is restored only there', current_database();
  END IF;
  IF i.mode = 'RESTORED_QUARANTINE' OR p_manifest #>> '{instance,mode}' = 'RESTORED_QUARANTINE' OR i.instance_epoch IS DISTINCT FROM (p_manifest #>> '{instance,instance_epoch}')::uuid THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET: the whole installation was restored after this set was made, or is not released yet; take a set made since then';
  END IF;
  IF v_schema IS DISTINCT FROM (p_manifest #>> '{schema,schema_sha256}') THEN
    RAISE EXCEPTION 'E-RECOVER-SCHEMA: the set was made by another release; one company is restored alone only from a set of the present release';
  END IF;
  SELECT * INTO c FROM public.tfai_company WHERE id = p_company;
  IF c.id IS NULL THEN RAISE EXCEPTION 'E-BK-COMPANY: % is not a company of this installation', p_company; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_reset_request q WHERE q.subject_company = p_company AND q.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')) THEN
    RAISE EXCEPTION 'E-RECOVER-COMPANY: a reset, archive or deletion of this company waits for its confirmation; cancel it first';
  END IF;
  -- what the company holds now is replaced: a complete set must hold it, unless the operator says that it may be lost
  SELECT max(s.last_audit_id) INTO v_saved FROM tfai_bk.backup_set s WHERE s.state IN ('COMPLETE', 'RELEASED');
  SELECT count(*) INTO v_new FROM public.tfai_audit_event a WHERE a.company_id = p_company AND a.id > coalesce(v_saved, 0);
  IF v_new > 0 AND NOT coalesce(p_unsaved, false) THEN
    RAISE EXCEPTION 'E-RECOVER-UNSAVED: % entries of this company are newer than the newest complete set; make a set first, or say --unsaved', v_new;
  END IF;
  SELECT coalesce(jsonb_agg(f.name ORDER BY f.made_at, f.id), '[]'::jsonb) INTO v_files FROM public.tfai_store_file f
   WHERE f.company_id = p_company AND f.role = 'INBOX' AND f.state = 'READY' AND f.made_at > (p_manifest ->> 'created_at')::timestamptz;
  SELECT count(*) INTO v_sources FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.uploaded_at > (p_manifest ->> 'created_at')::timestamptz;
  v_others := tfai_bk.others_digest(p_company);
  SELECT coalesce(jsonb_agg(jsonb_build_array(k.relname::text, t.tgname::text, t.tgenabled::text) ORDER BY k.relname::text COLLATE "C", t.tgname::text COLLATE "C"), '[]'::jsonb) INTO v_trig
    FROM pg_trigger t JOIN pg_class k ON k.oid = t.tgrelid WHERE k.relnamespace = 'public'::regnamespace AND k.relkind = 'r' AND NOT t.tgisinternal;
  SELECT coalesce(jsonb_agg(jsonb_build_array(k.conrelid::regclass::text, k.conname::text, pg_get_constraintdef(k.oid)) ORDER BY k.conrelid::regclass::text COLLATE "C", k.conname::text COLLATE "C"), '[]'::jsonb)
    INTO v_fk FROM pg_constraint k WHERE k.connamespace = 'public'::regnamespace AND k.contype = 'f';
  FOR r IN SELECT DISTINCT x ->> 0 AS t FROM jsonb_array_elements(v_trig) x LOOP EXECUTE format('ALTER TABLE public.%I DISABLE TRIGGER USER', r.t); END LOOP;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS con FROM jsonb_array_elements(v_fk) x LOOP EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', r.rel, r.con); END LOOP;
  FOR r IN SELECT k.relname::text AS t FROM pg_class k JOIN pg_attribute a ON a.attrelid = k.oid AND a.attname = 'company_id' AND NOT a.attisdropped
            WHERE k.relnamespace = 'public'::regnamespace AND k.relkind = 'r' AND NOT tfai_bk.company_restore_keeps(k.relname::text) ORDER BY 1 LOOP
    EXECUTE format('DELETE FROM public.%I WHERE company_id = $1', r.t) USING p_company;
    GET DIAGNOSTICS n = ROW_COUNT;
    v_cleared := v_cleared + n;
  END LOOP;
  DELETE FROM public.tfai_company WHERE id = p_company;
  RETURN jsonb_build_object('forced', to_jsonb(v_forced), 'triggers', v_trig, 'foreign_keys', v_fk, 'others', v_others, 'schema', v_schema, 'was', c.workspace_state,
    'rows_cleared', v_cleared, 'newer_than_the_newest_set', v_new, 'files_after_the_set', v_files, 'documents_after_the_set', v_sources);
END
$f$;

CREATE FUNCTION tfai_bk.company_restore_load(p_company uuid, p_tbl text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
SET IntervalStyle = 'postgres'
AS $f$
DECLARE v_all text[]; v_cols text; v_bad bigint; v_n integer; v_keep boolean := tfai_bk.company_restore_keeps(p_tbl);
BEGIN
  SELECT array_agg(a.attname::text ORDER BY a.attname::text COLLATE "C"), string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum) FILTER (WHERE a.attgenerated = '')
    INTO v_all, v_cols FROM pg_attribute a WHERE a.attrelid = format('public.%I', p_tbl)::regclass AND a.attnum > 0 AND NOT a.attisdropped;
  SELECT count(*) INTO v_bad FROM jsonb_array_elements(p_rows) e
   WHERE (e ->> CASE p_tbl WHEN 'tfai_company' THEN 'id' ELSE 'company_id' END) IS DISTINCT FROM p_company::text
      OR (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM v_all;
  IF v_bad > 0 THEN RAISE EXCEPTION 'E-RECOVER-COLUMNS: % rows of % are not rows of this company with the table''s columns', v_bad, p_tbl; END IF;
  EXECUTE format('WITH i AS (INSERT INTO public.%1$I AS t (%2$s) OVERRIDING SYSTEM VALUE SELECT %2$s FROM jsonb_populate_recordset(NULL::public.%1$I, $1) %3$s RETURNING to_jsonb(t.*) AS j) '
                 'SELECT (SELECT count(*) FROM i), (SELECT count(*) FROM (SELECT j FROM i EXCEPT SELECT e FROM jsonb_array_elements($1) e) d)',
                 p_tbl, v_cols, CASE WHEN v_keep THEN 'ON CONFLICT DO NOTHING' ELSE '' END) INTO v_n, v_bad USING p_rows;
  IF v_bad > 0 OR (NOT v_keep AND v_n <> jsonb_array_length(p_rows)) THEN
    RAISE EXCEPTION 'E-RECOVER-DIGEST: % rows of % are not what the set holds', v_bad, p_tbl;
  END IF;
  RETURN v_n;
END
$f$;

CREATE FUNCTION tfai_bk.company_restore_finish(p_manifest jsonb, p_company uuid, p_state jsonb, p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE
  r record; n bigint; v_set text := p_manifest ->> 'set_id'; v_back jsonb := '[]'::jsonb; v_posted jsonb; v_agents bigint; v_people jsonb; v_res jsonb;
BEGIN
  FOR r IN SELECT k.relname::text AS t, CASE k.relname WHEN 'tfai_company' THEN 'id' ELSE 'company_id' END AS col FROM pg_class k
            WHERE k.relnamespace = 'public'::regnamespace AND k.relkind = 'r' AND NOT tfai_bk.company_restore_keeps(k.relname::text)
              AND (k.relname = 'tfai_company' OR EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = k.oid AND a.attname = 'company_id' AND NOT a.attisdropped)) ORDER BY 1 LOOP
    EXECUTE format('SELECT count(*) FROM public.%I WHERE %I = $1', r.t, r.col) INTO n USING p_company;
    IF n <> coalesce((p_rows ->> r.t)::bigint, 0) THEN RAISE EXCEPTION 'E-RECOVER-ROWS: % holds % rows of the company, the set %', r.t, n, coalesce(p_rows ->> r.t, '0'); END IF;
  END LOOP;
  IF tfai_bk.others_digest(p_company) IS DISTINCT FROM p_state ->> 'others' THEN
    RAISE EXCEPTION 'E-RECOVER-OTHERS: rows of another company would change; nothing was kept';
  END IF;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS con, x ->> 2 AS def FROM jsonb_array_elements(p_state -> 'foreign_keys') x LOOP
    EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I %s', r.rel, r.con, r.def);  -- validated as it is added
  END LOOP;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS tg, x ->> 2 AS en FROM jsonb_array_elements(p_state -> 'triggers') x LOOP
    EXECUTE format('ALTER TABLE public.%I %s TRIGGER %I', r.rel, CASE r.en WHEN 'O' THEN 'ENABLE' WHEN 'A' THEN 'ENABLE ALWAYS' WHEN 'R' THEN 'ENABLE REPLICA' ELSE 'DISABLE' END, r.tg);
  END LOOP;
  -- from here on: what may not come back as it was. An approval of that day may have been carried out since then, so a person approves again.
  FOR r IN SELECT p.id FROM public.tfai_proposal p WHERE p.company_id = p_company AND p.status = 'APPROVED_PENDING_POSTING' ORDER BY p.id LOOP
    IF public.tfai_validity_invalidate(r.id, 'RESTORE_RELEASE', 'backup:' || v_set, 'SYSTEM', NULL) THEN v_back := v_back || to_jsonb(r.id); END IF;
  END LOOP;
  SELECT coalesce(jsonb_agg(p.id ORDER BY p.id), '[]'::jsonb) INTO v_posted FROM public.tfai_proposal p WHERE p.company_id = p_company AND p.status = 'POSTED_PENDING_VERIFICATION';
  UPDATE public.tfai_agent_binding b SET status = 'REVOKED', revoked_at = clock_timestamp(), revoke_reason = 'AGENT_REVOKED'
   WHERE b.company_id = p_company AND b.status = 'ACTIVE' AND NOT EXISTS (SELECT 1 FROM public.tfai_agent a WHERE a.id = b.agent_id AND a.status = 'ACTIVE');
  GET DIAGNOSTICS v_agents = ROW_COUNT;
  -- the files in the Drive of the platform: none of them goes to the trash any more, and each one is looked at
  UPDATE public.tfai_store_trash t SET done_at = clock_timestamp() WHERE t.done_at IS NULL AND EXISTS (SELECT 1 FROM public.tfai_store_file f WHERE f.company_id = p_company AND f.drive_id = t.drive_id);
  UPDATE public.tfai_store_file SET tried_at = NULL WHERE company_id = p_company AND state = 'READY';
  UPDATE public.tfai_store SET check_from = clock_timestamp() WHERE company_id = p_company;
  SELECT coalesce(jsonb_agg(DISTINCT u.email), '[]'::jsonb) INTO v_people FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id WHERE m.company_id = p_company AND m.revoked_at IS NULL;
  v_res := jsonb_build_object('company_id', p_company, 'set_id', v_set, 'set_created_at', p_manifest ->> 'created_at', 'was', p_state -> 'was', 'rows_cleared', p_state -> 'rows_cleared',
    'rows_loaded', (SELECT coalesce(sum(value::bigint), 0) FROM jsonb_each_text(p_rows) WHERE NOT tfai_bk.company_restore_keeps(key)),
    'newer_than_the_newest_set', p_state -> 'newer_than_the_newest_set', 'documents_after_the_set', p_state -> 'documents_after_the_set', 'agents_unbound', v_agents);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'OPERATOR', 'COMPANY_RESTORED', 'backup:' || v_set, v_res);
  SET CONSTRAINTS ALL IMMEDIATE;  -- ALTER TABLE refuses a table with pending trigger events
  FOR r IN SELECT jsonb_array_elements_text(p_state -> 'forced') AS t LOOP EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', r.t); END LOOP;
  IF tfai_bk.schema_fingerprint() ->> 'schema_sha256' IS DISTINCT FROM p_state ->> 'schema' THEN RAISE EXCEPTION 'E-RECOVER-SCHEMA: the schema is not what it was before'; END IF;
  RETURN v_res || jsonb_build_object('others_unchanged', true, 'files_after_the_set', p_state -> 'files_after_the_set', 'approvals_back_to_review', v_back, 'posted_not_verified', v_posted, 'people_with_access', v_people);
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.company_restore_keeps(text), tfai_bk.company_restore_begin(jsonb, uuid, boolean), tfai_bk.company_restore_load(uuid, text, jsonb),
  tfai_bk.company_restore_finish(jsonb, uuid, jsonb, jsonb) FROM PUBLIC;
