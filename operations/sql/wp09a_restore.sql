-- WP-09a increment B: restore of a TFAI-BACKUP-3 set into a fresh isolated database (FSD 1.0 FU-8, FU-33 (b) step 3;
-- TFAI-BDR-S3-001 §§9-11, recovery steps 7-11; OPS-015, OPS-003, NFR-006). Loaded by migration operations 0013.
--
-- Called only by the Operator command tfai_recover (operations/recover.py) on the TARGET database, as the release table
-- owner tfai_migrator, never on the database in use:
--   restore_begin    its own committed transaction: refuses a database that holds a user, a company or any earlier
--                    restore attempt, then records the attempt. A target is restored once: after a failure it stays
--                    marked and is dropped and created again by the operator (BDR §10), never reused.
--   restore_prepare  the one load transaction starts: exclusive R0 fence; the table list equal to the set's (classes
--                    included); NO FORCE ROW LEVEL SECURITY; DISABLE TRIGGER USER; foreign keys dropped (definitions
--                    kept in the attempt); TRUNCATE of the target's own tables; sequences RESTART at the set's values
--   restore_load     one part's rows per call (jsonb_populate_recordset; every row has exactly the table's columns)
--   restore_finish   row counts; foreign keys added again (validated); triggers as they were; the data digest equal to
--                    the manifest's; company digests (FU-33 step 3); R0 quarantine; §9 reinitialization; FORCE ROW LEVEL
--                    SECURITY again; the attempt RESTORED
--   restore_failed   its own transaction after a failed load: the attempt FAILED with the error
-- target_state and restore_report read through tfai_bk_owner (BYPASSRLS), so forced row level security cannot hide a
-- row from the emptiness check or from the read-back of steps 10 and 11.

