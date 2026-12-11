"""Stage 3 backup/restore probe (V-10, builder side). SYNTHETIC DATA ONLY; disposable cluster.

Exercises the Architecture rev 0.2 §4.4/§4.5 design against a real R0 database (the database the R0 test
suite leaves behind, which holds only synthetic test data):
  1. one transaction materializes the whole export set: every table of the R0 schemas, serialized to JSON,
     split into chunks, each encrypted with a TEST public key (pgcrypto pgp_pub_encrypt), plus a manifest;
  2. the chunks are fetched one by one in separate transactions while a concurrent writer changes the source;
     the fetched set must still equal the manifest (consistency across HTTP-like retrieval);
  3. every chunk is checked to be encrypted to the expected key without the private key (pgp_key_id);
  4. a fresh database gets the same schema, the chunks are decrypted with the TEST private key and loaded;
  5. per-table row counts and content hashes of the restore are compared with the source snapshot.
This is builder evidence, not independent verification (OD-040).

Usage: python backup_restore_probe.py <super_dsn_of_source_db> <restore_db_name> <out_json>
Needs gpg. Superuser DSN (a test cluster only).
"""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

import psycopg

SRC, RESTORE_DB, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
CHUNK = 1024 * 1024
SCOPE_SQL = """SELECT n.nspname, c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema','pg_toast','s3p','s3b')
   AND n.nspname NOT LIKE 'pg_temp%' ORDER BY 1, 2"""


def gen_keys(d):
    env = dict(os.environ, GNUPGHOME=d)
    spec = os.path.join(d, "spec")
    with open(spec, "w") as f:
        f.write("%no-protection\nKey-Type: RSA\nKey-Length: 3072\nSubkey-Type: RSA\nSubkey-Length: 3072\n"
                "Name-Real: TFAI Stage3 TEST backup key\nName-Email: backup-test@synthetic.invalid\nExpire-Date: 0\n%commit\n")
    subprocess.run(["gpg", "--batch", "--gen-key", spec], env=env, check=True, capture_output=True)
    pub = subprocess.run(["gpg", "--armor", "--export"], env=env, check=True, capture_output=True, text=True).stdout
    sec = subprocess.run(["gpg", "--armor", "--export-secret-keys"], env=env, check=True, capture_output=True, text=True).stdout
    return pub, sec


def content_hash(conn, schema, table):
    return conn.execute(f'SELECT count(*), md5(coalesce(string_agg(t::text, E\'\\n\' ORDER BY t::text), \'\')) FROM "{schema}"."{table}" t').fetchone()


