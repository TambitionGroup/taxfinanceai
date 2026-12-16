"""Stage 3 recovery probe v3 (S3R1-01, S3R1-05, S3R2-02, S3R2-03; V-10 builder side). SYNTHETIC DATA ONLY.

Changes from v2 (TFAI-RR-S3-REV-002):
  * S3R2-03: sequences are no longer set with setval(), whose effect is not rolled back. Each sequence is
    restarted with ALTER SEQUENCE ... RESTART WITH <next value> right after TRUNCATE and before any row is
    loaded; a restart is transactional, and nextval() calls later in the same transaction (the R0 audit
    insert) act on the restarted state, so they roll back too. Sequences are compared by next value.
  * S3R2-03: target_state() now covers per-table row content hashes, every sequence (last_value, is_called),
    and the catalog fingerprints (policies, ACL/RLS flags, triggers with enabled state, constraints with
    validation state). New negative cases N6/N7 force a failure after the sequence restart and after the R0
    quarantine steps, just before commit, and require the full target state to be unchanged.
  * S3R2-03: the source may be any release fixture; run with the R0 B-19 fixture so that restore
    obligations are nonzero, and check that quarantine refuses a proposal transition after restore.
  * S3R2-02: effective grants of the backup reader role are measured on the target (no write privilege on
    any application table, no EXECUTE on any application function, an UPDATE attempt is refused).

Original v2 description follows.

Replaces the v1 restore method (superuser, session_replication_role = replica, template copy), which is not
available on Neon (TFAI-RR-S3-REV-001 S3R1-01). Every step after setup runs as a role that exists on Neon:

  * export reader  tfai_s3_backup: LOGIN, NOSUPERUSER, BYPASSRLS, member of pg_read_all_data only. On Neon the
    project owner role can create this role (checked on the QA test project, see results file);
  * restore role   tfai_migrator: the R0 table owner, NOSUPERUSER, NOBYPASSRLS. It is the only role that
    restores; it never uses replica mode, never disables FK (system) triggers and needs no superuser.

Steps:
  1. setup (cluster admin, models the Neon project owner): pgcrypto and the tfai_bk.part() function in source
     and target, the reader role, CONNECT grants. The source is the database the R0 suite left behind;
     the target is a FRESH install of the same release (ops/install_local.sh), never a template copy;
  2. export: one REPEATABLE READ READ ONLY snapshot; every table is read in primary-key keyset batches by
     tfai_bk.part(), which returns only ciphertext (pgcrypto pgp_pub_encrypt, test public key), the
     plaintext SHA-256 and the row count; no whole-table aggregate. A concurrent writer changes the source
     during the export. Parts are written as files to a directory (stands in for the Drive backup folder),
     then manifest.json, then COMPLETE (holds the manifest SHA-256) as the durable completion marker;
  3. negative cases, each of which must leave the target unchanged: no COMPLETE marker, edited manifest,
     tampered ciphertext, a self-consistent backup with an orphan foreign key;
  4. restore from the directory alone + the test private key (gpg, offline), as tfai_migrator, one
     transaction: fence, schema check, NO FORCE RLS, emptiness check, DISABLE TRIGGER USER, drop FKs,
     TRUNCATE, load, re-add every FK (full validation), re-enable triggers as they were, sequences from the
     manifest, R0 quarantine steps, FORCE RLS as it was;
  5. verify as the reader: per-part content hashes, row counts, sequences, and catalog fingerprints (policies,
     table ACLs, RLS flags, triggers, constraints) against the source; a second restore must be refused.
This is builder evidence, not independent verification (OD-040).

Usage: python restore_probe_v2.py <admin_dsn_base> <source_db> <target_db> <migrator_password> <out_json>
  admin_dsn_base: postgresql://postgres:...@127.0.0.1:55432  (database name is appended)
Needs gpg.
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
BATCH_ROWS = 50          # small on purpose: forces multi-part tables on the small synthetic source
BK_PW = "bkpw-" + uuid.uuid4().hex  # local disposable cluster only
EXPECTED_CHANGED = {"tfai_instance", "tfai_company_quarantine", "tfai_restore_obligation", "tfai_audit_event"}
NOT_BACKED_UP = ("django_session",)
HOST = ADMIN.split("@", 1)[1]


def dsn(role, pw, db):
    return f"postgresql://{role}:{pw}@{HOST}/{db}"


def admin(db):
    return f"{ADMIN}/{db}"


PART_FN = r"""
CREATE SCHEMA IF NOT EXISTS tfai_bk AUTHORIZATION tfai_migrator;
CREATE OR REPLACE FUNCTION tfai_bk.pk_cols(p_table text) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $f$
  SELECT array_agg(a.attname::text ORDER BY k.ord)
    FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
   WHERE c.conrelid = format('public.%I', p_table)::regclass AND c.contype = 'p'
