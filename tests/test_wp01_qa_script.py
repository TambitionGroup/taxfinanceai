"""WP-01 OPS-006: the guards of the Owner-run QA script ``release/qa/qa_run.sh`` (README ``release/qa/README.md``).

The QA environment is the maintainer's own project, separate from production (OPS-006, OPS-010). The script runs on
the Owner's workstation; these tests run its refusals locally, without Neon or Cloudflare: each one stops before any
database or Worker is created. The whole QA run is builder-dry-run on a simulated QA project (evidence/r1a/) and
Owner-run on the QA project.
"""
import os
import shutil
import subprocess
import sys
from urllib.parse import urlsplit, urlunsplit

import psycopg
import pytest

from .conftest import psql_spy
from .test_wp01_profiles import ROOT

SCRIPT = ROOT / "release" / "qa" / "qa_run.sh"


def run(tmp_path, *args, url=None, extra_path=None, extra_env=None):
    env = dict(os.environ, TFAI_QA_STATE=str(tmp_path / "state"), PGSSLMODE="disable")
    env.pop("TFAI_QA_OWNER_URL", None)
    if url is not None:
        env["TFAI_QA_OWNER_URL"] = url
    if extra_path is not None:
        env["PATH"] = f"{extra_path}:{env['PATH']}"
    env.update(extra_env or {})
    return subprocess.run(["bash", str(SCRIPT), "0000000", *args], cwd=ROOT, env=env, capture_output=True, text=True,
                          timeout=120)


def super_url(db):
    return urlunsplit(urlsplit(os.environ["TFAI_PG_SUPER_URL"])._replace(path="/" + db))


def qa_databases():
    with psycopg.connect(super_url("postgres"), autocommit=True) as c:
        return [r[0] for r in c.execute("SELECT datname FROM pg_database WHERE datname LIKE 'tfai\\_qa\\_%'")]


@pytest.mark.req("OPS-006")
def test_the_qa_script_stops_in_msys2_or_git_bash_before_anything_is_read(tmp_path):
    fake = tmp_path / "bin"
    fake.mkdir()
    (fake / "uname").write_text("#!/bin/sh\necho MINGW64_NT-10.0-26100\n")
    (fake / "uname").chmod(0o755)
    res = run(tmp_path, "--database-only", extra_path=fake)
    assert res.returncode == 1
    assert "STOP: run this in the Ubuntu-24.04 (WSL) terminal" in res.stderr and "KI-05" in res.stderr
    assert not (tmp_path / "state").exists()


@pytest.mark.req("OPS-006")
def test_the_qa_script_refuses_an_unknown_option_a_pooled_url_and_another_database(tmp_path):
    res = run(tmp_path, "--all")
    assert (res.returncode, res.stderr.strip()) == (1, "STOP: unknown option --all")
    res = run(tmp_path, "--database-only", url="postgresql://qa_owner:x@qa-pooler.example.invalid/neondb")
    assert res.returncode == 1 and "STOP: use the direct URL (connection pooling OFF)" in res.stderr
    res = run(tmp_path, "--database-only", url="postgresql://qa_owner:x@qa.example.invalid/otherdb")
    assert res.returncode == 1 and "STOP: the URL must name the database neondb" in res.stderr


