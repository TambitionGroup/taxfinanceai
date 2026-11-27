"""FC-10.04 startup integrity: every registered blob is present in the blob store with its hash.

D06D-R05: the runtime (``tfai_app``) never reads the cross-company blob inventory. It hashes the files
under ``TFAI_BLOB_ROOT`` and sends them to ``tfai_blob_store_check``, which returns counts only
(registered, missing, mismatch). The Operator CLI ``tfai_integrity_check`` uses the Operator alias and
``tfai_op_blob_inventory()`` (EXECUTE for ``tfai_migrator`` only) to name the affected keys."""
import hashlib
import json
from pathlib import Path

from django.conf import settings
from django.core.checks import Error
from django.db import connections


def _sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def blob_findings(using="default"):
    root = Path(settings.TFAI_BLOB_ROOT).resolve()
    with connections[using].cursor() as cur:
        cur.execute("SELECT storage_key, sha256, size_bytes FROM tfai_op_blob_inventory()")
        rows = cur.fetchall()
    missing, mismatch = [], []
    for key, sha, size in rows:
        path = root / key
        if not path.is_file():
            missing.append(key)
        elif path.stat().st_size != size or _sha256(path) != sha:
            mismatch.append(key)
    return len(rows), missing, mismatch


def _disk_inventory(root):
    out = {}
    if root.is_dir():
        for path in root.rglob("*"):
            if path.is_file():
                out[path.relative_to(root).as_posix()] = [_sha256(path), path.stat().st_size]
    return out


def runtime_counts():
    """Counts only, through the runtime role."""
    root = Path(settings.TFAI_BLOB_ROOT).resolve()
    with connections["default"].cursor() as cur:
        cur.execute("SELECT tfai_blob_store_check(%s::jsonb)", [json.dumps(_disk_inventory(root))])
        res = cur.fetchone()[0]
    res = json.loads(res) if isinstance(res, str) else res
    return res["registered"], res["missing"], res["mismatch"]


def blob_integrity_errors(using=None):
    """``using=None``: the runtime start check (counts only). ``using="operator"``: the Operator CLI."""
    if using is None:
        count, n_missing, n_mismatch = runtime_counts()
        eg_missing = eg_mismatch = " Run tfai_integrity_check (Operator) for the keys."
    else:
        count, missing, mismatch = blob_findings(using)
        n_missing, n_mismatch = len(missing), len(mismatch)
        eg_missing, eg_mismatch = f" E.g. {missing[:3]}.", f" E.g. {mismatch[:3]}."
    errors = []
    if n_missing:
        errors.append(Error(f"BLOB_MISSING: {n_missing} of {count} registered blob(s) absent.{eg_missing}",
                            hint="Restore the blob volume from the verified backup; never start without it.",
                            id="tfai.E007"))
    if n_mismatch:
        errors.append(Error(f"BLOB_MISMATCH: {n_mismatch} of {count} registered blob(s) differ from their hash.{eg_mismatch}",
                            hint="The blob store was altered; restore it from a verified backup.", id="tfai.E007"))
    return errors
