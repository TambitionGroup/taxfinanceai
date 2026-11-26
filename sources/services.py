"""Sources service (FSD 0.3 FC-02.01, 02.02, 02.03, 02.05).

Upload, in one request transaction with the company context set:
1. read at most TFAI_UPLOAD_MAX_BYTES + 1 bytes (E-FMT-SIZE above the limit);
2. sniff and extract (sources.extract), and scan extracted text (sources.scan);
3. L0 lock: pg_advisory_xact_lock on the company, serialising identity assignment within it
   (taken before any L1-L3 lock of docs/design/TFAI_C01_Lock_Protocol.md);
4. write the blob atomically to <TFAI_BLOB_ROOT>/<company_id>/<sha[0:2]>/<sha> (outside every
   web root; directories must resolve inside the root; file and directory fsynced; an existing
   file is re-verified without following links, never trusted), register tfai_source_blob and
   check the registered size and storage key on reuse;
5. insert tfai_source_record (NEW, UNREVIEWED, version 0) with fixed identity:
   EXACT_DUPLICATE (same bytes in this company, linked to the first), CHANGED (same filename,
   other bytes, linked to the latest), else UNIQUE. Identity never crosses companies;
6. system transition NEW -> EXTRACTED | EXTRACTION_FAILED, and exceptions (UNSUPPORTED_FORMAT,
   UNTRUSTED_REQUEST, BANK_DETAIL_CHANGE). Every step is audited.
A blob file written by a transaction that later rolls back stays as an unregistered,
content-addressed file; startup integrity (B-19) reports such files.
"""
import os
import re
import stat
import tempfile
import uuid
from pathlib import Path

from django.conf import settings
from django.db import DatabaseError, connection, transaction

from core.hashing import sha256_hex
from exceptions import services as exceptions
from tenancy import audit, authority
from tenancy.errors import DomainError, from_db_error

from . import extract as extractor
from . import scan as scanner
from .models import KINDS, SourceBlob, SourceRecord

PROCESSING_SYSTEM = {("NEW", "EXTRACTED"), ("NEW", "EXTRACTION_FAILED"), ("EXTRACTED", "PROCESSED"),
                     ("EXTRACTED", "UNRESOLVED")}
PROCESSING_MEMBER = {("UNRESOLVED", "PROCESSED")}
EVIDENCE_MEMBER = {("UNREVIEWED", t) for t in ("PARTIALLY_VERIFIED", "VERIFIED", "CONFLICTING", "UNSUPPORTED")} | {
    ("PARTIALLY_VERIFIED", "VERIFIED"), ("PARTIALLY_VERIFIED", "CONFLICTING"), ("CONFLICTING", "VERIFIED"),
    ("PARTIALLY_VERIFIED", "UNSUPPORTED"), ("VERIFIED", "UNSUPPORTED"), ("CONFLICTING", "UNSUPPORTED")}


def _db(fn):
    try:
        return fn()
    except DatabaseError as exc:
        err = from_db_error(exc)
        if err is None:
            raise
        raise err from None


SHA_RE = re.compile(r"^[0-9a-f]{64}$")


def blob_root():
    return Path(settings.TFAI_BLOB_ROOT).resolve()


def storage_key(company_id, sha):
    return f"{uuid.UUID(str(company_id))}/{sha[:2]}/{sha}"


def blob_path(company_id, sha):
    if not SHA_RE.match(sha or ""):
        raise DomainError("E-BLOB-INTEGRITY")
    return blob_root() / storage_key(company_id, sha)


def _contained_dir(path):
    """S02R-04: the blob's directory must resolve inside the blob root (no symlinked company or
    prefix directory leading elsewhere). Trusted-host model: this guards configuration and
    operator mistakes, not an attacker with write access to the host."""
    root = blob_root()
    real = Path(os.path.realpath(path))
    if real != root and root not in real.parents:
        raise DomainError("E-BLOB-INTEGRITY")
    return real


def _read_nofollow(path, limit):
    """Read a blob file without following a symlink at the last component; size-bounded."""
    _contained_dir(path.parent)
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    except OSError:  # missing, a symlink (ELOOP), unreadable
        raise DomainError("E-BLOB-INTEGRITY") from None
    with os.fdopen(fd, "rb") as fh:
        if not stat.S_ISREG(os.fstat(fh.fileno()).st_mode):
            raise DomainError("E-BLOB-INTEGRITY")
        data = fh.read(limit + 1)
    if len(data) > limit:
        raise DomainError("E-BLOB-INTEGRITY")
    return data


