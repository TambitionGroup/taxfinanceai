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

from tests import netguard  # noqa: E402

netguard.install()  # B-11: outbound-network failure mock for the whole session, before product code loads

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


def super_bound_sql(company, sql, params=None, paths=("VERIFIER",)):
    """Test databases only (REV-023 H2I-B03): a superuser statement on a custody table, inside an Operator operation
    of ``company`` bound to the statement's transaction (a custody commit outside one is refused), so the test
    reaches the table's other rules."""
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        o = conn.execute("SELECT tfai_op_operation_open(%s::jsonb)", [json.dumps(
            {"paths": list(paths), "company_id": str(company), "google_account": TEST_DRIVE_ACCOUNT,
             "client_projects": {"reader": TEST_PROJECTS[0], "writer": TEST_PROJECTS[1]}})]).fetchone()[0]
        with conn.transaction():
            conn.execute("SELECT tfai_op_operation_bind(%s::jsonb)", [json.dumps({"operation_id": o["operation_id"]})])
            cur = conn.execute(sql, params)
            return cur.fetchall() if cur.description else None


def set_data_class(dsn, value):
    """Test databases only (H-2 I-5): the data class is switched by the superuser with triggers suspended. Every
    functional test needs verified synthetic sources in ordinary companies, which the §4.2 data-class gate allows
    only in class REAL; the gate itself is tested by switching back to SYNTHETIC. In a deployed instance the class
    becomes REAL only through tfai_real_data_admit (the database refuses any other change)."""
    with psycopg.connect(dsn, autocommit=True) as conn:
        with conn.transaction():
            conn.execute("SET LOCAL session_replication_role = replica")
            conn.execute("UPDATE tfai_instance SET data_class = %s WHERE id = 1", [value])


# The synthetic compliance configuration of the test databases (REV-022 H2I-B03): every custody path needs a
# PERMITTED decision whose account and OAuth client projects are the configured ones (the fake Drive's account).
TEST_DRIVE_ACCOUNT = "owner@synthetic.invalid"
TEST_CHANNEL_KEY = "5e" * 32  # synthetic; REV-024 H2I-B07 (deployed instances: tfai_channel_key, runbook §3)


def call_bound(b, tool, cred, inp=None, client_id=None):
    """The Worker's bound MCP call (tfai_api_call_bound with its grant proof; REV-024 H2I-B07) as tfai_app."""
    client = cred.get("client_id", "claude-client") if client_id is None else client_id
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute("SELECT tfai_api_call_bound(%s::jsonb, %s, %s::jsonb, %s::jsonb, %s::jsonb)",
                            [json.dumps(b), tool, json.dumps(cred), json.dumps(inp or {}, default=str),
                             json.dumps(mcp_proof(cred, tool, client))]).fetchone()[0]


def mcp_proof(cred, tool, client_id="claude-client"):
    """The Worker's grant proof for one bound MCP call (REV-024 H2I-B07), computed as worker/src/db.js does."""
    import hashlib
    import hmac
    import time
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        uid = conn.execute("SELECT instance_uid::text FROM tfai_instance WHERE id = 1").fetchone()[0]
    ts, nonce = int(time.time()), secrets.token_hex(16)
    msg = "|".join(["TFAI-MCP-1", uid, client_id, str(cred["user_id"]), str(cred["connection_id"]).lower(), tool,
                    str(ts), nonce])
    return {"client_id": client_id, "ts": ts, "nonce": nonce,
            "mac": hmac.new(bytes.fromhex(TEST_CHANNEL_KEY), msg.encode(), hashlib.sha256).hexdigest()}
TEST_PROJECTS = ["tfai-synthetic-reader", "tfai-synthetic-writer"]


def record_test_compliance(dsn):
    """Test databases only: a PERMITTED decision for every path, recorded by the superuser for the first user
    (deployed instances record it with tfai_compliance_decide, runbook §8.3)."""
    paths = {p: "PERMITTED" for p in ("AI_DRIVE_CONNECTOR", "OPERATOR_COPY", "VERIFIER", "EXPORT_WRITER", "DATABASE_RETENTION",
                                      "INDEPENDENT_BACKUP", "DISCONNECTION_HANDLING", "AGENT_INTAKE")}
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("INSERT INTO tfai_compliance_event (kind, decided_by_id, paths, google_account, cloud_project_ids, "
                     "reason) SELECT 'DECIDE', min(id), %s::jsonb, %s, %s::jsonb, 'synthetic test configuration' "
                     "FROM auth_user", [json.dumps(paths), TEST_DRIVE_ACCOUNT, json.dumps(TEST_PROJECTS)])


