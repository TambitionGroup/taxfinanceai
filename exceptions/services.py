"""FC-09.01 raise / FC-09.02 resolve. Resolution never changes any other record (GATE-007)."""
from django.db import DatabaseError, transaction

from tenancy import audit, authority
from tenancy.errors import DomainError, from_db_error

from .models import OWNER_RISKS, RISKS, ExceptionRecord


def raise_system(company_id, actor_id, code, risk, subject_type, subject_id, evidence_refs=None):
    """System-raised exception inside the request transaction of ``actor_id`` (company context set);
    the audit event names the user whose action triggered the detection."""
    if risk not in RISKS:
        raise ValueError(risk)
    exc = ExceptionRecord.objects.create(company_id=company_id, code=code, risk=risk, subject_type=subject_type,
                                         subject_id=subject_id, evidence_refs=evidence_refs or {},
                                         raised_by_kind="SYSTEM")
    audit.record(actor_user_id=actor_id, action="EXCEPTION_RAISED", subject_ref=f"exception:{exc.id}",
                 company_id=company_id, detail={"code": code, "risk": risk,
                                                "subject": f"{subject_type.lower()}:{subject_id}"})
    return exc


def resolve(actor_id, tenant, exception_id, reason, evidence=""):
    authority.require(tenant, authority.Action.RESOLVE_EXCEPTION)
    reason, evidence = (reason or "").strip(), (evidence or "").strip()
    try:
        with transaction.atomic():
            exc = ExceptionRecord.objects.select_for_update().filter(id=exception_id).first()
            if exc is None:
                raise DomainError("E-NOT-FOUND")
            if exc.risk in OWNER_RISKS:
                authority.require(tenant, authority.Action.RESOLVE_HIGH_EXCEPTION)
            if exc.status != "OPEN":
                raise DomainError("E-STATE-TRANSITION")
            if not reason:
                raise DomainError("E-INPUT-REASON")
            if exc.risk in OWNER_RISKS and not evidence:
                raise DomainError("E-INPUT-EVIDENCE")
            exc.status, exc.resolved_by_id = "RESOLVED", actor_id
            exc.resolution_reason, exc.resolution_evidence = reason, evidence
            exc.save(update_fields=["status", "resolved_by", "resolution_reason", "resolution_evidence"])
            audit.record(actor_user_id=actor_id, action="EXCEPTION_RESOLVED", subject_ref=f"exception:{exc.id}",
                         company_id=tenant.company_id, detail={"code": exc.code, "risk": exc.risk})
            return exc
    except DatabaseError as exc_db:
        err = from_db_error(exc_db)
        if err is None:
            raise
        raise err from None


def open_for_subject(subject_type, subject_id):
    return ExceptionRecord.objects.filter(subject_type=subject_type, subject_id=subject_id).order_by("raised_at", "code")