$f$;
-- One keyset batch of one table, in the caller's snapshot. Returns ciphertext only (p_key given) or no
-- ciphertext (p_key NULL, verification). Plaintext = one to_jsonb row per line, each line ends with \n.
CREATE OR REPLACE FUNCTION tfai_bk.part(p_table text, p_after jsonb, p_limit integer, p_key text)
RETURNS TABLE (cipher bytea, nrows integer, plain_sha256 text, last_row jsonb)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $f$
DECLARE
  v_pk text[] := tfai_bk.pk_cols(p_table);
  v_cols text; v_tcols text; v_where text := ''; v_plain text;
BEGIN
  IF v_pk IS NULL THEN RAISE EXCEPTION 'E-BK-NO-PK: %', p_table; END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 10000 THEN RAISE EXCEPTION 'E-BK-LIMIT'; END IF;
  SELECT string_agg(format('%I', c), ','), string_agg(format('t.%I', c), ',') INTO v_cols, v_tcols FROM unnest(v_pk) c;
  IF p_after IS NOT NULL THEN
    v_where := format('WHERE (%s) > (SELECT %s FROM jsonb_populate_record(NULL::public.%I, $1))', v_tcols, v_cols, p_table);
  END IF;
  EXECUTE format('WITH b AS (SELECT to_jsonb(t) j, row_number() OVER (ORDER BY %s) rn FROM public.%I t %s ORDER BY %s LIMIT %s) '
                 'SELECT string_agg(j::text || chr(10), '''' ORDER BY rn), count(*)::int, '
                 '(SELECT j FROM b ORDER BY rn DESC LIMIT 1) FROM b', v_tcols, p_table, v_where, v_tcols, p_limit)
    INTO v_plain, nrows, last_row USING p_after;
  IF nrows = 0 THEN
    RETURN;
  END IF;
  plain_sha256 := encode(sha256(convert_to(v_plain, 'UTF8')), 'hex');
  IF p_key IS NOT NULL THEN
    cipher := public.pgp_pub_encrypt_bytea(convert_to(v_plain, 'UTF8'), public.dearmor(p_key));
  END IF;
  RETURN NEXT;
END
$f$;
"""

CATALOG_Q = {
    "policies": "SELECT tablename, policyname, permissive, roles::text, cmd, qual, with_check FROM pg_policies "
                "WHERE schemaname = 'public' ORDER BY 1, 2",
    "table_acl_rls": "SELECT relname, relacl::text, relrowsecurity, relforcerowsecurity, pg_get_userbyid(relowner) "
                     "FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','S','v') ORDER BY 1",
    "triggers": "SELECT c.relname, t.tgname, t.tgenabled, pg_get_triggerdef(t.oid) FROM pg_trigger t "
                "JOIN pg_class c ON c.oid = t.tgrelid WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal ORDER BY 1, 2",
    "constraints": "SELECT conrelid::regclass::text, conname, contype, convalidated, pg_get_constraintdef(oid) FROM pg_constraint "
                   "WHERE connamespace = 'public'::regnamespace ORDER BY 1, 2",
    "functions": "SELECT p.oid::regprocedure::text, pg_get_userbyid(p.proowner), p.proacl::text, p.prosecdef FROM pg_proc p "
                 "WHERE p.pronamespace = 'public'::regnamespace ORDER BY 1",
}


def catalog_fingerprint(cur):
    out = {}
    for k, q in CATALOG_Q.items():
        cur.execute(q)
        out[k] = hashlib.sha256(json.dumps(cur.fetchall(), default=str).encode()).hexdigest()
    return out


def schema_fingerprint(cur, names):  # same definition as R0 operations/backup.py
    cur.execute("SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod) FROM pg_attribute a "
                "JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE n.nspname = 'public' AND c.relname = ANY(%s) AND a.attnum > 0 AND NOT a.attisdropped "
                "ORDER BY c.relname, a.attnum", [names])
    cols = {}
    for t, col, typ in cur.fetchall():
        cols.setdefault(t, []).append([col, typ])
    return hashlib.sha256(json.dumps(cols, sort_keys=True).encode()).hexdigest()


def tables(cur):
    cur.execute("SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p') ORDER BY 1")
    return [r[0] for r in cur.fetchall() if r[0] not in NOT_BACKED_UP]


def sequences(cur):
    cur.execute("SELECT sequencename, increment_by FROM pg_sequences WHERE schemaname = 'public' ORDER BY 1")
    out = {}
    for s, inc in cur.fetchall():
        cur.execute(f'SELECT last_value, is_called FROM public."{s}"')
        lv, ic = cur.fetchone()
        out[s] = {"last_value": lv, "is_called": ic, "increment_by": inc}
    return out


def next_value(v):  # the value nextval() returns next; equal next values = equivalent sequence state
    return v["last_value"] + v["increment_by"] if v["is_called"] else v["last_value"]


def sha256(b):
    return hashlib.sha256(b).hexdigest()


# ------------------------------------------------------------------ gpg (test key, ephemeral)
class Key:
    def __init__(self):
        self.home = tempfile.mkdtemp(prefix="tfai-s3-gpg-")
        os.chmod(self.home, 0o700)
        self.env = dict(os.environ, GNUPGHOME=self.home)
        spec = os.path.join(self.home, "spec")
        with open(spec, "w") as fh:
            fh.write("%no-protection\nKey-Type: RSA\nKey-Length: 3072\nSubkey-Type: RSA\nSubkey-Length: 3072\n"
                     "Name-Real: TFAI S3 v2 TEST key\nName-Email: test@synthetic.invalid\nExpire-Date: 1d\n%commit\n")
        subprocess.run(["gpg", "--batch", "--gen-key", spec], env=self.env, check=True, capture_output=True)
        self.pub = subprocess.run(["gpg", "--armor", "--export"], env=self.env, check=True, capture_output=True, text=True).stdout
        lines = subprocess.run(["gpg", "--with-colons", "--list-keys"], env=self.env, check=True, capture_output=True, text=True).stdout
        self.fpr = [l.split(":")[9] for l in lines.splitlines() if l.startswith("fpr:")][0]

    def decrypt(self, data):
        r = subprocess.run(["gpg", "--batch", "--quiet", "--decrypt"], input=data, env=self.env, capture_output=True)
        if r.returncode != 0:
            raise RestoreError("E-RESTORE-DECRYPT: " + r.stderr.decode(errors="replace").strip().splitlines()[-1])
        return r.stdout

    def encrypt(self, data):
        return subprocess.run(["gpg", "--batch", "--trust-model", "always", "--encrypt", "-r", self.fpr],
                              input=data, env=self.env, check=True, capture_output=True).stdout


class RestoreError(Exception):
    pass


# ------------------------------------------------------------------ 1. setup
def setup():
    with psycopg.connect(admin("postgres"), autocommit=True) as c:
        if c.execute("SELECT 1 FROM pg_roles WHERE rolname = 'tfai_s3_backup'").fetchone():
            c.execute(f"ALTER ROLE tfai_s3_backup LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS PASSWORD '{BK_PW}'")
        else:
            c.execute(f"CREATE ROLE tfai_s3_backup LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS PASSWORD '{BK_PW}'")
        c.execute("GRANT pg_read_all_data TO tfai_s3_backup")
    for db in (SRC, TGT):
        with psycopg.connect(admin(db), autocommit=True) as c:
            c.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public")
            c.execute(PART_FN)
            c.execute("ALTER FUNCTION tfai_bk.pk_cols(text) OWNER TO tfai_migrator")
            c.execute("ALTER FUNCTION tfai_bk.part(text, jsonb, integer, text) OWNER TO tfai_migrator")
            c.execute("REVOKE ALL ON FUNCTION tfai_bk.part(text, jsonb, integer, text), tfai_bk.pk_cols(text) FROM PUBLIC")
            c.execute("GRANT USAGE ON SCHEMA tfai_bk TO tfai_s3_backup")
            c.execute("GRANT EXECUTE ON FUNCTION tfai_bk.part(text, jsonb, integer, text), tfai_bk.pk_cols(text) TO tfai_s3_backup")
            c.execute(f'GRANT CONNECT ON DATABASE "{db}" TO tfai_s3_backup')
    with psycopg.connect(dsn("tfai_s3_backup", BK_PW, SRC)) as c:
        r = c.execute("SELECT rolsuper, rolbypassrls, pg_has_role('pg_write_all_data','MEMBER') FROM pg_roles WHERE rolname = current_user").fetchone()
    with psycopg.connect(dsn("tfai_migrator", MIG_PW, TGT)) as c:
        m = c.execute("SELECT rolsuper, rolbypassrls, has_parameter_privilege('session_replication_role','SET') "
                      "FROM pg_roles WHERE rolname = current_user").fetchone()
    return {"reader": {"superuser": r[0], "bypassrls": r[1], "writes_all_data": r[2]},
            "restore_role": {"name": "tfai_migrator", "superuser": m[0], "bypassrls": m[1], "can_set_session_replication_role": m[2]}}


# ------------------------------------------------------------------ 2. export
def export(key, outdir):
    stop = threading.Event()
    writes = {"n": 0}

    def writer():
        with psycopg.connect(admin(SRC), autocommit=True) as w:
            while not stop.is_set():
                w.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                          "VALUES (NULL, NULL, 'OPERATOR', 'S3_PROBE_CONCURRENT_WRITE', 'probe', '{}'::jsonb)")
                writes["n"] += 1
                time.sleep(0.002)

    set_id = str(uuid.uuid4())
    t0 = time.time()
    th = threading.Thread(target=writer)
    th.start()
    time.sleep(0.3)
    try:
        with psycopg.connect(dsn("tfai_s3_backup", BK_PW, SRC)) as snap:
            snap.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            cur = snap.cursor()
            cur.execute("SELECT now(), pg_current_snapshot()::text, (SELECT count(*) FROM tfai_audit_event)")
            created_at, snapshot, audit_at_snapshot = cur.fetchone()
            names = tables(cur)
            meta, nparts, nrows = {}, 0, 0
            for t in names:
                after, parts, i = None, [], 0
                while True:
                    cur.execute("SELECT cipher, nrows, plain_sha256, last_row FROM tfai_bk.part(%s, %s::jsonb, %s, %s)",
                                [t, json.dumps(after) if after is not None else None, BATCH_ROWS, key.pub])
                    row = cur.fetchone()
                    if row is None:
                        break
                    cipher, n, psha, last = row
                    fname = f"{set_id}.{t}.{i:05d}.pgp"
                    with open(os.path.join(outdir, fname), "wb") as fh:
                        fh.write(cipher)
                    parts.append({"file": fname, "rows": n, "plain_sha256": psha, "cipher_sha256": sha256(cipher)})
                    after, i = last, i + 1
                    if n < BATCH_ROWS:
                        break
                meta[t] = {"rows": sum(p["rows"] for p in parts), "parts": parts}
                nparts += len(parts)
                nrows += meta[t]["rows"]
            manifest = {"format": "TFAI-BACKUP-3-PROBE-v3", "set_id": set_id, "created_at": created_at.isoformat(),
                        "snapshot": snapshot, "schema_sha256": schema_fingerprint(cur, names),
                        "catalog": catalog_fingerprint(cur), "sequences": sequences(cur), "tables": meta,
                        "key_fingerprint": key.fpr, "batch_rows": BATCH_ROWS}
    finally:
        stop.set()
        th.join()
    mbytes = json.dumps(manifest, sort_keys=True, indent=1).encode()
    with open(os.path.join(outdir, f"{set_id}.manifest.json"), "wb") as fh:
        fh.write(mbytes)
    with open(os.path.join(outdir, f"{set_id}.COMPLETE"), "w") as fh:  # written last: the durable completion marker
        json.dump({"set_id": set_id, "manifest_sha256": sha256(mbytes)}, fh)
    with psycopg.connect(admin(SRC)) as c:
        audit_after = c.execute("SELECT count(*) FROM tfai_audit_event").fetchone()[0]
    return manifest, {"set_id": set_id, "tables": len(meta), "rows": nrows, "parts": nparts,
                      "seconds": round(time.time() - t0, 2), "concurrent_writes": writes["n"],
                      "audit_rows_at_snapshot": audit_at_snapshot, "audit_rows_in_set": meta["tfai_audit_event"]["rows"],
                      "audit_rows_in_source_after": audit_after, "files": len(os.listdir(outdir))}


# ------------------------------------------------------------------ 4. restore (files + private key only)
def read_set(key, d):
    markers = [f for f in os.listdir(d) if f.endswith(".COMPLETE")]
    if len(markers) != 1:
        raise RestoreError("E-RESTORE-INCOMPLETE: no single completion marker; the set is not complete")
    marker = json.load(open(os.path.join(d, markers[0])))
    mbytes = open(os.path.join(d, f"{marker['set_id']}.manifest.json"), "rb").read()
    if sha256(mbytes) != marker["manifest_sha256"]:
        raise RestoreError("E-RESTORE-MANIFEST: manifest hash differs from the completion marker")
    manifest = json.loads(mbytes)
    data = {}
    for t, m in manifest["tables"].items():
        rows = []
        for p in m["parts"]:
            cipher = open(os.path.join(d, p["file"]), "rb").read()
            if sha256(cipher) != p["cipher_sha256"]:
                raise RestoreError(f"E-RESTORE-PART: ciphertext hash differs: {p['file']}")
            plain = key.decrypt(cipher)
            if sha256(plain) != p["plain_sha256"]:
                raise RestoreError(f"E-RESTORE-PART: plaintext hash differs: {p['file']}")
            lines = plain.decode().splitlines()
            if len(lines) != p["rows"]:
                raise RestoreError(f"E-RESTORE-PART: row count differs: {p['file']}")
            rows += [json.loads(x) for x in lines]
        data[t] = rows
    return manifest, data


def restore(key, d, fail_at=None):
    manifest, data = read_set(key, d)
    t0 = time.time()
    with psycopg.connect(dsn("tfai_migrator", MIG_PW, TGT)) as db:
        cur = db.cursor()
        try:
            cur.execute("SELECT pg_try_advisory_xact_lock(tfai_backup_lock_key())")
            if not cur.fetchone()[0]:
                raise RestoreError("E-RESTORE-TARGET: locked by a backup or another restore")
            names = sorted(manifest["tables"])
            if tables(cur) != names or schema_fingerprint(cur, names) != manifest["schema_sha256"]:
                raise RestoreError("E-RESTORE-SCHEMA: target schema differs (install the same release)")
            if catalog_fingerprint(cur) != manifest["catalog"]:
                raise RestoreError("E-RESTORE-CATALOG: target policies/grants/triggers/constraints differ")
            cur.execute("SELECT relname, relforcerowsecurity FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r'")
            forced = [r for r, f in cur.fetchall() if f]
            for t in forced:  # the owner is subject to forced RLS; lift it for this transaction only
                cur.execute(f'ALTER TABLE public."{t}" NO FORCE ROW LEVEL SECURITY')
            # the emptiness check is meaningful only now: under FORCE RLS the owner would see no rows at all
            cur.execute("SELECT (SELECT count(*) FROM auth_user), (SELECT count(*) FROM tfai_company)")
            if any(cur.fetchone()):
                raise RestoreError("E-RESTORE-TARGET: target is not empty (fresh install required)")
            cur.execute("SELECT c.relname, t.tgname, t.tgenabled FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid "
                        "WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal")
            trig = cur.fetchall()
            for t in sorted({r[0] for r in trig}):
                cur.execute(f'ALTER TABLE public."{t}" DISABLE TRIGGER USER')
            cur.execute("SELECT conrelid::regclass::text, conname, pg_get_constraintdef(oid) FROM pg_constraint "
                        "WHERE connamespace = 'public'::regnamespace AND contype = 'f' ORDER BY 1, 2")
            fks = cur.fetchall()
            for rel, con, _ in fks:
                cur.execute(f'ALTER TABLE {rel} DROP CONSTRAINT "{con}"')
            cur.execute("TRUNCATE " + ", ".join(f'public."{t}"' for t in names + list(NOT_BACKED_UP)))
            # S3R2-03: transactional sequence restore, before any statement of this transaction can call nextval()
            for s, v in manifest["sequences"].items():
                cur.execute(f'ALTER SEQUENCE public."{s}" RESTART WITH {int(next_value(v))}')
            if fail_at == "after_sequences":
                raise RestoreError("E-INJECTED: forced failure after sequence restart")
            loaded = 0
            for t in names:
                rows = data[t]
                cur.execute("SELECT string_agg(format('%%I', attname), ',' ORDER BY attnum) FROM pg_attribute "
                            "WHERE attrelid = %s::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = ''",
                            [f'public."{t}"'])
                cols = cur.fetchone()[0]
                for i in range(0, len(rows), 1000):
                    cur.execute(f'INSERT INTO public."{t}" ({cols}) SELECT {cols} FROM jsonb_populate_recordset(NULL::public."{t}", %s::jsonb)',
                                [json.dumps(rows[i:i + 1000])])
                    loaded += cur.rowcount
            for rel, con, defn in fks:  # full validation of every foreign key against the loaded rows
                cur.execute(f'ALTER TABLE {rel} ADD CONSTRAINT "{con}" {defn}')
            for rel, tg, en in trig:
                verb = {"O": "ENABLE TRIGGER", "A": "ENABLE ALWAYS TRIGGER", "R": "ENABLE REPLICA TRIGGER", "D": None}[en]
                if verb:
                    cur.execute(f'ALTER TABLE public."{rel}" {verb} "{tg}"')
            # R0 restore steps (operations/backup.py), unchanged
            cur.execute("UPDATE tfai_instance SET mode = 'RESTORED_QUARANTINE', instance_epoch = gen_random_uuid(), "
                        "backup_id = %s, restored_at = now() WHERE id = 1 RETURNING restored_at", [manifest["set_id"]])
            restored_at = cur.fetchone()[0]
            cur.execute("INSERT INTO tfai_company_quarantine (company_id, backup_id, backup_created_at, restored_at, state) "
                        "SELECT id, %s, %s, %s, 'QUARANTINED' FROM tfai_company", [manifest["set_id"], manifest["created_at"], restored_at])
            companies = cur.rowcount
            cur.execute("INSERT INTO tfai_restore_obligation (company_id, backup_id, proposal_id, version_no, status_at_restore, kind, token) "
                        "SELECT x.company_id, %s, x.id, x.current_version_no, x.status, "
                        "CASE x.status WHEN 'APPROVED_PENDING_POSTING' THEN 'POSTING_SEARCH' ELSE 'READBACK' END, "
                        "'TFAI-' || x.id || '-v' || x.current_version_no FROM tfai_proposal x "
                        "WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')", [manifest["set_id"]])
            obligations = cur.rowcount
            cur.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                        "VALUES (NULL, NULL, 'OPERATOR', 'INSTANCE_RESTORED', %s, %s::jsonb)",
                        [f"backup:{manifest['set_id']}", json.dumps({"companies": companies})])
            cur.execute("SET CONSTRAINTS ALL IMMEDIATE")  # fire deferred constraint triggers before re-forcing RLS
            for t in forced:
                cur.execute(f'ALTER TABLE public."{t}" FORCE ROW LEVEL SECURITY')
            if fail_at == "before_commit":
                raise RestoreError("E-INJECTED: forced failure after quarantine steps, before commit")
        except BaseException:
            db.rollback()
            raise
        db.commit()
    return manifest, {"rows_loaded": loaded, "fks_revalidated": len(fks), "triggers": len(trig),
                      "forced_rls_tables": len(forced), "companies_quarantined": companies,
                      "restore_obligations": obligations, "seconds": round(time.time() - t0, 2)}


# ------------------------------------------------------------------ 5. verify (reader role)
def verify(manifest):
    out = {"tables_hash_equal": 0, "tables_hash_differ": [], "expected_changed": {}}
    with psycopg.connect(dsn("tfai_s3_backup", BK_PW, TGT)) as c:
        cur = c.cursor()
        for t, m in manifest["tables"].items():
            hashes, after = [], None
            while True:
                cur.execute("SELECT nrows, plain_sha256, last_row FROM tfai_bk.part(%s, %s::jsonb, %s, NULL)",
                            [t, json.dumps(after) if after is not None else None, manifest["batch_rows"]])
                r = cur.fetchone()
                if r is None:
                    break
                hashes.append(r[1])
                after = r[2]
                if r[0] < manifest["batch_rows"]:
                    break
            cur.execute(f'SELECT count(*) FROM public."{t}"')
            n = cur.fetchone()[0]
            if t in EXPECTED_CHANGED:
                out["expected_changed"][t] = {"rows_in_set": m["rows"], "rows_after_restore": n}
            elif hashes == [p["plain_sha256"] for p in m["parts"]] and n == m["rows"]:
                out["tables_hash_equal"] += 1
            else:
                out["tables_hash_differ"].append(t)
        now = sequences(cur)
        cur.execute("SELECT s.relname, t.relname FROM pg_depend d JOIN pg_class s ON s.oid = d.objid AND s.relkind = 'S' "
                    "JOIN pg_class t ON t.oid = d.refobjid WHERE s.relnamespace = 'public'::regnamespace AND d.deptype IN ('a', 'i')")
        owner_of = dict(cur.fetchall())
        diff = {k: {"manifest": manifest["sequences"].get(k), "after": v, "table": owner_of.get(k)}
                for k, v in now.items()
                if k not in manifest["sequences"] or next_value(v) != next_value(manifest["sequences"][k])}
        out["sequence_differences"] = diff
        # equal except sequences of tables that the R0 restore steps write to after loading
        out["sequences_equal"] = set(now) == set(manifest["sequences"]) and all(d["table"] in EXPECTED_CHANGED for d in diff.values())
        cat = catalog_fingerprint(cur)
        out["catalog_equal"] = {k: cat[k] == manifest["catalog"][k] for k in cat}
        cur.execute("SELECT mode, backup_id::text FROM tfai_instance WHERE id = 1")
        out["instance"] = list(cur.fetchone())
        cur.execute("SELECT count(*) FROM tfai_audit_event WHERE action = 'INSTANCE_RESTORED'")
        out["instance_restored_events"] = cur.fetchone()[0]
        cur.execute("SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relforcerowsecurity")
        out["forced_rls_tables_after"] = cur.fetchone()[0]
        cur.execute("SELECT count(*) FILTER (WHERE convalidated), count(*) FROM pg_constraint "
                    "WHERE connamespace = 'public'::regnamespace AND contype = 'f'")
        out["fk_validated_of_total"] = list(cur.fetchone())
        cur.execute("SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid "
                    "WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal AND t.tgenabled = 'D'")
        out["disabled_user_triggers_after"] = cur.fetchone()[0]
    # the owner role sees nothing under forced RLS (proves FORCE is back on for the owner itself)
    with psycopg.connect(dsn("tfai_migrator", MIG_PW, TGT)) as c:
        out["owner_visible_companies_after"] = c.execute("SELECT count(*) FROM tfai_company").fetchone()[0]
    return out


def target_state():
    """Full observable state of the target (cluster admin, sees every row): per-table row count and content hash,
    every sequence's raw state, and the catalog fingerprints (ACL/RLS, triggers with enabled state, constraints
    with validation state, policies, functions)."""
    with psycopg.connect(admin(TGT)) as c:
        cur = c.cursor()
        cur.execute("SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' ORDER BY 1")
        rows = {}
        for (t,) in cur.fetchall():
            cur.execute(f'SELECT count(*), encode(sha256(convert_to(coalesce(string_agg(x::text, chr(10) ORDER BY x::text), \'\'), \'UTF8\')), \'hex\') '
                        f'FROM public."{t}" x')
            rows[t] = list(cur.fetchone())
        return {"rows": rows, "sequences": sequences(cur), "catalog": catalog_fingerprint(cur)}


def state_diff(a, b):
    out = {}
    for k in ("rows", "sequences"):
        d = sorted(x for x in set(a[k]) | set(b[k]) if a[k].get(x) != b[k].get(x))
        if d:
            out[k] = d
    d = [x for x in a["catalog"] if a["catalog"][x] != b["catalog"].get(x)]
    if d:
        out["catalog"] = d
    return out


def reader_boundary():
    """S3R2-02: effective privileges of the backup reader on the target application schema."""
    with psycopg.connect(admin(TGT)) as c:
        cur = c.cursor()
        cur.execute("SELECT count(*), count(*) FILTER (WHERE has_table_privilege('tfai_s3_backup', c.oid, 'INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')) "
                    "FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p')")
        n_tables, n_writable = cur.fetchone()
        cur.execute("SELECT count(*), count(*) FILTER (WHERE has_function_privilege('tfai_s3_backup', p.oid, 'EXECUTE')), "
                    "count(*) FILTER (WHERE p.prosecdef), count(*) FILTER (WHERE p.prosecdef AND has_function_privilege('tfai_s3_backup', p.oid, 'EXECUTE')) "
                    "FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                    "WHERE n.nspname = 'public' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')")
        n_fn, n_fn_exec, n_secdef, n_secdef_exec = cur.fetchone()
        cur.execute("SELECT p.oid::regprocedure::text FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                    "WHERE n.nspname = 'tfai_bk' AND has_function_privilege('tfai_s3_backup', p.oid, 'EXECUTE') ORDER BY 1")
        bk_fns = [r[0] for r in cur.fetchall()]
        cur.execute("SELECT rolsuper, rolbypassrls, rolcreaterole, rolcreatedb, "
                    "ARRAY(SELECT b.rolname FROM pg_auth_members m JOIN pg_roles b ON b.oid = m.roleid WHERE m.member = r.oid ORDER BY 1) "
                    "FROM pg_roles r WHERE rolname = 'tfai_s3_backup'")
        attrs = cur.fetchone()
    attempts = {}
    with psycopg.connect(dsn("tfai_s3_backup", BK_PW, TGT)) as c:
        for label, sql in (("update_company", "UPDATE public.tfai_company SET id = id"),
                           ("insert_audit", "INSERT INTO public.tfai_audit_event (actor_kind, action, subject_ref, detail) VALUES ('OPERATOR','X','x','{}')"),
                           ("call_tool_fn", "SELECT public.tfai_tool_quarantine_status('{}'::jsonb)")):
            try:
                c.execute(sql)
                attempts[label] = "ALLOWED"
            except psycopg.Error as e:
                attempts[label] = "REFUSED: " + str(e).splitlines()[0][:120]
            c.rollback()
    return {"tables": n_tables, "tables_with_any_write_privilege": n_writable,
            "app_functions": n_fn, "app_functions_executable": n_fn_exec,
            "security_definer_functions": n_secdef, "security_definer_executable": n_secdef_exec,
            "tfai_bk_functions_executable": bk_fns,
            "role": {"superuser": attrs[0], "bypassrls": attrs[1], "createrole": attrs[2], "createdb": attrs[3], "member_of": attrs[4]},
            "attempts": attempts}


def quarantine_business_check():
    """After restore: obligations by kind, and the R0 quarantine guard refuses a new confirmation (decision) on a quarantined company."""
    with psycopg.connect(admin(TGT)) as c:
        cur = c.cursor()
        cur.execute("SELECT kind, count(*) FROM tfai_restore_obligation GROUP BY 1 ORDER BY 1")
        kinds = dict(cur.fetchall())
        cur.execute("SELECT state, count(*) FROM tfai_company_quarantine GROUP BY 1")
        q = dict(cur.fetchall())
        cur.execute("SELECT id FROM tfai_proposal WHERE status = 'APPROVED_PENDING_POSTING' ORDER BY id LIMIT 1")
        r = cur.fetchone()
    guard = "NO_CANDIDATE"
    if r:
        # as the cluster admin (stands in for the service role that writes decisions): the trigger guard, not RLS
        # or a missing grant, must be what refuses the decision
        with psycopg.connect(admin(TGT)) as c:
            try:
                c.execute("INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no, content_sha256, "
                          "profile_material_hash, decision, actor_id) SELECT company_id, id, current_version_no, 'x', 'x', "
                          "'REJECT', (SELECT min(id) FROM public.auth_user) FROM public.tfai_proposal WHERE id = %s", [r[0]])
                guard = "ALLOWED"
            except psycopg.Error as e:
                guard = "REFUSED: " + str(e).splitlines()[0][:160]
            c.rollback()
    return {"obligations_by_kind": kinds, "company_quarantine": q, "confirmation_insert_while_quarantined": guard}


def expect_refusal(label, fn, before):
    try:
        fn()
        res = {"case": label, "refused": False}
    except (RestoreError, psycopg.Error) as e:
        res = {"case": label, "refused": True, "error": str(e).splitlines()[0][:200]}
    now = target_state()
    res["target_unchanged"] = now == before
    if not res["target_unchanged"]:
        res["differences"] = state_diff(before, now)
    return res


def main():
    key = Key()
    work = tempfile.mkdtemp(prefix="tfai-s3-set-")
    result = {"probe": "restore_probe_v3", "source_db": SRC, "target_db": TGT,
              "note": "builder evidence on a disposable local PostgreSQL 17.12 cluster; synthetic data only; not independent verification"}
    try:
        result["roles"] = setup()
        manifest, result["export"] = export(key, work)
        before = target_state()
        neg = []
        # N1: no completion marker
        n1 = tempfile.mkdtemp(prefix="tfai-s3-n1-")
        for f in os.listdir(work):
            if not f.endswith(".COMPLETE"):
                shutil.copy(os.path.join(work, f), n1)
        neg.append(expect_refusal("N1 no COMPLETE marker", lambda: restore(key, n1), before))
        # N2: manifest edited after completion
        n2 = shutil.copytree(work, tempfile.mkdtemp(prefix="tfai-s3-n2-") + "/s")
        mf = os.path.join(n2, f"{manifest['set_id']}.manifest.json")
        mj = json.load(open(mf))
        mj["tables"]["tfai_company"]["rows"] += 1
        json.dump(mj, open(mf, "w"), sort_keys=True, indent=1)
        neg.append(expect_refusal("N2 manifest edited", lambda: restore(key, n2), before))
        # N3: one ciphertext byte flipped, hashes in the manifest updated so only decryption can catch it
        n3 = shutil.copytree(work, tempfile.mkdtemp(prefix="tfai-s3-n3-") + "/s")
        mf = os.path.join(n3, f"{manifest['set_id']}.manifest.json")
        mj = json.load(open(mf))
        p = mj["tables"]["tfai_company"]["parts"][0]
        b = bytearray(open(os.path.join(n3, p["file"]), "rb").read())
        b[len(b) // 2] ^= 0x01
        open(os.path.join(n3, p["file"]), "wb").write(bytes(b))
        p["cipher_sha256"] = sha256(bytes(b))
        mb = json.dumps(mj, sort_keys=True, indent=1).encode()
        open(mf, "wb").write(mb)
        json.dump({"set_id": manifest["set_id"], "manifest_sha256": sha256(mb)}, open(os.path.join(n3, f"{manifest['set_id']}.COMPLETE"), "w"))
        neg.append(expect_refusal("N3 ciphertext tampered (manifest re-hashed)", lambda: restore(key, n3), before))
        # N4: self-consistent set whose data violates a foreign key (orphan child row)
        n4 = shutil.copytree(work, tempfile.mkdtemp(prefix="tfai-s3-n4-") + "/s")
        with psycopg.connect(admin(SRC)) as c:
            fk = c.execute("SELECT conrelid::regclass::text, a.attname, format_type(a.atttypid, a.atttypmod) FROM pg_constraint k "
                           "JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1] "
                           "WHERE k.connamespace = 'public'::regnamespace AND k.contype = 'f' AND array_length(k.conkey, 1) = 1 "
                           "AND format_type(a.atttypid, a.atttypmod) = 'uuid' AND conrelid::regclass::text = 'tfai_membership' LIMIT 1").fetchone()
        mf = os.path.join(n4, f"{manifest['set_id']}.manifest.json")
        mj = json.load(open(mf))
        p = mj["tables"][fk[0]]["parts"][0]
        lines = key.decrypt(open(os.path.join(n4, p["file"]), "rb").read()).decode().splitlines()
        row = json.loads(lines[0])
        row[fk[1]] = str(uuid.uuid4())
        lines[0] = json.dumps(row)
        plain = ("\n".join(lines) + "\n").encode()
        cipher = key.encrypt(plain)
        open(os.path.join(n4, p["file"]), "wb").write(cipher)
        p["plain_sha256"], p["cipher_sha256"] = sha256(plain), sha256(cipher)
        mb = json.dumps(mj, sort_keys=True, indent=1).encode()
        open(mf, "wb").write(mb)
        json.dump({"set_id": manifest["set_id"], "manifest_sha256": sha256(mb)}, open(os.path.join(n4, f"{manifest['set_id']}.COMPLETE"), "w"))
        neg.append(expect_refusal(f"N4 orphan foreign key {fk[0]}.{fk[1]} (self-consistent set)", lambda: restore(key, n4), before))
        # N6/N7 (S3R2-03): a valid set, failure forced after the sequence restart / after the R0 quarantine steps
        neg.append(expect_refusal("N6 forced failure after sequence restart", lambda: restore(key, work, "after_sequences"), before))
        neg.append(expect_refusal("N7 forced failure after quarantine steps, before commit", lambda: restore(key, work, "before_commit"), before))
        result["negative_cases"] = neg
        result["reader_boundary"] = reader_boundary()
        # main restore from the files alone
        _, result["restore"] = restore(key, work)
        result["verify"] = verify(manifest)
        result["quarantine"] = quarantine_business_check()
        after = target_state()
        result["negative_cases"].append(expect_refusal("N5 second restore into the restored target", lambda: restore(key, work), after))
        v = result["verify"]
        rb = result["reader_boundary"]
        qb = result["quarantine"]
        ok = (rb["tables_with_any_write_privilege"] == 0 and rb["app_functions_executable"] == 0
              and all(x.startswith("REFUSED") for x in rb["attempts"].values())
              and "E-QUAR-FROZEN" in qb["confirmation_insert_while_quarantined"]
              and sum(qb["obligations_by_kind"].values()) == result["restore"]["restore_obligations"] and all(x["refused"] and x["target_unchanged"] for x in result["negative_cases"])
              and not v["tables_hash_differ"] and v["sequences_equal"] and all(v["catalog_equal"].values())
              and v["instance"][0] == "RESTORED_QUARANTINE" and v["instance_restored_events"] >= 1
              and v["disabled_user_triggers_after"] == 0 and v["fk_validated_of_total"][0] == v["fk_validated_of_total"][1]
              and v["owner_visible_companies_after"] == 0
              and result["export"]["audit_rows_in_set"] == result["export"]["audit_rows_at_snapshot"]
              and result["roles"]["restore_role"]["superuser"] is False and result["roles"]["restore_role"]["bypassrls"] is False)
        result["verdict"] = "PASS" if ok else "FAIL"
    finally:
        shutil.rmtree(key.home, ignore_errors=True)
    with open(OUT, "w") as fh:
        json.dump(result, fh, indent=1, default=str)
    print(json.dumps({"verdict": result.get("verdict")}, indent=1))


if __name__ == "__main__":
    main()