@pytest.mark.req("OPS-006", "OPS-015")
def test_the_qa_script_takes_one_option_and_the_k4_check_needs_a_k4_preparation(tmp_path):
    """WP-09a increment C: --k4 prepares the real-Drive step; --k4-check and --k4-revoke read or revoke its agent and
    stop before anything is read when no preparation is recorded."""
    res = run(tmp_path, "--k4", "--database-only")
    assert (res.returncode, res.stderr.strip()) == (1, "STOP: one option at most (got --k4 and --database-only)")
    # WP-02 increment D: --intake is an option of its own, never combined
    res = run(tmp_path, "--intake", "--k4")
    assert (res.returncode, res.stderr.strip()) == (1, "STOP: one option at most (got --intake and --k4)")
    # REL-R1-REV-006: --rollback-rehearsal is an option of its own too
    res = run(tmp_path, "--rollback-rehearsal", "--database-only")
    assert (res.returncode, res.stderr.strip()) == (
        1, "STOP: one option at most (got --rollback-rehearsal and --database-only)")
    # --from belongs to the rehearsal only, needs one commit, and nothing follows it
    for args, want in ((("--rollback-rehearsal", "--from"), "--from needs the deployed commit"),
                       (("--rollback-rehearsal", "--from", "0c11ea8", "--k4"),
                        "nothing may follow --from <deployed commit> (got --k4)"),
                       (("--k4", "--from", "0c11ea8"), "one option at most (got --k4 and --from)")):
        res = run(tmp_path, *args)
        assert (res.returncode, res.stderr.strip()) == (1, "STOP: " + want)
    res = run(tmp_path, "--rollback")
    assert (res.returncode, res.stderr.strip()) == (1, "STOP: unknown option --rollback")
    for mode in ("--k4-check", "--k4-revoke"):
        res = run(tmp_path, mode)
        assert res.returncode == 1
        assert res.stderr.strip() == (f"STOP: no K4 preparation in {tmp_path}/state/k4/current.env: "
                                      "run qa_run.sh <commit> --k4 first")
        assert not (tmp_path / "state").exists()


@pytest.mark.req("OPS-006")
def test_the_qa_script_stops_on_a_url_pasted_twice_or_with_a_malformed_parameter_without_printing_it(tmp_path):
    """The owner URL is read hidden; a double paste gave psql 'extra key/value separator' at the Owner's run."""
    url = "postgresql://qa_owner:SynthPw1@qa.example.invalid/neondb?sslmode=require&channel_binding=require"
    for pasted, said in ((url + url, "more than one URL or none (pasted twice? the input is hidden)"),
                         (url + "&foo=bar", "unsupported or malformed URL parameter(s): foo"),
                         ("neondb", "more than one URL or none")):
        res = run(tmp_path, "--database-only", url=pasted)
        assert res.returncode == 1 and said in res.stderr, res.stderr
        assert "STOP: the pasted URL was not used (nothing changed)" in res.stderr
        assert "SynthPw1" not in res.stdout + res.stderr


@pytest.mark.req("OPS-006")
def test_the_qa_script_refuses_a_project_without_the_qa_markers_and_changes_nothing(tmp_path):
    """A neondb without the Stage 3 marker tables is not the QA project (it could be production): refused."""
    with psycopg.connect(super_url("postgres"), autocommit=True) as c:
        c.execute("DROP DATABASE IF EXISTS neondb")
        c.execute("CREATE DATABASE neondb")
    try:
        before = qa_databases()
        url = super_url("neondb") + "?sslmode=disable&channel_binding=disable"
        # the plain URL and the paste forms the script accepts: the Console's psql line, quotes, an env-name prefix
        for pasted in (url, f"psql '{url}'", f'"{url}"', f"DATABASE_URL={url}", f"  {url}  "):
            res = run(tmp_path, "--database-only", url=pasted)
            assert res.returncode == 1, res.stderr
            assert "STOP: neondb lacks the Stage 3 QA markers (test_key, backup_chunk): not the QA project; " \
                   "nothing changed" in res.stderr, res.stderr
        assert qa_databases() == before
        with psycopg.connect(super_url("neondb")) as c:
            assert c.execute("SELECT count(*) FROM pg_tables WHERE schemaname = 'public'").fetchone()[0] == 0
    finally:
        with psycopg.connect(super_url("postgres"), autocommit=True) as c:
            c.execute("DROP DATABASE IF EXISTS neondb")


# A Python that records how it was called (its arguments, one per line, then --END--) and whether the URL variable
# the QA script reads reached it, then runs the real one: TFAI_PYTHON of the QA script.
PYTHON_SPY = """#!/usr/bin/env bash
{{ printf '%s\\n' "$@" "inherited_owner_url=${{TFAI_QA_OWNER_URL:+yes}}" --END--; }} >> '{log}'
exec '{real}' "$@"
"""


