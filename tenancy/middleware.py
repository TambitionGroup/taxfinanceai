"""FC-01.08 request tenant context.

Per request: one transaction; clear context; set app.user_id for an
authenticated user; for routes carrying ``company_id`` verify the caller's own
ACTIVE membership (else the same 404 for "absent" and "not a member", plus a
DENY audit event); then set app.company_id. Settings are transaction-local, so
a persistent/pooled connection never carries context into another request.
"""
from django.contrib.auth.views import redirect_to_login
from django.db import transaction
from django.http import HttpResponseNotFound
from django.template.loader import render_to_string

from . import audit
from .context import COMPANY_KEY, USER_KEY, TenantContext, clear_local, set_local
from .models import Membership


def not_found(request):
    return HttpResponseNotFound(render_to_string("404.html", request=request))


class TenantContextMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request.tenant = None
        with transaction.atomic():
            clear_local()
            if request.user.is_authenticated:
                set_local(USER_KEY, str(request.user.pk))
            return self.get_response(request)

    def process_view(self, request, view_func, view_args, view_kwargs):
        company_id = view_kwargs.get("company_id")
        if company_id is None:
            return None
        if not request.user.is_authenticated:
            return redirect_to_login(request.get_full_path())
        membership = (
            Membership.objects.select_related("company")
            .filter(company_id=company_id, user_id=request.user.pk, status="ACTIVE")
            .first()
        )
        if membership is None:
            audit.record(
                actor_user_id=request.user.pk,
                action="DENY_COMPANY_ACCESS",
                subject_ref=f"company:{company_id}",
                detail={"path": request.path[:150], "method": request.method},
            )
            return not_found(request)
        set_local(COMPANY_KEY, str(company_id))
        request.tenant = TenantContext(
            company_id=membership.company_id,
            company_name=membership.company.legal_name,
            workspace_state=membership.company.workspace_state,
            role=membership.role,
            membership_id=membership.pk,
        )
        return None
