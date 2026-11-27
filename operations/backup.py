"""Operator backup, verify and restore (FSD 0.3 FC-10.01–10.03; I-14).

Backup (instance in MAINTENANCE): take the backup lock exclusively in a session of its own, which
waits for every in-flight writer (each holds the shared lock for its whole transaction, and blob
files are written before that transaction commits) and blocks new ones; then read every table and
the registered blob list in one REPEATABLE READ snapshot, copy and hash every registered blob,
release the lock, and write one tar archive (manifest with a SHA-256 per member, the table copies,
the blobs) encrypted with ``age`` to the Operator recipient. No plaintext is left on disk.

The table copies are JSON Lines (one ``to_jsonb`` row per line, read by ``tfai_op_table_rows``)
read through a role that is not subject to row
security (``TFAI_BACKUP_DB_URL``: the cluster superuser or a BYPASSRLS role, Operator environment
only). They restore into a freshly installed instance of the same release: the manifest carries a
schema fingerprint and the restore refuses any other schema.

Verify: decrypt (an authentication failure fails), check that the members are exactly those of the
manifest with the same hashes and that every blob member is the blob its row names; fail closed.

Restore: verify, require an empty target (no users, companies or blobs), load every table and the
blobs in one transaction, and before the application can start set the instance to
RESTORED_QUARANTINE with a fresh epoch, the backup ID and ``restored_at``, quarantine every company
and delete every session. Any failure leaves the target unchanged.
"""
import datetime
import hashlib
import io
import json
import os
import shutil
import subprocess
import tarfile
import tempfile
import uuid
from contextlib import contextmanager
from pathlib import Path

import psycopg
from django.conf import settings

FORMAT = "TFAI-BACKUP-1"
NOT_BACKED_UP = ("django_session",)  # sessions are never backed up; every session is deleted on restore


class BackupError(Exception):
    """A fail-closed refusal; ``str()`` starts with the error code."""


def backup_db_url():
    url = os.environ.get("TFAI_BACKUP_DB_URL", "")
    if not url:
        raise BackupError("E-BACKUP-CONFIG: TFAI_BACKUP_DB_URL (Operator environment) is not set")
    return url


def blob_root():
    return Path(settings.TFAI_BLOB_ROOT).resolve()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def software_commit():
    commit = os.environ.get("TFAI_SOFTWARE_COMMIT")
    if commit:
        return commit
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=settings.BASE_DIR, capture_output=True, text=True,
                              check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


@contextmanager
def workdir():
    """A private working directory (0700) that is always removed."""
    path = Path(tempfile.mkdtemp(prefix="tfai-backup-"))
    os.chmod(path, 0o700)
    try:
        yield path
    finally:
        shutil.rmtree(path, ignore_errors=True)


def tables(cur):
    cur.execute("SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') ORDER BY c.relname")
    return [r[0] for r in cur.fetchall() if r[0] not in NOT_BACKED_UP]


def schema_fingerprint(cur, names):
    cur.execute("SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod) FROM pg_attribute a "
                "JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE n.nspname = 'public' AND c.relname = ANY(%s) AND a.attnum > 0 AND NOT a.attisdropped "
                "ORDER BY c.relname, a.attnum", [names])
    cols = {}
    for t, col, typ in cur.fetchall():
        cols.setdefault(t, []).append([col, typ])
    return hashlib.sha256(json.dumps(cols, sort_keys=True).encode()).hexdigest()


def sequences(cur):
    cur.execute("SELECT tfai_op_sequences()")
    return cur.fetchone()[0]


def _add(tar, name, data):
    info = tarfile.TarInfo(name)
    info.size = len(data)
    info.mtime = 0
    info.mode = 0o600
    tar.addfile(info, io.BytesIO(data))


def _age(args):
    res = subprocess.run(["age", *args], capture_output=True, text=True)
    return res.returncode == 0, res.stderr.strip()


