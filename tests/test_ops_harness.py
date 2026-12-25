"""C-04, C-05, C-06: test and install harness safety, smoke cleanup, run-bound evidence.

T12-09 (FSD 0.3 FC-10.11; QA-S01-003), T12-10 (QA-S01-008), T12-11 (FC-10.12; QA-S01-009).
These tests run the real ops scripts against the disposable test cluster and
compare a catalog snapshot before and after every refusal.
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

import pytest

from .conftest import super_sql

ROOT = Path(__file__).resolve().parent.parent
MARKER_PREFIX = "TFAI_DISPOSABLE_TEST_CLUSTER:"
HARNESS_LOCK_KEY = 727274
sys.path.insert(0, str(ROOT / "tools"))
import validate_run  # noqa: E402


def catalog_snapshot():
    roles = super_sql(
        "SELECT rolname, rolsuper, rolinherit, rolcreaterole, rolcreatedb, rolcanlogin, rolreplication, rolbypassrls "
        "FROM pg_roles WHERE rolname LIKE 'tfai%' ORDER BY rolname")
    members = super_sql(
        "SELECT r.rolname, m.rolname, a.inherit_option, a.set_option FROM pg_auth_members a "
        "JOIN pg_roles r ON r.oid = a.roleid JOIN pg_roles m ON m.oid = a.member "
        "WHERE r.rolname LIKE 'tfai%' OR m.rolname LIKE 'tfai%' ORDER BY 1, 2")
    dbs = super_sql("SELECT datname, pg_get_userbyid(datdba) FROM pg_database ORDER BY 1")
    return roles, members, dbs


def marker():
    return super_sql("SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = 'postgres'")[0][0]


def cluster_marker():
    return MARKER_PREFIX + str(super_sql("SELECT system_identifier FROM pg_control_system()")[0][0])


def set_marker(value):
    from psycopg import sql as psql
    super_sql(psql.SQL("COMMENT ON DATABASE postgres IS {}").format(psql.Literal(value)))


def assert_run_holds_harness_lock():
    held = super_sql("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND objid = %s AND granted",
                     [HARNESS_LOCK_KEY])[0][0]
    assert held == 1, "the suite must run under ops/run_tests.sh, which holds the harness lock"


def run_script(script, db_name, *args, extra_env=None, timeout=120):
    env = dict(os.environ, TFAI_DB_NAME=db_name)
    env.pop("TFAI_RESULTS_JSON", None)
    env.update(extra_env or {})
    return subprocess.run([str(ROOT / "ops" / script), *args], cwd=ROOT, env=env, capture_output=True, text=True,
                          timeout=timeout)


# ---------------------------------------------------------------- T12-09 (C-04)
@pytest.mark.tid("T12-09")
def test_harness_refuses_unmarked_cluster_before_any_change(bootstrapped):
    assert marker() == cluster_marker(), "test cluster must carry its identity-bound disposable marker"
    super_sql("COMMENT ON DATABASE postgres IS NULL")
    try:
        before = catalog_snapshot()
        for script in ("run_tests.sh", "smoke_fresh_install.sh"):
            res = run_script(script, "tfai_test_probe", *(["--collect-only", "-q"] if script == "run_tests.sh" else []))
            assert res.returncode != 0, (script, res.stdout[-500:])
            assert "E-HARNESS-MARKER" in res.stderr, (script, res.stderr[-500:])
            assert catalog_snapshot() == before, script
    finally:
        set_marker(cluster_marker())


@pytest.mark.tid("T12-09")
@pytest.mark.parametrize("db_name", ["tfai", "tfai_smoke", "postgres", "tfai_test", "tfai_testx", "TFAI_TEST_X",
                                     "tfai_test_a;drop", "tfai_test_" + "x" * 41])
def test_harness_refuses_database_without_test_prefix(bootstrapped, db_name):
    before = catalog_snapshot()
    for script in ("run_tests.sh", "smoke_fresh_install.sh"):
        res = run_script(script, db_name, *(["--collect-only", "-q"] if script == "run_tests.sh" else []))
        assert res.returncode != 0 and "E-HARNESS-NAME" in res.stderr, (script, db_name, res.stderr[-500:])
        assert catalog_snapshot() == before, (script, db_name)


def _refused_without_change(code, env=None, db="tfai_test_probe", under_lock=False):
    """Both destructive entry points refuse and the catalog is unchanged. Checks that run under the
    harness lock (inventory, dependencies) are reached only by a run that gets the lock; inside this
    suite the running harness holds it, so those scripts refuse E-HARNESS-BUSY first and the specific
    check is asserted directly through the guard library."""
    before = catalog_snapshot()
    for script in ("run_tests.sh", "smoke_fresh_install.sh"):
        res = run_script(script, db, *(["--collect-only", "-q"] if script == "run_tests.sh" else []), extra_env=env)
        expected = ("E-HARNESS-BUSY", code) if under_lock else (code,)
        assert res.returncode != 0 and any(c in res.stderr for c in expected), (script, code, res.stderr[-600:])
        assert catalog_snapshot() == before, (script, code)
    if under_lock:
        res = subprocess.run(["bash", "-c", "set -e; source ops/test_cluster_guard.sh; tfai_check_inventory"], cwd=ROOT,
                             env=dict(os.environ, **(env or {})), capture_output=True, text=True, timeout=60)
        assert res.returncode != 0 and code in res.stderr, res.stderr[-600:]
        assert catalog_snapshot() == before


@pytest.mark.tid("T12-09")
def test_harness_refuses_stale_marker_from_another_cluster(bootstrapped):
    set_marker(MARKER_PREFIX + "6999999999999999999")
    try:
        _refused_without_change("E-HARNESS-MARKER")
    finally:
        set_marker(cluster_marker())


@pytest.mark.tid("T12-09")
def test_harness_refuses_non_test_database_added_after_marking(bootstrapped):
    super_sql("CREATE DATABASE tfai_foreign_probe")
    try:
        _refused_without_change("E-HARNESS-INVENTORY", under_lock=True)
    finally:
        super_sql("DROP DATABASE tfai_foreign_probe")


@pytest.mark.tid("T12-09")
def test_harness_refuses_foreign_role_on_the_cluster(bootstrapped):
    super_sql("CREATE ROLE someone_else NOLOGIN")
    try:
        _refused_without_change("E-HARNESS-INVENTORY", under_lock=True)
    finally:
        super_sql("DROP ROLE someone_else")


@pytest.mark.tid("T12-09")
def test_harness_refuses_product_role_dependency_outside_test_databases(bootstrapped):
    super_sql("GRANT CONNECT ON DATABASE postgres TO tfai_app")
    try:
        _refused_without_change("E-HARNESS-DEPENDENCY", under_lock=True)
    finally:
        super_sql("REVOKE CONNECT ON DATABASE postgres FROM tfai_app")


@pytest.mark.tid("T12-09")
def test_harness_refuses_endpoint_mismatch(bootstrapped):
    _refused_without_change("E-HARNESS-ENDPOINT", env={"TFAI_DB_PORT": str(int(os.environ["TFAI_DB_PORT"]) + 1)})


def _super_url(path="/postgres", query=""):
    u = os.environ["TFAI_PG_SUPER_URL"]
    base = u[: u.rindex("/")]
    return base + path + query


@pytest.mark.tid("T12-09")
@pytest.mark.parametrize("url_change", [
    {"path": "/template1"},              # another database: advisory locks would not collide
    {"path": "/tfai_test_main"},
    {"query": "?host=192.0.2.1"},        # libpq parameter overriding the endpoint
    {"query": "?port=1"},
    {"query": "?hostaddr=127.0.0.2"},
    {"query": "?service=other"},
])
def test_harness_refuses_non_canonical_or_overridden_superuser_url(bootstrapped, url_change):
    _refused_without_change("E-HARNESS-ENDPOINT", env={"TFAI_PG_SUPER_URL": _super_url(**url_change)})


@pytest.mark.tid("T12-09")
def test_harness_refuses_url_without_explicit_port(bootstrapped):
    u = _super_url()
    no_port = u.replace(f":{os.environ['TFAI_DB_PORT']}/", "/")
    _refused_without_change("E-HARNESS-ENDPOINT", env={"TFAI_PG_SUPER_URL": no_port})


@pytest.mark.tid("T12-09")
@pytest.mark.parametrize("var, value", [("PGHOSTADDR", "127.0.0.2"), ("PGSERVICE", "other"), ("PGHOST", "192.0.2.1"),
                                        ("PGPORT", "1"), ("PGOPTIONS", "-c search_path=x"), ("PGDATABASE", "template1")])
def test_harness_refuses_libpq_environment_overrides(bootstrapped, var, value):
    _refused_without_change("E-HARNESS-ENDPOINT", env={var: value})


@pytest.mark.tid("T12-09")
def test_reset_refuses_when_the_lock_holder_is_not_this_run(bootstrapped):
    """A destructive step re-checks, immediately before acting, that its own lock session still holds the lock."""
    before = catalog_snapshot()
    body = ("set -euo pipefail\nsource ops/test_cluster_guard.sh\n"
            "tfai_require_disposable tfai_test_main\n"
            "TFAI_HARNESS_LOCK_PID=2147483000\n"  # a backend that does not hold the lock
            "tfai_reset_cluster\n")
    env = dict(os.environ, TFAI_DB_NAME="tfai_test_main")
    res = subprocess.run(["bash", "-c", body], cwd=ROOT, env=env, capture_output=True, text=True, timeout=60)
    assert res.returncode != 0 and "E-HARNESS-BUSY" in res.stderr and "lock" in res.stderr, res.stderr[-500:]
    assert catalog_snapshot() == before


@pytest.mark.tid("T12-09")
def test_concurrent_reset_is_refused_while_a_run_holds_the_cluster(bootstrapped):
    assert_run_holds_harness_lock()
    before = catalog_snapshot()
    res = run_script("test_cluster_reset.sh", "tfai_test_main", "tfai_test_main")
    assert res.returncode != 0 and "E-HARNESS-BUSY" in res.stderr, res.stderr[-600:]
    assert catalog_snapshot() == before


@pytest.mark.tid("T12-09")
def test_harness_has_no_adopt_or_override_flag():
    for script in ("run_tests.sh", "smoke_fresh_install.sh", "test_cluster_guard.sh", "install_local.sh"):
        text = (ROOT / "ops" / script).read_text().upper()
        for word in ("ADOPT", "OVERRIDE", "SKIP_MARKER", "ALLOW_NON"):
            assert word not in text, (script, word)


@pytest.mark.tid("T12-09")
def test_install_bootstrap_never_alters_an_existing_role(bootstrapped):
    super_sql("ALTER ROLE tfai_app CREATEDB")  # pre-existing role that differs from the contract
    try:
        before = catalog_snapshot()
        res = run_script("install_local.sh", "tfai_test_probe_c")
        assert res.returncode != 0 and "E-ROLE-CONTRACT" in (res.stdout + res.stderr), res.stderr[-800:]
        after = catalog_snapshot()
        assert after == before  # not altered back, no database created
        assert ("tfai_test_probe_c",) not in [(d,) for d, _ in after[2]]
    finally:
        super_sql("ALTER ROLE tfai_app NOCREATEDB")


@pytest.mark.tid("T12-09")
def test_install_bootstrap_refuses_role_membership_differing_from_contract(bootstrapped):
    super_sql("REVOKE tfai_svc FROM tfai_migrator")
    super_sql("GRANT tfai_svc TO tfai_migrator WITH INHERIT TRUE, SET TRUE")  # migrator would inherit tfai_svc
    try:
        before = catalog_snapshot()
        res = run_script("install_local.sh", "tfai_test_probe_d")
        assert res.returncode != 0 and "E-ROLE-CONTRACT" in (res.stdout + res.stderr)
        assert catalog_snapshot() == before
    finally:
        super_sql("REVOKE tfai_svc FROM tfai_migrator")
        super_sql("GRANT tfai_svc TO tfai_migrator WITH INHERIT FALSE, SET TRUE")


# ---------------------------------------------------------------- T12-10 (C-05)
def _alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    stat = Path(f"/proc/{pid}/stat")
    return not (stat.exists() and stat.read_text().split(")")[-1].split()[0] == "Z")


def _session_with_unrelated_process(tmp_path, body, env):
    """Run ``body`` in a bash session that also owns an unrelated long-lived process."""
    pidfile = tmp_path / "unrelated.pid"
    script = f"sleep 600 >/dev/null 2>&1 & echo $! > {pidfile}\n{body}\n"
    # Own session/process group: the unrelated process shares the script's group (where an
    # unvalidated ``kill 0`` would reach it) while pytest itself stays out of reach.
    res = subprocess.run(["bash", "-c", script], cwd=ROOT, env=env, capture_output=True, text=True, timeout=180,
                         start_new_session=True)
    unrelated = int(pidfile.read_text())
    return res, unrelated


@pytest.mark.tid("T12-10")
def test_smoke_failing_before_server_start_leaves_unrelated_process_alive(tmp_path, bootstrapped):
    env = dict(os.environ, TFAI_SMOKE_FAIL_AT="before_server")
    res, unrelated = _session_with_unrelated_process(tmp_path, "exec ops/smoke_fresh_install.sh", env)
    try:
        assert res.returncode != 0 and "SMOKE_INJECTED_FAILURE before_server" in res.stdout + res.stderr
        assert _alive(unrelated), "cleanup killed a process it did not start"
    finally:
        os.kill(unrelated, 9)


@pytest.mark.tid("T12-10")
def test_server_cleanup_after_failure_while_running_kills_only_its_validated_pid(tmp_path, bootstrapped):
    """The smoke script's own start/cleanup functions (ops/lib_server.sh) with a real
    runserver against this run's database, failing while the server runs."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("TFAI_OPERATOR_DB_")}
    env.update(TFAI_DB_USER="tfai_app", TFAI_PYTHON=sys.executable, DJANGO_SETTINGS_MODULE="tfai_site.settings")
    body = (
        "set -euo pipefail\n"
        "source ops/lib_server.sh\n"
        "trap tfai_server_cleanup EXIT\n"
        f"tfai_server_start 127.0.0.1 $(\"{sys.executable}\" -c 'import socket;s=socket.socket();s.bind((\"127.0.0.1\",0));print(s.getsockname()[1])') {tmp_path}/server.log\n"
        "echo STARTED_PID=$TFAI_SERVER_PID\n"
        "tfai_server_wait_healthy\n"
        "echo HEALTHY\n"
        "false  # injected failure while the server runs\n"
    )
    res, unrelated = _session_with_unrelated_process(tmp_path, body, env)
    try:
        out = res.stdout + res.stderr
        assert res.returncode != 0 and "HEALTHY" in out, out[-1500:]
        server = int(out.split("STARTED_PID=")[1].split()[0])
        for _ in range(50):
            if not _alive(server):
                break
            time.sleep(0.1)
        assert not _alive(server), "started server survived cleanup"
        assert _alive(unrelated), "cleanup killed a process it did not start"
    finally:
        os.kill(unrelated, 9)


