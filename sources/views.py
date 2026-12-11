"""UI.03 sources (FC-02.05 transitions). H-2: no upload or download here; originals stay in the Owner's Drive."""
from django.shortcuts import redirect, render
from django.views.decorators.http import require_GET, require_POST

from exceptions.services import open_for_subject
from tenancy import audit
from tenancy.errors import DomainError
from tenancy.middleware import not_found

from . import services
from .models import EVIDENCE, KINDS, SourceRecord


def _refused(request, err, action, subject_ref):
    """§9.1 refusal: the operation's savepoint has rolled back; record DENY and show the code."""
    audit.deny(request, action=action, subject_ref=subject_ref, code=err.code)
    if err.code == "E-NOT-FOUND":
        return not_found(request)
    return render(request, "tenancy/error.html", {"code": err.code}, status=err.http_status)


def _missing(request, company_id, source_id):
    audit.record(actor_user_id=request.user.pk, action="DENY_SOURCE_ACCESS", subject_ref=f"source:{source_id}",
                 company_id=request.tenant.company_id, detail={"path": request.path[:150], "method": request.method})
    return not_found(request)


@require_GET
def source_list(request, company_id):
    rows = SourceRecord.objects.order_by("-uploaded_at")[:200]
    return render(request, "sources/list.html", {"tenant": request.tenant, "sources": rows, "kinds": KINDS})


@require_GET
def source_detail(request, company_id, source_id):
    rec = services.get(source_id)
    if rec is None:
        return _missing(request, company_id, source_id)
    return render(request, "sources/detail.html", {"tenant": request.tenant, "s": rec, "evidence_states": EVIDENCE,
                                                   "exceptions": open_for_subject("SOURCE", rec.id)})


@require_POST
def source_state(request, company_id, source_id):
    if services.get(source_id) is None:
        return _missing(request, company_id, source_id)
    try:
        services.member_transition(request.user.pk, request.tenant, source_id, request.POST.get("dimension"),
                                   request.POST.get("to"), request.POST.get("version"), request.POST.get("reason"))
    except DomainError as err:
        return _refused(request, err, "DENY_SOURCE_STATE_CHANGE", f"source:{source_id}")
    return redirect("source_detail", company_id=company_id, source_id=source_id)