# ---------------------------------------------------------------- backup
def backup(out, recipients):
    out = Path(out)
    if out.exists():
        raise BackupError(f"E-BACKUP-OUT: {out} exists; a backup never overwrites a file")
    if not recipients:
        raise BackupError("E-BACKUP-RECIPIENT: an age recipient is required")
    url = backup_db_url()
    backup_id = str(uuid.uuid4())
    root = blob_root()
    with workdir() as wd, psycopg.connect(url, autocommit=True) as lock_conn:
        # I-14: exclusive backup lock in its own session, held until the blob copy is complete
        lock_conn.execute("SELECT pg_advisory_lock(tfai_backup_lock_key())")
        try:
            mode = lock_conn.execute("SELECT mode FROM tfai_instance WHERE id = 1").fetchone()
            if mode is None or mode[0] != "MAINTENANCE":
                raise BackupError(f"E-NOT-MAINTENANCE: instance mode is {mode[0] if mode else 'missing'}; "
                                  "run tfai_maintenance --on first")
            tar_path = wd / "backup.tar"
            members, blobs, table_meta = {}, [], {}
            with psycopg.connect(url) as snap, tarfile.open(tar_path, "w") as tar:
                snap.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
                cur = snap.cursor()
                cur.execute("SELECT now(), instance_epoch FROM tfai_instance WHERE id = 1")
                created_at, epoch = cur.fetchone()
                names = tables(cur)
                for t in names:
                    cur.execute("SELECT r::text FROM tfai_op_table_rows(%s) r ORDER BY r::text", [t])
                    rows = [r[0] for r in cur.fetchall()]
                    data = "".join(line + "\n" for line in rows).encode()
                    member = f"db/{t}.jsonl"
                    _add(tar, member, data)
                    members[member] = hashlib.sha256(data).hexdigest()
                    table_meta[t] = {"member": member, "rows": len(rows)}
                fingerprint = schema_fingerprint(cur, names)
                seqs = sequences(cur)
                cur.execute("SELECT storage_key, sha256, size_bytes FROM tfai_source_blob ORDER BY storage_key")
                for key, sha, size in cur.fetchall():
                    path = root / key
                    if not path.is_file():
                        raise BackupError(f"E-BACKUP-BLOB: BLOB_MISSING {key}")
                    data = path.read_bytes()
                    if hashlib.sha256(data).hexdigest() != sha or len(data) != size:
                        raise BackupError(f"E-BACKUP-BLOB: BLOB_MISMATCH {key}")
                    member = f"blobs/{key}"
                    _add(tar, member, data)
                    members[member] = sha
                    blobs.append({"storage_key": key, "sha256": sha, "size": size})
                manifest = {"format": FORMAT, "backup_id": backup_id, "created_at": created_at.isoformat(),
                            "instance_epoch": str(epoch), "software_commit": software_commit(),
                            "schema_sha256": fingerprint, "tables": table_meta, "sequences": seqs, "blobs": blobs,
                            "blob_count": len(blobs), "members": members}
                _add(tar, "manifest.json", json.dumps(manifest, sort_keys=True, indent=1).encode())
        finally:
            lock_conn.execute("SELECT pg_advisory_unlock(tfai_backup_lock_key())")
        args = []
        for r in recipients:
            args += ["-r", r]
        ok, err = _age([*args, "-o", str(out), str(tar_path)])
        if not ok:
            out.unlink(missing_ok=True)
            raise BackupError(f"E-BACKUP-ENCRYPT: {err}")
        os.chmod(out, 0o600)
    with psycopg.connect(url, autocommit=True) as c:
        c.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                  "VALUES (NULL, NULL, 'OPERATOR', 'BACKUP_CREATED', %s, %s::jsonb)",
                  [f"backup:{backup_id}", json.dumps({"blob_count": len(blobs), "tables": len(table_meta),
                                                      "software_commit": manifest["software_commit"]})])
    return {"backup_id": backup_id, "blob_count": len(blobs), "tables": len(table_meta), "out": str(out)}


# ---------------------------------------------------------------- verify
def _safe_member(m):
    name = m.name
    if not m.isfile() or name.startswith("/") or ".." in Path(name).parts or "\\" in name:
        raise BackupError(f"E-BACKUP-MEMBER-UNSAFE: {name}")
    return name


def verify_into(archive, identity, wd):
    """Decrypt and check ``archive`` into ``wd``; returns (manifest, extracted directory)."""
    tar_path = wd / "backup.tar"
    ok, err = _age(["-d", "-i", str(identity), "-o", str(tar_path), str(archive)])
    if not ok:
        raise BackupError(f"E-BACKUP-DECRYPT: {err or 'decryption failed'}")
    ext = wd / "x"
    ext.mkdir()
    try:
        with tarfile.open(tar_path) as tar:
            names = [_safe_member(m) for m in tar.getmembers()]
            if len(names) != len(set(names)):
                raise BackupError("E-BACKUP-MEMBER-DUPLICATE")
            tar.extractall(ext, filter="data")
    except tarfile.TarError as e:
        raise BackupError(f"E-BACKUP-ARCHIVE: {e}") from None
    finally:
        tar_path.unlink(missing_ok=True)
    try:
        manifest = json.loads((ext / "manifest.json").read_text())
    except (OSError, ValueError):
        raise BackupError("E-BACKUP-MANIFEST: manifest.json missing or unreadable") from None
    if manifest.get("format") != FORMAT:
        raise BackupError("E-BACKUP-MANIFEST: unknown format")
    listed = manifest.get("members", {})
    present = {n for n in names if n != "manifest.json"}
    missing = sorted(set(listed) - present)
    extra = sorted(present - set(listed))
    if missing:
        raise BackupError(f"E-BACKUP-MEMBER-MISSING: {missing[:5]}")
    if extra:
        raise BackupError(f"E-BACKUP-MEMBER-EXTRA: {extra[:5]}")
    for name, digest in sorted(listed.items()):
        if sha256_file(ext / name) != digest:
            raise BackupError(f"E-BACKUP-HASH: {name}")
    blobs = manifest.get("blobs", [])
    if manifest.get("blob_count") != len(blobs) or any(listed.get(f"blobs/{b['storage_key']}") != b["sha256"]
                                                       for b in blobs):
        raise BackupError("E-BACKUP-HASH: blob list does not match the members")
    tables_ = manifest.get("tables", {})
    if any(listed.get(m["member"]) is None for m in tables_.values()):
        raise BackupError("E-BACKUP-MEMBER-MISSING: table copy")
    return manifest, ext