@pytest.mark.tid("T12-10")
def test_cleanup_refuses_a_pid_it_cannot_validate(tmp_path):
    body = ("source ops/lib_server.sh\n"
            "sleep 600 >/dev/null 2>&1 & OTHER=$!\n"
            "TFAI_SERVER_PID=$OTHER\n"  # a PID this library did not start (no matching start record)
            "tfai_server_cleanup\n"
            "kill -0 $OTHER && echo OTHER_ALIVE; kill $OTHER\n")
    res = subprocess.run(["bash", "-c", body], cwd=ROOT, capture_output=True, text=True, timeout=60,
                         start_new_session=True)
    assert "OTHER_ALIVE" in res.stdout, res.stdout + res.stderr
    assert "not validated" in res.stderr


def _fake_python(tmp_path, on_term):
    """A TFAI_PYTHON stand-in whose process (cmdline: ... manage.py runserver ...) reacts to SIGTERM."""
    script = tmp_path / "fakepy"
    body = {
        "ignore": "signal.signal(signal.SIGTERM, signal.SIG_IGN)",
        "becomes_other": "signal.signal(signal.SIGTERM, lambda *a: os.execvp('sleep', ['sleep', '600']))",
    }[on_term]
    ready = tmp_path / "handler.ready"  # written only after the SIGTERM handler is installed (no start-up race)
    script.write_text("#!/usr/bin/env bash\n"
                      f"exec {sys.executable} -c \"import os, signal, time; {body}; open('{ready}', 'w').close(); "
                      f"time.sleep(600)\" \"$@\"\n")
    script.chmod(0o755)
    return script


