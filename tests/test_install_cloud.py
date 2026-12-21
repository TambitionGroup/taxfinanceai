"""B-22 / T12-09: the install bootstrap on a managed PostgreSQL whose administrator is not a superuser.

Neon, like most managed services, gives the project owner CREATEDB and CREATEROLE but not SUPERUSER.
Since PostgreSQL 16, such a role can only create a database OWNER <role> if it may SET ROLE to that
role, and it is automatically granted ADMIN on every role it creates. This test runs the real
ops/install_local.sh against a throwaway PostgreSQL cluster (never the shared test cluster) whose only
administrator is such a role, and checks the role contract afterwards.
"""
import importlib.util
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import urlsplit

import psycopg
import pytest
from psycopg.conninfo import conninfo_to_dict

from .conftest import psql_spy

ROOT = Path(__file__).resolve().parent.parent
PG_BIN = os.environ.get("TFAI_PG_BIN", "/opt/pg17pkg/node_modules/@embedded-postgres/linux-x64/native/bin")
RUN_AS = os.environ.get("TFAI_PG_RUN_AS", "pgrun")  # initdb refuses to run as root


def _as_pg(*cmd):
    if os.geteuid() == 0:
        cmd = ("runuser", "-u", RUN_AS, "--", *cmd)
    return subprocess.run(cmd, capture_output=True, text=True, timeout=120)


def _pg_ids():
    import pwd
    u = pwd.getpwnam(RUN_AS)
    return u.pw_uid, u.pw_gid


def _free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


@pytest.fixture(scope="module")
def cloud(tmp_path_factory):
    if not (Path(PG_BIN) / "initdb").exists():
        pytest.skip("no PostgreSQL server binaries for a throwaway cluster")
    import tempfile
    base = Path(tempfile.mkdtemp(prefix="tfai-cloudpg-", dir="/tmp"))  # the server user must reach it
    os.chmod(base, 0o755)
    data, sock, port = base / "data", base / "sock", _free_port()
    sock.mkdir(mode=0o777)
    pw_super, pw_owner = secrets.token_urlsafe(24), secrets.token_urlsafe(24)
    pwfile = base / "pw"
    pwfile.write_text(pw_super)
    os.chmod(pwfile, 0o644)
    os.chown(base, *_pg_ids()) if os.geteuid() == 0 else None
    os.chown(sock, *_pg_ids()) if os.geteuid() == 0 else None
    r = _as_pg(f"{PG_BIN}/initdb", "-D", str(data), "-U", "postgres", "--auth=scram-sha-256", f"--pwfile={pwfile}",
               "-E", "UTF8")
    assert r.returncode == 0, r.stderr
    r = _as_pg(f"{PG_BIN}/pg_ctl", "-D", str(data), "-l", str(base / "log"), "-w",
               "-o", f"-p {port} -k {sock} -c listen_addresses=127.0.0.1", "start")
    assert r.returncode == 0, r.stderr + (base / "log").read_text()
    sup = f"postgresql://postgres:{pw_super}@127.0.0.1:{port}/postgres"
    with psycopg.connect(sup, autocommit=True) as c:  # the managed service's project owner: no SUPERUSER
        # As on Neon (evidence/r1a/wp09a/neon_qa_probe_20261216.log): the owner role has BYPASSRLS and inherits a
        # platform role that holds pg_read_all_data WITH ADMIN OPTION (Neon: neon_superuser), so it can create the
        # WP-09a backup roles of ops/db/10_backup_roles.sql.
        c.execute(f"CREATE ROLE cloud_owner LOGIN CREATEDB CREATEROLE BYPASSRLS NOSUPERUSER PASSWORD '{pw_owner}'")
        c.execute("CREATE ROLE cloud_platform NOLOGIN NOSUPERUSER")
        c.execute("GRANT pg_read_all_data TO cloud_platform WITH ADMIN OPTION")
        c.execute("GRANT cloud_platform TO cloud_owner")
    yield {"port": port, "super": sup, "owner": f"postgresql://cloud_owner:{pw_owner}@127.0.0.1:{port}/postgres",
           "pw": {"TFAI_OPERATOR_DB_PASSWORD": secrets.token_urlsafe(24), "TFAI_DB_PASSWORD": secrets.token_urlsafe(24),
                  "TFAI_BACKUP_DB_PASSWORD": secrets.token_urlsafe(24)}}
    _as_pg(f"{PG_BIN}/pg_ctl", "-D", str(data), "-m", "immediate", "stop")
    shutil.rmtree(base, ignore_errors=True)


