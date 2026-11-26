"""UI.03 sources (FC-02.01 upload, 02.03 download, 02.05 transitions)."""
from django.http import FileResponse
from django.shortcuts import redirect, render
from django.views.decorators.http import require_GET, require_http_methods, require_POST

from exceptions.services import open_for_subject
from tenancy import audit
from tenancy.errors import DomainError
from tenancy.middleware import not_found

from . import services
from .models import EVIDENCE, KINDS, SourceRecord


def _error(request, err):
    return render(request, "tenancy/error.html", {"code": err.code}, status=err.http_status)


def _missing(request, company_id, source_id):
    audit.record(actor_user_id=request.user.pk, action="DENY_SOURCE_ACCESS", subject_ref=f"source:{source_id}",
                 company_id=request.tenant.company_id, detail={"path": request.path[:150], "method": request.method})
    return not_found(request)


@require_http_methods(["GET", "POST"])
def source_list(request, company_id):
    if request.method == "POST":
        try:
            sid = services.upload(request.user.pk, request.tenant, request.FILES.get("file"),
                                  request.POST.get("kind") or None)
        except DomainError as err:
            return _error(request, err)
        return redirect("source_detail", company_id=company_id, source_id=sid)
    rows = SourceRecord.objects.order_by("-uploaded_at")[:200]
    return render(request, "sources/list.html", {"tenant": request.tenant, "sources": rows, "kinds": KINDS})


@require_GET
def source_detail(request, company_id, source_id):
    rec = services.get(source_id)
    if rec is None:
        return _missing(request, company_id, source_id)
    return render(request, "sources/detail.html", {"tenant": request.tenant, "s": rec, "evidence_states": EVIDENCE,
                                                   "exceptions": open_for_subject("SOURCE", rec.id)})


@require_GET
def source_download(request, company_id, source_id):
    rec = services.get(source_id)
    if rec is None:
        return _missing(request, company_id, source_id)
    try:
        data = services.read_verified(rec)
    except DomainError as err:
        return _error(request, err)
    import io

    resp = FileResponse(io.BytesIO(data), as_attachment=True, filename=rec.original_filename,
                        content_type="application/octet-stream")
    resp["X-Content-Type-Options"] = "nosniff"
    resp["Cache-Control"] = "private, no-store"
    resp["Pragma"] = "no-cache"
    audit.record(actor_user_id=request.user.pk, action="SOURCE_DOWNLOADED", subject_ref=f"source:{rec.id}",
                 company_id=request.tenant.company_id, detail={})
    return resp


@require_POST
def source_state(request, company_id, source_id):
    if services.get(source_id) is None:
        return _missing(request, company_id, source_id)
    try:
        services.member_transition(request.user.pk, request.tenant, source_id, request.POST.get("dimension"),
                                   request.POST.get("to"), request.POST.get("version"), request.POST.get("reason"))
    except DomainError as err:
        return _error(request, err)
    return redirect("source_detail", company_id=company_id, source_id=source_id)