def _cleanup_session(tmp_path, fakepy):
    body = ("source ops/lib_server.sh\n"
            f"TFAI_PYTHON={fakepy}\n"
            f"tfai_server_start 127.0.0.1 1 {tmp_path}/server.log\n"
            "echo STARTED_PID=$TFAI_SERVER_PID\n"
            f"for i in $(seq 1 100); do [ -e {tmp_path}/handler.ready ] && break; sleep 0.05; done\n"
            "tfai_server_cleanup\n")
    res = subprocess.run(["bash", "-c", body], cwd=ROOT, capture_output=True, text=True, timeout=60,
                         start_new_session=True)
    return res, int(res.stdout.split("STARTED_PID=")[1].split()[0])


@pytest.mark.tid("T12-10")
def test_cleanup_escalates_to_sigkill_only_for_the_revalidated_server(tmp_path):
    res, pid = _cleanup_session(tmp_path, _fake_python(tmp_path, "ignore"))
    assert not _alive(pid), res.stderr


@pytest.mark.tid("T12-10")
def test_cleanup_does_not_sigkill_a_pid_whose_identity_changed(tmp_path):
    res, pid = _cleanup_session(tmp_path, _fake_python(tmp_path, "becomes_other"))
    try:
        assert _alive(pid), "a PID now running another program was killed"
        assert "identity changed" in res.stderr, res.stderr
    finally:
        os.kill(pid, 9)