def _fsync_dir(directory):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def _store_blob(company_id, sha, data):
    path = blob_path(company_id, sha)
    if os.path.lexists(path):  # an existing file is re-verified, never trusted
        existing = _read_nofollow(path, len(data))
        if len(existing) != len(data) or sha256_hex(existing) != sha:
            raise DomainError("E-BLOB-INTEGRITY")
        return path
    for d in (path.parent.parent, path.parent):
        if os.path.lexists(d):
            _contained_dir(d)
        else:
            d.mkdir(mode=0o750, exist_ok=True)
    directory = _contained_dir(path.parent)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".upload-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, 0o640)
        os.replace(tmp, directory / sha)
        _fsync_dir(directory)  # the rename itself is durable before the row commits
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return path


def _register_blob(company_id, sha, data):
    _store_blob(company_id, sha, data)
    key = storage_key(company_id, sha)
    with connection.cursor() as cur:
        cur.execute(
            "INSERT INTO tfai_source_blob (company_id, sha256, size_bytes, storage_key, created_at) "
            "VALUES (%s, %s, %s, %s, now()) ON CONFLICT DO NOTHING",
            [company_id, sha, len(data), key])
        cur.execute("SELECT size_bytes, storage_key FROM tfai_source_blob WHERE company_id = %s AND sha256 = %s",
                    [company_id, sha])
        row = cur.fetchone()
    if row is None or row[0] != len(data) or row[1] != key:  # reuse must match the registered metadata
        raise DomainError("E-BLOB-INTEGRITY")


def clean_filename(name):
    base = os.path.basename((name or "").replace("\\", "/"))
    base = "".join(ch for ch in base if ch.isprintable() and ch not in '"<>|*?:').strip()
    return base[:255] or "upload"


def read_upload(uploaded):
    limit = settings.TFAI_UPLOAD_MAX_BYTES
    if uploaded is None:
        raise DomainError("E-INPUT-FILE")
    if uploaded.size is not None and uploaded.size > limit:
        raise DomainError("E-FMT-SIZE")
    chunks, total = [], 0
    for chunk in uploaded.chunks():
        total += len(chunk)
        if total > limit:
            raise DomainError("E-FMT-SIZE")
        chunks.append(chunk)
    return b"".join(chunks)


def upload(actor_id, tenant, uploaded, kind=None):
    authority.require(tenant, authority.Action.IMPORT_SOURCES)
    data = read_upload(uploaded)
    filename = clean_filename(getattr(uploaded, "name", ""))
    result = extractor.extract(filename, data, extractor.Budget(
        max_chars=settings.TFAI_EXTRACT_MAX_CHARS, timeout_seconds=settings.TFAI_EXTRACT_TIMEOUT_SECONDS,
        memory_mb=settings.TFAI_EXTRACT_MAX_MEMORY_MB))
    kind = kind or ("STATEMENT_CSV" if result.media_type == "text/csv" else "DOCUMENT")
    if kind not in KINDS:
        raise DomainError("E-INPUT-KIND")
    sha = sha256_hex(data)
    cid = tenant.company_id

    def work():
        with transaction.atomic():
            with connection.cursor() as cur:  # L0: identity assignment within this company
                cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", [f"tfai-source-identity:{cid}"])
            same_bytes = SourceRecord.objects.filter(blob_sha256=sha).order_by("uploaded_at", "id").first()
            if same_bytes is not None:
                identity, related = "EXACT_DUPLICATE", same_bytes.id
            else:
                same_name = SourceRecord.objects.filter(original_filename=filename).order_by("-uploaded_at", "-id").first()
                identity, related = ("CHANGED", same_name.id) if same_name else ("UNIQUE", None)
            _register_blob(cid, sha, data)
            text_sha = None
            if result.ok:
                text_bytes = result.text.encode("utf-8")
                text_sha = sha256_hex(text_bytes)
                if text_sha != sha:
                    _register_blob(cid, text_sha, text_bytes)  # derived evidence text, content-addressed
                with connection.cursor() as cur:  # H-1: the record's text reference is tfai_source_text
                    cur.execute("INSERT INTO tfai_source_text (company_id, sha256, body, char_count) "
                                "VALUES (%s, %s, %s, %s) ON CONFLICT DO NOTHING",
                                [cid, text_sha, result.text, len(result.text)])
            rec = SourceRecord.objects.create(
                company_id=cid, blob_sha256=sha, original_filename=filename, media_type=result.media_type,
                uploaded_by_id=actor_id, identity_state=identity, related_source_id=related, kind=kind,
                extracted_text_sha256=text_sha, extractor_version=result.extractor)
            audit.record(actor_user_id=actor_id, action="SOURCE_UPLOADED", subject_ref=f"source:{rec.id}",
                         company_id=cid, detail={"sha256": sha, "size": len(data), "identity": identity,
                                                 "related_source_id": str(related) if related else None,
                                                 "media_type": result.media_type, "kind": kind})
            _transition(actor_id, rec, "processing", "EXTRACTED" if result.ok else "EXTRACTION_FAILED",
                        rec.state_version, reason=result.reason or "extracted", action="SOURCE_EXTRACTED")
            if not result.ok:
                exceptions.raise_system(cid, actor_id, "UNSUPPORTED_FORMAT", "MEDIUM", "SOURCE", rec.id,
                                        {"media_type": result.media_type, "reason": result.reason})
            else:
                for code, rules in scanner.scan(result.text).items():
                    risk = "HIGH" if code == "BANK_DETAIL_CHANGE" else "MEDIUM"
                    exceptions.raise_system(cid, actor_id, code, risk, "SOURCE", rec.id,
                                            {"rules": rules, "text_sha256": text_sha})
            return rec.id

    return _db(work)