def install(cloud, db, tmp_path):
    """Runs ops/install_local.sh with a psql that records its arguments (tmp_path / "psql_argv.log")."""
    env = {k: v for k, v in os.environ.items() if not k.startswith(("PG", "TFAI_"))}
    spy, _ = psql_spy(tmp_path)
    env["PATH"] = f"{spy}:{env['PATH']}"
    env.update(cloud["pw"], TFAI_PG_SUPER_URL=cloud["owner"], TFAI_DB_HOST="127.0.0.1", TFAI_DB_PORT=str(cloud["port"]),
               TFAI_DB_NAME=db, TFAI_SECRET_KEY=secrets.token_urlsafe(32),
               TFAI_STARTUP_BLOB_CHECK="0", TFAI_PYTHON=str(ROOT / ".venv" / "bin" / "python"))
    return subprocess.run(["ops/install_local.sh"], cwd=ROOT, env=env, capture_output=True, text=True, timeout=600)


def q(cloud, sql, db="postgres"):
    with psycopg.connect(cloud["super"].rsplit("/", 1)[0] + "/" + db, autocommit=True) as c:
        cur = c.execute(sql)
        return cur.fetchall() if cur.description else None


MEMBERSHIPS = ("SELECT g.rolname, m.rolname, a.admin_option, a.inherit_option, a.set_option FROM pg_auth_members a "
               "JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member "
               "WHERE g.rolname LIKE 'tfai%' OR m.rolname LIKE 'tfai%' ORDER BY 1, 2, 3")


@pytest.mark.tid("T12-09")
@pytest.mark.env_optional("throwaway PostgreSQL cluster")
def test_install_succeeds_for_a_non_superuser_cloud_owner_and_leaves_it_no_role_privileges(cloud, tmp_path):
    res = install(cloud, "tfai", tmp_path)
    assert res.returncode == 0 and "INSTALL_OK db=tfai" in res.stdout, res.stdout[-1500:] + res.stderr[-3000:]
    assert q(cloud, "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = 'tfai'") == [("tfai_migrator",)]
    assert q(cloud, "SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname = 'public'", "tfai") == \
        [("tfai_migrator",)]
    assert q(cloud, "SELECT count(*) > 50 FROM django_migrations", "tfai") == [(True,)]
    # Only the contract membership, plus PostgreSQL's automatic ADMIN grant to the creating role:
    # the cloud owner can neither SET ROLE to nor inherit any product role.
    # WP-09a: the backup roles add pg_read_all_data (inherited, never SET) and the owner role held by tfai_migrator
    # with SET only, as tfai_svc is.
    assert q(cloud, MEMBERSHIPS) == [("pg_read_all_data", "tfai_bk_owner", False, True, False),
                                     ("tfai_app", "cloud_owner", True, False, False),
                                     ("tfai_backup", "cloud_owner", True, False, False),
                                     ("tfai_bk_owner", "cloud_owner", True, False, False),
                                     ("tfai_bk_owner", "tfai_migrator", False, False, True),
                                     ("tfai_migrator", "cloud_owner", True, False, False),
                                     ("tfai_svc", "cloud_owner", True, False, False),
                                     ("tfai_svc", "tfai_migrator", False, False, True)]
    # The role passwords reached the roles through psql's environment, never through a command line (WP-09a, §12 of
    # the build note): every psql call is recorded, none carries a password, and each login works with its password.
    argv = (tmp_path / "psql_argv.log").read_text()
    assert argv.count("--END--") == ROLE_PASSWORD_SCRIPTS["ops/install_local.sh"]  # every call went through the spy
    for name, value in cloud["pw"].items():
        assert value not in argv, f"{name} was on a psql command line"
    # R1A-REV-003 (phase review TFAI-RR-R1A-PHASE-001): nor the installer's own password; psql's target is
    # TFAI_PG_SUPER_URL without it, and the password reaches psql as PGPASSWORD (ops/pg_target.py)
    owner_password = urlsplit(cloud["owner"]).password
    assert owner_password and owner_password not in argv, "the installer's password was on a psql command line"
    for call in argv.split("--END--\n")[:-1]:
        target = call.splitlines()[0]
        assert "password" not in target and "user=cloud_owner" in target, target
    for role, name in (("tfai_migrator", "TFAI_OPERATOR_DB_PASSWORD"), ("tfai_app", "TFAI_DB_PASSWORD"),
                       ("tfai_backup", "TFAI_BACKUP_DB_PASSWORD")):
        with psycopg.connect(host="127.0.0.1", port=cloud["port"], dbname="tfai", user=role,
                             password=cloud["pw"][name]) as c:
            assert c.execute("SELECT current_user").fetchone() == (role,)