def main():
    res = {"probe": "V-10 builder", "started": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    with tempfile.TemporaryDirectory() as gh:
        pub, sec = gen_keys(gh)
    src = psycopg.connect(SRC, autocommit=True)
    res["server_version"] = src.execute("SHOW server_version").fetchone()[0]
    src.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto")
    src.execute("DROP SCHEMA IF EXISTS s3b CASCADE; CREATE SCHEMA s3b")
    src.execute("CREATE TABLE s3b.backup_set(id serial PRIMARY KEY, manifest jsonb)")
    src.execute("CREATE TABLE s3b.backup_chunk(set_id int, seq int, schema_name text, table_name text, part int,"
                " cipher bytea, cipher_sha256 text, PRIMARY KEY(set_id, seq))")
    # an in-scope table that a concurrent writer will change while the chunks are being fetched
    src.execute("DROP TABLE IF EXISTS public.s3_probe_churn; CREATE TABLE public.s3_probe_churn(id serial PRIMARY KEY, v text)")
    src.execute("INSERT INTO public.s3_probe_churn(v) SELECT md5(g::text) FROM generate_series(1,100) g")
    tables = src.execute(SCOPE_SQL).fetchall()

    # 1. one transaction: snapshot, serialize, encrypt, store
    t0 = time.time()
    with src.transaction():
        src.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        set_id = src.execute("INSERT INTO s3b.backup_set(manifest) VALUES ('{}') RETURNING id").fetchone()[0]
        manifest = {"set_id": set_id, "schema_version": src.execute(
            "SELECT coalesce(max(name),'') FROM django_migrations").fetchone()[0] if src.execute(
            "SELECT to_regclass('public.django_migrations')").fetchone()[0] else "", "tables": {}, "chunks": []}
        seq = 0
        for schema, table in tables:
            rows, h = content_hash(src, schema, table)
            data = src.execute(f'SELECT coalesce(jsonb_agg(to_jsonb(t))::text, \'[]\') FROM "{schema}"."{table}" t').fetchone()[0]
            raw = data.encode()
            manifest["tables"][f"{schema}.{table}"] = {"rows": rows, "content_md5": h, "plain_sha256": hashlib.sha256(raw).hexdigest()}
            for part, off in enumerate(range(0, max(len(raw), 1), CHUNK)):
                seq += 1
                src.execute("INSERT INTO s3b.backup_chunk SELECT %s,%s,%s,%s,%s, c, encode(sha256(c),'hex') FROM"
                            " (SELECT pgp_pub_encrypt_bytea(%s::bytea, dearmor(%s), 'compress-algo=2') c) x",
                            (set_id, seq, schema, table, part, raw[off:off + CHUNK], pub))
        for s, h in src.execute("SELECT seq, cipher_sha256 FROM s3b.backup_chunk WHERE set_id=%s ORDER BY seq", (set_id,)):
            manifest["chunks"].append({"seq": s, "sha256": h})
        src.execute("UPDATE s3b.backup_set SET manifest=%s WHERE id=%s", (json.dumps(manifest), set_id))
    res["export_seconds"] = round(time.time() - t0, 2)
    res["tables"] = len(tables)
    res["rows_total"] = sum(v["rows"] for v in manifest["tables"].values())
    res["chunks"] = len(manifest["chunks"])
    res["cipher_bytes"] = src.execute("SELECT sum(length(cipher)) FROM s3b.backup_chunk WHERE set_id=%s", (set_id,)).fetchone()[0]

    # 2. concurrent writer while chunks are fetched one per transaction
    stop = threading.Event()
    writes = {"n": 0}

    def writer():
        w = psycopg.connect(SRC, autocommit=True)
        while not stop.is_set():
            w.execute("INSERT INTO public.s3_probe_churn(v) VALUES (md5(random()::text))")
            writes["n"] += 1
        w.close()
    th = threading.Thread(target=writer)
    th.start()
    fetched = []
    for c in manifest["chunks"]:
        b = src.execute("SELECT cipher FROM s3b.backup_chunk WHERE set_id=%s AND seq=%s", (set_id, c["seq"])).fetchone()[0]
        fetched.append(bytes(b))
        time.sleep(0.01)
    stop.set()
    th.join()
    res["concurrent_writes_during_fetch"] = writes["n"]
    res["churn_rows_in_source_after_fetch"] = src.execute("SELECT count(*) FROM public.s3_probe_churn").fetchone()[0]
    res["churn_rows_in_manifest"] = manifest["tables"]["public.s3_probe_churn"]["rows"]
    res["fetched_equals_manifest"] = all(hashlib.sha256(b).hexdigest() == c["sha256"] for b, c in zip(fetched, manifest["chunks"]))

    # 3. key id without the private key
    expect = src.execute("SELECT pgp_key_id(dearmor(%s))", (pub,)).fetchone()[0]
    ids = {r[0] for r in src.execute("SELECT DISTINCT pgp_key_id(cipher) FROM s3b.backup_chunk WHERE set_id=%s", (set_id,))}
    res["public_key_id"] = expect
    res["chunk_key_ids"] = sorted(ids)

    # 4. fresh database with the same schema, then load decrypted chunks
    u = urllib.parse.urlsplit(SRC)
    rdsn = urllib.parse.urlunsplit(u._replace(path="/" + RESTORE_DB))
    src.execute(f'DROP DATABASE IF EXISTS "{RESTORE_DB}"')
    src.execute(f'CREATE DATABASE "{RESTORE_DB}"')  # placeholder, replaced below
    # The embedded PG17 package has no pg_dump, and the OS pg_dump 16 refuses a 17 server. The empty database with
    # the same schema is therefore made as a template copy of the source, then emptied with every table truncated.
    # (In the product the schema comes from the release's own migrations; the manifest names that release.)
    src.execute(f'DROP DATABASE "{RESTORE_DB}"')
    src.close()
    adm = psycopg.connect(urllib.parse.urlunsplit(u._replace(path="/postgres")), autocommit=True)
    adm.execute(f'CREATE DATABASE "{RESTORE_DB}" TEMPLATE "{u.path.lstrip("/")}"')
    adm.close()
    src = psycopg.connect(SRC, autocommit=True)
    r = psycopg.connect(rdsn, autocommit=True)
    r.execute("DROP SCHEMA IF EXISTS s3b CASCADE; DROP SCHEMA IF EXISTS s3p CASCADE")
    with r.transaction():
        r.execute("SET LOCAL session_replication_role = replica")
        r.execute("TRUNCATE " + ", ".join(f'"{s}"."{t}"' for s, t in tables) + " RESTART IDENTITY CASCADE")
    res["restore_target_rows_before_load"] = sum(content_hash(r, s, t)[0] for s, t in tables)
    r.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto")
    t1 = time.time()
    parts = {}
    for c, b in zip(src.execute("SELECT seq, schema_name, table_name, part FROM s3b.backup_chunk WHERE set_id=%s ORDER BY seq", (set_id,)).fetchall(), fetched):
        plain = r.execute("SELECT pgp_pub_decrypt_bytea(%s, dearmor(%s))", (b, sec)).fetchone()[0]
        parts.setdefault((c[1], c[2]), []).append(bytes(plain))
    plain_ok = all(hashlib.sha256(b"".join(v)).hexdigest() == manifest["tables"][f"{s}.{t}"]["plain_sha256"] for (s, t), v in parts.items())
    with r.transaction():
        r.execute("SET LOCAL session_replication_role = replica")  # restore path: triggers (append-only, custody) not re-fired
        for (s, t), v in parts.items():
            r.execute(f'INSERT INTO "{s}"."{t}" OVERRIDING SYSTEM VALUE SELECT * FROM jsonb_populate_recordset(NULL::"{s}"."{t}", %s::jsonb)',
                      (b"".join(v).decode(),))
    # sequences follow the restored data
    seqfix = 0
    for s, t, col, sq in r.execute("""SELECT n.nspname, c.relname, a.attname, pg_get_serial_sequence(format('%I.%I', n.nspname, c.relname), a.attname)
        FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE c.relkind='r' AND a.attnum>0 AND NOT a.attisdropped AND n.nspname NOT IN ('pg_catalog','information_schema')
          AND pg_get_serial_sequence(format('%I.%I', n.nspname, c.relname), a.attname) IS NOT NULL""").fetchall():
        r.execute(f'SELECT setval(%s, coalesce((SELECT max("{col}") FROM "{s}"."{t}"), 1))', (sq,))
        seqfix += 1
    res["restore_seconds"] = round(time.time() - t1, 2)
    res["plain_sha256_ok"] = plain_ok
    res["sequences_reset"] = seqfix

    # 5. compare with the manifest (the source snapshot), not with the source as it is now
    mism = []
    for (s, t) in tables:
        rows, h = content_hash(r, s, t)
        m = manifest["tables"][f"{s}.{t}"]
        if rows != m["rows"] or h != m["content_md5"]:
            mism.append({"table": f"{s}.{t}", "rows": [m["rows"], rows]})
    res["tables_mismatched"] = mism
    res["restored_db_rls_tables"] = r.execute("SELECT count(*) FROM pg_class WHERE relrowsecurity AND relforcerowsecurity").fetchone()[0]
    res["source_rls_tables"] = src.execute("SELECT count(*) FROM pg_class WHERE relrowsecurity AND relforcerowsecurity").fetchone()[0]
    res["verdict"] = "PASS" if (res["fetched_equals_manifest"] and plain_ok and not mism and res["chunk_key_ids"] == [expect]) else "FAIL"
    src.execute("DROP SCHEMA s3b CASCADE; DROP TABLE IF EXISTS public.s3_probe_churn")
    r.close()
    src.close()
    with open(OUT, "w") as f:
        json.dump(res, f, indent=2, default=str)
    print(json.dumps(res, indent=2, default=str))


if __name__ == "__main__":
    main()
