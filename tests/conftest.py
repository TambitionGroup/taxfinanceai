"""Test harness. Runs against a real, freshly migrated PostgreSQL database
(ops/run_tests.sh). No SQLite, no mocks for database security behaviour.

Connections used:
- Django ``default``: runtime role ``tfai_app`` (what the web app uses);
- Django ``operator``: ``tfai_migrator`` (Operator CLI);
- ``super_sql``: the PostgreSQL superuser, used ONLY for test fixtures that
  have no product path in B-01..B-03 (e.g. back-dating an invitation expiry).
"""
import json
import os
import secrets
import subprocess
import uuid
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "tfai_site.settings")
os.environ["TFAI_ALLOWED_HOSTS"] = "127.0.0.1,localhost,testserver"

import django  # noqa: E402

django.setup()

import psycopg  # noqa: E402
import pytest  # noqa: E402
from django.conf import settings  # noqa: E402
from django.core.management import call_command  # noqa: E402

# Test-only: fast hasher for synthetic identities (production default unchanged).
settings.PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]

RUN = secrets.token_hex(3)  # suffix for synthetic identities in this session
# C-06: evidence run identity (set by ops/evidence_run.sh); ad-hoc runs are never valid evidence.
RUN_ID = os.environ.get("TFAI_RUN_ID") or f"adhoc-{RUN}"
SYNTHETIC_DOMAIN = "synthetic.invalid"


def _head_commit():
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=Path(__file__).resolve().parent.parent,
                              capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return None


HEAD_COMMIT = _head_commit()


def synth_email(label):
    return f"{label.lower()}-{RUN}@{SYNTHETIC_DOMAIN}"


def _dsn(user, password):
    db = settings.DATABASES["default"]
    return f"host={db['HOST']} port={db['PORT']} dbname={db['NAME']} user={user} password={password}"


def app_dsn():
    return _dsn("tfai_app", os.environ["TFAI_DB_PASSWORD"])


def migrator_dsn():
    return _dsn("tfai_migrator", os.environ["TFAI_OPERATOR_DB_PASSWORD"])


def super_dsn():
    parts = urlsplit(os.environ["TFAI_PG_SUPER_URL"])
    return urlunsplit(parts._replace(path="/" + settings.DATABASES["default"]["NAME"]))


def super_sql(sql, params=None):
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        cur = conn.execute(sql, params)
        return cur.fetchall() if cur.description else None


@pytest.fixture(scope="session")
def bootstrapped(tmp_path_factory):
    """FC-01.01 bootstrap once per test session (the database is fresh)."""
    pw = tmp_path_factory.mktemp("secrets") / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    email = synth_email("first-user")
    call_command("tfai_bootstrap", email=email, password_file=str(pw))
    return {"email": email, "password_file": str(pw)}


@pytest.fixture
def pwfile(tmp_path):
    p = tmp_path / "pw.txt"
    p.write_text(secrets.token_urlsafe(18))
    return p


# ---------------------------------------------------------------------------
# Evidence: per-test outcome keyed by MVP test assertion ID.
_RESULTS = []


def pytest_runtest_logreport(report):
    """Every call outcome, plus any setup or teardown that did not pass (C-06)."""
    if report.when == "call" or report.outcome != "passed":
        tids = []
        for name, args in getattr(report, "tid_marks", []):
            if name == "tid":
                tids.extend(args)
        # setup/teardown failure -> "error"; a skip anywhere stays "skipped" (both invalidate evidence)
        outcome = report.outcome if report.when == "call" else ("error" if report.failed else report.outcome)
        rec = {"nodeid": report.nodeid, "when": report.when, "outcome": outcome, "tids": tids,
               "duration_s": round(report.duration, 3)}
        env_opt = [args for name, args in getattr(report, "tid_marks", []) if name == "env_optional"]
        if env_opt:
            rec["env_optional"] = list(env_opt[0])
        _RESULTS.append(rec)


@pytest.hookimpl(hookwrapper=True)
def pytest_runtest_makereport(item, call):
    outcome = yield
    rep = outcome.get_result()
    rep.tid_marks = [(m.name, m.args) for m in item.iter_markers() if m.name in ("tid", "env_optional")]


@pytest.fixture(scope="session", autouse=True)
def _junit_run_id(record_testsuite_property):
    """Embed the run ID in the JUnit XML so stale or foreign files are detectable (C-06)."""
    record_testsuite_property("run_id", RUN_ID)


_COLLECTED = []


def pytest_report_header(config):
    """Run- and commit-bound banner in the test log (C-06, S01R-06)."""
    return [f"TFAI_RUN_ID={RUN_ID} COMMIT={HEAD_COMMIT}"]


def pytest_collection_finish(session):
    _COLLECTED[:] = [item.nodeid for item in session.items]


def _measure_target():
    """Measured through the runtime role on the database the tests actually use (S01R-06)."""
    try:
        with psycopg.connect(app_dsn()) as conn:
            row = conn.execute(
                "SELECT version(), current_setting('server_version_num'), inet_server_port(), "
                "current_database(), current_user").fetchone()
        keys = ("server_version", "server_version_num", "server_port", "database", "role")
        return dict(zip(keys, (str(v) if v is not None else None for v in row)))
    except (psycopg.Error, KeyError) as exc:
        return {"error": exc.__class__.__name__}


def pytest_sessionfinish(session, exitstatus):
    path = os.environ.get("TFAI_RESULTS_JSON")
    if path:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"run": RUN_ID, "commit": HEAD_COMMIT, "exitstatus": int(exitstatus),
                       "collected": _COLLECTED, "measured_target": _measure_target(), "results": _RESULTS},
                      fh, indent=1)


def new_uuid():
    return uuid.uuid4()
