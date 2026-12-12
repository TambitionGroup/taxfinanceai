"""Stage 3 probe v4 (CX-05, CX-06, Owner decisions 1.4/1.5): executable backup privileges, single-set Neon staging
with rotation, and restore with credential/session reinitialization. Builder evidence on a disposable local
PostgreSQL 17 cluster with synthetic data only. Not independent verification.

What it exercises (Backup and Disaster Recovery Design TFAI-BDR-S3-001, Functional Design rev 0.6 FU-7/FU-8):

  R1 draft objects (created by this probe, not a release migration):
    tfai_bk_owner   NOLOGIN, NOSUPERUSER, BYPASSRLS, member of pg_read_all_data; owns the SECURITY DEFINER backup
                    functions; gets EXECUTE on public.tfai_backup_lock_key() (the CX-05 grant gap)
    tfai_s4_backup  LOGIN, NOBYPASSRLS, no table privilege at all; EXECUTE on the four tfai_bk entry points only
    tfai_bk.*       staging tables owned by tfai_migrator; agent stub (R1 public.tfai_agent) for the authority check
  1. privilege boundary of the login (no business read/write, no staging read, no application function)
  2. begin/part/complete/release, single set in Neon, three rotations, Drive folder keeps every set
  3. refusals: wrong isolation, company-only agent, open set, unreleased set, concurrent begin, revoke between
     begin and part, release with a wrong Drive report, maintenance fence held
  4. interrupted upload and lost completion notification, resumed by set id
  5. snapshot consistency under concurrent writes; storage before/after release
  6. restore of the last set into a fresh release install from the Drive folder and the test private key only,
     with the CX-06 table classes: credentials and live sessions not exported, connections revoked, pending
     invitations expired, deploy epoch advanced; constraints, FKs, triggers and forced RLS verified

Usage: python3 backup_probe_v4.py <admin_url_without_db> <source_db> <fresh_target_db> <migrator_pw> <out.json>
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid

import psycopg

ADMIN, SRC, TGT, MIG_PW, OUT = sys.argv[1:6]
HOST = ADMIN.split("@", 1)[1]
BK_PW = "bk4-" + uuid.uuid4().hex  # local disposable cluster only
BATCH = 50

# CX-06 table classes (R0 v0.1.0-phase1 schema). Everything not listed is BUSINESS_HISTORY: exported and restored as is.
EXCLUDED = {  # not exported; empty after restore; re-established by the operator after restore
    "django_session": "EPHEMERAL_SESSION", "tfai_web_login": "EPHEMERAL_SESSION", "tfai_web_session": "LIVE_SESSION",
    "tfai_channel_nonce": "EPHEMERAL_NONCE", "tfai_call_entry": "EPHEMERAL_CALL", "tfai_channel_key": "CREDENTIAL",
}
REINIT = {  # exported (history), then neutralized by the restore reinitialization step
    "tfai_connection": "revoked_at := restored_at where NULL (every AI host and web connection must sign in again)",
    "tfai_invitation": "expires_at := restored_at where not consumed and not expired",
    "tfai_instance": "mode RESTORED_QUARANTINE, new instance_epoch, deploy_epoch + 1",
}
EXPECTED_CHANGED = {"tfai_instance", "tfai_company_quarantine", "tfai_restore_obligation", "tfai_audit_event",
                    "tfai_connection", "tfai_invitation"}


def dsn(role, pw, db):
    return f"postgresql://{role}:{pw}@{HOST}/{db}"


def admin(db):
    return f"{ADMIN}/{db}"


def sha256(b):
    return hashlib.sha256(b).hexdigest()


DDL = r"""
DROP SCHEMA IF EXISTS tfai_bk CASCADE;
CREATE SCHEMA tfai_bk AUTHORIZATION tfai_migrator;
CREATE TABLE tfai_bk.agent (id uuid PRIMARY KEY, status text NOT NULL CHECK (status IN ('ACTIVE','REVOKED')),
  backup_authority boolean NOT NULL DEFAULT false);
CREATE TABLE tfai_bk.backup_key (id int PRIMARY KEY CHECK (id = 1), armored text NOT NULL, fingerprint text NOT NULL);
CREATE TABLE tfai_bk.config (id int PRIMARY KEY CHECK (id = 1), storage_limit_bytes bigint NOT NULL,
  headroom_pct int NOT NULL CHECK (headroom_pct BETWEEN 50 AND 95));
CREATE TABLE tfai_bk.table_class (tbl text PRIMARY KEY, class text NOT NULL);
CREATE TABLE tfai_bk.backup_set (set_id uuid PRIMARY KEY, agent_id uuid NOT NULL,
  state text NOT NULL CHECK (state IN ('MATERIALIZED','UPLOADING','COMPLETE','RELEASED','ABANDONED','RESTORE_VERIFIED')),
  created_at timestamptz NOT NULL, snapshot text NOT NULL, manifest jsonb NOT NULL, manifest_sha256 text,
  completed_at timestamptz, drive_verified_at timestamptz, released_at timestamptz, cipher_bytes bigint NOT NULL);
-- at most one set holds staging data: MATERIALIZED, UPLOADING or COMPLETE (Owner decision 1.4)
CREATE UNIQUE INDEX backup_set_one_staged ON tfai_bk.backup_set ((true)) WHERE state IN ('MATERIALIZED','UPLOADING','COMPLETE');
CREATE TABLE tfai_bk.backup_part (set_id uuid NOT NULL REFERENCES tfai_bk.backup_set, tbl text NOT NULL, part_no int NOT NULL,
  nrows int NOT NULL, plain_sha256 text NOT NULL, cipher_sha256 text NOT NULL, cipher bytea NOT NULL,
  PRIMARY KEY (set_id, tbl, part_no));
ALTER TABLE tfai_bk.agent OWNER TO tfai_migrator; ALTER TABLE tfai_bk.backup_key OWNER TO tfai_migrator;
ALTER TABLE tfai_bk.config OWNER TO tfai_migrator; ALTER TABLE tfai_bk.table_class OWNER TO tfai_migrator;
ALTER TABLE tfai_bk.backup_set OWNER TO tfai_migrator; ALTER TABLE tfai_bk.backup_part OWNER TO tfai_migrator;
REVOKE ALL ON ALL TABLES IN SCHEMA tfai_bk FROM PUBLIC;
GRANT USAGE ON SCHEMA tfai_bk TO tfai_bk_owner;
GRANT SELECT ON tfai_bk.agent, tfai_bk.backup_key, tfai_bk.config, tfai_bk.table_class TO tfai_bk_owner;
GRANT SELECT, INSERT, UPDATE ON tfai_bk.backup_set TO tfai_bk_owner;
GRANT SELECT, INSERT, DELETE, TRUNCATE ON tfai_bk.backup_part TO tfai_bk_owner;
-- CX-05: the fence key function was granted only to tfai_app and tfai_migrator in R0 (b11a_maintenance.sql)
GRANT EXECUTE ON FUNCTION public.tfai_backup_lock_key() TO tfai_bk_owner;
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET ROLE tfai_bk_owner;