@pytest.mark.tid("T12-09")
@pytest.mark.env_optional("throwaway PostgreSQL cluster")
def test_a_second_instance_on_the_same_cloud_cluster_accepts_the_existing_roles(cloud, tmp_path):
    res = install(cloud, "tfai_second", tmp_path)
    assert res.returncode == 0 and "INSTALL_OK db=tfai_second" in res.stdout, res.stdout[-1500:] + res.stderr[-3000:]
    assert ("tfai_migrator", "cloud_owner", True, False, True) not in q(cloud, MEMBERSHIPS)


@pytest.mark.tid("T12-09")
@pytest.mark.env_optional("throwaway PostgreSQL cluster")
def test_a_cloud_owner_that_can_set_role_to_a_product_role_is_refused(cloud, tmp_path):
    q(cloud, "GRANT tfai_app TO cloud_owner WITH INHERIT FALSE, SET TRUE")
    try:
        res = install(cloud, "tfai_third", tmp_path)
        assert res.returncode != 0 and "E-ROLE-CONTRACT" in res.stdout + res.stderr
        assert q(cloud, "SELECT count(*) FROM pg_database WHERE datname = 'tfai_third'") == [(0,)]
    finally:
        q(cloud, "REVOKE tfai_app FROM cloud_owner GRANTED BY postgres")


@pytest.mark.req("OPS-009")
@pytest.mark.env_optional("throwaway PostgreSQL cluster")
def test_a_backup_login_with_the_wrong_attributes_is_refused(cloud, tmp_path):
    """WP-09a (ops/db/10_backup_roles.sql): an existing tfai_backup that could bypass row level security, or a cloud
    owner that could act as the backup owner, stops the install before any migration."""
    q(cloud, "ALTER ROLE tfai_backup BYPASSRLS")
    try:
        res = install(cloud, "tfai_fourth", tmp_path)
        assert res.returncode != 0 and "E-ROLE-CONTRACT" in res.stdout + res.stderr, res.stdout[-1500:] + res.stderr[-1500:]
        if q(cloud, "SELECT count(*) FROM pg_database WHERE datname = 'tfai_fourth'") == [(1,)]:
            # 00_roles.sql creates the empty database before the backup role script runs: no migration ran in it
            assert q(cloud, "SELECT to_regclass('public.django_migrations') IS NULL", "tfai_fourth") == [(True,)]
    finally:
        q(cloud, "ALTER ROLE tfai_backup NOBYPASSRLS")
    q(cloud, "GRANT tfai_bk_owner TO cloud_owner WITH INHERIT FALSE, SET TRUE GRANTED BY postgres")
    try:
        res = install(cloud, "tfai_fifth", tmp_path)
        assert res.returncode != 0 and "E-ROLE-CONTRACT" in res.stdout + res.stderr, res.stdout[-1500:] + res.stderr[-1500:]
    finally:
        # the owner's automatic ADMIN grant stays (it granted tfai_bk_owner to tfai_migrator); only SET is taken back
        q(cloud, "REVOKE SET OPTION FOR tfai_bk_owner FROM cloud_owner GRANTED BY postgres")
    assert ("tfai_bk_owner", "cloud_owner", True, False, False) in q(cloud, MEMBERSHIPS)


# W9APW-REV-002: every psql spelling of a variable switch (-v NAME=, -vNAME=, --set=NAME=, --set NAME=, --variable=NAME=,
# --variable NAME=, and the same as separate Python list items) whose variable name looks like a secret.
_SECRET_SWITCH = re.compile(r"""(?i)(?<![\w-])(?:-v|--set|--variable)(?:=|\s*|['"]\s*,\s*)['"]?"""
                            r"""(\w*(?:password|passwd|pwd|secret|token|credential|api_?key)\w*)\s*=""")
