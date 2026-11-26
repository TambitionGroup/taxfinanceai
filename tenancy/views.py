from functools import wraps

from django.contrib.auth.decorators import login_required
from django.db import connection
from django.http import JsonResponse
from django.shortcuts import redirect, render
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_http_methods, require_POST

from . import audit, authority, services
from .errors import DomainError
from .forms import AcceptInvitationForm, CreateCompanyForm, InviteForm
from .models import Company, Entitlement, Invitation, Membership


def healthz(request):
    with connection.cursor() as cur:
        cur.execute("SELECT current_setting('server_version'), (SELECT count(*) FROM tfai_instance)")
        version, bootstrapped = cur.fetchone()
    status = 200 if bootstrapped else 503
    return JsonResponse(
        {"status": "ok" if bootstrapped else "NOT_BOOTSTRAPPED", "postgres": version}, status=status
    )


def root(request):
    return redirect("companies" if request.user.is_authenticated else "login")


@login_required
def companies(request):
    """UI.01 company switcher: only companies with an ACTIVE own membership (RLS)."""
    rows = (
        Membership.objects.select_related("company")
        .filter(user_id=request.user.pk, status="ACTIVE")
        .order_by("company__legal_name")
    )
    return render(request, "tenancy/companies.html", {"memberships": rows})


def company_home(request, company_id):
    """UI.02 (subset): company and its members. Context set by middleware."""
    t = request.tenant
    company = Company.objects.select_related("created_by").get(pk=t.company_id)
    members = (
        Membership.objects.select_related("user")
        .filter(company_id=t.company_id)
        .order_by("status", "role", "user__email")
    )
    # RLS: Owner or creator only. token_sha256 is not readable by the runtime role.
    invitations = Invitation.objects.filter(company_id=t.company_id).defer("token_sha256").order_by("-created_at")
    return render(
        request,
        "tenancy/company_home.html",
        {
            "tenant": t,
            "company": company,
            "members": members,
            "invitations": invitations,
            "can_manage": authority.allowed(t, authority.Action.MANAGE_MEMBERSHIP),
            "roles": ["OWNER", "USER", "CPA"],
        },
    )


# ---------------------------------------------------------------------------
# B-03: company creation, invitations, membership administration.


def no_store(view):
    """C-02: token-bearing pages must not be cached by browsers or proxies.

    never_cache sets ``Cache-Control: max-age=0, no-cache, no-store,
    must-revalidate, private``; ``Pragma: no-cache`` covers HTTP/1.0 caches.
    """
    cached = never_cache(view)

    @wraps(view)
    def wrapped(request, *args, **kwargs):
        response = cached(request, *args, **kwargs)
        response["Pragma"] = "no-cache"
        return response

    return wrapped


def _error(request, err):
    return render(request, "tenancy/error.html", {"code": err.code}, status=err.http_status)


@no_store
@login_required
@require_http_methods(["GET", "POST"])
def company_new(request):
    kinds = set(Entitlement.objects.filter(user_id=request.user.pk).values_list("kind", flat=True))
    form = CreateCompanyForm(request.POST or None)
    if request.method == "POST":
        if not form.is_valid():
            return render(request, "tenancy/company_new.html", {"form": form, "kinds": kinds}, status=400)
        d = form.cleaned_data
        try:
            if d["mode"] == "SELF":
                cid = services.create_company(request.user.pk, d["legal_name"])
                return redirect("company_home", company_id=cid)
            cid, token = services.create_client_company(request.user.pk, d["legal_name"], d["owner_email"])
        except DomainError as err:
            return _error(request, err)
        return render(request, "tenancy/token_once.html",
                      {"token": token, "company_id": cid, "intended_email": d["owner_email"], "role": "OWNER"})
    return render(request, "tenancy/company_new.html", {"form": form, "kinds": kinds})


@no_store
@require_POST
def invite(request, company_id):
    form = InviteForm(request.POST)
    if not form.is_valid():
        code = "E-ROLE-INVALID" if "role" in form.errors else "E-INPUT"
        audit.record(actor_user_id=request.user.pk, action="DENY_INVITE_MEMBER",
                              subject_ref=f"company:{company_id}", company_id=request.tenant.company_id,
                              detail={"code": code})
        return _error(request, DomainError(code))
    try:
        token = services.invite_member(request.user.pk, request.tenant, form.cleaned_data["email"], form.cleaned_data["role"])
    except DomainError as err:
        return _error(request, err)
    return render(request, "tenancy/token_once.html",
                  {"token": token, "company_id": company_id, "intended_email": form.cleaned_data["email"],
                   "role": form.cleaned_data["role"]})


@require_POST
def change_membership(request, company_id, membership_id):
    action = request.POST.get("action", "")
    new_role = request.POST.get("new_role") or None
    try:
        # Authority is re-checked in the database function; the application
        # check only avoids a wasted call. Invalid roles/actions are rejected
        # by the service before the database is reached.
        services.change_membership(request.user.pk, request.tenant, membership_id, action, new_role)
    except DomainError as err:
        return _error(request, err)
    return redirect("company_home", company_id=company_id)


@no_store
@login_required
@require_http_methods(["GET", "POST"])
def accept_invitation(request):
    form = AcceptInvitationForm(request.POST or None)
    if request.method == "POST":
        if not form.is_valid():
            return _error(request, DomainError("E-INV-INVALID"))
        try:
            cid = services.accept_invitation(request.user.pk, form.cleaned_data["token"])
        except DomainError as err:
            return _error(request, err)
        return redirect("company_home", company_id=cid)
    return render(request, "tenancy/accept.html", {"form": form})