# ---------------------------------------------------------------- T12-11 (C-06; S01R-06/07, -R)
RUN_ID = "20261126T160000Z-abc123"
COMMIT = "a" * 40
SYSID = "7700000000000000001"
SERVER = "PostgreSQL 17.12 on x86_64-pc-linux-gnu"
DEFAULT_CASES = [("tests/test_t.py::test_a", ["T01-01"]), ("tests/test_t.py::test_b[x]", ["T01-01"]),
                 ("tests/test_t.py::test_c", ["T12-11"])]


def write_valid_run(base, commit=COMMIT, cases=DEFAULT_CASES, skip=()):
    """A synthetic run that satisfies every validator rule; ``skip`` = env_optional skipped node IDs."""
    d = base / RUN_ID
    d.mkdir()
    nodes = [n for n, _ in cases]
    env = {"run_id": RUN_ID, "commit": commit, "clean_tree": True, "post_run_clean": True, "post_run_commit": commit,
           "evidence_class": "BUILDER", "server_version": SERVER, "server_version_num": "170012", "server_port": "5547",
           "system_identifier": SYSID, "python": "3.12.3", "django": "5.2.19", "psycopg": "3.3.9",
           "pytest_exit": 0, "smoke_exit": 0}
    (d / "environment.json").write_text(json.dumps(env))
    results = []
    for n, t in cases:
        if n in skip:
            results.append({"nodeid": n, "when": "setup", "outcome": "skipped", "tids": t, "env_optional": ["docker"]})
        else:
            results.append({"nodeid": n, "when": "call", "outcome": "passed", "tids": t})
    target = {"server_version": SERVER, "server_version_num": "170012", "server_port": "5547",
              "database": "tfai_test_main", "role": "tfai_app", "system_identifier": SYSID}
    (d / "test_results.json").write_text(json.dumps({
        "run": RUN_ID, "commit": commit, "exitstatus": 0, "invocation": {"scope": "FULL", "args": ["-v"]},
        "collected": nodes, "measured_target": target, "results": results}))
    (d / "collected_inventory.json").write_text(json.dumps({"run": RUN_ID, "commit": commit, "items": [
        {"nodeid": n, "tids": t, "env_optional": ["docker"] if n in skip else []} for n, t in cases]}))
    xml = ""
    for n, _ in cases:
        path, name = n.split("::", 1)
        cls = path[:-3].replace("/", ".")
        body = '><skipped message="env"/></testcase>' if n in skip else "/>"
        xml += f'<testcase classname="{cls}" name="{name}"{body}'
    (d / "junit.xml").write_text(
        f'<testsuites><testsuite name="pytest" tests="{len(cases)}" failures="0" errors="0" skipped="{len(skip)}">'
        f'<properties><property name="run_id" value="{RUN_ID}"/><property name="commit" value="{commit}"/>'
        f'</properties>{xml}</testsuite></testsuites>')
    summary = f"{len(cases) - len(skip)} passed" + (f", {len(skip)} skipped" if skip else "")
    (d / "test_run.log").write_text(f"platform linux\nTFAI_RUN_ID={RUN_ID} COMMIT={commit}\ncollected {len(cases)} items\n"
                                    f"============================= {summary} in 1.23s =============================\n")
    (d / "fresh_install_smoke.log").write_text(f"RUN_ID={RUN_ID}\nCOMMIT={commit}\n== steps\n"
                                               f"TARGET database=tfai_test_smoke system_identifier={SYSID}\nSMOKE_OK\n")
    return d


