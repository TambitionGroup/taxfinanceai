"""WP-00 upgrade and rollback (FSD 1.0 FU-14 §17; release/upgrade.md; OPS-002 upgrade and rollback evidence).

Each test installs the deployed R0 release (tag v0.1.0-phase1, extracted with ``git archive``) into its own
disposable ``tfai_test_upg*`` database, gives it synthetic R0 data (one Owner, one company, a statement and an
approved proposal) and runs ``release/upgrade.sh`` and ``release/rollback.sh`` from this checkout:

* a clean upgrade reaches the release's schema head with the data intact and the fence off;
* a second active account stops the migration transaction (E-SECOND-USER): nothing changes, the fence stays on, the
  rollback has nothing to restore;
* an upgrade killed inside the migration transaction leaves the database as before; the rollback turns the fence off
  and a new upgrade succeeds;
* a failure after the migrations committed is rolled back by restoring the pre-upgrade archive into a new database
  with the R0 code; the restored state equals the pre-upgrade state.

Everything is synthetic; no network."""
import json
import os
import re
import secrets
import signal
import subprocess
import sys
import tarfile
import time
from pathlib import Path
from urllib.parse import urlsplit

import psycopg
import pytest

from .b19_world import PY, ROOT, Inst, age_keys
from .conftest import RUN, psql_spy, record_test_compliance, set_data_class, synth_email
from .test_b05_banking import BANK_MAP

sys.path.insert(0, str(ROOT / "tools"))
from r0_roles import r0_roles_from  # noqa: E402

# A relative TFAI_PYTHON (the CI workflow sets .venv/bin/python) names the interpreter from the repository root. The R0
# tree and the release trees run it from their own directories, so it is made absolute here.
PY = PY if os.path.isabs(PY) else str(ROOT / PY)

