"""B-22 / T12-09: the install bootstrap on a managed PostgreSQL whose administrator is not a superuser.

Neon, like most managed services, gives the project owner CREATEDB and CREATEROLE but not SUPERUSER.
Since PostgreSQL 16, such a role can only create a database OWNER <role> if it may SET ROLE to that
role, and it is automatically granted ADMIN on every role it creates. This test runs the real
ops/install_local.sh against a throwaway PostgreSQL cluster (never the shared test cluster) whose only
administrator is such a role, and checks the role contract afterwards.
"""
import os
import re
import secrets
import shutil
import socket
import subprocess
import time
from pathlib import Path

import psycopg
import pytest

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
    assert argv.count("--END--") >= 2
    for name, value in cloud["pw"].items():
        assert value not in argv, f"{name} was on a psql command line"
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


@pytest.mark.req("OPS-009")
def test_no_install_or_release_script_puts_a_password_on_a_psql_command_line():
    """WP-09a (build note §12): ops/ and release/ scripts give psql a password only through its environment
    (\\getenv), never as a -v variable, which any local user can read while psql runs."""
    scripts = sorted(p for d in ("ops", "release") for p in (ROOT / d).rglob("*.sh"))
    bad = [f"{p.relative_to(ROOT)}:{n}" for p in scripts for n, line in enumerate(p.read_text().splitlines(), 1)
           if re.search(r"(?i)-v\s+\w*(password|secret)\w*=", line)]
    assert len(scripts) > 5 and not bad, bad