def mutate_json(path, **changes):
    data = json.loads(path.read_text())
    data.update(changes)
    path.write_text(json.dumps(data))


def _edit(path, old, new):
    t = path.read_text()
    assert old in t, old
    path.write_text(t.replace(old, new, 1))


def _results(d):
    return json.loads((d / "test_results.json").read_text())


def _put_results(d, data):
    (d / "test_results.json").write_text(json.dumps(data))


@pytest.mark.tid("T12-11")
def test_valid_run_records_commit_clean_tree_identity_and_scope(tmp_path):
    summary = validate_run.validate(write_valid_run(tmp_path))
    assert summary["commit"] == COMMIT and summary["clean_tree"] is True and summary["post_run_clean"] is True
    assert summary["measured"]["server_version"].startswith("PostgreSQL 17.12")
    assert summary["measured_target"]["role"] == "tfai_app" and summary["collected"] == 3
    assert summary["system_identifier"] == SYSID and summary["scope"] == "FULL"
    assert set(summary["inputs"]) == set(validate_run.INPUTS.values())


@pytest.mark.tid("T12-11")
def test_env_optional_skip_is_accepted_and_reported(tmp_path):
    summary = validate_run.validate(write_valid_run(tmp_path, skip={"tests/test_t.py::test_c"}))
    assert summary["env_optional_skipped"] == ["tests/test_t.py::test_c"]