@pytest.mark.req("OPS-006")
def test_no_program_the_qa_script_starts_gets_the_owner_password_as_an_argument(tmp_path):
    """R1A-REV-003 (phase review TFAI-RR-R1A-PHASE-001): every local user can read a running program's arguments (ps,
    /proc/<pid>/cmdline). The QA script splits the pasted URL's password off as soon as it reads it: its Python steps
    get the URL in their environment, psql gets the URL without the password and the password as PGPASSWORD, and no
    child inherits the variable that held the pasted URL. Recorded here up to the marker check (no QA markers in this
    neondb); the builder's named-host dry run records the whole run the same way."""
    password = urlsplit(os.environ["TFAI_PG_SUPER_URL"]).password
    assert password
    spy, psql_argv = psql_spy(tmp_path)
    py_log = tmp_path / "python_argv.log"
    py_spy = tmp_path / "python"
    py_spy.write_text(PYTHON_SPY.format(log=py_log, real=os.environ.get("TFAI_PYTHON") or sys.executable))
    py_spy.chmod(0o755)
    seen = tmp_path / "psql_env.log"   # what the last psql had in PGPASSWORD (a stand-in in front of the recording one)
    shim = tmp_path / "shim"
    shim.mkdir()
    (shim / "psql").write_text(f"#!/usr/bin/env bash\nprintf '%s' \"${{PGPASSWORD-}}\" > '{seen}'\n"
                               f"exec '{spy}/psql' \"$@\"\n")
    (shim / "psql").chmod(0o755)
    assert shutil.which("psql")
    with psycopg.connect(super_url("postgres"), autocommit=True) as c:
        c.execute("DROP DATABASE IF EXISTS neondb")
        c.execute("CREATE DATABASE neondb")
    try:
        url = super_url("neondb") + "?sslmode=disable"
        res = run(tmp_path, "--database-only", url=f"psql '{url}'", extra_path=shim,
                  extra_env={"TFAI_PYTHON": str(py_spy)})
        assert res.returncode == 1 and "neondb lacks the Stage 3 QA markers" in res.stderr, res.stderr
        calls = [c.splitlines() for c in psql_argv.read_text().split("--END--\n")[:-1]]
        assert calls[0] == ["--version"] and len(calls) == 2, calls   # the version check, then the marker query
        target = calls[1][0]
        assert urlsplit(target).password is None and urlsplit(target).username == "postgres", target
        assert seen.read_text() == password   # the marker query's psql had the password in its environment
        py_calls = py_log.read_text()
        assert py_calls.count("--END--") >= 2 and "inherited_owner_url=yes" not in py_calls
        for log in (psql_argv, py_log):
            assert password not in log.read_text(), f"the owner password was an argument ({log.name})"
        assert password not in res.stdout + res.stderr
    finally:
        with psycopg.connect(super_url("postgres"), autocommit=True) as c:
            c.execute("DROP DATABASE IF EXISTS neondb")


# ---- the role-password step (Owner's QA run of main ea7cfb1, 2026-12-18: Neon refused SCRAM-SHA-256 verifiers)

def password_step():
    """The QA script's role-password step, from its comment on refusals to ``unset QA_ERR QA_PW``."""
    text = SCRIPT.read_text()
    start = text.index("# On a refusal only psql's error lines are shown")
    end = text.index("unset QA_ERR QA_PW\n") + len("unset QA_ERR QA_PW\n")
    return text[start:end]


def opsql():
    """The QA script's opsql: psql as the QA project owner (R1A-REV-003: password-free URL, password in PGPASSWORD)."""
    return next(line for line in SCRIPT.read_text().splitlines() if line.startswith("opsql() {"))


# A stand-in for psql on a Neon project: like Neon, it takes a role password only in plain text
# ("Hashed passwords are not supported", https://neon.com/docs/manage/roles). It records the variables that psql
# would read with \getenv, and fails as FAKE_RC says.
FAKE_NEON_PSQL = r'''
psql() {
  local sql line val
  printf '%s\n' "$@" > "$WORK/argv"; printf '%s' "${PGPASSWORD-}" > "$WORK/pgpassword"
  sql="$(cat)"; printf '%s\n' "$sql" > "$WORK/stdin.sql"
  while IFS= read -r line; do
    case "$line" in '\getenv '*)
      set -- $line; val="${!3-}"
      case "$val" in 'SCRAM-SHA-256$'*|md5*)
        echo 'psql:<stdin>:5: ERROR:  Neon only supports being given plaintext passwords' >&2; return 3 ;; esac
      printf '%s=%s\n' "$2" "$val" >> "$WORK/vars" ;; esac
  done <<< "$sql"
  if [ "${FAKE_RC:-0}" != 0 ]; then
    echo "psql:<stdin>:5: ERROR:  password '$TFAI_DB_PASSWORD' refused at $DB_HOST (192.0.2.7): $TFAI_OPERATOR_DB_PASSWORD $PGPASSWORD" >&2
    echo "psql:<stdin>:5: NOTICE: unrelated line" >&2
  fi
  return "${FAKE_RC:-0}"
}
'''


