"""C-03 / T12-07, T12-08, T12-12: runtime configuration guard (QA-S01-004; FSD 0.3 FC-10.09).

The guard is invoked explicitly at every runtime entry point (WSGI application
load and ``manage.py runserver``), never left to automatic management-command
checks. These tests start the real entry points in subprocesses and never run
``manage.py check``.
"""
import os
import re
import secrets
import socket
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

import pytest
from django.conf import settings
from psycopg import sql as psql

from .conftest import super_sql

ROOT = Path(__file__).resolve().parent.parent
OPERATOR_VARS = ("TFAI_OPERATOR_DB_USER", "TFAI_OPERATOR_DB_PASSWORD")


def runtime_env(user="tfai_app", password=None, operator=False):
    env = {k: v for k, v in os.environ.items() if k not in OPERATOR_VARS and k != "TFAI_PG_SUPER_URL"}
    env.update(DJANGO_SETTINGS_MODULE="tfai_site.settings", TFAI_DB_USER=user,
               TFAI_DB_PASSWORD=password if password is not None else os.environ["TFAI_DB_PASSWORD"])
    if operator:
        env.update(TFAI_OPERATOR_DB_USER="tfai_migrator", TFAI_OPERATOR_DB_PASSWORD=os.environ["TFAI_OPERATOR_DB_PASSWORD"])
    return env


def load_wsgi(env):
    return subprocess.run([sys.executable, "-c", "import tfai_site.wsgi; print('WSGI_LOADED')"],
                          cwd=ROOT, env=env, capture_output=True, text=True, timeout=60)


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def start_runserver(env):
    """runserver must refuse before binding; a server that starts is a failure."""
    proc = subprocess.Popen([sys.executable, "manage.py", "runserver", f"127.0.0.1:{free_port()}", "--noreload"],
                            cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        out, _ = proc.communicate(timeout=30)
    except subprocess.TimeoutExpired:
        proc.kill()
        out, _ = proc.communicate()
        pytest.fail("runserver started instead of refusing:\n" + out[-2000:])
    return proc.returncode, out


@pytest.fixture(scope="module")
def privileged_roles():
    """Synthetic privileged runtime candidates on the disposable test cluster."""
    db = settings.DATABASES["default"]["NAME"]
    pw = secrets.token_urlsafe(18)
    roles = {"svc_member": "tfai_test_svcmember", "bypass": "tfai_test_bypassrls"}
    lit = psql.Literal(pw)  # DDL takes no bind parameters
    super_sql(psql.SQL("CREATE ROLE {} LOGIN PASSWORD {}").format(psql.Identifier(roles["svc_member"]), lit))
    super_sql(f"GRANT tfai_svc TO {roles['svc_member']}")
    super_sql(psql.SQL("CREATE ROLE {} LOGIN BYPASSRLS PASSWORD {}").format(psql.Identifier(roles["bypass"]), lit))
    for r in roles.values():
        super_sql(f'GRANT CONNECT ON DATABASE "{db}" TO {r}')
    yield roles, pw
    for r in roles.values():
        super_sql(f'REVOKE CONNECT ON DATABASE "{db}" FROM {r}')
        super_sql(f"DROP ROLE {r}")


@pytest.mark.tid("T12-07", "T12-12")
def test_wsgi_load_refused_when_operator_variables_present():
    res = load_wsgi(runtime_env(operator=True))
    assert res.returncode != 0 and "WSGI_LOADED" not in res.stdout
    assert "tfai.E003" in res.stderr


@pytest.mark.tid("T12-07", "T12-12")
def test_runserver_refused_when_operator_variables_present():
    code, out = start_runserver(runtime_env(operator=True))
    assert code != 0 and "tfai.E003" in out


@pytest.mark.tid("T12-08")
def test_wsgi_load_succeeds_for_unprivileged_runtime_role():
    res = load_wsgi(runtime_env())
    assert res.returncode == 0 and "WSGI_LOADED" in res.stdout, res.stderr[-2000:]


@pytest.mark.tid("T12-08", "T12-12")
def test_privileged_runtime_roles_are_refused_at_every_entry_point(privileged_roles):
    roles, pw = privileged_roles
    sup = urlsplit(os.environ["TFAI_PG_SUPER_URL"])
    candidates = {
        "tfai_migrator": runtime_env("tfai_migrator", os.environ["TFAI_OPERATOR_DB_PASSWORD"]),
        "superuser": runtime_env(sup.username, sup.password),
        "member of tfai_svc": runtime_env(roles["svc_member"], pw),
        "BYPASSRLS": runtime_env(roles["bypass"], pw),
    }
    for label, env in candidates.items():
        res = load_wsgi(env)
        assert res.returncode != 0 and "tfai.E004" in res.stderr, (label, res.stderr[-1500:])
        code, out = start_runserver(env)
        assert code != 0 and "tfai.E004" in out, (label, out[-1500:])


@pytest.mark.tid("T12-12")
def test_guard_is_invoked_explicitly_not_via_registered_checks():
    from django.core.checks.registry import registry

    from tenancy import runtime_guard

    registered = {getattr(c, "__name__", "") for c in registry.get_checks(include_deployment_checks=True)}
    assert not registered & {"runtime_checks", "operator_env_errors", "privileged_role_errors"}
    assert re.search(r"enforce_runtime_guard\(\)", (ROOT / "tfai_site" / "wsgi.py").read_text())
    from django.core.management import load_command_class

    cmd = load_command_class("tenancy", "runserver")
    assert cmd.__class__.__module__ == "tenancy.management.commands.runserver"
    assert callable(runtime_guard.enforce_runtime_guard)


# ---------------------------------------------------------------- Compose and env-file split
def _compose_services():
    """Minimal reader for compose.yaml's two-level service structure (no YAML dependency)."""
    services, svc, key = {}, None, None
    in_services = False
    for raw in (ROOT / "compose.yaml").read_text().splitlines():
        line = raw.split(" #")[0].rstrip()
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        text = line.strip()
        if indent == 0:
            in_services = text == "services:"
            continue
        if not in_services:
            continue
        if indent == 2:
            svc = services.setdefault(text.rstrip(":"), {})
        elif indent == 4:
            k, _, v = text.partition(":")
            key = k.strip()
            svc[key] = v.strip() if v.strip() else []
        elif indent >= 6 and text.startswith("- "):
            svc[key].append(text[2:].strip().strip('"'))
        elif indent >= 6:
            if isinstance(svc[key], list):
                svc[key] = {}
            k, _, v = text.partition(":")
            svc[key][k.strip()] = v.strip()
    return services


@pytest.mark.tid("T12-07")
def test_compose_runtime_service_gets_runtime_variables_only():
    s = _compose_services()
    app, op = s["app"], s["operator"]
    assert app["env_file"] in (".env.app", [".env.app"])
    assert ".env.operator" not in str(app)
    assert ".env.operator" in str(op["env_file"])
    assert "ports" not in op  # operator one-off service publishes nothing
    assert op.get("profiles") == ["operator"]  # never started by a plain `docker compose up`
    assert all(p.startswith("127.0.0.1:") for svc in s.values() for p in svc.get("ports", []))
    app_env = (ROOT / ".env.app.example").read_text()
    op_env = (ROOT / ".env.operator.example").read_text()
    assert not any(v in app_env for v in OPERATOR_VARS)
    assert all(v in op_env for v in OPERATOR_VARS)
    assert not (ROOT / ".env.example").exists()  # the combined file is retired