def m_stale(d): mutate_json(d / "test_results.json", run="20261125T104904Z-0a0b0c")
def m_missing_json(d): (d / "test_results.json").unlink()
def m_truncated_json(d): (d / "test_results.json").write_text((d / "test_results.json").read_text()[:-40])
def m_missing_smoke(d): (d / "fresh_install_smoke.log").unlink()
def m_failed_smoke(d): _edit(d / "fresh_install_smoke.log", "SMOKE_OK\n", "FAIL: no company redirect\n")
def m_foreign_smoke(d): _edit(d / "fresh_install_smoke.log", f"RUN_ID={RUN_ID}", "RUN_ID=20261125T104904Z-0a0b0c")
def m_smoke_other_cluster(d): _edit(d / "fresh_install_smoke.log", f"system_identifier={SYSID}", "system_identifier=7799999999999999999")
def m_smoke_non_test_db(d): _edit(d / "fresh_install_smoke.log", "database=tfai_test_smoke", "database=tfai")
def m_dirty(d): mutate_json(d / "environment.json", clean_tree=False)
def m_dirty_after(d): mutate_json(d / "environment.json", post_run_clean=False)
def m_head_moved(d): mutate_json(d / "environment.json", post_run_commit="c" * 40)
def m_commit_mismatch(d): mutate_json(d / "test_results.json", commit="b" * 40)
def m_no_server(d): mutate_json(d / "environment.json", server_version="")
def m_pg16(d): mutate_json(d / "environment.json", server_version_num="160009")
def m_independent(d): mutate_json(d / "environment.json", evidence_class="INDEPENDENT")
def m_junit_foreign(d): _edit(d / "junit.xml", f'value="{RUN_ID}"', 'value="20261125T104904Z-0a0b0c"')
def m_junit_stale_commit(d): _edit(d / "junit.xml", f'name="commit" value="{COMMIT}"', f'name="commit" value="{"d" * 40}"')
def m_junit_totals(d): _edit(d / "junit.xml", 'tests="3"', 'tests="5"')
def m_stale_log(d): _edit(d / "test_run.log", f"TFAI_RUN_ID={RUN_ID}", "TFAI_RUN_ID=20261125T104904Z-0a0b0c")
def m_log_counts(d): _edit(d / "test_run.log", "3 passed", "2 passed")
def m_log_failed(d): _edit(d / "test_run.log", "3 passed", "1 failed, 2 passed")
def m_deselected(d): _edit(d / "test_run.log", "3 passed", "3 passed, 4 deselected")
def m_targeted(d): mutate_json(d / "test_results.json", invocation={"scope": "TARGETED", "args": ["-k", "x"]})
def m_inventory_foreign(d): mutate_json(d / "collected_inventory.json", run="20261125T104904Z-0a0b0c")
def m_cluster(d): mutate_json(d / "test_results.json", measured_target={**_results(d)["measured_target"], "system_identifier": "1"})
def m_target_port(d): mutate_json(d / "test_results.json", measured_target={**_results(d)["measured_target"], "server_port": "5432"})
def m_target_role(d): mutate_json(d / "test_results.json", measured_target={**_results(d)["measured_target"], "role": "postgres"})
def m_junit_case_missing(d): _edit(d / "junit.xml", '<testcase classname="tests.test_t" name="test_c"/>', "")
def m_junit_other_case(d): _edit(d / "junit.xml", 'name="test_c"', 'name="test_zzz"')


def m_consistent_subset(d):
    """Results, JUnit and log mutually consistent for 2 of 3 tests: only the inventory reveals the subset."""
    data = _results(d)
    data["collected"] = data["collected"][:2]
    data["results"] = data["results"][:2]
    _put_results(d, data)
    _edit(d / "junit.xml", '<testcase classname="tests.test_t" name="test_c"/>', "")
    _edit(d / "junit.xml", 'tests="3"', 'tests="2"')
    _edit(d / "test_run.log", "3 passed", "2 passed")


def m_marker_drift(d):
    inv = json.loads((d / "collected_inventory.json").read_text())
    inv["items"][2]["tids"] = ["T12-09"]
    (d / "collected_inventory.json").write_text(json.dumps(inv))


def m_junit_skip_json_pass(d):
    _edit(d / "junit.xml", '<testcase classname="tests.test_t" name="test_c"/>',
          '<testcase classname="tests.test_t" name="test_c"><skipped message="x"/></testcase>')
    _edit(d / "junit.xml", 'skipped="0"', 'skipped="1"')


def m_json_skip_junit_pass(d):
    data = _results(d)
    data["results"][2] = {"nodeid": "tests/test_t.py::test_c", "when": "setup", "outcome": "skipped",
                          "tids": ["T12-11"], "env_optional": ["docker"]}
    _put_results(d, data)


def m_failed_teardown(d):
    data = _results(d)
    data["results"].append({"nodeid": "tests/test_t.py::test_a", "when": "teardown", "outcome": "error", "tids": []})
    _put_results(d, data)


def m_failed_test(d):
    data = _results(d)
    data["results"][0]["outcome"] = "failed"
    _put_results(d, data)


def m_result_dropped(d):
    data = _results(d)
    data["results"] = data["results"][:2]
    _put_results(d, data)


def m_duplicate(d):
    data = _results(d)
    data["results"].append(dict(data["results"][0]))
    _put_results(d, data)


def m_skip_undeclared(d):
    data = _results(d)
    data["results"][2] = {"nodeid": "tests/test_t.py::test_c", "when": "setup", "outcome": "skipped", "tids": ["T12-11"]}
    _put_results(d, data)