R0_COMMIT = "554159cd9da9c4689a554939ca6450630a7aace6"  # tag v0.1.0-phase1, the deployed R0 (README_DOCS)
HEAD = 27  # the schema head of this release (WP-05 increment WP-05 F; worker/wrangler.toml SCHEMA_HEAD_MAX)
LINES = [{"account": "6200 Office", "side": "DEBIT", "amount": "120.00", "currency": "CAD"},
         {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]
COUNTED = ("auth_user", "tfai_company", "tfai_membership", "tfai_statement", "tfai_txn_line", "tfai_proposal",
           "tfai_source_record")
pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


@pytest.fixture(scope="module")
def r0_tree(tmp_path_factory):
    """The R0 release's files (``git archive`` of the tag's commit; the clone must hold it)."""
    if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{R0_COMMIT}^{{commit}}"]).returncode:
        pytest.fail(f"commit {R0_COMMIT} (tag v0.1.0-phase1) is not in this clone: git fetch origin tag v0.1.0-phase1")
    tmp = tmp_path_factory.mktemp("r0")
    tar = tmp / "r0.tar"
    subprocess.run(["git", "-C", str(ROOT), "archive", "-o", str(tar), R0_COMMIT], check=True)
    tree = tmp / "tree"
    with tarfile.open(tar) as t:
        t.extractall(tree, filter="data")
    # WP-09a: the cluster now holds the backup roles (ops/db/10_backup_roles.sql), and R0's role bootstrap refuses
    # any membership of tfai_migrator other than tfai_svc. The database of an R0 world is therefore created with this
    # release's 00_roles.sql, which differs from R0's only by accepting tfai_bk_owner -> tfai_migrator (checked
    # here); the R0 schema and data still come from R0's own migrations and code.
    r0_roles, roles = (tree / "ops/db/00_roles.sql").read_text(), (ROOT / "ops/db/00_roles.sql").read_text()
    assert r0_roles == r0_roles_from(roles), "00_roles.sql differs from R0 by more than the WP-09a allowance"
    (tree / "ops/db/00_roles.sql").write_text(roles)
    return tree


@pytest.fixture(scope="module")
def keys(tmp_path_factory):
    return age_keys(tmp_path_factory.mktemp("upgkeys"))


class R0Inst(Inst):
    """An instance installed and bootstrapped with the R0 release's code."""

    def __init__(self, label, tmp, code):
        super().__init__(label, tmp)
        self.db = f"tfai_test_upg{label}_{RUN}"
        self.code_root = code

    def env(self, **extra):
        return super().env(TFAI_SOFTWARE_COMMIT=R0_COMMIT, **extra)

    def install(self):
        res = subprocess.run(["ops/install_local.sh"], cwd=self.code_root, env=self.env(TFAI_PYTHON=PY), capture_output=True,
                             text=True)
        assert res.returncode == 0, res.stdout + res.stderr
        return self

    def manage(self, *args, check=True, **env):
        res = subprocess.run([PY, "manage.py", *args], cwd=self.code_root, env=self.env(**env), capture_output=True, text=True)
        if check:
            assert res.returncode == 0, (args, res.stdout, res.stderr)
        return res

    def count(self):
        return {t: self.sql(f"SELECT count(*) FROM {t}")[0][0] for t in COUNTED}

    def state(self):
        applied = [f"{a}.{n}" for a, n in self.sql("SELECT app, name FROM django_migrations ORDER BY app, name")]
        head, mode = self.sql("SELECT schema_head, mode FROM tfai_instance WHERE id = 1")[0]
        return {"applied": applied, "schema_head": head, "mode": mode}


def r0_world(label, tmp, code):
    """An R0 installation with synthetic data: the bootstrapped Owner, a company with profile, bank account,
    statement and an approved proposal."""
    inst = R0Inst(label, tmp, code).install()
    pw = tmp / f"{inst.db}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    inst.manage("tfai_bootstrap", "--email", synth_email(f"upg-{label}"), "--password-file", str(pw))
    set_data_class(inst.super_url(), "REAL")
    record_test_compliance(inst.super_url())
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    owner = {"id": uid, "email": email}
    inst.manage("tfai_entitlement", "--email", email, "--grant", "COMPANY_CREATE")
    cid = inst.ok(owner, "company_create", legal_name=f"CO-UPG{label.upper()} Synthetic")["company_id"]
    inst.settle(owner, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
            functional_currency="CAD")
    acct = inst.settle(owner, "account_register", company_id=cid, kind="BANK", currency="CAD", institution="Synthetic Bank",
                   display_name="Chequing", identifier="4321")["account_id"]
    smap = inst.ok(owner, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    csv = b"date,description,amount,ref\n2026-03-10,Synthetic chair,-120.00,\n"
    src = inst.register(owner, cid, csv, f"st-upg-{label}.csv", "text/csv")
    st = inst.ok(owner, "statement_import", company_id=cid, source_id=src, account_id=acct, mapping_id=smap,
                 period_start="2026-03-10", period_end="2026-03-10", opening="120.00", closing="0.00")["statement_id"]
    line = str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    ev = inst.ok(owner, "event_confirm", company_id=cid, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    p = inst.ok(owner, "proposal_create", company_id=cid, kind="EXPENSE", economic_event_id=ev,
                content={"entry_date": "2026-03-10", "memo": "Synthetic chair", "lines": LINES})
    p = inst.ok(owner, "proposal_validate", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p = inst.ok(owner, "proposal_submit", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    inst.ok(owner, "proposal_decide", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
            version_no=p["version_no"], content_sha256=p["content_sha256"], decision="APPROVE")
    inst.owner, inst.cid = owner, cid
    assert inst.state()["schema_head"] == 4 and inst.state()["mode"] == "NORMAL"
    return inst


def script(name, inst, keys, upgrade_dir, check=None, **extra):
    key, pub = keys
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(upgrade_dir), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(key), **extra)
    env.pop("TFAI_SOFTWARE_COMMIT", None)
    res = subprocess.run([f"release/{name}.sh"], cwd=ROOT, env=env, capture_output=True, text=True)
    if check is not None:
        assert (res.returncode == 0) == check, res.stdout[-4000:] + res.stderr[-4000:]
    return res


def steps(upgrade_dir):
    return [" ".join(line.split()[1:3]) for line in (upgrade_dir / "steps.log").read_text().splitlines()]


def test_the_r0_roles_allowance_admits_only_the_backup_membership_and_the_new_usage_comment(r0_tree, tmp_path):
    """W9APW-REV-001: this release's 00_roles.sql differs from R0's only by the WP-09a membership allowance and by its
    usage comment, which no longer puts the passwords on a psql command line; any other change is refused."""
    r0 = subprocess.run(["git", "-C", str(ROOT), "show", f"{R0_COMMIT}:ops/db/00_roles.sql"], check=True,
                        capture_output=True, text=True).stdout
    roles = (ROOT / "ops/db/00_roles.sql").read_text()
    header = roles.split("\n--\n", 1)[0]
    assert "\\getenv migrator_password TFAI_OPERATOR_DB_PASSWORD" in header and not re.search(r"-v\s*\w*password", header)
    assert r0_roles_from(roles) == r0
    assert r0_roles_from(roles.replace("-X -v ON_ERROR_STOP=1 -v dbname=tfai", "-X -v dbname=tfai")) != r0
    assert r0_roles_from(roles.replace("NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT PASSWORD %L',\n"
                                       "              :'app_password')",
                                       "NOCREATEROLE NOREPLICATION BYPASSRLS INHERIT PASSWORD %L',\n"
                                       "              :'app_password')", 1)) != r0
    for name, release_roles, want in (("ok", roles, 0), ("other", roles.replace("-- Usage, with the two", "-- Usage, with both"), 2)):
        r0_dir, rel_dir = tmp_path / f"r0_{name}", tmp_path / f"rel_{name}"
        for d, text in ((r0_dir, r0), (rel_dir, release_roles)):
            (d / "ops/db").mkdir(parents=True)
            (d / "ops/db/00_roles.sql").write_text(text)
        res = subprocess.run([PY, str(ROOT / "tools/r0_roles.py"), "--r0", str(r0_dir), "--release", str(rel_dir)],
                             capture_output=True, text=True)
        assert res.returncode == want, (name, res.stdout, res.stderr)
        assert ("R0_ROLES_ALLOWANCE_OK" in res.stdout) == (want == 0)


def test_an_r0_installation_upgrades_with_its_data_and_the_fence_off(r0_tree, keys, tmp_path):
    inst = r0_world("ok", tmp_path, r0_tree)
    before = inst.count()
    res = script("upgrade", inst, keys, tmp_path / "u1", check=True)
    assert f"UPGRADE_OK schema_head={HEAD}" in res.stdout
    assert steps(tmp_path / "u1") == [f"{s} {v}" for s in ("PREFLIGHT", "ROLES", "FENCE_ON", "BACKUP", "MIGRATE",
                                                           "SMOKE", "FENCE_OFF") for v in ("START", "OK")]
    after = inst.state()
    assert after["schema_head"] == HEAD and after["mode"] == "NORMAL"
    assert {"tenancy.0013_wp00_single_user", "operations.0011_wp00_scope_guard"} <= set(after["applied"])
    assert inst.count() == before  # nothing deleted
    assert inst.sql("SELECT role FROM tfai_membership") == [("OWNER",)]
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name IN ('member_invite', 'provider_policy_set', "
                    "'settings_change_propose', 'settings_change_decide')") == [(0,)]
    # WP-01: the R0 profile, designation and accounts become settings version 1, ACCEPTED, its values ENTERED (to be
    # confirmed in the Settings view) and the fields R0 never held listed as unresolved
    (v1,) = inst.sql("SELECT jsonb_build_object('no', version_no, 'state', state, 'origin', origin, 'content', content, "
                     "'unresolved', unresolved, 'provenance', provenance) FROM tfai_settings_version WHERE company_id = %s",
                     [inst.cid])[0]
    assert (v1["no"], v1["state"], v1["origin"], v1["provenance"]) == (1, "ACCEPTED", "R0_PROFILE", {})
    assert v1["content"]["fiscal"]["F-050"] == 12 and v1["content"]["fiscal"]["F-051"] == 31
    assert [(x["F-052"], x["F-053"], x["F-056"]) for x in v1["content"]["fiscal"]["periods"]] == \
        [("2026-01-01", "2026-12-31", "OPEN")]
    assert [(a["F-060"], a["F-064"]) for a in v1["content"]["accounts"]] == [("Chequing", "4321")]
    assert {"profile/F-012", "profile/F-013", "profile/F-016"} <= set(v1["unresolved"])
    audit = inst.sql("SELECT detail FROM tfai_audit_event WHERE action = 'UPGRADE_MIGRATED'")
    assert len(audit) == 1 and audit[0][0]["schema_head_before"] == 4 and audit[0][0]["schema_head_after"] == HEAD
    pre = json.loads((tmp_path / "u1" / "pre_state.json").read_text())
    assert pre["schema_head"] == 4 and pre["mode"] == "NORMAL"
    assert json.loads((tmp_path / "u1" / "post_state.json").read_text())["schema_head"] == HEAD
    assert (tmp_path / "u1" / "pre_upgrade.age").is_file()
    inst.settle(inst.owner, "profile_set", company_id=inst.cid, fiscal_year_end="12-31", fiscal_period_start="2026-02-01",
            functional_currency="CAD")  # the upgraded instance serves writes again
    again = script("upgrade", inst, keys, tmp_path / "u1", check=False)
    assert again.returncode == 2 and "already holds an upgrade" in again.stderr


def test_a_second_active_account_stops_the_upgrade_and_nothing_changes(r0_tree, keys, tmp_path):
    inst = r0_world("two", tmp_path, r0_tree)
    other = inst.user("upg-second")
    inst.sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
             "VALUES (%s, %s, 'CPA', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [inst.cid, other["id"]])
    before, state = inst.count(), inst.state()
    res = script("upgrade", inst, keys, tmp_path / "u2", check=False)
    assert res.returncode == 1 and "UPGRADE_FAILED step=MIGRATE" in res.stderr and "E-SECOND-USER" in res.stderr
    assert inst.count() == before and inst.state() == dict(state, mode="MAINTENANCE")  # fence on, schema unchanged
    assert inst.sql("SELECT role FROM tfai_membership ORDER BY role") == [("CPA",), ("OWNER",)]
    assert inst.code(inst.owner, "profile_set", company_id=inst.cid, fiscal_year_end="12-31",
                     fiscal_period_start="2026-02-01", functional_currency="CAD") == "E-MAINTENANCE"
    rb = script("rollback", inst, keys, tmp_path / "u2", check=True)
    assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst.state() == state


def test_an_upgrade_killed_inside_the_migration_transaction_leaves_r0_unchanged(r0_tree, keys, tmp_path):
    inst = r0_world("kill", tmp_path, r0_tree)
    before, state = inst.count(), inst.state()
    key, pub = keys
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(tmp_path / "u3"), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(key), TFAI_UPGRADE_FAULT="hang_after:tenancy.0013_wp00_single_user")
    proc = subprocess.Popen(["release/upgrade.sh"], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, start_new_session=True)
    seen = []
    for line in proc.stdout:
        seen.append(line)
        if line.startswith("UPGRADE_HANGING"):
            break
    assert seen and seen[-1].startswith("UPGRADE_HANGING"), "".join(seen)
    # the first migration is applied inside the open transaction, invisible to others (tfai_instance itself is
    # locked by the migration's ALTER TABLE until the transaction ends, so only django_migrations is read here)
    assert inst.sql("SELECT count(*) FROM django_migrations WHERE app = 'tenancy' AND name = %s",
                    ["0013_wp00_single_user"]) == [(0,)]
    os.killpg(proc.pid, signal.SIGKILL)
    proc.wait(timeout=30)
    deadline = time.time() + 30
    while inst.sql("SELECT count(*) FROM pg_stat_activity WHERE datname = %s AND pid <> pg_backend_pid() "
                   "AND usename = 'tfai_migrator'", [inst.db])[0][0] and time.time() < deadline:
        time.sleep(0.2)
    assert inst.count() == before and inst.state() == dict(state, mode="MAINTENANCE")
    assert steps(tmp_path / "u3")[-1] == "MIGRATE START"
    rb = script("rollback", inst, keys, tmp_path / "u3", check=True)
    assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst.state() == state
    assert "STEP ROLLBACK_FENCE_OFF OK" in (tmp_path / "u3" / "steps.log").read_text()
    res = script("upgrade", inst, keys, tmp_path / "u3b", check=True)  # a new attempt completes
    assert inst.state()["schema_head"] == HEAD and inst.count() == before


def test_a_failure_after_the_commit_is_rolled_back_by_restoring_the_pre_upgrade_archive(r0_tree, keys, tmp_path):
    inst = r0_world("smk", tmp_path, r0_tree)
    before, state = inst.count(), inst.state()
    res = script("upgrade", inst, keys, tmp_path / "u4", check=False, TFAI_UPGRADE_FAULT="smoke")
    assert res.returncode == 1 and "UPGRADE_FAILED step=SMOKE" in res.stderr
    assert inst.state()["schema_head"] == HEAD and inst.state()["mode"] == "MAINTENANCE"  # committed, fenced
    rb_db = f"tfai_test_upgrb_{RUN}"
    rb_url = inst.super_url(rb_db)
    no_prev = script("rollback", inst, keys, tmp_path / "u4", check=False)
    assert no_prev.returncode != 0 and "TFAI_PREVIOUS_RELEASE_DIR" in no_prev.stderr
    rb = script("rollback", inst, keys, tmp_path / "u4", check=True, TFAI_PREVIOUS_RELEASE_DIR=str(r0_tree),
                TFAI_ROLLBACK_DB_NAME=rb_db, TFAI_ROLLBACK_DB_URL=rb_url)
    assert f"ROLLBACK_RESTORED db={rb_db}" in rb.stdout
    with psycopg.connect(rb_url, autocommit=True) as c:
        restored = {t: c.execute(f"SELECT count(*) FROM {t}").fetchone()[0] for t in COUNTED}
        mode, head = c.execute("SELECT mode, schema_head FROM tfai_instance WHERE id = 1").fetchone()
        quarantined = c.execute("SELECT count(*) FROM tfai_company_quarantine").fetchone()[0]
    assert restored == before and head == state["schema_head"] == 4
    assert mode == "RESTORED_QUARANTINE" and quarantined == before["tfai_company"]
    assert json.loads((tmp_path / "u4" / "rollback_state.json").read_text())["applied"] == state["applied"]
    assert inst.state()["schema_head"] == HEAD  # the upgraded database is kept as it is, fenced, for diagnosis
    assert [s for s in steps(tmp_path / "u4") if s.startswith("ROLLBACK_RESTORE")] == ["ROLLBACK_RESTORE START",
                                                                                        "ROLLBACK_RESTORE OK"]
    assert Path(tmp_path / "u4" / "pre_upgrade.age").is_file()


def test_the_qa_backup_skip_is_refused_before_the_fence_on_an_instance_of_class_real(r0_tree, keys, tmp_path):
    inst = r0_world("qar", tmp_path, r0_tree)  # data class REAL (the harness admits the synthetic data)
    before, state = inst.count(), inst.state()
    res = script("upgrade", inst, keys, tmp_path / "u5", check=False, TFAI_UPGRADE_BACKUP="QA_NO_BACKUP")
    assert res.returncode == 1 and "UPGRADE_FAILED step=PREFLIGHT" in res.stderr and "E-UPGRADE-BACKUP-SKIP" in res.stderr
    assert inst.count() == before and inst.state() == state  # no fence, no change
    assert steps(tmp_path / "u5") == ["PREFLIGHT START", "PREFLIGHT FAILED"]


def test_the_qa_backup_skip_upgrades_a_synthetic_instance_without_an_archive(r0_tree, keys, tmp_path):
    """release/upgrade.md P-5: the QA project's upgrade (no Neon backup role before WP-09a)."""
    inst = R0Inst("qas", tmp_path, r0_tree).install()
    pw = tmp_path / f"{inst.db}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    inst.manage("tfai_bootstrap", "--email", synth_email("upg-qas"), "--password-file", str(pw))
    assert inst.sql("SELECT data_class FROM tfai_instance WHERE id = 1") == [("SYNTHETIC",)]
    res = script("upgrade", inst, keys, tmp_path / "u6", check=True, TFAI_UPGRADE_BACKUP="QA_NO_BACKUP")
    assert f"UPGRADE_OK schema_head={HEAD}" in res.stdout
    assert steps(tmp_path / "u6") == ["PREFLIGHT START", "PREFLIGHT OK", "ROLES START", "ROLES OK",
                                      "FENCE_ON START", "FENCE_ON OK",
                                      "BACKUP SKIPPED_QA", "MIGRATE START", "MIGRATE OK", "SMOKE START", "SMOKE OK",
                                      "FENCE_OFF START", "FENCE_OFF OK"]
    assert not (tmp_path / "u6" / "pre_upgrade.age").exists() and not (tmp_path / "u6" / "backup_archive.txt").exists()
    assert inst.state()["schema_head"] == HEAD and inst.state()["mode"] == "NORMAL"


def test_issue_0027_an_r0_installation_upgrades_with_the_archive_taken_by_the_operator_login(r0_tree, keys, tmp_path):
    """release/upgrade.md P-6: no superuser in the backup URL (as on Neon); the ROLES step creates or checks the backup
    roles and grants what the pre-upgrade backup needs, which then reads every row through tfai_bk_owner."""
    inst = r0_world("op", tmp_path, r0_tree)
    before = inst.count()
    migrator = (f"postgresql://tfai_migrator:{os.environ['TFAI_OPERATOR_DB_PASSWORD']}@{os.environ['TFAI_DB_HOST']}:"
                f"{os.environ['TFAI_DB_PORT']}/{inst.db}")
    assert inst.sql("SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = 'tfai_migrator'") == [(False,)]
    spy, argv = psql_spy(tmp_path)
    res = script("upgrade", inst, keys, tmp_path / "u7", check=True, TFAI_BACKUP_DB_URL=migrator,
                 TFAI_PG_ADMIN_URL=inst.super_url(), PATH=f"{spy}:{os.environ['PATH']}")
    assert f"UPGRADE_OK schema_head={HEAD}" in res.stdout
    assert steps(tmp_path / "u7")[:4] == ["PREFLIGHT START", "PREFLIGHT OK", "ROLES START", "ROLES OK"]
    # the ROLES step ran ops/db/10_backup_roles.sql through psql without the tfai_backup password on its command line
    # (build note §12)
    backup_password = inst.env()["TFAI_BACKUP_DB_PASSWORD"]
    assert backup_password and argv.read_text().count("--END--") == 1 and backup_password not in argv.read_text()
    # R1A-REV-003 (phase review TFAI-RR-R1A-PHASE-001): nor the admin URL's own password; psql's target is the URL
    # without it, and the password reaches psql as PGPASSWORD (ops/pg_target.py)
    admin_password = urlsplit(inst.super_url()).password
    assert admin_password and admin_password not in argv.read_text()
    target = argv.read_text().splitlines()[0]
    assert "password" not in target and "user=postgres" in target and f"dbname={inst.db}" in target
    assert "BACKUP_ROLES_GRANTED" in (tmp_path / "u7" / "roles.json").read_text()
    assert inst.count() == before and inst.state()["schema_head"] == HEAD
    key, _ = keys
    plain = tmp_path / "u7" / "pre_upgrade.tar"
    subprocess.run(["age", "-d", "-i", str(key), "-o", str(plain), str(tmp_path / "u7" / "pre_upgrade.age")], check=True,
                   capture_output=True)
    with tarfile.open(plain) as t:
        man = json.loads(t.extractfile("manifest.json").read())
    for table in COUNTED:
        assert man["tables"][table]["rows"] == before[table], table
