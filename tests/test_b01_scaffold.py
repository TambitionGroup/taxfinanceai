"""B-01: scaffold, operator bootstrap, admin guard, localhost binding."""
from pathlib import Path

import psycopg
import pytest
from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.management import CommandError, call_command
from django.db import IntegrityError, connection, connections, transaction
from django.test import Client, override_settings

from tenancy import checks

from .conftest import app_dsn, synth_email

REPO = Path(__file__).resolve().parent.parent


@pytest.mark.tid("T12-01.1")
def test_smoke_boot_and_health(bootstrapped):
    resp = Client().get("/healthz")
    assert resp.status_code == 200
    body = resp.json()
    assert body["status"] == "ok"
    assert body["postgres"].startswith("17."), body
    assert Client().get("/accounts/login/").status_code == 200


@pytest.mark.tid("T12-01.1")
def test_runtime_connects_as_unprivileged_app_role(bootstrapped):
    with connection.cursor() as cur:
        cur.execute(
            "SELECT current_user, r.rolsuper, r.rolbypassrls, r.rolcreaterole, r.rolcreatedb "
            "FROM pg_roles r WHERE r.rolname = current_user"
        )
        assert cur.fetchone() == ("tfai_app", False, False, False, False)


@pytest.mark.tid("T12-01.1")
def test_bootstrap_refuses_second_run(bootstrapped, pwfile):
    with pytest.raises(CommandError, match="E-BOOT-EXISTS"):
        call_command("tfai_bootstrap", email=synth_email("second-boot"), password_file=str(pwfile))


@pytest.mark.tid("T01-12")
def test_operator_has_no_web_login_and_no_staff_users(bootstrapped):
    User = get_user_model()
    c = Client()
    for username in ("operator", "tfai_migrator", "postgres", "admin"):
        resp = c.post("/accounts/login/", {"username": username, "password": "irrelevant-password"})
        assert resp.status_code == 200 and "_auth_user_id" not in c.session
    assert User.objects.using("operator").filter(is_staff=True).count() == 0
    assert User.objects.using("operator").filter(is_superuser=True).count() == 0
    first = User.objects.using("operator").get(username=bootstrapped["email"])
    assert not first.is_staff and not first.is_superuser


@pytest.mark.tid("T01-12")
def test_staff_or_superuser_cannot_be_stored(bootstrapped):
    User = get_user_model()
    for flags in ({"is_staff": True}, {"is_superuser": True}):
        with pytest.raises(IntegrityError, match="tfai_auth_user_no_staff"):
            with transaction.atomic(using="operator"):
                User.objects.db_manager("operator").create_user(
                    username=synth_email("staff"), email=synth_email("staff"), password="x" * 16, **flags
                )


@pytest.mark.tid("T01-12")
def test_runtime_cannot_create_accounts(bootstrapped):
    with psycopg.connect(app_dsn()) as conn:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute(
                "INSERT INTO auth_user (password, is_superuser, username, first_name, last_name, email, is_staff, is_active, date_joined)"
                " VALUES ('x', false, 'selfreg', '', '', 'selfreg@synthetic.invalid', false, true, now())"
            )


@pytest.mark.tid("T01-12")
def test_admin_routes_absent(bootstrapped):
    assert "django.contrib.admin" not in settings.INSTALLED_APPS
    c = Client()
    for path in ("/admin/", "/admin/login/", "/admin/tenancy/company/", "/admin/auth/user/"):
        assert c.get(path).status_code == 404


@pytest.mark.tid("T01-23")
def test_localhost_only_system_check():
    assert checks.localhost_only(None) == []
    with override_settings(ALLOWED_HOSTS=["127.0.0.1", "tfai.example.com"]):
        ids = [e.id for e in checks.localhost_only(None)]
    assert ids == ["tfai.E001"]
    with override_settings(ALLOWED_HOSTS=["*"]):
        assert [e.id for e in checks.localhost_only(None)] == ["tfai.E001"]


@pytest.mark.tid("T01-23")
def test_compose_publishes_loopback_only():
    text = (REPO / "compose.yaml").read_text()
    published = [line.strip() for line in text.splitlines() if line.strip().startswith('- "') and ":" in line]
    assert published, "compose.yaml publishes no ports"
    assert all(p.startswith('- "127.0.0.1:') for p in published), published


@pytest.mark.tid("T12-01.1")
def test_runtime_role_can_run_startup_migration_check(bootstrapped):
    """DEV-D02 regression: runserver calls check_migrations() as the runtime role."""
    from django.db.migrations.executor import MigrationExecutor

    executor = MigrationExecutor(connection)
    assert executor.migration_plan(executor.loader.graph.leaf_nodes()) == []
    with psycopg.connect(app_dsn()) as conn:  # still no write access
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("DELETE FROM django_migrations")
