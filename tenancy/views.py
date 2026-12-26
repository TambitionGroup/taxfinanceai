from functools import wraps

from django.contrib.auth.decorators import login_required
from django.db import connection
from django.http import JsonResponse
from django.shortcuts import redirect, render
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_http_methods

from . import services
from .errors import DomainError
from .forms import CreateCompanyForm
from .models import Company, Entitlement, Membership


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
    """UI.02 (subset): the company. Context set by middleware. FU-35: memberships are an internal company-access
    binding and are never shown as members."""
    t = request.tenant
    company = Company.objects.select_related("created_by").get(pk=t.company_id)
    return render(request, "tenancy/company_home.html", {"tenant": t, "company": company})


# ---------------------------------------------------------------------------
# B-03: company creation (FU-35: no client companies, invitations or membership administration).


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
    kinds = set(Entitlement.objects.filter(user_id=request.user.pk, valid_until__isnull=True).values_list(
        "kind", flat=True))
    form = CreateCompanyForm(request.POST or None)
    if request.method == "POST":
        if not form.is_valid():
            return render(request, "tenancy/company_new.html", {"form": form, "kinds": kinds}, status=400)
        try:
            cid = services.create_company(request.user.pk, form.cleaned_data["legal_name"])
        except DomainError as err:
            return _error(request, err)
        return redirect("company_home", company_id=cid)
    return render(request, "tenancy/company_new.html", {"form": form, "kinds": kinds})