# a command word that names psql: the bare name (found on PATH, so psql_spy sees it) or a path or variable (not seen)
_PSQL_WORD = re.compile(r"""(?i)[^\s"'();|&<>]*psql(?![\w.-])""")
# the two scripts that hand psql the role passwords, and how many psql calls each makes (all through psql_env)
ROLE_PASSWORD_SCRIPTS = {"ops/install_local.sh": 2, "release/upgrade.sh": 1}
# R1A-REV-003: psql_env, the one psql call of each: the target without its password, the password as PGPASSWORD
PSQL_ENV_CALL = 'PGPASSWORD="${t%%$\'\\n\'*}" psql "${t#*$\'\\n\'}" "$@"'


def _commands(text):
    """(first line number, command) for each logical line: backslash continuations joined, comment lines left out."""
    out, buf, start = [], "", None
    for n, line in enumerate(text.splitlines(), 1):
        if not buf and line.lstrip().startswith("#"):
            continue
        start = start or n
        if line.endswith("\\"):
            buf += line[:-1] + " "
            continue
        out.append((start, buf + line))
        buf, start = "", None
    if buf:
        out.append((start, buf))
    return out


def secret_switches(text):
    """(line, variable name) for every psql variable switch whose name looks like a secret."""
    return [(n, m.group(1)) for n, cmd in _commands(text) for m in _SECRET_SWITCH.finditer(cmd)]


def psql_words(text):
    """Every command word that names psql, as written."""
    return [m.group(0) for _, cmd in _commands(text) for m in _PSQL_WORD.finditer(cmd)]


@pytest.mark.req("OPS-009")
def test_the_psql_secret_guard_finds_every_switch_spelling_and_leaves_the_harmless_ones():
    """W9APW-REV-002: the guard's own synthetic cases."""
    unsafe = ['psql "$U" -v backup_password="$X" -f f.sql',
              'psql "$U" --set=backup_password=synthetic',
              'psql "$U" --set backup_password=synthetic',
              'psql "$U" --variable=app_pwd=synthetic',
              'psql "$U" --variable app_secret=synthetic',
              'psql "$U" -vapi_token=synthetic',
              'psql "$U" -v backup_password =synthetic',
              'psql "$U" -X -v ON_ERROR_STOP=1 \\\n  -v migrator_password="$P" -f ops/db/00_roles.sql',
              'subprocess.run(["psql", url, "-v", "backup_password=synthetic"])',
              'subprocess.run(["psql", url, "--set", "app_credential=synthetic"])']
    for case in unsafe:
        assert secret_switches(case), case
    harmless = ['psql "$U" -X -q -v ON_ERROR_STOP=1 -v dbname="$TFAI_DB_NAME" <<\'SQL\'',
                '\\getenv backup_password TFAI_BACKUP_DB_PASSWORD',
                'PGPASSWORD="$pass" psql -h 127.0.0.1 -U tfai_app -d postgres -XAtc "SELECT 1"',
                'psql --version',
                '# psql "$U" -v backup_password=synthetic (a comment)',
                'grep -v ON_ERROR_STOP=1 file']
    for case in harmless:
        assert not secret_switches(case), case
    assert psql_words('psql "$U" -c "SELECT 1"') == ["psql"]
    assert psql_words('/usr/lib/postgresql/17/bin/psql "$U"') == ["/usr/lib/postgresql/17/bin/psql"]
    assert psql_words('"$PG_BIN/psql" "$U"') == ["$PG_BIN/psql"]
    assert psql_words('$PSQL "$U"') == ["$PSQL"]
    assert psql_words('[ "$PSQL_MAJOR" -ge 16 ]') == []


@pytest.mark.req("OPS-009")
def test_no_install_or_release_script_puts_a_secret_on_a_psql_command_line():
    """WP-09a (build note §12): ops/ and release/ scripts give psql a password only through its environment
    (\\getenv), never as a variable switch, which any local user can read while psql runs."""
    files = sorted(p for d in ("ops", "release") for pattern in ("*.sh", "*.py") for p in (ROOT / d).rglob(pattern))
    bad = [f"{p.relative_to(ROOT)}:{n} {name}" for p in files for n, name in secret_switches(p.read_text())]
    assert len(files) > 5 and not bad, bad


