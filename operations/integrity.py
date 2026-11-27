"""FC-10.04 startup integrity: every registered blob is present in the blob store with its hash.

``tfai_op_blob_inventory()`` (SECURITY DEFINER, owner tfai_svc) returns the storage key, hash and
size of every registered blob (no content, no business data); the runtime compares them with the
files under ``TFAI_BLOB_ROOT`` and refuses to start on any difference."""
import hashlib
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


def blob_integrity_errors(using="default"):
    count, missing, mismatch = blob_findings(using)
    errors = []
    if missing:
        errors.append(Error(f"BLOB_MISSING: {len(missing)} of {count} registered blob(s) absent, e.g. {missing[:3]}.",
                            hint="Restore the blob volume from the verified backup; never start without it.",
                            id="tfai.E007"))
    if mismatch:
        errors.append(Error(f"BLOB_MISMATCH: {len(mismatch)} of {count} registered blob(s) differ from their hash, "
                            f"e.g. {mismatch[:3]}.", hint="The blob store was altered; restore it from a verified backup.",
                            id="tfai.E007"))
    return errors
