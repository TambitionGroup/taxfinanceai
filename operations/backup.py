"""Operator backup, verify and restore (FSD 0.3 FC-10.01–10.03; I-14).

Backup (instance in MAINTENANCE): take the backup lock exclusively in a session of its own, which
waits for every in-flight writer (each holds the shared lock for its whole transaction) and blocks
new ones; then read every table and the source inventory in one REPEATABLE READ snapshot, release
the lock, and write one tar archive (manifest with a SHA-256 per member, the table copies) encrypted
with ``age`` to the Operator recipient. No plaintext is left on disk.

H-2 §10, §12: the archive holds the database only. Originals are kept in the Owner's Google Drive and
in the Owner's independent backup (D-13); after a restore every company stays quarantined until the
Owner-run sweep has re-observed its sources (§6). The manifest's source inventory (id, integrity,
SHA-256, size, bindings) is taken from the same snapshot as the table copies (REV-012 R03).

The table copies are JSON Lines (one ``to_jsonb`` row per line, read by ``tfai_op_table_rows``)
read through a role that is not subject to row
security (``TFAI_BACKUP_DB_URL``: the cluster superuser or a BYPASSRLS role, Operator environment
only). WP-09a (ISSUE-0027): on a managed cluster without a superuser (Neon), ``TFAI_BACKUP_DB_URL`` is the
Operator's own login (tfai_migrator); the snapshot session then reads through ``SET ROLE tfai_bk_owner``
(BYPASSRLS, pg_read_all_data, EXECUTE on the R0 table and sequence readers, ops/db/10_backup_roles.sql and
migration operations 0012), and the lock and the audit event stay with the Operator's login. They restore into a freshly installed instance of the same release: the manifest carries a
schema fingerprint and the restore refuses any other schema.

Verify: decrypt (an authentication failure fails), check that the members are exactly those of the
manifest with the same hashes and that the table copies of the sources, receipts and bindings agree
with the manifest's source inventory; fail closed.

Restore: verify, require an empty target (no users or companies), load every table in one
transaction, and before the application can start set the instance to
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

FORMAT = "TFAI-BACKUP-2"  # H-2: database only, with the source inventory
# Sessions are never backed up; every session is deleted on restore. WP-09a (BDR §9): the agent key
# (CREDENTIAL) and the agent request nonces (EPHEMERAL_NONCE) are never exported either; after a
# restore every agent has no key and must be registered again.
NOT_BACKED_UP = ("django_session", "tfai_agent_secret", "tfai_agent_nonce")
INVENTORY_TABLES = ("tfai_source_record", "tfai_verification_receipt", "tfai_custody_binding")


def _inventory_from_rows(rows):
    """Source inventory (REV-012 R03 under H-2): one entry per source with its integrity, proven bytes, and
    its receipts and bindings, derived identically from the live snapshot and from the table copies."""
    receipts, bindings = {}, {}
    for r in rows["tfai_verification_receipt"]:
        receipts.setdefault(r["source_id"], []).append(r["id"])
    for b in rows["tfai_custody_binding"]:
        bindings.setdefault(b["source_id"], []).append([b["binding_no"], b["copy_file_id"], b["copy_sha256"],
                                                         b["receipt_id"]])
    out = []
    for s in rows["tfai_source_record"]:
        out.append({"source_id": s["id"], "company_id": s["company_id"], "integrity": s["integrity_state"],
                    "sha256": s["blob_sha256"], "size_bytes": s["size_bytes"],
                    "receipts": sorted(receipts.get(s["id"], [])), "bindings": sorted(bindings.get(s["id"], []))})
    return sorted(out, key=lambda e: e["source_id"])


def source_inventory(cur):
    rows = {}
    for t in INVENTORY_TABLES:
        cur.execute("SELECT r::text FROM tfai_op_table_rows(%s) r", [t])
        rows[t] = [json.loads(r[0]) for r in cur.fetchall()]
    return _inventory_from_rows(rows)


class BackupError(Exception):
    """A fail-closed refusal; ``str()`` starts with the error code."""


def backup_db_url():
    url = os.environ.get("TFAI_BACKUP_DB_URL", "")
    if not url:
        raise BackupError("E-BACKUP-CONFIG: TFAI_BACKUP_DB_URL (Operator environment) is not set")
    return url


def read_as_backup_owner(conn):
    """ISSUE-0027: a login that is neither superuser nor BYPASSRLS reads through tfai_bk_owner, which it must be able
    to SET ROLE to (the Operator's tfai_migrator); anything else is refused before a row is read."""
    sup, bypass, can_set = conn.execute(
        "SELECT rolsuper, rolbypassrls, (SELECT count(*) = 1 FROM pg_roles WHERE rolname = 'tfai_bk_owner') "
        "AND pg_has_role(current_user, 'tfai_bk_owner', 'SET') FROM pg_roles WHERE rolname = current_user").fetchone()
    if sup or bypass:
        return
    if not can_set:
        raise BackupError("E-BACKUP-CONFIG: TFAI_BACKUP_DB_URL must be a superuser, a BYPASSRLS role or the Operator "
                          "login holding tfai_bk_owner (ops/db/10_backup_roles.sql)")
    conn.execute("SET ROLE tfai_bk_owner")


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
    with workdir() as wd, psycopg.connect(url, autocommit=True) as lock_conn:
        # I-14: exclusive backup lock in its own session, held until the snapshot is read
        lock_conn.execute("SELECT pg_advisory_lock(tfai_backup_lock_key())")
        try:
            mode = lock_conn.execute("SELECT mode FROM tfai_instance WHERE id = 1").fetchone()
            if mode is None or mode[0] != "MAINTENANCE":
                raise BackupError(f"E-NOT-MAINTENANCE: instance mode is {mode[0] if mode else 'missing'}; "
                                  "run tfai_maintenance --on first")
            tar_path = wd / "backup.tar"
            members, table_meta = {}, {}
            with psycopg.connect(url) as snap, tarfile.open(tar_path, "w") as tar:
                snap.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
                read_as_backup_owner(snap)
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
                inventory = source_inventory(cur)
                manifest = {"format": FORMAT, "backup_id": backup_id, "created_at": created_at.isoformat(),
                            "instance_epoch": str(epoch), "software_commit": software_commit(),
                            "schema_sha256": fingerprint, "tables": table_meta, "sequences": seqs,
                            "sources": inventory, "source_count": len(inventory), "members": members}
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
                  [f"backup:{backup_id}", json.dumps({"source_count": len(inventory), "tables": len(table_meta),
                                                      "software_commit": manifest["software_commit"]})])
    return {"backup_id": backup_id, "source_count": len(inventory), "tables": len(table_meta), "out": str(out)}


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
    if manifest.get("source_count") != len(manifest.get("sources", [])):
        raise BackupError("E-BACKUP-INVENTORY: source count differs from the source list")
    tables_ = manifest.get("tables", {})
    if any(listed.get(m["member"]) is None for m in tables_.values()):
        raise BackupError("E-BACKUP-MEMBER-MISSING: table copy")
    _reconcile_inventory(manifest, ext)
    return manifest, ext