@pytest.mark.tid("T12-11")
@pytest.mark.parametrize("mutation, reason", [
    (m_stale, "stale or foreign results"),
    (m_missing_json, "missing input: test_results.json"),
    (m_truncated_json, "unreadable or truncated"),
    (m_failed_teardown, "teardown error"),
    (m_missing_smoke, "missing input: fresh_install_smoke.log"),
    (m_failed_smoke, "does not end with SMOKE_OK"),
    (m_foreign_smoke, "smoke log does not belong to this run"),
    (m_smoke_other_cluster, "TARGET line"),
    (m_smoke_non_test_db, "TARGET line"),
    (m_dirty, "working tree was not clean"),
    (m_dirty_after, "working tree changed during the run"),
    (m_head_moved, "HEAD after the run"),
    (m_commit_mismatch, "!= environment commit"),
    (m_no_server, "measured version missing: server_version"),
    (m_pg16, "PostgreSQL major is not 17"),
    (m_independent, "is not BUILDER"),
    (m_failed_test, "call failed"),
    (m_junit_foreign, "junit.xml run_id"),
    (m_junit_stale_commit, "stale JUnit"),
    (m_junit_totals, "suite totals"),
    (m_stale_log, "test_run.log banner does not bind"),
    (m_log_counts, "differs from results"),
    (m_log_failed, "summary reports"),
    (m_deselected, "deselected"),
    (m_targeted, "is not FULL"),
    (m_consistent_subset, "differ from the independent inventory"),
    (m_inventory_foreign, "collected_inventory.json does not belong"),
    (m_marker_drift, "markers of tests/test_t.py::test_c differ"),
    (m_result_dropped, "without a result"),
    (m_duplicate, "duplicate result records"),
    (m_skip_undeclared, "skip without env_optional"),
    (m_junit_skip_json_pass, "per-case outcome differs: JUnit skipped vs results passed"),
    (m_json_skip_junit_pass, "per-case outcome differs: JUnit passed vs results skipped"),
    (m_junit_case_missing, "do not match the collected node IDs"),
    (m_junit_other_case, "do not match the collected node IDs"),
    (m_cluster, "different cluster"),
    (m_target_port, "different target"),
    (m_target_role, "not tfai_app on a tfai_test_* database"),
])
def test_invalid_runs_are_refused_with_a_reason(tmp_path, mutation, reason):
    d = write_valid_run(tmp_path)
    mutation(d)
    with pytest.raises(validate_run.RunInvalid) as e:
        validate_run.validate(d)
    assert any(reason in r for r in e.value.reasons), e.value.reasons


def _derive(d, coverage=None):
    env = dict(os.environ)
    cmd = [sys.executable, "-I", str(ROOT / "tools" / "derive_test_status.py"), str(d)]
    if coverage is not None:  # derivation over a copy of the repo tools with another declarations file
        cmd = [sys.executable, "-I", "-c",
               "import sys, runpy; sys.argv = sys.argv[1:]; import pathlib; "
               f"p = pathlib.Path({str(ROOT / 'tools')!r}); sys.path.insert(0, str(p)); "
               "import derive_test_status as m; m.COVERAGE = pathlib.Path(" + repr(str(coverage)) + "); m.main(sys.argv)",
               str(ROOT / "tools" / "derive_test_status.py"), str(d)]
    return subprocess.run(cmd, capture_output=True, text=True, timeout=60, env=env)


def _declared(tid):
    import csv

    row = next(r for r in csv.DictReader((ROOT / "tests" / "coverage_declarations.csv").open()) if r["Test_ID"] == tid)
    return row["Expected_Cases"].split(";")


def _rows(d):
    import csv

    return {r["Test_ID"]: r for r in csv.DictReader((d / "TFAI_TEST_MVP_0.3_builder_derived.csv").open())}


@pytest.mark.tid("T12-11")
def test_derivation_refuses_an_invalid_run(tmp_path):
    d = write_valid_run(tmp_path)
    m_stale(d)
    res = _derive(d)
    assert res.returncode != 0 and "stale or foreign results" in res.stderr
    assert not list(d.glob("TFAI_TEST_*"))


@pytest.mark.tid("T12-11")
def test_derivation_pass_requires_every_expected_case_and_counts_only_this_commit(tmp_path):
    from .conftest import HEAD_COMMIT

    full = [(c, ["T01-01"]) for c in _declared("T01-01")]
    one = [(_declared("T01-29")[0], ["T01-29"])]  # FULL declaration, but only one of its expected cases ran
    part = [(c, ["T01-27"]) for c in _declared("T01-27")]
    d = write_valid_run(tmp_path, commit=HEAD_COMMIT, cases=full + one + part)
    res = _derive(d)
    assert res.returncode == 0, res.stderr
    rows = _rows(d)
    assert rows["T01-01"]["Execution_Status"] == "PASS"
    assert rows["T01-29"]["Execution_Status"] == "PARTIAL" and "expected cases not passed" in rows["T01-29"]["Actual_Result"]
    assert rows["T01-27"]["Execution_Status"] == "PARTIAL" and "NOT covered" in rows["T01-27"]["Actual_Result"]
    summary = json.loads(res.stdout)
    assert summary["alpha_exit_p0"]["pass_this_commit"] == 1  # T01-01 only; T01-29 PARTIAL
    assert "T01-04" in summary["alpha_exit_p0"]["historical_pass_not_counted"]  # carried, not re-executed
    approved = {r["Test_ID"]: r for r in __import__("csv").DictReader((ROOT / "docs" / "TFAI_TEST_MVP_0.3_Candidate.csv").open())}
    for tid in ("T01-01", "T01-27", "T01-29"):
        assert rows[tid]["Expected_Oracle"] == approved[tid]["Expected_Oracle"]
        assert rows[tid]["Stimulus"] == approved[tid]["Stimulus"]