def verify(archive, identity):
    with workdir() as wd:
        manifest, _ = verify_into(archive, identity, wd)
    return {"backup_id": manifest["backup_id"], "created_at": manifest["created_at"], "blob_count": manifest["blob_count"],
            "tables": len(manifest["tables"]), "software_commit": manifest["software_commit"]}


# ---------------------------------------------------------------- restore
def restore(archive, identity):
    url = backup_db_url()
    root = blob_root()
    with workdir() as wd:
        manifest, ext = verify_into(archive, identity, wd)
        written = []
        with psycopg.connect(url) as db:
            cur = db.cursor()
            cur.execute("SELECT (SELECT count(*) FROM auth_user), (SELECT count(*) FROM tfai_company), "
                        "(SELECT count(*) FROM tfai_source_blob)")
            if any(cur.fetchone()) or (root.exists() and any(p.is_file() for p in root.rglob("*"))):
                raise BackupError("E-RESTORE-TARGET: the target instance is not empty (fresh install required)")
            names = sorted(manifest["tables"])
            if tables(cur) != names or schema_fingerprint(cur, names) != manifest["schema_sha256"]:
                raise BackupError("E-RESTORE-SCHEMA: the target schema differs from the backup (install the same release)")
            try:
                cur.execute("SET LOCAL session_replication_role = replica")  # load as stored: no triggers, no FK checks
                cur.execute("SELECT tfai_op_truncate(%s)", [names + list(NOT_BACKED_UP)])
                for t in names:
                    with open(ext / manifest["tables"][t]["member"], encoding="utf-8") as fh:
                        batch = []
                        for line in fh:
                            batch.append(json.loads(line))
                            if len(batch) == 1000:
                                cur.execute("SELECT tfai_op_load_rows(%s, %s::jsonb)", [t, json.dumps(batch)])
                                batch = []
                        if batch:
                            cur.execute("SELECT tfai_op_load_rows(%s, %s::jsonb)", [t, json.dumps(batch)])
                    cur.execute("SELECT count(*) FROM tfai_op_table_rows(%s)", [t])
                    if cur.fetchone()[0] != manifest["tables"][t]["rows"]:
                        raise BackupError(f"E-RESTORE-ROWS: {t}")
                cur.execute("SELECT tfai_op_set_sequences(%s::jsonb)", [json.dumps(manifest["sequences"])])
                cur.execute("SET LOCAL session_replication_role = origin")
                cur.execute("UPDATE tfai_instance SET mode = 'RESTORED_QUARANTINE', instance_epoch = gen_random_uuid(), "
                            "backup_id = %s, restored_at = now() WHERE id = 1 RETURNING restored_at, instance_epoch",
                            [manifest["backup_id"]])
                restored_at, epoch = cur.fetchone()
                cur.execute("INSERT INTO tfai_company_quarantine (company_id, backup_id, backup_created_at, restored_at, state) "
                            "SELECT id, %s, %s, %s, 'QUARANTINED' FROM tfai_company",
                            [manifest["backup_id"], manifest["created_at"], restored_at])
                companies = cur.rowcount
                cur.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                            "VALUES (NULL, NULL, 'OPERATOR', 'INSTANCE_RESTORED', %s, %s::jsonb)",
                            [f"backup:{manifest['backup_id']}",
                             json.dumps({"companies": companies, "blob_count": manifest["blob_count"],
                                         "instance_epoch": str(epoch)})])
                for b in manifest["blobs"]:
                    dest = root / b["storage_key"]
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    tmp = dest.with_name(dest.name + ".restoring")
                    shutil.copyfile(ext / f"blobs/{b['storage_key']}", tmp)
                    written.append(tmp)
                    if sha256_file(tmp) != b["sha256"]:
                        raise BackupError(f"E-BACKUP-HASH: blobs/{b['storage_key']}")
                    tmp.replace(dest)
                    written[-1] = dest
                db.commit()
            except BaseException:
                db.rollback()
                for f in written:
                    Path(f).unlink(missing_ok=True)
                raise
    return {"backup_id": manifest["backup_id"], "mode": "RESTORED_QUARANTINE", "companies": companies,
            "restored_at": restored_at.isoformat(), "blob_count": manifest["blob_count"],
            "at": datetime.datetime.now(datetime.timezone.utc).isoformat()}