def run_password_step(tmp_path, *, migrator_pw="QaSynthMigrator-0123456789abcdefXYZ", rc=0, mode=""):
    work = tmp_path / "work"
    work.mkdir(exist_ok=True)
    script = "\n".join([
        "set -euo pipefail",
        'die() { echo "STOP: $*" >&2; exit 1; }',
        FAKE_NEON_PSQL,
        'OWNER_URL="postgresql://qa_owner@qa-host.example.invalid/neondb"; DB_HOST="qa-host.example.invalid"',
        'OWNER_PW="QaSynthOwner-0123456789abcdefXYZ"',
        opsql(),
        f'MODE="{mode}"',
        'TFAI_OPERATOR_DB_PASSWORD="$MIGRATOR_PW"; TFAI_DB_PASSWORD="QaSynthApp-0123456789abcdefXYZ"',
        'TFAI_BACKUP_DB_PASSWORD="QaSynthBackup-0123456789abcdefXYZ"',
        "export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_BACKUP_DB_PASSWORD",
        """case "$MODE" in --k4-check|--k4-revoke) QA_WORKER_LOGINS=no ;; *) QA_WORKER_LOGINS=yes ;; esac""",
        password_step(),
        'echo "PASSWORDS SET"',
    ])
    env = dict(os.environ, WORK=str(work), FAKE_RC=str(rc), MIGRATOR_PW=migrator_pw)
    res = subprocess.run(["bash", "-c", script], env=env, capture_output=True, text=True, timeout=60)
    sent = dict(line.split("=", 1) for line in (work / "vars").read_text().splitlines()) \
        if (work / "vars").exists() else {}
    seen = {"argv": (work / "argv").read_text().splitlines() if (work / "argv").exists() else [],
            "PGPASSWORD": (work / "pgpassword").read_text() if (work / "pgpassword").exists() else None}
    return res, sent, (work / "stdin.sql").read_text() if (work / "stdin.sql").exists() else "", seen


@pytest.mark.req("OPS-006")
def test_the_qa_script_gives_the_qa_roles_plaintext_passwords_read_by_psql_never_a_hash(tmp_path):
    """Neon takes only plaintext role passwords: the run's passwords reach psql through its environment (\\getenv),
    never on a command line and never as a SCRAM-SHA-256 or MD5 hash, and nothing is printed."""
    text = SCRIPT.read_text()
    for gone in ("SCRAM-SHA-256$", "pbkdf2_hmac", "scram()", "_VERIFIER"):
        assert gone not in text, gone
    res, sent, sql, seen = run_password_step(tmp_path)
    assert res.returncode == 0 and res.stdout.strip() == "PASSWORDS SET" and res.stderr == "", res.stderr
    # R1A-REV-003: psql's arguments are the owner URL without a password; the owner's password is in PGPASSWORD
    assert seen["argv"] == ["postgresql://qa_owner@qa-host.example.invalid/neondb", "-XAtq", "-v", "ON_ERROR_STOP=1"]
    assert seen["PGPASSWORD"] == "QaSynthOwner-0123456789abcdefXYZ"
    assert sent == {"migrator": "QaSynthMigrator-0123456789abcdefXYZ", "app": "QaSynthApp-0123456789abcdefXYZ",
                    "backup": "QaSynthBackup-0123456789abcdefXYZ", "worker": "yes"}
    assert "\\getenv migrator TFAI_OPERATOR_DB_PASSWORD" in sql and "QaSynth" not in sql
    for role in ("tfai_migrator", "tfai_app", "tfai_backup"):
        assert f"SELECT format('ALTER ROLE {role} PASSWORD %L'" in sql
    res, sent, _, _ = run_password_step(tmp_path, mode="--k4-check")
    assert res.returncode == 0 and sent["worker"] == "no"