def test_client_files(directory):
    """OAuth client files naming the test projects (read locally for the compliance configuration check)."""
    for var, project in (("TFAI_DRIVE_CLIENT_FILE", TEST_PROJECTS[0]), ("TFAI_DRIVE_WRITER_CLIENT_FILE", TEST_PROJECTS[1])):
        f = Path(directory) / f"{var}.json"
        f.write_text(json.dumps({"installed": {"project_id": project, "client_id": "synthetic"}}))
        os.environ.setdefault(var, str(f))
    os.environ.setdefault("TFAI_DRIVE_ACCOUNT", TEST_DRIVE_ACCOUNT)  # the account of the synthetic decision


test_client_files.__test__ = False


def psql_spy(directory):
    """A ``psql`` that records its arguments, then runs the real one: (directory to put first on PATH, record file).
    Each call is its arguments, one per line, then a line ``--END--``. Used to show that no password reaches a
    command line, where every local user can read it."""
    import shutil
    real = shutil.which("psql")
    assert real, "psql is not on PATH"
    d, log = Path(directory) / "psql_spy", Path(directory) / "psql_argv.log"
    d.mkdir(exist_ok=True)
    (d / "psql").write_text(f"#!/usr/bin/env bash\nprintf '%s\\n' \"$@\" --END-- >> '{log}'\nexec '{real}' \"$@\"\n")
    (d / "psql").chmod(0o755)
    return str(d), log


# The world of the tests that are about what follows: a bank or card line counts as confirmed as soon as its statement is taken
# in, with the mark "accepted before the confirmation was introduced". The confirmation itself (OD-161) has its own tests in
# tests/test_ledger_book.py and tests/test_statement_batch.py, without this. The trigger names no column, so the way back to an
# older schema stays free; the guards against this mark are passed over in this one test function only.
ACCEPT_LINES = (
    "CREATE SCHEMA IF NOT EXISTS tfai_test",
    "CREATE OR REPLACE FUNCTION tfai_test.accept_line() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp "
    "SET session_replication_role = replica AS $f$ DECLARE v integer := (to_jsonb(NEW) ->> 'version_no')::integer; h uuid; BEGIN "
    "IF v IS NULL OR to_regclass('public.tfai_line_confirmation') IS NULL OR NEW.duplicate_of_id IS NOT NULL THEN RETURN NULL; END IF; "
    "IF EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = NEW.company_id AND i.line_id = NEW.id AND i.line_version = v) THEN RETURN NULL; END IF; "
    "INSERT INTO public.tfai_line_confirmation (company_id, basis, statements, lines, shown, confirmed_at) VALUES (NEW.company_id, 'BEFORE', 1, 1, '[]', public.tfai_clock()) RETURNING id INTO h; "
    "INSERT INTO public.tfai_line_confirmation_item (company_id, line_id, line_version, confirmation_id, class, class_version) VALUES (NEW.company_id, NEW.id, v, h, 'UNRESOLVED', 0); "
    "RETURN NULL; END $f$",
    "CREATE OR REPLACE TRIGGER tfai_test_accept_line AFTER INSERT OR UPDATE ON public.tfai_txn_line FOR EACH ROW EXECUTE FUNCTION tfai_test.accept_line()",
    "GRANT USAGE ON SCHEMA tfai_test TO PUBLIC")


@pytest.fixture(scope="session")
def bootstrapped(tmp_path_factory):
    """FC-01.01 bootstrap once per test session (the database is fresh)."""
    pw = tmp_path_factory.mktemp("secrets") / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    email = synth_email("first-user")
    call_command("tfai_bootstrap", email=email, password_file=str(pw))
    set_data_class(super_dsn(), "REAL")
    record_test_compliance(super_dsn())
    test_client_files(tmp_path_factory.mktemp("oauth-clients"))
    # REV-024 H2I-B07: the Worker's channel key of the test databases (the Worker tests get it as TFAI_CHANNEL_KEY)
    os.environ.setdefault("TFAI_CHANNEL_KEY", TEST_CHANNEL_KEY)
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
        conn.execute("SELECT tfai_op_channel_key_set(%s::jsonb)", [json.dumps({"key_hex": TEST_CHANNEL_KEY})])
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        for q in ACCEPT_LINES:
            conn.execute(q)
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
        tids, reqs = [], []
        for name, args in getattr(report, "tid_marks", []):
            if name == "tid":
                tids.extend(args)
            elif name == "req":
                reqs.extend(args)
        # setup/teardown failure -> "error"; a skip anywhere stays "skipped" (both invalidate evidence)
        outcome = report.outcome if report.when == "call" else ("error" if report.failed else report.outcome)
        rec = {"nodeid": report.nodeid, "when": report.when, "outcome": outcome, "tids": tids,
               "duration_s": round(report.duration, 3)}
        if reqs:
            rec["reqs"] = reqs  # R1 requirement IDs (WP-00); the R0 TEST 0.3 derivation reads only tids
        env_opt = [args for name, args in getattr(report, "tid_marks", []) if name == "env_optional"]
        if env_opt:
            rec["env_optional"] = list(env_opt[0])
        _RESULTS.append(rec)


