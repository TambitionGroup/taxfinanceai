"""WP-01 OPS-006: the guards of the Owner-run QA script ``release/qa/qa_run.sh`` (README ``release/qa/README.md``).

The QA environment is the maintainer's own project, separate from production (OPS-006, OPS-010). The script runs on
the Owner's workstation; these tests run its refusals locally, without Neon or Cloudflare: each one stops before any
database or Worker is created. The whole QA run is builder-dry-run on a simulated QA project (evidence/r1a/) and
Owner-run on the QA project.
"""
import os
import subprocess
from urllib.parse import urlsplit, urlunsplit

import psycopg
import pytest

from .test_wp01_profiles import ROOT

SCRIPT = ROOT / "release" / "qa" / "qa_run.sh"


def run(tmp_path, *args, url=None, extra_path=None):
    env = dict(os.environ, TFAI_QA_STATE=str(tmp_path / "state"), PGSSLMODE="disable")
    env.pop("TFAI_QA_OWNER_URL", None)
    if url is not None:
        env["TFAI_QA_OWNER_URL"] = url
    if extra_path is not None:
        env["PATH"] = f"{extra_path}:{env['PATH']}"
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


# ---- the role-password step (Owner's QA run of main ea7cfb1, 2026-12-18: Neon refused SCRAM-SHA-256 verifiers)

def password_step():
    """The QA script's role-password step, from its comment on refusals to ``unset QA_ERR QA_PW``."""
    text = SCRIPT.read_text()
    start = text.index("# On a refusal only psql's error lines are shown")
    end = text.index("unset QA_ERR QA_PW\n") + len("unset QA_ERR QA_PW\n")
    return text[start:end]


# A stand-in for psql on a Neon project: like Neon, it takes a role password only in plain text
# ("Hashed passwords are not supported", https://neon.com/docs/manage/roles). It records the variables that psql
# would read with \getenv, and fails as FAKE_RC says.
FAKE_NEON_PSQL = r'''
psql() {
  local sql line val
  sql="$(cat)"; printf '%s\n' "$sql" > "$WORK/stdin.sql"
  while IFS= read -r line; do
    case "$line" in '\getenv '*)
      set -- $line; val="${!3-}"
      case "$val" in 'SCRAM-SHA-256$'*|md5*)
        echo 'psql:<stdin>:5: ERROR:  Neon only supports being given plaintext passwords' >&2; return 3 ;; esac
      printf '%s=%s\n' "$2" "$val" >> "$WORK/vars" ;; esac
  done <<< "$sql"
  if [ "${FAKE_RC:-0}" != 0 ]; then
    echo "psql:<stdin>:5: ERROR:  password '$TFAI_DB_PASSWORD' refused at $DB_HOST (192.0.2.7): $TFAI_OPERATOR_DB_PASSWORD" >&2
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
        'OWNER_URL="postgresql://qa_owner:unused@qa-host.example.invalid/neondb"; DB_HOST="qa-host.example.invalid"',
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
    return res, sent, (work / "stdin.sql").read_text() if (work / "stdin.sql").exists() else ""


@pytest.mark.req("OPS-006")
def test_the_qa_script_gives_the_qa_roles_plaintext_passwords_read_by_psql_never_a_hash(tmp_path):
    """Neon takes only plaintext role passwords: the run's passwords reach psql through its environment (\\getenv),
    never on a command line and never as a SCRAM-SHA-256 or MD5 hash, and nothing is printed."""
    text = SCRIPT.read_text()
    for gone in ("SCRAM-SHA-256$", "pbkdf2_hmac", "scram()", "_VERIFIER"):
        assert gone not in text, gone
    res, sent, sql = run_password_step(tmp_path)
    assert res.returncode == 0 and res.stdout.strip() == "PASSWORDS SET" and res.stderr == "", res.stderr
    assert sent == {"migrator": "QaSynthMigrator-0123456789abcdefXYZ", "app": "QaSynthApp-0123456789abcdefXYZ",
                    "backup": "QaSynthBackup-0123456789abcdefXYZ", "worker": "yes"}
    assert "\\getenv migrator TFAI_OPERATOR_DB_PASSWORD" in sql and "QaSynth" not in sql
    for role in ("tfai_migrator", "tfai_app", "tfai_backup"):
        assert f"SELECT format('ALTER ROLE {role} PASSWORD %L'" in sql
    res, sent, _ = run_password_step(tmp_path, mode="--k4-check")
    assert res.returncode == 0 and sent["worker"] == "no"


@pytest.mark.req("OPS-006")
def test_the_qa_script_shows_why_the_qa_roles_refused_a_password_without_printing_it(tmp_path):
    """The Owner's run of main ea7cfb1 stopped with only 'cannot give the QA roles this run's passwords': psql's
    error was discarded. It is now shown, with the passwords, quoted text, the host and IP addresses masked."""
    res, _, _ = run_password_step(tmp_path, migrator_pw="SCRAM-SHA-256$4096:c2FsdA==$a2V5:c2VydmVy")
    assert res.returncode == 1 and "PASSWORDS SET" not in res.stdout
    assert res.stderr.splitlines() == ["psql:<stdin>:5: ERROR:  Neon only supports being given plaintext passwords",
                                       "STOP: cannot give the QA roles this run's passwords"]
    res, _, _ = run_password_step(tmp_path, rc=3)
    assert res.returncode == 1
    assert res.stderr.splitlines() == ["psql:<stdin>:5: ERROR:  password '***' refused at *** (***): ***",
                                       "STOP: cannot give the QA roles this run's passwords"]
    assert "QaSynth" not in res.stdout + res.stderr and "qa-host" not in res.stderr and "192.0.2" not in res.stderr
