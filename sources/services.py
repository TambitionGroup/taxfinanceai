"""Sources service (FSD 0.3 FC-02.05; H-2 rev 6 §3-§4).

H-2: originals are kept in the Owner's Google Drive and never pass through this runtime. A source
starts as a candidate created through the ``source_candidate`` tool (a claim) and becomes VERIFIED
or REJECTED only through the Owner-run verifier (Operator CLI, ``tfai_op_source_verify_commit``).
The web UI lists sources and records member state transitions; it has no upload or download.
Every step is audited.
"""
from django.db import DatabaseError, connection, transaction

from tenancy import audit, authority
from tenancy.errors import DomainError, from_db_error

from .models import SourceRecord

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
            if rec.integrity_state != "VERIFIED":  # H-2 §4.1: a candidate is a claim; nothing can use it
                raise DomainError("E-SOURCE-NOT-VERIFIED")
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