@pytest.mark.req("OPS-009")
def test_the_role_password_scripts_call_the_psql_found_on_path():
    """W9APW-REV-002: the scripts that hand psql the role passwords call it by its bare name, so the recording psql
    of the install and upgrade tests sees every call (they also count the calls)."""
    for script, calls in ROLE_PASSWORD_SCRIPTS.items():
        text = (ROOT / script).read_text()
        # REL-R1-REV-008: upgrade.sh's PREFLIGHT tool check names psql (command -v) without calling it
        text = re.sub(r'(?m)^\[ -n "\$\{TFAI_PG_ADMIN_URL:-\}" \] && NEED\+=\(psql\)$', "", text)
        # R1A-REV-003: one psql word, in psql_env, which every call goes through (the password-free target)
        assert psql_words(text) == ["psql"], script
        assert sum(1 for _, cmd in _commands(text) if PSQL_ENV_CALL in cmd) == 1, script
        assert sum(1 for _, cmd in _commands(text) if re.match(r"\s*psql_env\s", cmd)) == calls, script


def _pg_target():
    spec = importlib.util.spec_from_file_location("pg_target", ROOT / "ops" / "pg_target.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.mark.req("OPS-009")
def test_the_psql_target_holds_no_password_and_the_password_comes_back_on_its_own_line():
    """R1A-REV-003 (phase review TFAI-RR-R1A-PHASE-001): ops/pg_target.py splits a connection string (URI or libpq
    key=value pairs) into its password and the same target without it; with no password in the string the caller's
    PGPASSWORD is used, else nothing (libpq's password file)."""
    split = _pg_target().split
    pw, target = split("postgresql://qa_owner:Synth%40pw%3A1@db.example.invalid:5433/neondb?sslmode=require", {})
    assert pw == "Synth@pw:1"
    assert conninfo_to_dict(target) == {"host": "db.example.invalid", "port": "5433", "dbname": "neondb",
                                        "user": "qa_owner", "sslmode": "require"}
    pw, target = split("host=127.0.0.1 port=55432 dbname=postgres user=postgres password='Synth pw'", {})
    assert pw == "Synth pw" and "password" not in conninfo_to_dict(target) and "Synth" not in target
    assert split("postgresql://qa_owner@db.example.invalid/neondb", {"PGPASSWORD": "FromEnv1"})[0] == "FromEnv1"
    assert split("postgresql://qa_owner:InUrl1@db.example.invalid/neondb", {"PGPASSWORD": "FromEnv1"})[0] == "InUrl1"
    assert split("postgresql://qa_owner@db.example.invalid/neondb", {})[0] == ""
    for bad, why in (("  ", "empty"), ("postgresql://u@h/d?no_such_option=1", "not a connection string"),
                     ("host=h password='a\nb'", "line break")):
        with pytest.raises(ValueError, match=why):
            split(bad, {})


@pytest.mark.req("OPS-009")
def test_the_psql_target_tool_reads_the_connection_string_from_the_environment_only():
    """The tool is called with a variable name; the connection string never is one of its arguments. A refusal prints
    nothing on standard output and no part of the string."""
    py = os.environ.get("TFAI_PYTHON") or sys.executable
    url = "postgresql://qa_owner:SynthPw-0123@db.example.invalid/neondb?sslmode=require"
    env = {k: v for k, v in os.environ.items() if not k.startswith("PG")}
    res = subprocess.run([py, "ops/pg_target.py", "QA_TARGET"], cwd=ROOT, env=dict(env, QA_TARGET=url),
                         capture_output=True, text=True, timeout=60)
    assert res.returncode == 0 and res.stderr == ""
    password, target = res.stdout.split("\n")[:2]
    assert password == "SynthPw-0123" and res.stdout == f"{password}\n{target}\n"
    assert conninfo_to_dict(target)["host"] == "db.example.invalid" and "SynthPw" not in target
    for value in ("", "host=h password='Synth\nPw-0123'"):
        res = subprocess.run([py, "ops/pg_target.py", "QA_TARGET"], cwd=ROOT, env=dict(env, QA_TARGET=value),
                             capture_output=True, text=True, timeout=60)
        assert res.returncode == 2 and res.stdout == "" and res.stderr.startswith("E-PG-TARGET: QA_TARGET: ")
        assert "Synth" not in res.stderr
    res = subprocess.run([py, "ops/pg_target.py"], cwd=ROOT, env=env, capture_output=True, text=True, timeout=60)
    assert res.returncode == 2 and res.stdout == ""