@pytest.mark.req("OPS-006")
def test_the_qa_script_shows_why_the_qa_roles_refused_a_password_without_printing_it(tmp_path):
    """The Owner's run of main ea7cfb1 stopped with only 'cannot give the QA roles this run's passwords': psql's
    error was discarded. It is now shown, with the passwords, quoted text, the host and IP addresses masked."""
    res, _, _, _ = run_password_step(tmp_path, migrator_pw="SCRAM-SHA-256$4096:c2FsdA==$a2V5:c2VydmVy")
    assert res.returncode == 1 and "PASSWORDS SET" not in res.stdout
    assert res.stderr.splitlines() == ["psql:<stdin>:5: ERROR:  Neon only supports being given plaintext passwords",
                                       "STOP: cannot give the QA roles this run's passwords"]
    res, _, _, _ = run_password_step(tmp_path, rc=3)
    assert res.returncode == 1
    assert res.stderr.splitlines() == ["psql:<stdin>:5: ERROR:  password '***' refused at *** (***): *** ***",
                                       "STOP: cannot give the QA roles this run's passwords"]
    assert "QaSynth" not in res.stdout + res.stderr and "qa-host" not in res.stderr and "192.0.2" not in res.stderr


@pytest.mark.req("OPS-006", "OPS-007")
def test_the_rollback_rehearsal_restores_from_a_retained_branch_and_stops_before_the_upgrade_phase():
    """REL-R1-REV-006: the rehearsal of plan R-2 on the QA project, from R0 or (--from) from the deployed
    release. A structural check of the Owner-run block (it needs
    the Neon Console and Cloudflare, so the run itself is the Owner's evidence): it upgrades with the production
    inventory, restores from the retained branch at its head, checks the base state, binding, tool call and Worker and the
    preserved upgraded branch, and exits before phase 4; it deploys only the QA Worker."""
    text = SCRIPT.read_text()
    start = text.index('if [ "$MODE" = "--rollback-rehearsal" ]; then\n  step "4/10 ROLLBACK REHEARSAL')
    block = text[start:text.index("# ---------------------------------------------------------------- 4. upgrade")]
    assert start < text.index('step "4/10 UPGRADE')
    # REL-R1-VER-004: the retained branch is made at the upgrade's RESTORE_POINT step, under the fence; the restored
    # database is fenced and the base release's own command turns the fence off
    order = ['cd "$BASE_DIR" && TFAI_DB_NAME="$DB_RR" TFAI_BACKUP_DB_URL=', 'TFAI_UPGRADE_RESTORE_POINT="$PRE"',
             "bash release/upgrade.sh ) \\\n         </dev/tty", "r0_world rr", 'if [ -n "$FROM" ]; then',
             'rr_upgrade_base && grep -q "^UPGRADE_OK schema_head=$BASE_HEAD$"', 'BEFORE="$(state_of "$DB_RR")"',
             # REL-R1-UPD-007: the base release's Worker is deployed, healthy and noted before the upgrade
             'rr_worker "$BASE_DIR" "$BIND0" before', 'HEALTH0="$(wait_healthz "$ORIGIN" "$BASE_HEAD")"', 'BASE_VERSION="$(rr_version)"',
             "export TFAI_UPGRADE_EXPECT_COMPANIES=1",
             "branches create --name $PRE --parent <rehearsal branch> --no-compute",
             'rr_upgrade && grep -q "^UPGRADE_OK schema_head=$HEAD_WANT$"',
             'grep -q "STEP RESTORE_POINT OK" "$RUN/upgrade_rr/steps.log"',
             'rr_worker "$TMP/rel" "$BIND_UP" upgraded', 'HEALTH1="$(wait_healthz "$ORIGIN" "$HEAD_WANT")"',
             # REL-R1-FIX-004: plan R-2 in its order, the Worker before the database
             'npx wrangler rollback "$BASE_VERSION"', '[ "$(rr_version)" = "$BASE_VERSION" ]',
             "branches restore <rehearsal branch> $PRE --preserve-under-name $KEEP",
             'FENCED="$RESTORED"', "base_op tfai_maintenance --off",
             'RESTORED="$(state_of "$DB_RR")"', "qa_seed.py\" write", 'HEALTH="$(wait_healthz "$ORIGIN" "$BASE_HEAD")"',
             "branches add-compute $KEEP --type read_write", "TFAI-QA-ROLLBACK-REHEARSAL v3", "exit $?"]
    at = [block.index(s) for s in order]
    assert at == sorted(at)
    for check in ("restore_point_made_under_the_fence", "restored_equals_base", "restored_schema_head", "binding_kept",
                  "base_tool_call_authorized", "base_worker_healthz_before", "release_worker_healthz_upgraded",
                  "worker_version_rolled_back", "base_worker_healthz", "upgraded_database_preserved",
                  "setup_present", "setup_kept_by_the_upgrade", "setup_kept_by_the_restore",
                  "backup_night_on_the_upgraded_database", "backup_night_on_the_restored_database"):
        assert f"{check}:" in block
    assert block.count("npx wrangler deploy --config \"$CFG\"") == 1 and '--arg name "$WORKER_NAME"' in block
    assert 'WORKER_NAME="taxfinanceai-qa"' in text and '"taxfinanceai"' not in block
    assert "history_window_used: false" in block
    # production's set-up is made with the base release's own commands, only when the base is not R0
    setup = block[block.index('if [ -n "$FROM" ]; then'):block.index("SETUP0='{}'")]
    for command in ("tfai_bk key-register", "tfai_bk agent-register", "--backup-authority", "tfai_compliance_decide", "night base_op before"):
        assert command in setup


