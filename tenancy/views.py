from django.db import connection
from django.http import JsonResponse
from django.shortcuts import redirect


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