def _reconcile_inventory(manifest, ext):
    """D06D-R03: the database copies and the manifest must describe the same sources.

    Member hashes alone prove only that the archive is self-consistent; a forged archive can drop a source,
    receipt or binding from the manifest inventory while a table copy still holds it (or the reverse)."""
    tables_ = manifest["tables"]
    for t, meta in tables_.items():
        with open(ext / meta["member"], "rb") as fh:
            if sum(1 for line in fh if line.strip()) != meta.get("rows"):
                raise BackupError(f"E-BACKUP-INVENTORY: row count of {t} differs from the manifest")
    for t in INVENTORY_TABLES:
        if t not in tables_:
            raise BackupError(f"E-BACKUP-INVENTORY: no copy of {t}")
    rows = {}
    for t in INVENTORY_TABLES:
        with open(ext / tables_[t]["member"], encoding="utf-8") as fh:
            rows[t] = [json.loads(line) for line in fh if line.strip()]
    if _inventory_from_rows(rows) != manifest["sources"]:
        raise BackupError(f"E-BACKUP-INVENTORY: the source records, receipts and bindings in the table copies "
                          f"differ from the manifest's source inventory ({len(manifest['sources'])})")


def verify(archive, identity):
    with workdir() as wd:
        manifest, _ = verify_into(archive, identity, wd)
    return {"backup_id": manifest["backup_id"], "created_at": manifest["created_at"], "source_count": manifest["source_count"],
            "tables": len(manifest["tables"]), "software_commit": manifest["software_commit"]}


# ---------------------------------------------------------------- restore
def restore(archive, identity):
    url = backup_db_url()
    with workdir() as wd:
        manifest, ext = verify_into(archive, identity, wd)
        with psycopg.connect(url) as db:
            cur = db.cursor()
            # D06D-R02: the database fence is taken before the emptiness check and held to commit
            cur.execute("SELECT pg_try_advisory_xact_lock(tfai_backup_lock_key())")
            if not cur.fetchone()[0]:
                raise BackupError("E-RESTORE-TARGET: the instance is locked by a backup or another restore")
            cur.execute("SELECT (SELECT count(*) FROM auth_user), (SELECT count(*) FROM tfai_company)")
            if any(cur.fetchone()):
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
                # D06D-R01: what release must account for is fixed now and never derived from later state
                cur.execute("INSERT INTO tfai_restore_obligation (company_id, backup_id, proposal_id, version_no, "
                            "status_at_restore, kind, token) "
                            "SELECT x.company_id, %s, x.id, x.current_version_no, x.status, "
                            "CASE x.status WHEN 'APPROVED_PENDING_POSTING' THEN 'POSTING_SEARCH' ELSE 'READBACK' END, "
                            "'TFAI-' || x.id || '-v' || x.current_version_no FROM tfai_proposal x "
                            "WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')",
                            [manifest["backup_id"]])
                cur.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                            "VALUES (NULL, NULL, 'OPERATOR', 'INSTANCE_RESTORED', %s, %s::jsonb)",
                            [f"backup:{manifest['backup_id']}",
                             json.dumps({"companies": companies, "source_count": manifest["source_count"],
                                         "instance_epoch": str(epoch)})])
            except BaseException:
                db.rollback()
                raise
            try:
                db.commit()
            except BaseException as e:  # the outcome is unknown: the Operator inspects the instance before any retry
                raise BackupError(f"E-RESTORE-UNCERTAIN: commit outcome unknown ({type(e).__name__}); inspect "
                                  "tfai_instance (mode, backup_id) before any retry") from None
    return {"backup_id": manifest["backup_id"], "mode": "RESTORED_QUARANTINE", "companies": companies,
            "restored_at": restored_at.isoformat(), "source_count": manifest["source_count"],
            "at": datetime.datetime.now(datetime.timezone.utc).isoformat()}