# the rehearsal block with stand-ins for Neon, Cloudflare, the databases and the two releases; each writes its step to $LOG
REHEARSAL = r"""
MODE=--rollback-rehearsal; FROM=0c11ea8; SHORT=1111111; BASE_NAME=0c11ea8; BASE_HEAD=36; HEAD_WANT=39; STAMP=01010000
RUN_ID=run; STATE="$W/state"; RUN="$STATE/run"; TMP="$W/tmp"; BASE_DIR="$TMP/base"; REPO="$W"; HERE="$W/here"; PY="$W/py"
DB_HOST=qa.invalid; DB_PORT=5432; OWNER_URL=postgresql://qa.invalid/neondb; OWNER_PW=x; WORKER_NAME=taxfinanceai-qa
TFAI_OPERATOR_DB_PASSWORD=x; TFAI_DB_PASSWORD=x; TFAI_BACKUP_DB_PASSWORD=x; TFAI_CHANNEL_KEY=x
export LOG; export npm_config_yes=true
die() { echo "STOP: $*" >&2; exit 1; }
step() { echo "== $*"; }
jget() { echo "$1" | jq -r "$2"; }
codes() { :; }
urlpart() { echo "postgresql://owner@qa.invalid/$2"; }
r0_world() { W_SEED='{"company_id":"c"}'; W_UID=1; W_CONN=k; }
test_key() { echo key > "$1/public.asc"; }
opsql() { echo 39; }
age-keygen() { if [ "$1" = -y ]; then echo age1; else echo key > "$2"; fi; }
npm() { :; }
sleep() { :; }
tee() { command tee "$@"; return "${TEE_RC:-0}"; }
state_of() {
  local n; echo state >> "$LOG"; n="$(grep -cx state "$LOG")"
  case "$n" in
    1|4) echo '{"schema_head":36,"mode":"NORMAL","counts":{"a":1}}';;
    2) echo '{"schema_head":39,"mode":"NORMAL","counts":{"a":1}}';;
    3) echo '{"schema_head":36,"mode":"MAINTENANCE","counts":{"a":1}}';;
  esac
}
wait_healthz() { echo "healthz $2" >> "$LOG"; echo "{\"ok\":true,\"schema_head\":$2,\"bindings_ok\":true}"; }
npx() {
  case "$*" in
    *"kv namespace create"*) echo 0123456789abcdef0123456789abcdef;;
    *"wrangler deploy "*) echo https://taxfinanceai-qa.example.workers.dev;;
    *"secret put"*) cat >/dev/null;;
    *"wrangler rollback"*) echo rollback >> "$LOG";;
    *"deployments status"*) echo '{"versions":[{"version_id":"00000000-0000-0000-0000-000000000001"}]}';;
  esac
}
"""
UPGRADE = """#!/usr/bin/env bash
echo "== RESTORE_POINT"; mkdir -p "$TFAI_UPGRADE_DIR"; echo "STEP RESTORE_POINT OK" > "$TFAI_UPGRADE_DIR/steps.log"
echo "UPGRADE_OK schema_head={head}"
exit "${{{rc}:-0}}"
"""
MANAGE = r"""#!/usr/bin/env bash
case "$*" in
  *qa_seed.py\ setup*) echo '{"tfai_bk.backup_key":{"rows":1},"tfai_bk.backup_set":{"rows":1},"tfai_agent":{"rows":2},"tfai_compliance_event":{"rows":1}}';;
  *qa_seed.py\ state*) echo '{"counts":{"a":1}}';;
  *qa_seed.py\ write*) echo '{"ok":true}';;
  *agent-register*backup-authority*) echo '{"registration_code":"synthetic"}'; exit "${REGISTER_RC:-0}";;
  *local-cycle*) echo '{"set_id":"s1","log":[["RELEASED","s1"]]}';;
  *tfai_contract*) echo '{"instance_uid":"u","contract_digest":"d","deploy_epoch":1,"schema_head":36}';;
  *tfai_channel_key\ --verify*) echo CHANNEL_KEY_MATCH;;
  *tfai_maintenance\ --off*) echo fence-off >> "$LOG";;
  -c*) echo postgresql://owner@old.invalid/db;;
esac
"""