CREATE TABLE tfai_bk.restore_attempt (
  attempt_no integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  set_id uuid NOT NULL,
  manifest_sha256 text NOT NULL CHECK (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  source_instance_uid uuid NOT NULL,
  state text NOT NULL CHECK (state IN ('STARTED', 'RESTORED', 'FAILED')),
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  started_by text NOT NULL DEFAULT current_user,
  finished_at timestamptz,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb,
  CHECK ((state = 'STARTED') = (finished_at IS NULL))
);
-- one attempt per database, ever
CREATE UNIQUE INDEX restore_attempt_once ON tfai_bk.restore_attempt ((true));
REVOKE ALL ON tfai_bk.restore_attempt FROM PUBLIC;
GRANT SELECT ON tfai_bk.restore_attempt TO tfai_bk_owner;

-- ---------------------------------------------------------------------------- read through tfai_bk_owner
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

-- What the target holds whatever row level security says: users, companies, the instance identity and the schema.
CREATE FUNCTION tfai_bk.target_state() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT jsonb_build_object(
    'database', current_database(),
    'users', (SELECT count(*) FROM public.auth_user),
    'companies', (SELECT count(*) FROM public.tfai_company),
    'instance_uid', (SELECT instance_uid FROM public.tfai_instance WHERE id = 1),
    'mode', (SELECT mode FROM public.tfai_instance WHERE id = 1),
    'schema_head', (SELECT schema_head FROM public.tfai_instance WHERE id = 1),
    'migrations', (SELECT jsonb_agg(app || '.' || name ORDER BY app, name) FROM public.django_migrations),
    'classes', (SELECT jsonb_object_agg(tbl, class) FROM tfai_bk.table_class),
    'attempt', (SELECT to_jsonb(a) - 'detail' FROM tfai_bk.restore_attempt a))
$f$;

-- Steps 10 and 11 read back after the commit: excluded tables, sequences, connections, invitations, agents, instance,
-- quarantine, foreign keys, triggers, forced row level security, catalog fingerprint, the attempt.
CREATE FUNCTION tfai_bk.restore_report() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_excl jsonb := '{}'::jsonb; v_seq jsonb := '{}'::jsonb; r record; n bigint; v_lv bigint; v_ic boolean;
BEGIN
  FOR r IN SELECT k.tbl FROM tfai_bk.table_class k WHERE k.class NOT IN ('BUSINESS_HISTORY', 'REINIT')
            ORDER BY k.tbl COLLATE "C" LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', r.tbl) INTO n;
    v_excl := v_excl || jsonb_build_object(r.tbl, n);
  END LOOP;
  FOR r IN SELECT sequencename::text AS s, increment_by FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1 LOOP
    EXECUTE format('SELECT last_value, is_called FROM public.%I', r.s) INTO v_lv, v_ic;
    v_seq := v_seq || jsonb_build_object(r.s, jsonb_build_object('last_value', v_lv, 'is_called', v_ic,
                                                                 'increment_by', r.increment_by));
  END LOOP;
  RETURN jsonb_build_object(
    'excluded_rows', v_excl,
    'sequences', v_seq,
    'open_connections', (SELECT count(*) FROM public.tfai_connection WHERE revoked_at IS NULL),
    'pending_invitations', (SELECT count(*) FROM public.tfai_invitation WHERE consumed_at IS NULL AND expires_at > now()),
    'active_agents', (SELECT count(*) FROM public.tfai_agent WHERE status = 'ACTIVE'),
    'instance', (SELECT jsonb_build_object('mode', mode, 'deploy_epoch', deploy_epoch, 'instance_epoch', instance_epoch,
                                           'instance_uid', instance_uid, 'backup_id', backup_id, 'restored_at', restored_at)
                   FROM public.tfai_instance WHERE id = 1),
    'companies', (SELECT count(*) FROM public.tfai_company),
    'companies_quarantined', (SELECT count(*) FROM public.tfai_company_quarantine q JOIN public.tfai_instance i
                                ON i.id = 1 AND q.backup_id = i.backup_id WHERE q.state = 'QUARANTINED'),
    'foreign_keys', (SELECT jsonb_build_object('validated', count(*) FILTER (WHERE convalidated), 'total', count(*))
                       FROM pg_constraint WHERE connamespace = 'public'::regnamespace AND contype = 'f'),
    'disabled_user_triggers', (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
                                WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal AND t.tgenabled = 'D'),
    'user_triggers', (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
                       WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal),
    'forced_rls_tables', (SELECT coalesce(jsonb_agg(relname::text ORDER BY relname::text COLLATE "C"), '[]'::jsonb)
                            FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r'
                             AND relforcerowsecurity),
    'schema', tfai_bk.schema_fingerprint(),
    'attempt', (SELECT to_jsonb(a) FROM tfai_bk.restore_attempt a));
END
$f$;

REVOKE ALL ON FUNCTION tfai_bk.target_state(), tfai_bk.restore_report() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.target_state(), tfai_bk.restore_report() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- the restore (tfai_migrator)
-- A sequence's next value from its state {last_value, is_called, increment_by} (the manifest's or the target's):
-- FU-8 compares sequences by next value.
CREATE FUNCTION tfai_bk.sequence_next(p jsonb) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT CASE WHEN (p ->> 'is_called')::boolean THEN (p ->> 'last_value')::bigint + (p ->> 'increment_by')::bigint
              ELSE (p ->> 'last_value')::bigint END
$f$;

-- The state of every public sequence, read as the caller (the release owner during the restore).
CREATE FUNCTION tfai_bk.sequence_state() RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v jsonb := '{}'::jsonb; r record; v_lv bigint; v_ic boolean;
BEGIN
  FOR r IN SELECT sequencename::text AS s, increment_by FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1 LOOP
    EXECUTE format('SELECT last_value, is_called FROM public.%I', r.s) INTO v_lv, v_ic;
    v := v || jsonb_build_object(r.s, jsonb_build_object('last_value', v_lv, 'is_called', v_ic,
                                                         'increment_by', r.increment_by));
  END LOOP;
  RETURN v;
END
$f$;

CREATE FUNCTION tfai_bk.restore_begin(p_set uuid, p_manifest_sha256 text, p_source_instance uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_t jsonb; v_no integer;
BEGIN
  IF current_user::text <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid = 'public.tfai_company'::regclass)) THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET: the restore runs as the owner of the release tables (tfai_migrator), not %',
      current_user;
  END IF;
  v_t := tfai_bk.target_state();
  IF v_t -> 'attempt' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET-USED: % already holds restore attempt %; drop it and create a fresh database '
      '(BDR §10: a target is never reused)', current_database(), v_t -> 'attempt';
  END IF;
  IF (v_t ->> 'instance_uid')::uuid = p_source_instance THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET: % is the installation the set was taken from; restore only into a fresh '
      'isolated database (BDR §11 step 7)', current_database();
  END IF;
  IF (v_t ->> 'users')::bigint > 0 OR (v_t ->> 'companies')::bigint > 0 THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET-NOT-EMPTY: % holds % users and % companies; a restore target is a fresh installation',
      current_database(), v_t ->> 'users', v_t ->> 'companies';
  END IF;
  INSERT INTO tfai_bk.restore_attempt (set_id, manifest_sha256, source_instance_uid, state, detail)
  VALUES (p_set, p_manifest_sha256, p_source_instance, 'STARTED', jsonb_build_object('target', v_t - 'attempt' - 'classes'))
  RETURNING attempt_no INTO v_no;
  RETURN jsonb_build_object('attempt_no', v_no, 'database', current_database(), 'instance_uid', v_t -> 'instance_uid');
