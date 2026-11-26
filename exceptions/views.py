"""UI.11 exceptions register (FC-09.01 member raise, FC-09.02) and company history (FC-09.04, read-only)."""
import uuid

from django.shortcuts import redirect, render
from django.views.decorators.http import require_GET, require_POST

from tenancy import audit, authority
from tenancy.errors import DomainError
from tenancy.middleware import not_found
from tenancy.models import AuditEvent

from . import services
from .models import OWNER_RISKS, ExceptionRecord


HISTORY_LIMIT = 500


def _refused(request, err, action, subject_ref):
    """§9.1 refusal: DENY event after the savepoint rolled back; absent and foreign subjects
    get the same 404 page as any absent ID."""
    audit.deny(request, action=action, subject_ref=subject_ref, code=err.code)
    if err.code == "E-NOT-FOUND":
        return not_found(request)
    return render(request, "tenancy/error.html", {"code": err.code}, status=err.http_status)


@require_GET
def exception_list(request, company_id):
    status = request.GET.get("status", "OPEN")
    rows = ExceptionRecord.objects.order_by("status", "-raised_at")
    if status in ("OPEN", "RESOLVED"):
        rows = rows.filter(status=status)
    t = request.tenant
    return render(request, "exceptions/list.html", {
        "tenant": t, "rows": rows[:500], "status": status, "owner_risks": OWNER_RISKS,
        "can_resolve": authority.allowed(t, authority.Action.RESOLVE_EXCEPTION),
        "can_resolve_high": authority.allowed(t, authority.Action.RESOLVE_EXCEPTION_HIGH)})


@require_POST
def exception_resolve(request, company_id, exception_id):
    try:
        services.resolve(request.user.pk, request.tenant, exception_id, request.POST.get("reason"),
                         request.POST.get("evidence"))
    except DomainError as err:
        return _refused(request, err, "DENY_EXCEPTION_RESOLVE", f"exception:{exception_id}")
    return redirect("exception_list", company_id=company_id)


@require_POST
def exception_raise(request, company_id):
    """FC-09.01 member raise on a subject of this company."""
    subject_type = (request.POST.get("subject_type") or "").strip()[:24]
    try:
        subject_id = uuid.UUID(request.POST.get("subject_id") or "")
    except ValueError:
        subject_id = None
    subject_ref = f"{subject_type.lower() or 'subject'}:{subject_id or 'invalid'}"
    try:
        if subject_id is None:
            raise DomainError("E-INPUT-SUBJECT")
        services.raise_member(request.user.pk, request.tenant, subject_type, subject_id,
                              (request.POST.get("code") or "").strip(), request.POST.get("note"))
    except DomainError as err:
        return _refused(request, err, "DENY_EXCEPTION_RAISE", subject_ref)
    if subject_type == "SOURCE":
        return redirect("source_detail", company_id=company_id, source_id=subject_id)
    return redirect("exception_list", company_id=company_id)


@require_GET
def history(request, company_id):
    """Company audit events (RLS: validated context company only), optionally one subject."""
    rows = AuditEvent.objects.order_by("-id")
    subject = (request.GET.get("subject") or "").strip()[:200]
    if subject:
        rows = rows.filter(subject_ref=subject)
    page = list(rows[:HISTORY_LIMIT + 1])
    return render(request, "exceptions/history.html", {"tenant": request.tenant, "rows": page[:HISTORY_LIMIT],
                                                       "subject": subject, "limit": HISTORY_LIMIT,
                                                       "truncated": len(page) > HISTORY_LIMIT})
