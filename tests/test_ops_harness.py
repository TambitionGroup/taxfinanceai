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


def _refused_without_change(code, env=None, db="tfai_test_probe"):
    before = catalog_snapshot()
    for script in ("run_tests.sh", "smoke_fresh_install.sh"):
        res = run_script(script, db, *(["--collect-only", "-q"] if script == "run_tests.sh" else []), extra_env=env)
        assert res.returncode != 0 and code in res.stderr, (script, code, res.stderr[-600:])
        assert catalog_snapshot() == before, (script, code)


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
        _refused_without_change("E-HARNESS-INVENTORY")
    finally:
        super_sql("DROP DATABASE tfai_foreign_probe")


@pytest.mark.tid("T12-09")
def test_harness_refuses_foreign_role_on_the_cluster(bootstrapped):
    super_sql("CREATE ROLE someone_else NOLOGIN")
    try:
        _refused_without_change("E-HARNESS-INVENTORY")
    finally:
        super_sql("DROP ROLE someone_else")


@pytest.mark.tid("T12-09")
def test_harness_refuses_product_role_dependency_outside_test_databases(bootstrapped):
    super_sql("GRANT CONNECT ON DATABASE postgres TO tfai_app")
    try:
        _refused_without_change("E-HARNESS-DEPENDENCY")
    finally:
        super_sql("REVOKE CONNECT ON DATABASE postgres FROM tfai_app")


@pytest.mark.tid("T12-09")
def test_harness_refuses_endpoint_mismatch(bootstrapped):
    _refused_without_change("E-HARNESS-ENDPOINT", env={"TFAI_DB_PORT": str(int(os.environ["TFAI_DB_PORT"]) + 1)})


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


# ---------------------------------------------------------------- T12-11 (C-06)
RUN_ID = "20261126T160000Z-abc123"
COMMIT = "a" * 40


def write_valid_run(base):
    d = base / RUN_ID
    d.mkdir()
    env = {"run_id": RUN_ID, "commit": COMMIT, "clean_tree": True, "evidence_class": "BUILDER",
           "server_version": "PostgreSQL 17.12 on x86_64-pc-linux-gnu", "server_version_num": "170012",
           "python": "3.12.3", "django": "5.2.19", "psycopg": "3.3.9", "pytest_exit": 0, "smoke_exit": 0}
    (d / "environment.json").write_text(json.dumps(env))
    results = {"run": RUN_ID, "commit": COMMIT, "exitstatus": 0,
               "results": [{"nodeid": "tests/t.py::a", "when": "call", "outcome": "passed", "tids": ["T01-01"]}]}
    (d / "test_results.json").write_text(json.dumps(results))
    (d / "junit.xml").write_text(
        f'<testsuites><testsuite name="pytest" tests="1" failures="0" errors="0"><properties>'
        f'<property name="run_id" value="{RUN_ID}"/></properties><testcase name="a"/></testsuite></testsuites>')
    (d / "test_run.log").write_text("1 passed\n")
    (d / "fresh_install_smoke.log").write_text(f"RUN_ID={RUN_ID}\n== steps\nSMOKE_OK\n")
    return d


def mutate_json(path, **changes):
    data = json.loads(path.read_text())
    data.update(changes)
    path.write_text(json.dumps(data))


@pytest.mark.tid("T12-11")
def test_valid_run_records_commit_clean_tree_and_measured_versions(tmp_path):
    summary = validate_run.validate(write_valid_run(tmp_path))
    assert summary["commit"] == COMMIT and summary["clean_tree"] is True
    assert summary["measured"]["server_version"].startswith("PostgreSQL 17.12")
    assert {"python", "django", "psycopg"} <= set(summary["measured"])
    assert set(summary["inputs"]) == set(validate_run.INPUTS.values())


def _stale(d):
    mutate_json(d / "test_results.json", run="20261125T104904Z-0a0b0c")


def _missing_json(d):
    (d / "test_results.json").unlink()


def _failed_teardown(d):
    data = json.loads((d / "test_results.json").read_text())
    data["results"].append({"nodeid": "tests/t.py::a", "when": "teardown", "outcome": "error", "tids": []})
    (d / "test_results.json").write_text(json.dumps(data))


def _missing_smoke(d):
    (d / "fresh_install_smoke.log").unlink()


def _failed_smoke(d):
    (d / "fresh_install_smoke.log").write_text(f"RUN_ID={RUN_ID}\nFAIL: no company redirect\n")


def _foreign_smoke(d):
    (d / "fresh_install_smoke.log").write_text("RUN_ID=20261125T104904Z-0a0b0c\nSMOKE_OK\n")


def _dirty(d):
    mutate_json(d / "environment.json", clean_tree=False)


def _commit_mismatch(d):
    mutate_json(d / "test_results.json", commit="b" * 40)


def _no_server_version(d):
    mutate_json(d / "environment.json", server_version="")


def _failed_test(d):
    data = json.loads((d / "test_results.json").read_text())
    data["results"][0]["outcome"] = "failed"
    data["exitstatus"] = 1
    (d / "test_results.json").write_text(json.dumps(data))


def _junit_foreign(d):
    t = (d / "junit.xml").read_text().replace(RUN_ID, "20261125T104904Z-0a0b0c")
    (d / "junit.xml").write_text(t)


@pytest.mark.tid("T12-11")
@pytest.mark.parametrize("mutation, reason", [
    (_stale, "stale or foreign results"),
    (_missing_json, "missing input: test_results.json"),
    (_failed_teardown, "teardown error"),
    (_missing_smoke, "missing input: fresh_install_smoke.log"),
    (_failed_smoke, "does not end with SMOKE_OK"),
    (_foreign_smoke, "smoke log does not belong to this run"),
    (_dirty, "working tree was not clean"),
    (_commit_mismatch, "!= environment commit"),
    (_no_server_version, "measured version missing: server_version"),
    (_failed_test, "call failed"),
    (_junit_foreign, "junit.xml run_id"),
])
def test_invalid_runs_are_refused_with_a_reason(tmp_path, mutation, reason):
    d = write_valid_run(tmp_path)
    mutation(d)
    with pytest.raises(validate_run.RunInvalid) as e:
        validate_run.validate(d)
    assert any(reason in r for r in e.value.reasons), e.value.reasons


@pytest.mark.tid("T12-11")
def test_derivation_refuses_an_invalid_run(tmp_path):
    d = write_valid_run(tmp_path)
    _stale(d)
    res = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "derive_test_status.py"), str(d)],
                         capture_output=True, text=True, timeout=60)
    assert res.returncode != 0 and "stale or foreign results" in res.stderr
    assert not list(d.glob("TFAI_TEST_*"))


@pytest.mark.tid("T12-11")
def test_no_hard_coded_postgresql_version_in_evidence_tools():
    for path in (ROOT / "tools" / "derive_test_status.py", ROOT / "tools" / "validate_run.py",
                 ROOT / "ops" / "evidence_run.sh"):
        assert "17.12" not in path.read_text(), path.name
    assert shutil.which("bash")