def rehearse(tmp_path, **env):
    """The rehearsal block of the script from its first line to its exit, with the stand-ins above."""
    text = SCRIPT.read_text(encoding="utf-8")
    start = text.index('if [ "$MODE" = "--rollback-rehearsal" ]; then\n  step "4/10 ROLLBACK REHEARSAL')
    block = text[start:text.index("# ---------------------------------------------------------------- 4. upgrade")]
    w = tmp_path / ("w" + "_".join(env) or "w")
    for d in ("state/run", "here", "tmp/base/release", "tmp/base/worker", "tmp/rel/release", "tmp/rel/worker"):
        (w / d).mkdir(parents=True)
    (w / "tmp/base/release/upgrade.sh").write_text(UPGRADE.format(head=36, rc="BASE_RC"))
    (w / "tmp/rel/release/upgrade.sh").write_text(UPGRADE.format(head=39, rc="REL_RC"))
    (w / "py").write_text(MANAGE)
    (w / "py").chmod(0o755)
    (w / "tty").write_text("host.invalid\n" * 5)
    (w / "log").touch()
    res = subprocess.run(["bash", "-euo", "pipefail", "-c", REHEARSAL + block.replace("/dev/tty", f'"{w}/tty"')], text=True,
                         env={**os.environ, "W": str(w), "LOG": str(w / "log"), **env}, capture_output=True, timeout=60)
    return res, (w / "log").read_text().split("\n")


@pytest.mark.req("OPS-002")
@pytest.mark.req("OPS-006", "OPS-007")
def test_the_rehearsal_passes_only_when_every_upgrade_program_ends_well(tmp_path):
    """REL-R1-FIX-004: both upgrades print every expected marker; a nonzero exit of either upgrade.sh, of a program behind
    the release's one or of the agent registration stops the run, without a summary."""
    res, log = rehearse(tmp_path)
    assert res.returncode == 0 and '"rollback_rehearsal":"PASS"' in res.stdout, res.stdout + res.stderr
    # plan R-2: the Worker, the database (the fenced state read after the restore), the fence, then the health check
    assert [x for x in log if x][:3] == ["state", "healthz 36", "healthz 39"]
    assert [x for x in log if x][3:] == ["state", "rollback", "state", "fence-off", "state", "healthz 36"]
    for env, said in (({"BASE_RC": "3"}, "the upgrade of the R0 world to 0c11ea8 failed"),
                      ({"REL_RC": "3"}, "the rehearsal's upgrade failed"), ({"TEE_RC": "1"}, "the rehearsal's upgrade failed"),
                      ({"REGISTER_RC": "1"}, "agent-register (backup) failed")):
        res, log = rehearse(tmp_path, **env)
        assert res.returncode == 1 and f"STOP: {said}" in res.stderr, (env, res.stdout + res.stderr)
        assert "PASS" not in res.stdout and "TFAI-QA-ROLLBACK-REHEARSAL" not in res.stdout, env
        assert "rollback" not in log and "fence-off" not in log, env
        if "REL_RC" in env:
            assert "exit statuses of upgrade.sh, tee and grep: 3 0 0" in res.stderr, res.stderr