END
$f$;

CREATE FUNCTION tfai_bk.restore_prepare(p_manifest jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  a record; v_t jsonb; v_tables text[]; v_set text[]; v_bad text; v_forced text[]; v_trig jsonb; v_fk jsonb; r record;
  v_seqs text[]; v_mseqs text[];
BEGIN
  SELECT * INTO a FROM tfai_bk.restore_attempt FOR UPDATE;
  IF NOT FOUND OR a.state <> 'STARTED' OR a.detail ? 'prepare' OR a.set_id IS DISTINCT FROM (p_manifest ->> 'set_id')::uuid THEN
    RAISE EXCEPTION 'E-RECOVER-ORDER: restore_begin for this set first, then one load transaction';
  END IF;
  IF NOT pg_try_advisory_xact_lock(public.tfai_backup_lock_key()) THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET-LOCKED: maintenance, a backup or another restore holds the target';
  END IF;
  v_t := tfai_bk.target_state();
  IF (v_t ->> 'users')::bigint > 0 OR (v_t ->> 'companies')::bigint > 0 THEN
    RAISE EXCEPTION 'E-RECOVER-TARGET-NOT-EMPTY: % users, % companies', v_t ->> 'users', v_t ->> 'companies';
  END IF;
  -- FU-8 step 2: the catalog fingerprint equals the set's, inside the restore transaction (the tool checked it before)
  IF (tfai_bk.schema_fingerprint() ->> 'schema_sha256') IS DISTINCT FROM (p_manifest #>> '{schema,schema_sha256}') THEN
    RAISE EXCEPTION 'E-RECOVER-SCHEMA: the target''s schema fingerprint is not the set''s';
  END IF;
  -- the release's tables and classes are exactly the set's tables (exported) and excluded tables (BDR §9)
  SELECT coalesce(array_agg(relname::text ORDER BY relname::text COLLATE "C"), '{}') INTO v_tables FROM pg_class
   WHERE relnamespace = 'public'::regnamespace AND relkind = 'r';
  SELECT coalesce(array_agg(t ORDER BY t COLLATE "C"), '{}') INTO v_set FROM (
    SELECT jsonb_object_keys(p_manifest -> 'tables') t UNION ALL SELECT jsonb_object_keys(p_manifest -> 'excluded_tables')) q;
  SELECT string_agg(k.tbl, ', ' ORDER BY k.tbl COLLATE "C") INTO v_bad FROM tfai_bk.table_class k
   WHERE k.class IS DISTINCT FROM coalesce(p_manifest #>> ARRAY['tables', k.tbl, 'class'],
                                           p_manifest #>> ARRAY['excluded_tables', k.tbl]);
  IF v_tables IS DISTINCT FROM v_set OR v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-BK-COVERAGE: the set does not list the release''s tables and classes (differing: %)',
      coalesce(v_bad, (SELECT string_agg(x, ', ') FROM (SELECT unnest(v_tables) EXCEPT SELECT unnest(v_set)
                                                         UNION SELECT unnest(v_set) EXCEPT SELECT unnest(v_tables)) d(x)));
  END IF;
  SELECT coalesce(array_agg(sequencename::text ORDER BY sequencename::text COLLATE "C"), '{}') INTO v_seqs
    FROM pg_sequences WHERE schemaname = 'public';
  SELECT coalesce(array_agg(k ORDER BY k COLLATE "C"), '{}') INTO v_mseqs FROM jsonb_object_keys(p_manifest -> 'sequences') k;
  IF v_seqs IS DISTINCT FROM v_mseqs THEN
    RAISE EXCEPTION 'E-RECOVER-SCHEMA: the set''s sequences differ from the release''s';
  END IF;
  -- what is changed for the load and put back by restore_finish
  SELECT coalesce(array_agg(relname::text ORDER BY relname::text COLLATE "C"), '{}') INTO v_forced FROM pg_class
   WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND relforcerowsecurity;
  SELECT coalesce(jsonb_agg(jsonb_build_array(c.relname::text, t.tgname::text, t.tgenabled::text)
                            ORDER BY c.relname::text COLLATE "C", t.tgname::text COLLATE "C"), '[]'::jsonb) INTO v_trig
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
   WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal;
  SELECT coalesce(jsonb_agg(jsonb_build_array(c.conrelid::regclass::text, c.conname::text, pg_get_constraintdef(c.oid))
                            ORDER BY c.conrelid::regclass::text COLLATE "C", c.conname::text COLLATE "C"), '[]'::jsonb)
    INTO v_fk FROM pg_constraint c WHERE c.connamespace = 'public'::regnamespace AND c.contype = 'f';
  UPDATE tfai_bk.restore_attempt SET detail = detail || jsonb_build_object('prepare', jsonb_build_object(
           'xid', pg_current_xact_id()::text, 'tables', to_jsonb(v_tables), 'forced', to_jsonb(v_forced),
           'triggers', v_trig, 'foreign_keys', v_fk))
   WHERE attempt_no = a.attempt_no;
  FOR r IN SELECT unnest(v_forced) AS t LOOP
    EXECUTE format('ALTER TABLE public.%I NO FORCE ROW LEVEL SECURITY', r.t);
  END LOOP;
  FOR r IN SELECT DISTINCT x ->> 0 AS t FROM jsonb_array_elements(v_trig) x LOOP
    EXECUTE format('ALTER TABLE public.%I DISABLE TRIGGER USER', r.t);
  END LOOP;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS con FROM jsonb_array_elements(v_fk) x LOOP
    EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', r.rel, r.con);
  END LOOP;
  -- the fresh installation's own rows (install-time catalogue rows) give way to the set's
  EXECUTE 'TRUNCATE ' || (SELECT string_agg(format('public.%I', t), ', ') FROM unnest(v_tables) t);
  -- FU-8 step 5: every sequence (identity sequences included) RESTART WITH the set's next value, before any row is
  -- loaded. A restart is rolled back with the transaction; setval() is not used, because its effect is not
  -- (PostgreSQL 17 manual, Sequence Manipulation Functions)
  FOR r IN SELECT key AS n, tfai_bk.sequence_next(value) AS nxt FROM jsonb_each(p_manifest -> 'sequences') LOOP
    EXECUTE format('ALTER SEQUENCE public.%I RESTART WITH %s', r.n, r.nxt);
  END LOOP;
  RETURN jsonb_build_object('tables', cardinality(v_tables), 'forced_rls_tables', cardinality(v_forced),
                            'user_triggers', jsonb_array_length(v_trig), 'foreign_keys', jsonb_array_length(v_fk),
                            'sequences', cardinality(v_seqs));
END
$f$;

CREATE FUNCTION tfai_bk.restore_load(p_tbl text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_all text[]; v_cols text; v_bad bigint; v_n integer;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM tfai_bk.restore_attempt WHERE state = 'STARTED' AND detail -> 'prepare' -> 'tables' ? p_tbl
                   AND detail #>> '{prepare,xid}' = pg_current_xact_id()::text) THEN
    RAISE EXCEPTION 'E-RECOVER-ORDER: restore_prepare first, in the same transaction (table %)', p_tbl;
  END IF;
  IF jsonb_typeof(p_rows) <> 'array' THEN RAISE EXCEPTION 'E-RECOVER-COLUMNS: % rows must be a JSON array', p_tbl; END IF;
  SELECT array_agg(a.attname::text ORDER BY a.attname::text COLLATE "C"),
         string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum) FILTER (WHERE a.attgenerated = '')
    INTO v_all, v_cols FROM pg_attribute a
   WHERE a.attrelid = format('public.%I', p_tbl)::regclass AND a.attnum > 0 AND NOT a.attisdropped;
  -- jsonb_populate_recordset ignores unknown keys and fills missing ones with NULL: every row must name exactly the
  -- table's columns, so a column of another release is refused instead of being dropped
  SELECT count(*) INTO v_bad FROM jsonb_array_elements(p_rows) e
   WHERE CASE WHEN jsonb_typeof(e) = 'object'
              THEN (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM v_all
              ELSE true END;
  IF v_bad > 0 THEN
    RAISE EXCEPTION 'E-RECOVER-COLUMNS: % rows of % do not have exactly the table''s columns', v_bad, p_tbl;
  END IF;
  EXECUTE format('INSERT INTO public.%I (%s) OVERRIDING SYSTEM VALUE SELECT %s FROM jsonb_populate_recordset(NULL::public.%I, $1)',
                 p_tbl, v_cols, v_cols, p_tbl) USING p_rows;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$f$;

CREATE FUNCTION tfai_bk.restore_finish(p_manifest jsonb, p_companies uuid[]) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  a record; t record; r record; n bigint; v_digest jsonb; v_comp jsonb := '{}'::jsonb; c uuid; v_set uuid;
  v_restored timestamptz; v_companies bigint; v_oblig bigint; v_revoked bigint; v_expired bigint; v_agents bigint;
  v_res jsonb; v_seqs jsonb; v_bad text;
BEGIN
  SELECT * INTO a FROM tfai_bk.restore_attempt WHERE state = 'STARTED' AND detail #>> '{prepare,xid}' = pg_current_xact_id()::text
     FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-RECOVER-ORDER: restore_prepare first, in the same transaction'; END IF;
  v_set := (p_manifest ->> 'set_id')::uuid;
  IF v_set IS DISTINCT FROM a.set_id THEN RAISE EXCEPTION 'E-RECOVER-ORDER: another set'; END IF;
  -- every table holds exactly the set's rows (row level security is not forced during the load: the owner sees all)
  FOR t IN SELECT key AS tbl, (value ->> 'rows')::bigint AS nrows FROM jsonb_each(p_manifest -> 'tables') LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', t.tbl) INTO n;
    IF n <> t.nrows THEN RAISE EXCEPTION 'E-RECOVER-ROWS: % holds % rows, the set lists %', t.tbl, n, t.nrows; END IF;
  END LOOP;
  -- every sequence continues at the set's next value (compared by next value, FU-8), before the reinitialization
  -- below draws from some of them
  v_seqs := tfai_bk.sequence_state();
  SELECT string_agg(k, ', ' ORDER BY k COLLATE "C") INTO v_bad FROM jsonb_object_keys(p_manifest -> 'sequences') k
   WHERE tfai_bk.sequence_next(v_seqs -> k) IS DISTINCT FROM tfai_bk.sequence_next(p_manifest -> 'sequences' -> k);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'E-RECOVER-SEQUENCES: % do not continue at the set''s values', v_bad;
  END IF;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS con, x ->> 2 AS def FROM jsonb_array_elements(a.detail -> 'prepare' -> 'foreign_keys') x LOOP
    EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I %s', r.rel, r.con, r.def);  -- validated as it is added
  END LOOP;
  FOR r IN SELECT x ->> 0 AS rel, x ->> 1 AS tg, x ->> 2 AS en FROM jsonb_array_elements(a.detail -> 'prepare' -> 'triggers') x LOOP
    EXECUTE format('ALTER TABLE public.%I %s TRIGGER %I', r.rel,
                   CASE r.en WHEN 'O' THEN 'ENABLE' WHEN 'A' THEN 'ENABLE ALWAYS' WHEN 'R' THEN 'ENABLE REPLICA'
                             ELSE 'DISABLE' END, r.tg);
  END LOOP;
  -- the restored rows are the set's rows: the same digest as K3 computed under the set's snapshot
  v_digest := tfai_bk.data_digest();
  IF (v_digest ->> 'data_sha256') IS DISTINCT FROM (p_manifest ->> 'data_sha256') THEN
    RAISE EXCEPTION 'E-RECOVER-DIGEST: the restored rows hash to %, the set to %', v_digest ->> 'data_sha256',
      p_manifest ->> 'data_sha256';
  END IF;
  -- FU-33 step 3: the company's per-table counts and content hashes, before the reinitialization below changes rows
  FOREACH c IN ARRAY coalesce(p_companies, '{}'::uuid[]) LOOP
    IF NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = c) THEN
      RAISE EXCEPTION 'E-BK-COMPANY: % is not a company of the set', c;
    END IF;
    v_comp := v_comp || jsonb_build_object(c::text, tfai_bk.company_digest(c));
  END LOOP;
  -- R0 quarantine steps (B-19), then the §9 reinitialization
  UPDATE public.tfai_instance SET mode = 'RESTORED_QUARANTINE', instance_epoch = gen_random_uuid(),
         deploy_epoch = deploy_epoch + 1, backup_id = v_set, restored_at = clock_timestamp()
   WHERE id = 1 RETURNING restored_at INTO v_restored;
  INSERT INTO public.tfai_company_quarantine (company_id, backup_id, backup_created_at, restored_at, state)
  SELECT id, v_set, (p_manifest ->> 'created_at')::timestamptz, v_restored, 'QUARANTINED' FROM public.tfai_company;
  GET DIAGNOSTICS v_companies = ROW_COUNT;
  INSERT INTO public.tfai_restore_obligation (company_id, backup_id, proposal_id, version_no, status_at_restore, kind, token)
  SELECT x.company_id, v_set, x.id, x.current_version_no, x.status,
         CASE x.status WHEN 'APPROVED_PENDING_POSTING' THEN 'POSTING_SEARCH' ELSE 'READBACK' END,
         'TFAI-' || x.id || '-v' || x.current_version_no
    FROM public.tfai_proposal x WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION');
  GET DIAGNOSTICS v_oblig = ROW_COUNT;
  UPDATE public.tfai_connection SET revoked_at = v_restored WHERE revoked_at IS NULL;
  GET DIAGNOSTICS v_revoked = ROW_COUNT;
  UPDATE public.tfai_invitation SET expires_at = v_restored WHERE consumed_at IS NULL AND expires_at > v_restored;
  GET DIAGNOSTICS v_expired = ROW_COUNT;
  UPDATE public.tfai_agent SET status = 'REVOKED', revoked_at = v_restored WHERE status = 'ACTIVE';
  GET DIAGNOSTICS v_agents = ROW_COUNT;
  v_res := jsonb_build_object(
    'set_id', v_set, 'format', 'TFAI-BACKUP-3', 'restored_at', v_restored,
    'tables', (SELECT count(*) FROM jsonb_object_keys(p_manifest -> 'tables')),
    'rows_loaded', (SELECT coalesce(sum((value ->> 'rows')::bigint), 0) FROM jsonb_each(p_manifest -> 'tables')),
    'foreign_keys_validated', jsonb_array_length(a.detail -> 'prepare' -> 'foreign_keys'),
    'user_triggers', jsonb_array_length(a.detail -> 'prepare' -> 'triggers'),
    'forced_rls_tables', jsonb_array_length(a.detail -> 'prepare' -> 'forced'),
    'data_sha256', v_digest ->> 'data_sha256', 'companies_quarantined', v_companies, 'restore_obligations', v_oblig,
    'connections_revoked', v_revoked, 'invitations_expired', v_expired, 'agents_revoked', v_agents);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'INSTANCE_RESTORED', 'backup:' || v_set,
          v_res || jsonb_build_object('manifest_sha256', a.manifest_sha256));
  -- deferred checks of the rows written above run now: ALTER TABLE refuses a table with pending trigger events
  SET CONSTRAINTS ALL IMMEDIATE;
  FOR r IN SELECT jsonb_array_elements_text(a.detail -> 'prepare' -> 'forced') AS t LOOP
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', r.t);
  END LOOP;
  UPDATE tfai_bk.restore_attempt SET state = 'RESTORED', finished_at = clock_timestamp(),
         detail = detail || jsonb_build_object('result', v_res)
   WHERE attempt_no = a.attempt_no;
  RETURN v_res || jsonb_build_object('company_digests', v_comp);
END
$f$;

CREATE FUNCTION tfai_bk.restore_failed(p_error text) RETURNS jsonb
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $f$
  UPDATE tfai_bk.restore_attempt SET state = 'FAILED', finished_at = clock_timestamp(),
         detail = detail || jsonb_build_object('error', left(coalesce(p_error, ''), 2000))
   WHERE state = 'STARTED'
  RETURNING jsonb_build_object('attempt_no', attempt_no, 'state', state)
$f$;

REVOKE ALL ON FUNCTION tfai_bk.restore_begin(uuid, text, uuid), tfai_bk.restore_prepare(jsonb),
  tfai_bk.restore_load(text, jsonb), tfai_bk.restore_finish(jsonb, uuid[]), tfai_bk.restore_failed(text),
  tfai_bk.sequence_next(jsonb), tfai_bk.sequence_state() FROM PUBLIC;