CREATE FUNCTION tfai_bk.agent_ok(p_agent uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
BEGIN
  -- shared advisory lock on the agent: revocation takes it exclusively (no UPDATE privilege needed, CX-05)
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || p_agent::text, 0));
  IF NOT EXISTS (SELECT 1 FROM tfai_bk.agent a WHERE a.id = p_agent AND a.status = 'ACTIVE' AND a.backup_authority) THEN
    RAISE EXCEPTION 'E-AGENT-NO-BACKUP-AUTHORITY';
  END IF;
END $f$;

CREATE FUNCTION tfai_bk.begin(p_agent uuid, p_batch int) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
DECLARE
  v_set uuid := gen_random_uuid(); v_key text; v_fpr text; v_tbl text; v_pk text[]; v_cols text; v_tcols text;
  v_after jsonb; v_plain text; v_n int; v_last jsonb; v_no int; v_cipher bytea; v_tables jsonb := '{}'::jsonb;
  v_parts jsonb; v_rows bigint; v_seq jsonb := '{}'::jsonb; s record; v_lv bigint; v_ic boolean; v_limit bigint;
  v_head int; v_db bigint; v_est bigint; v_bytes bigint := 0; v_open uuid; v_excl jsonb;
BEGIN
  IF current_setting('transaction_isolation') <> 'repeatable read' THEN RAISE EXCEPTION 'E-BK-ISOLATION'; END IF;
  IF p_batch IS NULL OR p_batch < 1 OR p_batch > 10000 THEN RAISE EXCEPTION 'E-BK-LIMIT'; END IF;
  PERFORM tfai_bk.agent_ok(p_agent);
  IF NOT pg_try_advisory_xact_lock(hashtextextended('tfai-bk-run', 0)) THEN RAISE EXCEPTION 'E-BK-BUSY'; END IF;
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED','UPLOADING');
  IF FOUND THEN RAISE EXCEPTION 'E-BK-OPEN-SET: %', v_open; END IF;
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state = 'COMPLETE';
  IF FOUND THEN RAISE EXCEPTION 'E-BK-RELEASE-FIRST: %', v_open; END IF;
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_part) THEN RAISE EXCEPTION 'E-BK-STAGING-NOT-EMPTY'; END IF;
  -- capacity before materializing: database size now + estimate of one set must stay under the headroom
  SELECT storage_limit_bytes, headroom_pct INTO v_limit, v_head FROM tfai_bk.config WHERE id = 1;
  v_db := pg_database_size(current_database());
  SELECT coalesce(sum(pg_relation_size(c.oid)), 0) INTO v_est FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r';
  IF v_db + v_est > v_limit * v_head / 100 THEN
    RAISE EXCEPTION 'E-BK-CAPACITY: database % bytes + estimate % bytes > % %% of % bytes', v_db, v_est, v_head, v_limit;
  END IF;
  -- R0 fence in SHARED mode: waits for maintenance/restore (exclusive), never blocks business writers (shared)
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  SELECT armored, fingerprint INTO v_key, v_fpr FROM tfai_bk.backup_key WHERE id = 1;
  IF v_key IS NULL THEN RAISE EXCEPTION 'E-BK-NO-KEY'; END IF;
  -- the set row first (state MATERIALIZED), so the parts can reference it; the manifest is filled in at the end
  INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, manifest, cipher_bytes)
  VALUES (v_set, p_agent, 'MATERIALIZED', now(), pg_current_snapshot()::text, '{}'::jsonb, 0);
  SELECT coalesce(jsonb_object_agg(tbl, class), '{}'::jsonb) INTO v_excl FROM tfai_bk.table_class WHERE class <> 'BUSINESS_HISTORY';
  FOR v_tbl IN SELECT relname::text FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p')
               AND NOT (v_excl ? relname::text) ORDER BY 1 LOOP
    SELECT array_agg(a.attname::text ORDER BY k.ord) INTO v_pk
      FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
     WHERE c.conrelid = format('public.%I', v_tbl)::regclass AND c.contype = 'p';
    IF v_pk IS NULL THEN RAISE EXCEPTION 'E-BK-NO-PK: %', v_tbl; END IF;
    SELECT string_agg(format('%I', c), ','), string_agg(format('t.%I', c), ',') INTO v_cols, v_tcols FROM unnest(v_pk) c;
    v_after := NULL; v_no := 0; v_parts := '[]'::jsonb; v_rows := 0;
    LOOP
      EXECUTE format('WITH b AS (SELECT to_jsonb(t) j, row_number() OVER (ORDER BY %s) rn FROM public.%I t %s ORDER BY %s LIMIT %s) '
                     'SELECT string_agg(j::text || chr(10), '''' ORDER BY rn), count(*)::int, (SELECT j FROM b ORDER BY rn DESC LIMIT 1) FROM b',
                     v_tcols, v_tbl,
                     CASE WHEN v_after IS NULL THEN '' ELSE format('WHERE (%s) > (SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1))', v_tcols, v_cols, v_tbl) END,
                     v_tcols, p_batch)
        INTO v_plain, v_n, v_last USING v_after;
      EXIT WHEN v_n = 0;
      v_cipher := public.pgp_pub_encrypt_bytea(convert_to(v_plain, 'UTF8'), public.dearmor(v_key));
      INSERT INTO tfai_bk.backup_part VALUES (v_set, v_tbl, v_no, v_n, encode(sha256(convert_to(v_plain, 'UTF8')), 'hex'),
                                              encode(sha256(v_cipher), 'hex'), v_cipher);
      v_parts := v_parts || jsonb_build_object('file', format('%s.%s.%s.pgp', v_set, v_tbl, lpad(v_no::text, 5, '0')), 'rows', v_n,
                 'plain_sha256', encode(sha256(convert_to(v_plain, 'UTF8')), 'hex'), 'cipher_sha256', encode(sha256(v_cipher), 'hex'));
      v_bytes := v_bytes + length(v_cipher); v_rows := v_rows + v_n; v_no := v_no + 1; v_after := v_last;
      EXIT WHEN v_n < p_batch;
    END LOOP;
    v_tables := v_tables || jsonb_build_object(v_tbl, jsonb_build_object('rows', v_rows, 'parts', v_parts));
  END LOOP;
  -- sequences after the table reads: high-water marks
  FOR s IN SELECT sequencename::text AS n, increment_by FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1 LOOP
    EXECUTE format('SELECT last_value, is_called FROM public.%I', s.n) INTO v_lv, v_ic;
    v_seq := v_seq || jsonb_build_object(s.n, jsonb_build_object('last_value', v_lv, 'is_called', v_ic, 'increment_by', s.increment_by));
  END LOOP;
  UPDATE tfai_bk.backup_set SET cipher_bytes = v_bytes, manifest =
          jsonb_build_object('format', 'TFAI-BACKUP-3-PROBE-v4', 'set_id', v_set, 'created_at', now(),
                             'snapshot', pg_current_snapshot()::text, 'key_fingerprint', v_fpr, 'batch_rows', p_batch,
                             'tables', v_tables, 'sequences', v_seq, 'excluded_tables', v_excl)
   WHERE set_id = v_set;
  RETURN jsonb_build_object('set_id', v_set, 'cipher_bytes', v_bytes, 'db_bytes_before', v_db);
END $f$;

CREATE FUNCTION tfai_bk.part(p_agent uuid, p_set uuid, p_tbl text, p_no int) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
DECLARE v_c bytea; v_state text;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT state INTO v_state FROM tfai_bk.backup_set WHERE set_id = p_set AND agent_id = p_agent FOR UPDATE;
  IF v_state IS NULL OR v_state NOT IN ('MATERIALIZED','UPLOADING') THEN RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(v_state, 'NONE'); END IF;
  UPDATE tfai_bk.backup_set SET state = 'UPLOADING' WHERE set_id = p_set AND state = 'MATERIALIZED';
  SELECT cipher INTO v_c FROM tfai_bk.backup_part WHERE set_id = p_set AND tbl = p_tbl AND part_no = p_no;
  IF v_c IS NULL THEN RAISE EXCEPTION 'E-BK-PART-UNKNOWN'; END IF;
  RETURN v_c;
END $f$;

CREATE FUNCTION tfai_bk.manifest(p_agent uuid, p_set uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
DECLARE v jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT manifest INTO v FROM tfai_bk.backup_set WHERE set_id = p_set AND agent_id = p_agent AND state IN ('MATERIALIZED','UPLOADING','COMPLETE');
  IF v IS NULL THEN RAISE EXCEPTION 'E-BK-SET-STATE'; END IF;
  RETURN v;
END $f$;

-- K4 reports the manifest SHA-256 it wrote and every part's ciphertext SHA-256 as read back from Drive
CREATE FUNCTION tfai_bk.complete(p_agent uuid, p_set uuid, p_report jsonb) RETURNS text LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
DECLARE v_state text; v_expected jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT state INTO v_state FROM tfai_bk.backup_set WHERE set_id = p_set AND agent_id = p_agent FOR UPDATE;
  IF v_state = 'COMPLETE' THEN RETURN 'ALREADY_COMPLETE'; END IF;
  IF v_state IS NULL OR v_state NOT IN ('MATERIALIZED','UPLOADING') THEN RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(v_state, 'NONE'); END IF;
  SELECT jsonb_object_agg(format('%s.%s.%s.pgp', set_id, tbl, lpad(part_no::text, 5, '0')), cipher_sha256) INTO v_expected
    FROM tfai_bk.backup_part WHERE set_id = p_set;
  IF p_report -> 'parts' IS DISTINCT FROM v_expected THEN RAISE EXCEPTION 'E-BK-REPORT-MISMATCH'; END IF;
  UPDATE tfai_bk.backup_set SET state = 'COMPLETE', completed_at = now(), manifest_sha256 = p_report ->> 'manifest_sha256'
   WHERE set_id = p_set;
  RETURN 'COMPLETE';
END $f$;

-- before the next set: K4 re-read the previous set from Drive (marker, manifest, every part) and reports it
CREATE FUNCTION tfai_bk.release(p_agent uuid, p_set uuid, p_drive jsonb) RETURNS text LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $f$
DECLARE r record; v_expected jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT * INTO r FROM tfai_bk.backup_set WHERE set_id = p_set FOR UPDATE;
  IF r.state IS DISTINCT FROM 'COMPLETE' THEN RAISE EXCEPTION 'E-BK-SET-STATE: %', coalesce(r.state, 'NONE'); END IF;
  SELECT jsonb_object_agg(format('%s.%s.%s.pgp', set_id, tbl, lpad(part_no::text, 5, '0')), cipher_sha256) INTO v_expected
    FROM tfai_bk.backup_part WHERE set_id = p_set;
  IF (p_drive ->> 'marker_manifest_sha256') IS DISTINCT FROM r.manifest_sha256 OR p_drive -> 'parts' IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'E-BK-DRIVE-NOT-VERIFIED';
  END IF;
  TRUNCATE tfai_bk.backup_part;   -- only one set can be staged, so TRUNCATE releases exactly this set's storage at once
  UPDATE tfai_bk.backup_set SET state = 'RELEASED', drive_verified_at = now(), released_at = now() WHERE set_id = p_set;
  RETURN 'RELEASED';
END $f$;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tfai_bk FROM PUBLIC;
GRANT USAGE ON SCHEMA tfai_bk TO tfai_s4_backup;
GRANT EXECUTE ON FUNCTION tfai_bk.begin(uuid, int), tfai_bk.part(uuid, uuid, text, int), tfai_bk.manifest(uuid, uuid),
  tfai_bk.complete(uuid, uuid, jsonb), tfai_bk.release(uuid, uuid, jsonb) TO tfai_s4_backup;
"""

REVOKE_FN = r"""
CREATE OR REPLACE FUNCTION tfai_bk.agent_revoke(p_agent uuid) RETURNS void LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $f$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-agent:' || p_agent::text, 0));
  UPDATE tfai_bk.agent SET status = 'REVOKED' WHERE id = p_agent;
  UPDATE tfai_bk.backup_set SET state = 'ABANDONED' WHERE agent_id = p_agent AND state IN ('MATERIALIZED','UPLOADING');
END $f$;
ALTER FUNCTION tfai_bk.agent_revoke(uuid) OWNER TO tfai_migrator;
"""


class Key:
    def __init__(self):
        self.home = tempfile.mkdtemp(prefix="tfai-s4-gpg-")
        os.chmod(self.home, 0o700)
        self.env = dict(os.environ, GNUPGHOME=self.home)
        spec = os.path.join(self.home, "spec")
        with open(spec, "w") as fh:
            fh.write("%no-protection\nKey-Type: RSA\nKey-Length: 3072\nSubkey-Type: RSA\nSubkey-Length: 3072\n"
                     "Name-Real: TFAI S4 TEST key\nName-Email: test@synthetic.invalid\nExpire-Date: 1d\n%commit\n")
        subprocess.run(["gpg", "--batch", "--gen-key", spec], env=self.env, check=True, capture_output=True)
        self.pub = subprocess.run(["gpg", "--armor", "--export"], env=self.env, check=True, capture_output=True, text=True).stdout
        lines = subprocess.run(["gpg", "--with-colons", "--list-keys"], env=self.env, check=True, capture_output=True, text=True).stdout
        self.fpr = [l.split(":")[9] for l in lines.splitlines() if l.startswith("fpr:")][0]

    def decrypt(self, data):
        r = subprocess.run(["gpg", "--batch", "--quiet", "--decrypt"], input=data, env=self.env, capture_output=True)
        if r.returncode != 0:
            raise RestoreError("E-RESTORE-DECRYPT")
        return r.stdout


class RestoreError(Exception):
    pass


def refused(fn):
    try:
        fn()
        return "NOT REFUSED"
    except (psycopg.Error, RestoreError) as e:
        return "REFUSED: " + str(e).splitlines()[0][:160]


# ------------------------------------------------------------------ setup
def setup(key, storage_limit):
    with psycopg.connect(admin("postgres"), autocommit=True) as c:
        for role, attrs in (("tfai_bk_owner", "NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS INHERIT"),
                            ("tfai_s4_backup", f"LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS PASSWORD '{BK_PW}'")):
            verb = "ALTER" if c.execute("SELECT 1 FROM pg_roles WHERE rolname = %s", [role]).fetchone() else "CREATE"
            c.execute(f"{verb} ROLE {role} {attrs}")
        c.execute("GRANT pg_read_all_data TO tfai_bk_owner WITH INHERIT TRUE")  # PG16+: the grant carries its own INHERIT option (run 4 finding)
    with psycopg.connect(admin(SRC), autocommit=True) as c:
        c.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public")
        c.execute(DDL)
        c.execute(REVOKE_FN)
        c.execute(f'GRANT CONNECT ON DATABASE "{SRC}" TO tfai_s4_backup')
        c.execute(f'GRANT CONNECT ON DATABASE "{SRC}" TO tfai_bk_owner')  # pg_database_size() needs CONNECT (run 2 finding)
        c.execute("INSERT INTO tfai_bk.backup_key VALUES (1, %s, %s)", [key.pub, key.fpr])
        c.execute("INSERT INTO tfai_bk.config VALUES (1, %s, 85)", [storage_limit])
        c.execute("INSERT INTO tfai_bk.table_class SELECT k, v FROM jsonb_each_text(%s::jsonb) x(k, v)", [json.dumps(EXCLUDED)])
        installer, company_only = uuid.uuid4(), uuid.uuid4()
        c.execute("INSERT INTO tfai_bk.agent VALUES (%s, 'ACTIVE', true), (%s, 'ACTIVE', false)", [installer, company_only])
        # synthetic credentials and live sessions in the source, so the CX-06 exclusion is exercised
        c.execute("INSERT INTO tfai_channel_key (id, key, fingerprint) VALUES (1, gen_random_bytes(32), 'aaaaaaaaaaaa') ON CONFLICT DO NOTHING")
        c.execute("INSERT INTO tfai_channel_nonce (nonce) VALUES (encode(gen_random_bytes(16), 'hex'))")
        c.execute("INSERT INTO tfai_web_login (state_sha256, nonce, code_verifier, browser_sha256) VALUES (encode(sha256(gen_random_bytes(8)), 'hex'), 'n', 'v', encode(sha256(gen_random_bytes(8)), 'hex'))")
        c.execute("INSERT INTO tfai_web_session (token_sha256, user_id, connection_id, csrf_sha256, deploy_epoch, expires_at) "
                  "SELECT encode(sha256(gen_random_bytes(8)), 'hex'), c.user_id, c.id, encode(sha256(gen_random_bytes(8)), 'hex'), "
                  "i.deploy_epoch, now() + interval '1 day' FROM tfai_connection c, tfai_instance i WHERE c.revoked_at IS NULL LIMIT 1")
        c.execute("INSERT INTO tfai_invitation SELECT gen_random_uuid(), kind, encode(sha256(gen_random_bytes(8)), 'hex'), intended_email, "
                  "role, now() + interval '7 days', NULL, now(), company_id, NULL, created_by_id FROM tfai_invitation LIMIT 1")
        c.execute("INSERT INTO django_session VALUES ('s4probe', 'synthetic', now() + interval '1 day') ON CONFLICT DO NOTHING")
        src_live = c.execute("SELECT (SELECT count(*) FROM tfai_connection WHERE revoked_at IS NULL), "
                             "(SELECT count(*) FROM tfai_invitation WHERE consumed_at IS NULL AND expires_at > now()), "
                             "(SELECT count(*) FROM tfai_web_session), (SELECT count(*) FROM tfai_channel_key)").fetchone()
    return installer, company_only, {"source_open_connections": src_live[0], "source_pending_invitations": src_live[1],
                                     "source_web_sessions": src_live[2], "source_channel_keys": src_live[3]}


def bk():
    return psycopg.connect(dsn("tfai_s4_backup", BK_PW, SRC))


def boundary():
    out = {}
    with psycopg.connect(admin(SRC)) as c:
        r = c.execute("SELECT count(*) FILTER (WHERE has_table_privilege('tfai_s4_backup', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')), count(*) "
                      "FROM pg_class c WHERE c.relnamespace IN ('public'::regnamespace, 'tfai_bk'::regnamespace) AND c.relkind = 'r'").fetchone()
        out["tables_with_any_privilege_of_total"] = list(r)
        r = c.execute("SELECT count(*) FILTER (WHERE has_function_privilege('tfai_s4_backup', p.oid, 'EXECUTE')), count(*) FROM pg_proc p "
                      "WHERE p.pronamespace = 'public'::regnamespace AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')").fetchone()
        out["app_functions_executable_of_total"] = list(r)
        out["login_attributes"] = c.execute("SELECT rolsuper, rolbypassrls, pg_has_role('tfai_s4_backup', 'pg_read_all_data', 'MEMBER') "
                                            "FROM pg_roles WHERE rolname = 'tfai_s4_backup'").fetchone()
        out["definer_owner_attributes"] = c.execute("SELECT rolcanlogin, rolsuper, rolbypassrls FROM pg_roles WHERE rolname = 'tfai_bk_owner'").fetchone()
    att = {}
    for label, sql in (("read business table", "SELECT count(*) FROM public.tfai_company"),
                       ("write business table", "UPDATE public.tfai_company SET id = id"),
                       ("read staging parts", "SELECT count(*) FROM tfai_bk.backup_part"),
                       ("call application function", "SELECT public.tfai_backup_lock_key()"),
                       ("read credential table", "SELECT count(*) FROM public.tfai_channel_key")):
        def run(sql=sql):
            with bk() as c:
                c.execute(sql)
        att[label] = refused(run)
    out["attempts"] = att
    return out


def begin(agent, isolation="REPEATABLE READ", conn=None):
    c = conn or bk()
    try:
        c.execute(f"SET TRANSACTION ISOLATION LEVEL {isolation}")
        r = c.execute("SELECT tfai_bk.begin(%s, %s)", [agent, BATCH]).fetchone()[0]
        if conn is None:
            c.commit()
        return r
    finally:
        if conn is None:
            c.close()


def call(fn, *args):
    with bk() as c:
        return c.execute(f"SELECT tfai_bk.{fn}({', '.join(['%s'] * len(args))})", list(args)).fetchone()[0]


def upload(agent, set_id, drive, stop_after=None):
    """K4 role: fetch parts, write files (the 'Drive' folder), read back and check; resume skips verified files."""
    m = call("manifest", agent, set_id)
    folder = os.path.join(drive, set_id)
    os.makedirs(folder, exist_ok=True)
    done = 0
    for t, meta in m["tables"].items():
        for i, p in enumerate(meta["parts"]):
            f = os.path.join(folder, p["file"])
            if os.path.exists(f) and sha256(open(f, "rb").read()) == p["cipher_sha256"]:
                continue
            open(f, "wb").write(bytes(call("part", agent, set_id, t, i)))
            if sha256(open(f, "rb").read()) != p["cipher_sha256"]:
                raise RuntimeError("read-back mismatch")
            done += 1
            if stop_after is not None and done >= stop_after:
                return "INTERRUPTED"
    mb = json.dumps(m, sort_keys=True, indent=1).encode()
    open(os.path.join(folder, f"{set_id}.manifest.json"), "wb").write(mb)
    json.dump({"set_id": set_id, "manifest_sha256": sha256(mb)}, open(os.path.join(folder, f"{set_id}.COMPLETE"), "w"))
    return "UPLOADED"


def drive_report(drive, set_id):
    folder = os.path.join(drive, set_id)
    marker = json.load(open(os.path.join(folder, f"{set_id}.COMPLETE")))
    mb = open(os.path.join(folder, f"{set_id}.manifest.json"), "rb").read()
    if sha256(mb) != marker["manifest_sha256"]:
        raise RuntimeError("manifest differs from marker")
    m = json.loads(mb)
    parts = {p["file"]: sha256(open(os.path.join(folder, p["file"]), "rb").read()) for t in m["tables"].values() for p in t["parts"]}
    return {"marker_manifest_sha256": marker["manifest_sha256"], "manifest_sha256": marker["manifest_sha256"], "parts": parts}


def staged():
    with psycopg.connect(admin(SRC)) as c:
        return c.execute("SELECT (SELECT count(DISTINCT set_id) FROM tfai_bk.backup_part), "
                         "(SELECT count(*) FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED','UPLOADING','COMPLETE')), "
                         "pg_total_relation_size('tfai_bk.backup_part'), pg_database_size(current_database())").fetchone()


def business_bytes():
    with psycopg.connect(admin(SRC)) as c:
        return c.execute("SELECT sum(pg_total_relation_size(oid)), sum(pg_relation_size(oid)) FROM pg_class "
                         "WHERE relnamespace = 'public'::regnamespace AND relkind = 'r'").fetchone()


def cycle(agent, drive, prev, log):
    """One nightly run: verify previous set in Drive, release it in Neon, materialize, upload, complete."""
    if prev:
        log.append({"step": "release previous", "set": prev, "result": call("release", agent, prev, json.dumps(drive_report(drive, prev)))})
        log.append({"step": "after release", "staged_sets_parts_bytes_db": staged()})
    r = begin(agent)
    log.append({"step": "begin", "set": r["set_id"], "cipher_bytes": r["cipher_bytes"], "staged_sets_parts_bytes_db": staged()})
    upload(agent, r["set_id"], drive)
    log.append({"step": "complete", "result": call("complete", agent, r["set_id"], json.dumps(drive_report(drive, r["set_id"])))})
    return r["set_id"]


# ------------------------------------------------------------------ restore (CX-06)
CATALOG_Q = {
    "policies": "SELECT tablename, policyname, cmd, qual, with_check FROM pg_policies WHERE schemaname = 'public' ORDER BY 1, 2",
    "rls": "SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' ORDER BY 1",
    "triggers": "SELECT c.relname, t.tgname, t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid "
                "WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal ORDER BY 1, 2",
    "constraints": "SELECT conrelid::regclass::text, conname, contype, convalidated FROM pg_constraint "
                   "WHERE connamespace = 'public'::regnamespace ORDER BY 1, 2",
}


def catalog(cur):
    return {k: [list(map(str, r)) for r in cur.execute(q).fetchall()] for k, q in CATALOG_Q.items()}


def next_value(v):
    return v["last_value"] + v["increment_by"] if v["is_called"] else v["last_value"]


def read_folder(key, folder):
    markers = [f for f in os.listdir(folder) if f.endswith(".COMPLETE")]
    if len(markers) != 1:
        raise RestoreError("E-RESTORE-INCOMPLETE")
    marker = json.load(open(os.path.join(folder, markers[0])))
    mb = open(os.path.join(folder, f"{marker['set_id']}.manifest.json"), "rb").read()
    if sha256(mb) != marker["manifest_sha256"]:
        raise RestoreError("E-RESTORE-MANIFEST")
    m = json.loads(mb)
    listed = {p["file"] for t in m["tables"].values() for p in t["parts"]} | {f"{m['set_id']}.manifest.json", f"{m['set_id']}.COMPLETE"}
    if set(os.listdir(folder)) != listed:
        raise RestoreError("E-RESTORE-FILES: folder differs from the manifest")
    data = {}
    for t, meta in m["tables"].items():
        rows = []
        for p in meta["parts"]:
            cipher = open(os.path.join(folder, p["file"]), "rb").read()
            if sha256(cipher) != p["cipher_sha256"]:
                raise RestoreError(f"E-RESTORE-PART: {p['file']}")
            plain = key.decrypt(cipher)
            if sha256(plain) != p["plain_sha256"] or len(plain.decode().splitlines()) != p["rows"]:
                raise RestoreError(f"E-RESTORE-PART: {p['file']}")
            rows += [json.loads(x) for x in plain.decode().splitlines()]
        data[t] = rows
    return m, data


def restore(key, folder):
    m, data = read_folder(key, folder)
    t0 = time.time()
    with psycopg.connect(dsn("tfai_migrator", MIG_PW, TGT)) as db:
        cur = db.cursor()
        try:
            if not cur.execute("SELECT pg_try_advisory_xact_lock(tfai_backup_lock_key())").fetchone()[0]:
                raise RestoreError("E-RESTORE-TARGET-LOCKED")
            names = [r[0] for r in cur.execute("SELECT relname::text FROM pg_class WHERE relnamespace = 'public'::regnamespace "
                                               "AND relkind IN ('r','p') ORDER BY 1").fetchall()]
            if sorted(set(names) - set(m["excluded_tables"])) != sorted(m["tables"]):
                raise RestoreError("E-RESTORE-SCHEMA")
            forced = [r[0] for r in cur.execute("SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace "
                                                "AND relkind = 'r' AND relforcerowsecurity").fetchall()]
            for t in forced:
                cur.execute(f'ALTER TABLE public."{t}" NO FORCE ROW LEVEL SECURITY')
            if any(cur.execute("SELECT (SELECT count(*) FROM auth_user), (SELECT count(*) FROM tfai_company)").fetchone()):
                raise RestoreError("E-RESTORE-TARGET-NOT-EMPTY")
            trig = cur.execute("SELECT c.relname, t.tgname, t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid "
                               "WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal").fetchall()
            for t in sorted({r[0] for r in trig}):
                cur.execute(f'ALTER TABLE public."{t}" DISABLE TRIGGER USER')
            fks = cur.execute("SELECT conrelid::regclass::text, conname, pg_get_constraintdef(oid) FROM pg_constraint "
                              "WHERE connamespace = 'public'::regnamespace AND contype = 'f' ORDER BY 1, 2").fetchall()
            for rel, con, _ in fks:
                cur.execute(f'ALTER TABLE {rel} DROP CONSTRAINT "{con}"')
            cur.execute("TRUNCATE " + ", ".join(f'public."{t}"' for t in names))  # excluded tables end empty
            for s, v in m["sequences"].items():
                cur.execute(f'ALTER SEQUENCE public."{s}" RESTART WITH {int(next_value(v))}')
            loaded = 0
            for t in sorted(m["tables"]):
                cols = cur.execute("SELECT string_agg(format('%%I', attname), ',' ORDER BY attnum) FROM pg_attribute "
                                   "WHERE attrelid = %s::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = ''",
                                   [f'public."{t}"']).fetchone()[0]
                rows = data[t]
                for i in range(0, len(rows), 1000):  # controlled batches; no backup file is written into the target
                    cur.execute(f'INSERT INTO public."{t}" ({cols}) SELECT {cols} FROM jsonb_populate_recordset(NULL::public."{t}", %s::jsonb)',
                                [json.dumps(rows[i:i + 1000])])
                    loaded += cur.rowcount
            for rel, con, defn in fks:
                cur.execute(f'ALTER TABLE {rel} ADD CONSTRAINT "{con}" {defn}')
            for rel, tg, en in trig:
                verb = {"O": "ENABLE TRIGGER", "A": "ENABLE ALWAYS TRIGGER", "R": "ENABLE REPLICA TRIGGER", "D": None}[en]
                if verb:
                    cur.execute(f'ALTER TABLE public."{rel}" {verb} "{tg}"')
            # R0 quarantine steps + CX-06 identity reinitialization, with every user trigger enabled again
            restored_at = cur.execute("UPDATE tfai_instance SET mode = 'RESTORED_QUARANTINE', instance_epoch = gen_random_uuid(), "
                                      "deploy_epoch = deploy_epoch + 1, backup_id = %s, restored_at = now() WHERE id = 1 "
                                      "RETURNING restored_at", [m["set_id"]]).fetchone()[0]
            cur.execute("INSERT INTO tfai_company_quarantine (company_id, backup_id, backup_created_at, restored_at, state) "
                        "SELECT id, %s, %s, %s, 'QUARANTINED' FROM tfai_company", [m["set_id"], m["created_at"], restored_at])
            companies = cur.rowcount
            cur.execute("INSERT INTO tfai_restore_obligation (company_id, backup_id, proposal_id, version_no, status_at_restore, kind, token) "
                        "SELECT x.company_id, %s, x.id, x.current_version_no, x.status, "
                        "CASE x.status WHEN 'APPROVED_PENDING_POSTING' THEN 'POSTING_SEARCH' ELSE 'READBACK' END, "
                        "'TFAI-' || x.id || '-v' || x.current_version_no FROM tfai_proposal x "
                        "WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')", [m["set_id"]])
            obligations = cur.rowcount
            cur.execute("UPDATE tfai_connection SET revoked_at = %s WHERE revoked_at IS NULL", [restored_at])
            revoked = cur.rowcount
            cur.execute("UPDATE tfai_invitation SET expires_at = %s WHERE consumed_at IS NULL AND expires_at > %s", [restored_at, restored_at])
            expired = cur.rowcount
            cur.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                        "VALUES (NULL, NULL, 'OPERATOR', 'INSTANCE_RESTORED', %s, %s::jsonb)",
                        [f"backup:{m['set_id']}", json.dumps({"companies": companies, "connections_revoked": revoked,
                                                               "invitations_expired": expired})])
            cur.execute("SET CONSTRAINTS ALL IMMEDIATE")
            for t in forced:
                cur.execute(f'ALTER TABLE public."{t}" FORCE ROW LEVEL SECURITY')
        except BaseException:
            db.rollback()
            raise
        db.commit()
    return m, {"rows_loaded": loaded, "fks_revalidated": len(fks), "triggers": len(trig), "forced_rls_tables": len(forced),
               "companies_quarantined": companies, "restore_obligations": obligations, "connections_revoked": revoked,
               "invitations_expired": expired, "seconds": round(time.time() - t0, 2)}


def verify(m, src_catalog):
    out = {}
    with psycopg.connect(admin(TGT)) as c:
        cur = c.cursor()
        differ = []
        for t, meta in m["tables"].items():
            if t in EXPECTED_CHANGED:
                continue
            n = cur.execute(f'SELECT count(*) FROM public."{t}"').fetchone()[0]
            if n != meta["rows"]:
                differ.append(t)
        out["tables_row_count_differ"] = differ
        out["excluded_tables_rows_after"] = {t: cur.execute(f'SELECT count(*) FROM public."{t}"').fetchone()[0] for t in EXCLUDED}
        out["open_connections_after"] = cur.execute("SELECT count(*) FROM tfai_connection WHERE revoked_at IS NULL").fetchone()[0]
        out["pending_invitations_after"] = cur.execute("SELECT count(*) FROM tfai_invitation WHERE consumed_at IS NULL AND expires_at > now()").fetchone()[0]
        out["instance"] = list(map(str, cur.execute("SELECT mode, deploy_epoch FROM tfai_instance").fetchone()))
        out["catalog_equal_to_source"] = {k: v == src_catalog[k] for k, v in catalog(cur).items()}
        out["fk_validated_of_total"] = list(cur.execute("SELECT count(*) FILTER (WHERE convalidated), count(*) FROM pg_constraint "
                                                        "WHERE connamespace = 'public'::regnamespace AND contype = 'f'").fetchone())
        out["disabled_user_triggers"] = cur.execute("SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid WHERE "
                                                    "c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal AND t.tgenabled = 'D'").fetchone()[0]
        # a session restored from the source could not be live: none exists, and the epoch moved on
        out["web_session_verify_any_source_token"] = cur.execute(
            "SELECT count(*) FROM tfai_web_session s JOIN tfai_instance i ON i.deploy_epoch = s.deploy_epoch").fetchone()[0]
    # the operator re-establishes the channel key (R0 grants it to tfai_svc); NOT NULL is satisfied by a new key
    with psycopg.connect(admin(TGT)) as c:
        c.execute("SET ROLE tfai_svc")
        c.execute("INSERT INTO tfai_channel_key (id, key, fingerprint) VALUES (1, decode(md5(random()::text) || md5(random()::text), 'hex'), 'bbbbbbbbbbbb')")
        out["new_channel_key_rows"] = c.execute("SELECT count(*) FROM tfai_channel_key").fetchone()[0]
        c.rollback()  # leave the target as restored; the insert only proves the reinitialization path is valid
    with psycopg.connect(dsn("tfai_migrator", MIG_PW, TGT)) as c:
        out["owner_visible_companies"] = c.execute("SELECT count(*) FROM tfai_company").fetchone()[0]
    return out


def main():
    key = Key()
    drive = tempfile.mkdtemp(prefix="tfai-s4-drive-")
    res = {"probe": "backup_probe_v4", "source_db": SRC, "target_db": TGT, "batch_rows": BATCH,
           "note": "builder evidence, disposable local PostgreSQL 17 cluster, synthetic data, test key; not independent verification"}
    try:
        biz_total, biz_heap = business_bytes()
        installer, company_only, res["source_credentials_seeded"] = setup(key, storage_limit=1073741824)
        res["business_tables_bytes_total_and_heap"] = [biz_total, biz_heap]
        res["boundary"] = boundary()
        neg = {}
        neg["begin under READ COMMITTED"] = refused(lambda: begin(installer, "READ COMMITTED"))
        neg["begin by company-only agent"] = refused(lambda: begin(company_only))
        with psycopg.connect(admin(SRC), autocommit=True) as hold:  # maintenance/restore holds the R0 fence exclusively
            hold.execute("SELECT pg_advisory_lock(tfai_backup_lock_key())")

            def blocked():
                with bk() as c:
                    c.execute("SET lock_timeout = '1s'")
                    begin(installer, conn=c)
            neg["begin while maintenance holds the fence"] = refused(blocked)
            hold.execute("SELECT pg_advisory_unlock(tfai_backup_lock_key())")
        # concurrent begin: the first holds its transaction open
        first = bk()
        first.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        first.execute("SELECT tfai_bk.begin(%s, %s)", [installer, BATCH]).fetchone()
        neg["second begin while the first is running"] = refused(lambda: begin(installer))
        first.rollback()
        first.close()

        # snapshot consistency under concurrent writes; writers take the R0 fence SHARED, as R0 writers do
        stop, writes = threading.Event(), {"n": 0}

        def writer():
            with psycopg.connect(admin(SRC)) as w:
                while not stop.is_set():
                    w.execute("SELECT pg_advisory_xact_lock_shared(tfai_backup_lock_key())")
                    w.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                              "VALUES (NULL, NULL, 'OPERATOR', 'S4_PROBE_CONCURRENT_WRITE', 'probe', '{}'::jsonb)")
                    w.commit()
                    writes["n"] += 1
                    time.sleep(0.002)
        th = threading.Thread(target=writer)
        th.start()
        time.sleep(0.3)
        log = []
        try:
            with bk() as c:
                c.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
                snap_id = c.execute("SELECT pg_export_snapshot()").fetchone()[0]  # fixes the snapshot of this transaction
                with psycopg.connect(admin(SRC)) as a:  # count the audit rows in exactly that snapshot
                    a.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
                    a.execute(f"SET TRANSACTION SNAPSHOT '{snap_id}'")
                    at_snapshot = a.execute("SELECT count(*) FROM tfai_audit_event").fetchone()[0]
                t0 = time.time()
                r1 = c.execute("SELECT tfai_bk.begin(%s, %s)", [installer, BATCH]).fetchone()[0]
                c.commit()
                materialize_seconds = round(time.time() - t0, 2)
        finally:
            stop.set()
            th.join()
        s1 = r1["set_id"]
        m1 = call("manifest", installer, s1)
        with psycopg.connect(admin(SRC)) as a:
            audit_now = a.execute("SELECT count(*) FROM tfai_audit_event").fetchone()[0]
        res["consistency"] = {"concurrent_writes": writes["n"], "audit_rows_at_snapshot": at_snapshot, "audit_rows_in_set": m1["tables"]["tfai_audit_event"]["rows"],
                              "audit_rows_after_run": audit_now, "materialize_seconds": materialize_seconds,
                              "cipher_bytes": r1["cipher_bytes"], "parts": sum(len(t["parts"]) for t in m1["tables"].values()),
                              "tables": len(m1["tables"]), "rows": sum(t["rows"] for t in m1["tables"].values()),
                              "excluded_tables": m1["excluded_tables"]}
        log.append({"step": "begin (set 1)", "set": s1, "staged_sets_parts_bytes_db": staged()})
        neg["begin while set 1 is MATERIALIZED (resume instead)"] = refused(lambda: begin(installer))
        # interrupted upload, then resume by set id
        log.append({"step": "upload set 1 interrupted", "result": upload(installer, s1, drive, stop_after=5)})
        log.append({"step": "upload set 1 resumed", "result": upload(installer, s1, drive),
                    "files": len(os.listdir(os.path.join(drive, s1)))})
        # completion notification lost: the marker is in Drive, the database still says UPLOADING
        neg["begin after lost completion notice"] = refused(lambda: begin(installer))
        log.append({"step": "reconcile: complete set 1 from the Drive folder",
                    "result": call("complete", installer, s1, json.dumps(drive_report(drive, s1)))})
        log.append({"step": "complete again (idempotent)", "result": call("complete", installer, s1, json.dumps(drive_report(drive, s1)))})
        neg["begin while set 1 is COMPLETE and not released"] = refused(lambda: begin(installer))
        bad = drive_report(drive, s1)
        bad["parts"][next(iter(bad["parts"]))] = "0" * 64
        neg["release with a wrong Drive report"] = refused(lambda: call("release", installer, s1, json.dumps(bad)))
        log.append({"step": "after refused release", "staged_sets_parts_bytes_db": staged()})
        # two more nightly cycles: verify previous in Drive -> release in Neon -> materialize -> upload -> complete
        s2 = cycle(installer, drive, s1, log)
        s3 = cycle(installer, drive, s2, log)
        # revocation between begin and part: release s3, begin s4, revoke, then a part call
        call("release", installer, s3, json.dumps(drive_report(drive, s3)))
        s4 = begin(installer)["set_id"]
        with psycopg.connect(admin(SRC), autocommit=True) as a:
            a.execute("SELECT tfai_bk.agent_revoke(%s)", [installer])
            s4_state = a.execute("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [s4]).fetchone()[0]
        neg["part after the agent was revoked"] = refused(lambda: call("part", installer, s4, "tfai_company", 0))
        res["negative_cases"] = neg
        res["rotation_log"] = log
        res["revoked_open_set_state"] = s4_state
        res["drive_sets_kept"] = sorted(d for d in os.listdir(drive))
        with psycopg.connect(admin(SRC)) as a:
            res["set_history"] = [list(map(str, r)) for r in a.execute(
                "SELECT set_id, state, cipher_bytes FROM tfai_bk.backup_set ORDER BY created_at").fetchall()]
            src_catalog = catalog(a.cursor())

        # restore set 3 (last COMPLETE set verified in Drive) into the fresh target from the folder + private key only
        folder = os.path.join(drive, s3)
        tampered = shutil.copytree(folder, tempfile.mkdtemp(prefix="tfai-s4-bad-") + "/s")
        f0 = sorted(x for x in os.listdir(tampered) if x.endswith(".pgp"))[0]
        b = bytearray(open(os.path.join(tampered, f0), "rb").read())
        b[len(b) // 2] ^= 1
        open(os.path.join(tampered, f0), "wb").write(bytes(b))
        res["restore_refusals"] = {"tampered part": refused(lambda: restore(key, tampered))}
        extra = shutil.copytree(folder, tempfile.mkdtemp(prefix="tfai-s4-extra-") + "/s")
        open(os.path.join(extra, "unexpected.pgp"), "wb").write(b"x")
        res["restore_refusals"]["extra file in the set folder"] = refused(lambda: restore(key, extra))
        m3, res["restore"] = restore(key, folder)
        res["verify"] = verify(m3, src_catalog)
        res["restore_refusals"]["second restore into the restored target"] = refused(lambda: restore(key, folder))

        b_ = res["boundary"]
        v = res["verify"]
        rot = [x for x in log if "staged_sets_parts_bytes_db" in x]
        ok = (b_["tables_with_any_privilege_of_total"][0] == 0 and b_["app_functions_executable_of_total"][0] == 0
              and all(x.startswith("REFUSED") for x in b_["attempts"].values())
              and all(x.startswith("REFUSED") for x in neg.values())
              and all(x.startswith("REFUSED") for x in res["restore_refusals"].values())
              and all(x["staged_sets_parts_bytes_db"][0] <= 1 and x["staged_sets_parts_bytes_db"][1] <= 1 for x in rot)
              and res["revoked_open_set_state"] == "ABANDONED" and len(res["drive_sets_kept"]) == 3
              and res["consistency"]["audit_rows_in_set"] == res["consistency"]["audit_rows_at_snapshot"] < res["consistency"]["audit_rows_after_run"]
              and not v["tables_row_count_differ"] and all(n == 0 for n in v["excluded_tables_rows_after"].values())
              and v["open_connections_after"] == 0 and v["pending_invitations_after"] == 0 and res["restore"]["invitations_expired"] >= 1
              and v["web_session_verify_any_source_token"] == 0 and v["new_channel_key_rows"] == 1
              and all(v["catalog_equal_to_source"].values()) and v["fk_validated_of_total"][0] == v["fk_validated_of_total"][1]
              and v["disabled_user_triggers"] == 0 and v["owner_visible_companies"] == 0 and v["instance"][0] == "RESTORED_QUARANTINE")
        res["verdict"] = "PASS" if ok else "FAIL"
    finally:
        shutil.rmtree(key.home, ignore_errors=True)
        with open(OUT, "w") as fh:
            json.dump(res, fh, indent=1, default=str)
    print(json.dumps({"verdict": res.get("verdict")}))


if __name__ == "__main__":
    main()