@pytest.hookimpl(hookwrapper=True)
def pytest_runtest_makereport(item, call):
    outcome = yield
    rep = outcome.get_result()
    rep.tid_marks = [(m.name, m.args) for m in item.iter_markers() if m.name in ("tid", "req", "env_optional")]


@pytest.fixture(autouse=True)
def _no_outbound_network():
    """B-11: a test during which any outbound connection was attempted fails (T02-08, T04-14)."""
    before = len(netguard.real_attempts())
    yield
    new = netguard.real_attempts()[before:]
    assert not new, f"outbound network attempted: {new}"


@pytest.fixture(scope="session", autouse=True)
def _junit_run_id(record_testsuite_property):
    """Embed the run ID in the JUnit XML so stale or foreign files are detectable (C-06)."""
    record_testsuite_property("run_id", RUN_ID)
    record_testsuite_property("commit", HEAD_COMMIT or "")


_COLLECTED = []


def pytest_report_header(config):
    """Run- and commit-bound banner in the test log (C-06, S01R-06)."""
    return [f"TFAI_RUN_ID={RUN_ID} COMMIT={HEAD_COMMIT}"]


def _marks(item):
    tids, env_opt = [], []
    for m in item.iter_markers():
        if m.name == "tid":
            tids.extend(m.args)
        elif m.name == "env_optional":
            env_opt.extend(m.args)
    return tids, env_opt


def pytest_collection_finish(session):
    _COLLECTED[:] = [item.nodeid for item in session.items]
    path = os.environ.get("TFAI_COLLECT_INVENTORY")  # independent pre-run inventory (ops/evidence_run.sh)
    if path:
        items = []
        for item in session.items:
            tids, env_opt = _marks(item)
            items.append({"nodeid": item.nodeid, "tids": tids, "env_optional": env_opt})
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"run": RUN_ID, "commit": HEAD_COMMIT, "items": items}, fh, indent=1)


def _invocation(config):
    """Execution scope of this session (S01R-06): FULL only without paths, -k, -m or deselection."""
    from_testpaths = config.args_source == pytest.Config.ArgsSource.TESTPATHS
    opt = config.option
    inv = {"args": list(config.invocation_params.args), "paths": [] if from_testpaths else list(config.args),
           "keyword": getattr(opt, "keyword", "") or "", "markexpr": getattr(opt, "markexpr", "") or "",
           "deselect": list(getattr(opt, "deselect", None) or []), "lf": bool(getattr(opt, "lf", False)),
           "exitfirst": bool(getattr(opt, "maxfail", 0))}
    inv["scope"] = "FULL" if not (inv["paths"] or inv["keyword"] or inv["markexpr"] or inv["deselect"] or inv["lf"]
                                  or inv["exitfirst"]) else "TARGETED"
    return inv


def _measure_target():
    """Measured through the runtime role on the database the tests actually use (S01R-06)."""
    try:
        with psycopg.connect(app_dsn()) as conn:
            row = conn.execute(
                "SELECT version(), current_setting('server_version_num'), inet_server_port(), "
                "current_database(), current_user").fetchone()
        keys = ("server_version", "server_version_num", "server_port", "database", "role")
        target = dict(zip(keys, (str(v) if v is not None else None for v in row)))
        with psycopg.connect(super_dsn()) as conn:  # cluster identity of the database actually tested
            sysid, db = conn.execute("SELECT system_identifier, current_database() FROM pg_control_system()").fetchone()
        target["system_identifier"] = str(sysid)
        if db != target["database"]:
            target["error"] = "superuser and runtime connections reached different databases"
        return target
    except (psycopg.Error, KeyError) as exc:
        return {"error": exc.__class__.__name__}


def pytest_sessionfinish(session, exitstatus):
    path = os.environ.get("TFAI_RESULTS_JSON")
    if path:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"run": RUN_ID, "commit": HEAD_COMMIT, "exitstatus": int(exitstatus),
                       "invocation": _invocation(session.config), "collected": _COLLECTED,
                       "measured_target": _measure_target(), "results": _RESULTS,
                       "outbound_attempts": netguard.real_attempts()},
                      fh, indent=1)


def new_uuid():
    return uuid.uuid4()


# B-19: the isolated backup/restore world is shared by its two test modules (built once, on demand).
from tests.b19_world import b19  # noqa: E402,F401
