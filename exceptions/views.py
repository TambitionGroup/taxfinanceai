"""UI.11 exceptions register (FC-09.02) and company history (FC-09.04, read-only)."""
from django.shortcuts import redirect, render
from django.views.decorators.http import require_GET, require_POST

from tenancy import authority
from tenancy.errors import DomainError
from tenancy.models import AuditEvent

from . import services
from .models import OWNER_RISKS, ExceptionRecord


def _error(request, err):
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
        "can_resolve_high": authority.allowed(t, authority.Action.RESOLVE_HIGH_EXCEPTION)})


@require_POST
def exception_resolve(request, company_id, exception_id):
    try:
        services.resolve(request.user.pk, request.tenant, exception_id, request.POST.get("reason"),
                         request.POST.get("evidence"))
    except DomainError as err:
        return _error(request, err)
    return redirect("exception_list", company_id=company_id)


@require_GET
def history(request, company_id):
    """Company audit events (RLS: validated context company only), optionally one subject."""
    rows = AuditEvent.objects.order_by("-id")
    subject = (request.GET.get("subject") or "").strip()[:200]
    if subject:
        rows = rows.filter(subject_ref=subject)
    return render(request, "exceptions/history.html", {"tenant": request.tenant, "rows": rows[:500],
                                                       "subject": subject})