@pytest.mark.req("OPS-006", "OPS-007")
def test_the_health_check_waits_for_the_worker_version_just_deployed(tmp_path):
    """Rehearsal run 20261222T104939Z: right after the deploy the Worker version before it still answered ``ok`` with its
    own schema head, and the script judged that answer. It waits for the expected head; a wrong head never passes."""
    text = SCRIPT.read_text(encoding="utf-8")
    start = text.index("wait_healthz() {")
    function = text[start:text.index("\n}\n", start) + 3]
    assert 'HEALTH="$(wait_healthz "$ORIGIN" "$BASE_HEAD")"' in text
    assert 'HEALTH="$(wait_healthz "$ORIGIN" "$HEAD_WANT")"' in text

    def wait(old_answers):
        calls = tmp_path / f"calls{old_answers}"
        stub = (f'sleep() {{ :; }}\ncurl() {{ echo x >> "{calls}"; n=$(wc -l < "{calls}"); if [ "$n" -le {old_answers} ]; '
                'then echo \'{"ok":true,"schema_head":37}\'; else echo \'{"ok":true,"schema_head":36}\'; fi; }\n')
        res = subprocess.run(["bash", "-euo", "pipefail", "-c", stub + function + "wait_healthz https://qa.invalid 36"],
                             capture_output=True, text=True, timeout=60)
        assert res.returncode == 0, res.stderr
        return res.stdout.strip(), len(calls.read_text().splitlines())

    assert wait(0) == ('{"ok":true,"schema_head":36}', 1)
    assert wait(3) == ('{"ok":true,"schema_head":36}', 4)
    assert wait(99) == ('{"ok":true,"schema_head":37}', 24)  # the old version stays: the check that follows fails


@pytest.mark.req("OPS-006", "OPS-009")
def test_the_backup_agent_check_waits_for_the_secret_just_set(tmp_path):
    """QA run 20261223T130737Z: seconds after the backup secret was set the unsigned agent request still got 503, and the
    script judged that first answer. It waits while the answer is 503; a 503 that stays, or another answer, still fails."""
    text = SCRIPT.read_text(encoding="utf-8")
    start = text.index("agent_probe() {")
    function = text[start:text.index("\n}\n", start) + 3]
    assert 'AGENT="$(agent_probe "$ORIGIN" "$RUN/agent_probe.json")"' in text
    assert '($agent == "400" and $agent_code == "E-AGENT-MALFORMED")' in text

    def probe(unavailable, then):
        calls = tmp_path / f"calls{unavailable}-{then}"
        stub = (f'sleep() {{ :; }}\ncurl() {{ echo x >> "{calls}"; n=$(wc -l < "{calls}"); if [ "$n" -le {unavailable} ]; '
                f'then printf 503; else printf {then}; fi; }}\n')
        res = subprocess.run(["bash", "-euo", "pipefail", "-c", stub + function + f'agent_probe https://qa.invalid "{tmp_path}/b"'],
                             capture_output=True, text=True, timeout=60)
        assert res.returncode == 0, res.stderr
        return res.stdout.strip(), len(calls.read_text().splitlines())

    assert probe(0, 400) == ("400", 1)
    assert probe(2, 400) == ("400", 3)
    assert probe(0, 404) == ("404", 1)   # a wrong answer is not waited out
    assert probe(99, 400) == ("503", 12)  # the login does not work: the check that follows fails
