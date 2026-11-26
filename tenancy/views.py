from django.contrib.auth.decorators import login_required
from django.db import connection
from django.http import JsonResponse
from django.shortcuts import redirect, render

from .models import Company, Membership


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
    company = Company.objects.get(pk=t.company_id)
    members = (
        Membership.objects.select_related("user")
        .filter(company_id=t.company_id)
        .order_by("status", "role", "user__email")
    )
    return render(request, "tenancy/company_home.html", {"tenant": t, "company": company, "members": members})