def _transition(actor_id, rec, dimension, to, version, reason, action="SOURCE_STATE_CHANGED"):
    column = {"processing": "processing_state", "evidence": "evidence_state"}[dimension]
    frm = getattr(rec, column)
    with connection.cursor() as cur:  # CAS on state_version; the trigger enforces the transition table
        if column == "processing_state":
            cur.execute("UPDATE tfai_source_record SET processing_state = %s, state_version = state_version + 1 "
                        "WHERE id = %s AND state_version = %s", [to, rec.id, version])
        else:
            cur.execute("UPDATE tfai_source_record SET evidence_state = %s, state_version = state_version + 1 "
                        "WHERE id = %s AND state_version = %s", [to, rec.id, version])
        if cur.rowcount != 1:
            raise DomainError("E-VER-STALE")
    setattr(rec, column, to)
    rec.state_version = version + 1
    audit.record(actor_user_id=actor_id, action=action, subject_ref=f"source:{rec.id}", company_id=rec.company_id,
                 detail={"dimension": dimension, "from": frm, "to": to, "version": version + 1, "reason": reason[:200]})


def system_transition(actor_id, tenant, source_id, to, version, reason):
    """Processing transitions owned by the system (NEW/EXTRACTED steps of later imports)."""
    def work():
        with transaction.atomic():
            rec = SourceRecord.objects.filter(id=source_id).first()
            if rec is None:
                raise DomainError("E-NOT-FOUND")
            if (rec.processing_state, to) not in PROCESSING_SYSTEM:
                raise DomainError("E-STATE-TRANSITION")
            _transition(actor_id, rec, "processing", to, version, reason)
    return _db(work)


def member_transition(actor_id, tenant, source_id, dimension, to, version, reason):
    """FC-02.05: member moves UNRESOLVED -> PROCESSED, or evidence quality (reason required)."""
    authority.require(tenant, authority.Action.IMPORT_SOURCES)
    reason = (reason or "").strip()
    try:
        version = int(version)
    except (TypeError, ValueError):
        raise DomainError("E-INPUT-VERSION") from None

    def work():
        with transaction.atomic():
            rec = SourceRecord.objects.filter(id=source_id).first()
            if rec is None:
                raise DomainError("E-NOT-FOUND")
            if dimension not in ("processing", "evidence"):
                raise DomainError("E-INPUT-DIMENSION")
            if not reason:
                raise DomainError("E-INPUT-REASON")
            if rec.state_version != version:
                raise DomainError("E-VER-STALE")
            current = rec.processing_state if dimension == "processing" else rec.evidence_state
            allowed = PROCESSING_MEMBER if dimension == "processing" else EVIDENCE_MEMBER
            if (current, to) not in allowed:
                raise DomainError("E-STATE-TRANSITION")
            _transition(actor_id, rec, dimension, to, version, reason)
    return _db(work)


def get(source_id):
    return SourceRecord.objects.filter(id=source_id).first()  # RLS: only the context company


def read_verified(rec):
    """FC-02.03: bytes of the original, re-verified against its SHA-256 before serving."""
    blob = SourceBlob.objects.filter(sha256=rec.blob_sha256).first()
    if blob is None:
        raise DomainError("E-NOT-FOUND")
    if blob.storage_key != storage_key(rec.company_id, rec.blob_sha256):
        raise DomainError("E-BLOB-INTEGRITY")
    data = _read_nofollow(blob_path(rec.company_id, rec.blob_sha256), blob.size_bytes)
    if sha256_hex(data) != rec.blob_sha256 or len(data) != blob.size_bytes:
        raise DomainError("E-BLOB-INTEGRITY")
    return data