@pytest.mark.tid("T12-11")
def test_derivation_marks_env_optional_skip_partial(tmp_path):
    from .conftest import HEAD_COMMIT

    cases = [(c, ["T12-07"]) for c in _declared("T12-07")]
    skip = {c for c, _ in cases if "canary" in c}
    d = write_valid_run(tmp_path, commit=HEAD_COMMIT, cases=cases, skip=skip)
    res = _derive(d)
    assert res.returncode == 0, res.stderr
    assert _rows(d)["T12-07"]["Execution_Status"] == "PARTIAL" and "env_optional" in _rows(d)["T12-07"]["Actual_Result"]


@pytest.mark.tid("T12-11")
def test_derivation_refuses_mislabelled_or_undeclared_coverage(tmp_path):
    from .conftest import HEAD_COMMIT

    d = write_valid_run(tmp_path, commit=HEAD_COMMIT, cases=[("tests/test_t.py::test_a", ["T01-01"])])
    res = _derive(d)
    assert res.returncode != 0 and "tagged but not declared in Expected_Cases" in res.stderr
    (tmp_path / "u").mkdir()
    import csv
    declared = {r["Test_ID"] for r in csv.DictReader((ROOT / "tests" / "coverage_declarations.csv").open())}
    undeclared = sorted(r["Test_ID"] for r in csv.DictReader((ROOT / "docs" / "TFAI_TEST_MVP_0.3_Candidate.csv").open())
                        if r["Test_ID"] not in declared)[0]  # any TEST 0.3 row still without a declaration
    d2 = write_valid_run(tmp_path / "u", commit=HEAD_COMMIT, cases=[("tests/test_t.py::test_a", [undeclared])])
    res = _derive(d2)
    assert res.returncode != 0 and "without a coverage declaration" in res.stderr


@pytest.mark.tid("T12-11")
@pytest.mark.parametrize("edit, reason", [
    (lambda rows: rows.append(dict(rows[0])), "duplicate coverage declaration"),
    (lambda rows: rows[0].update(Coverage="MOSTLY"), "must be FULL or PARTIAL"),
    (lambda rows: rows[0].update(Test_ID="T99-99"), "no TEST 0.3 row"),
    (lambda rows: rows[0].update(Expected_Cases=""), "Expected_Cases must list"),
    (lambda rows: rows[0].update(Deferred_Subpredicates="something"), "FULL must name none"),
    (lambda rows: next(r for r in rows if r["Coverage"] == "PARTIAL").update(Deferred_Subpredicates=""),
     "PARTIAL must name its deferred"),
])
def test_invalid_coverage_declarations_refuse_derivation(tmp_path, edit, reason):
    import csv

    from .conftest import HEAD_COMMIT

    rows = list(csv.DictReader((ROOT / "tests" / "coverage_declarations.csv").open()))
    edit(rows)
    cov = tmp_path / "cov.csv"
    with cov.open("w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0]), lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    (tmp_path / "r").mkdir()
    d = write_valid_run(tmp_path / "r", commit=HEAD_COMMIT, cases=[(c, ["T01-01"]) for c in _declared("T01-01")])
    res = _derive(d, coverage=cov)
    assert res.returncode != 0 and reason in res.stderr, res.stderr[-500:]


@pytest.mark.tid("T12-11")
def test_no_hard_coded_postgresql_version_in_evidence_tools():
    for path in (ROOT / "tools" / "derive_test_status.py", ROOT / "tools" / "validate_run.py",
                 ROOT / "ops" / "evidence_run.sh"):
        assert "17.12" not in path.read_text(), path.name
    assert shutil.which("bash")


@pytest.mark.tid("T12-11")
def test_coverage_declarations_match_the_collected_markers(request):
    """Fail fast in the suite (not only at derivation) when tests and the reviewed declarations drift."""
    import csv
    import re

    declared = {r["Test_ID"]: set(r["Expected_Cases"].split(";"))
                for r in csv.DictReader((ROOT / "tests" / "coverage_declarations.csv").open())}
    tagged = {}
    for item in request.session.items:
        for m in item.iter_markers("tid"):
            for tid in m.args:
                tagged.setdefault(tid, set()).add(re.sub(r"\[.*\]$", "", item.nodeid))
    if request.config.option.keyword or request.config.option.markexpr or any(".py" in a for a in request.config.args):
        pytest.skip("targeted selection: the full marker population is not visible")
    assert tagged == declared, {t: (sorted(tagged.get(t, set()) ^ declared.get(t, set())))
                                for t in set(tagged) | set(declared) if tagged.get(t) != declared.get(t)}
