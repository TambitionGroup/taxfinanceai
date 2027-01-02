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
import io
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
HEAD = 82  # the schema head of this release (two kinds of users, banking 0048; worker/wrangler.toml SCHEMA_HEAD_MAX)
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


def script(name, inst, keys, upgrade_dir, check=None, cwd=None, **extra):
    key, pub = keys
    # REL-R1-REV-008: the tfai_test_* databases skip the production Worker configuration check unless a test gives one
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(upgrade_dir), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(key), TFAI_UPGRADE_WORKER_CONFIG="QA_SKIP", TFAI_UPGRADE_RESTORE_POINT="none")
    env.update(extra)
    for k in [k for k, v in env.items() if v is None]:
        del env[k]
    env.pop("TFAI_SOFTWARE_COMMIT", None)
    res = subprocess.run([f"release/{name}.sh"], cwd=cwd or ROOT, env=env, capture_output=True, text=True)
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
    assert steps(tmp_path / "u1") == [f"{s} {v}" for s in ("PREFLIGHT", "ROLES", "INVENTORY", "FENCE_ON", "BACKUP",
                                                           "FENCED_INVENTORY", "MIGRATE", "SMOKE", "FENCE_OFF")
                                       for v in ("START", "OK")]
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


def test_a_second_active_account_stops_the_upgrade_before_the_fence_and_nothing_changes(r0_tree, keys, tmp_path):
    """REL-R1-REV-008 (P-3): PREFLIGHT's read-only account check finds the second account before anything is written;
    the FENCED_INVENTORY step finds it as well when the unfenced checks are left out (test seam); the migration's own
    E-SECOND-USER guard stays behind both (tests/test_wp00_single_user.py)."""
    inst = r0_world("two", tmp_path, r0_tree)
    other = inst.user("upg-second")
    inst.sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
             "VALUES (%s, %s, 'CPA', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [inst.cid, other["id"]])
    before, state = inst.count(), inst.state()
    res = script("upgrade", inst, keys, tmp_path / "u2", check=False)
    assert res.returncode == 1 and "UPGRADE_FAILED step=PREFLIGHT" in res.stderr and "E-SECOND-USER" in res.stderr
    assert steps(tmp_path / "u2") == ["PREFLIGHT START", "PREFLIGHT FAILED"]
    assert inst.count() == before and inst.state() == state  # no fence, schema unchanged
    inv = json.loads((tmp_path / "u2" / "users_pre.json").read_text())
    assert (inv["users_active"], inv["member_users_active"], inv["result"]) == (2, 2, "E-SECOND-USER")
    assert inst.sql("SELECT role FROM tfai_membership ORDER BY role") == [("CPA",), ("OWNER",)]
    rb = script("rollback", inst, keys, tmp_path / "u2", check=True)
    assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst.state() == state
    res = script("upgrade", inst, keys, tmp_path / "u2b", check=False, TFAI_UPGRADE_FAULT="skip_unfenced_checks")
    assert res.returncode == 1 and "UPGRADE_FAILED step=FENCED_INVENTORY" in res.stderr and "E-SECOND-USER" in res.stderr
    assert steps(tmp_path / "u2b")[-3:] == ["BACKUP OK", "FENCED_INVENTORY START", "FENCED_INVENTORY FAILED"]
    assert inst.count() == before and inst.state() == dict(state, mode="MAINTENANCE")  # fence on, schema unchanged
    assert inst.code(inst.owner, "profile_set", company_id=inst.cid, fiscal_year_end="12-31",
                     fiscal_period_start="2026-02-01", functional_currency="CAD") == "E-MAINTENANCE"
    rb = script("rollback", inst, keys, tmp_path / "u2b", check=True)
    assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst.state() == state


def test_an_upgrade_killed_inside_the_migration_transaction_leaves_r0_unchanged(r0_tree, keys, tmp_path):
    inst = r0_world("kill", tmp_path, r0_tree)
    before, state = inst.count(), inst.state()
    key, pub = keys
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(tmp_path / "u3"), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(key), TFAI_UPGRADE_FAULT="hang_after:tenancy.0013_wp00_single_user",
               TFAI_UPGRADE_WORKER_CONFIG="QA_SKIP", TFAI_UPGRADE_RESTORE_POINT="none")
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
                                      "INVENTORY START", "INVENTORY OK", "FENCE_ON START", "FENCE_ON OK",
                                      "BACKUP SKIPPED_QA", "FENCED_INVENTORY START", "FENCED_INVENTORY OK",
                                      "MIGRATE START", "MIGRATE OK", "SMOKE START", "SMOKE OK",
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


LIVE = "e3562a66b305925b9583f40f6afc72817d0fbf13"  # in production since 2026-12-25 (update 6, schema head 62)


def test_the_nightly_backup_stands_for_the_archive_when_it_is_recent(r0_tree, keys, tmp_path):
    """TFAI-DEC-NEXT-005 (release/upgrade.md P-9): no archive is made for the release. Without a complete nightly set of
    the last 48 hours the upgrade stops before the fence; with one it goes from the release in production to this one."""
    from .test_wp09a_backup import Key, bk_login, out_json  # the local stand-in of the nightly agent
    with tarfile.open(fileobj=io.BytesIO(subprocess.run(["git", "-C", str(ROOT), "archive", LIVE], check=True,
                                                        capture_output=True).stdout)) as t:
        t.extractall(tmp_path / "live", filter="data")
    inst = r0_world("ngt", tmp_path, r0_tree)
    script("upgrade", inst, keys, tmp_path / "to_live", check=True, cwd=tmp_path / "live")
    inst.code_root = tmp_path / "live"
    before, state = inst.count(), inst.state()
    assert (state["schema_head"], state["mode"]) == (62, "NORMAL")

    def refused(name):
        res = script("upgrade", inst, keys, tmp_path / name, check=False, TFAI_UPGRADE_BACKUP="NIGHTLY")
        assert "E-UPGRADE-NIGHTLY" in res.stderr and "UPGRADE_FAILED step=PREFLIGHT" in res.stderr, res.stderr[-2000:]
        assert steps(tmp_path / name) == ["PREFLIGHT START", "PREFLIGHT FAILED"]
        assert inst.count() == before and inst.state() == state  # no fence, no change
        return res.stderr

    assert "there is no complete nightly backup" in refused("g1")
    key = Key(tmp_path / "gnupg")
    try:
        inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    finally:
        key.close()
    code = tmp_path / "registration_code"
    code.write_text(out_json(inst.manage("tfai_bk", "agent-register", "--label", "nightly",
                                         "--backup-authority"))["registration_code"])
    inst.manage("tfai_bk", "local-cycle", "--code-file", str(code), "--folder", str(tmp_path / "drive"),
                TFAI_BK_LOGIN_URL=bk_login(inst))
    (sid,), = inst.sql("SELECT set_id::text FROM tfai_bk.backup_set WHERE state = 'COMPLETE'")
    inst.sql("UPDATE tfai_bk.backup_set SET completed_at = completed_at - interval '49 hours'")
    assert "2 days, 1:" in refused("g2")
    # a later night that found nothing changed since that set confirms it
    inst.sql("INSERT INTO tfai_bk.backup_run (outcome, set_id) VALUES ('SKIPPED_UNCHANGED', %s)", [sid])

    res = script("upgrade", inst, keys, tmp_path / "g3", check=True, TFAI_UPGRADE_BACKUP="NIGHTLY")
    assert f"UPGRADE_OK schema_head={HEAD}" in res.stdout
    assert "BACKUP SKIPPED_NIGHTLY" in steps(tmp_path / "g3") and "BACKUP START" not in steps(tmp_path / "g3")
    named = json.loads((tmp_path / "g3" / "nightly_backup.json").read_text())
    assert named["set_id"] == sid and named["confirmed_at"] > named["completed_at"]
    assert not (tmp_path / "g3" / "pre_upgrade.age").exists() and not (tmp_path / "g3" / "backup_archive.txt").exists()
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (HEAD, "NORMAL") and inst.count() == before


# ---------------------------------------------------------------- REL-R1-REV-007, REL-R1-REV-008 (release check)
def r0_bare(label, tmp, code, companies=1):
    """An R0 installation of data class REAL with its Owner and ``companies`` companies holding a profile and a bank
    account only: no document, statement, record or work (the no-data premise of release/upgrade.md P-7)."""
    inst = R0Inst(label, tmp, code).install()
    pw = tmp / f"{inst.db}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    inst.manage("tfai_bootstrap", "--email", synth_email(f"upg-{label}"), "--password-file", str(pw))
    set_data_class(inst.super_url(), "REAL")
    record_test_compliance(inst.super_url())
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    inst.owner = {"id": uid, "email": email}
    inst.manage("tfai_entitlement", "--email", email, "--grant", "COMPANY_CREATE")
    inst.cids = []
    for n in range(companies):
        cid = inst.ok(inst.owner, "company_create", legal_name=f"ZZ Synthetic Test Co {n}")["company_id"]
        inst.settle(inst.owner, "profile_set", company_id=cid, fiscal_year_end="12-31",
                    fiscal_period_start="2026-01-01", functional_currency="CAD")
        inst.settle(inst.owner, "account_register", company_id=cid, kind="BANK", currency="CAD",
                    institution="Synthetic Bank", display_name="Chequing", identifier="4321")
        inst.cids.append(cid)
    inst.cid = inst.cids[0]
    return inst


def test_an_installation_without_owner_data_upgrades_with_its_verified_archive(r0_tree, keys, tmp_path):
    """REL-R1-REV-007: one company with setup only passes the inventory before the fence and under it; the archive
    is still taken and verified (data class REAL)."""
    inst = r0_bare("nd", tmp_path, r0_tree)
    res = script("upgrade", inst, keys, tmp_path / "n1", check=True, TFAI_UPGRADE_EXPECT_COMPANIES="1")
    assert f"UPGRADE_OK schema_head={HEAD}" in res.stdout
    assert "BACKUP OK" in steps(tmp_path / "n1") and (tmp_path / "n1" / "pre_upgrade.age").is_file()
    for name in ("inventory_pre.json", "inventory.json"):
        inv = json.loads((tmp_path / "n1" / name).read_text())
        assert (inv["result"], inv["companies"], inv["business_rows_total"], inv["users_active"]) == ("OK", 1, 0, 1)
        assert inv["expect_companies"] == 1 and "tfai_statement" in inv["business_rows"]
        assert inv["setup_rows"]["tfai_account"] == 1
        assert "ZZ Synthetic" not in json.dumps(inv)  # counts only, never a name
    assert inst.state()["schema_head"] == HEAD and inst.state()["mode"] == "NORMAL"


def test_an_unexpected_company_or_business_row_stops_the_upgrade_before_the_fence(r0_tree, keys, tmp_path):
    """REL-R1-REV-007: a second company, or a working paper (a business row with no source document), is found by the
    read-only INVENTORY step before the fence, with no data changed; with the unfenced checks left out (test seam) the
    FENCED_INVENTORY step stops before MIGRATE."""
    inst = r0_bare("ux", tmp_path, r0_tree, companies=2)
    state = inst.state()
    res = script("upgrade", inst, keys, tmp_path / "x1", check=False, TFAI_UPGRADE_EXPECT_COMPANIES="1")
    assert res.returncode == 1 and "UPGRADE_FAILED step=INVENTORY" in res.stderr and "E-UPGRADE-NOT-EMPTY" in res.stderr
    inv = json.loads((tmp_path / "x1" / "inventory_pre.json").read_text())
    assert (inv["companies"], inv["business_rows_total"], inv["result"]) == (2, 0, "E-UPGRADE-NOT-EMPTY")
    assert steps(tmp_path / "x1")[-2:] == ["INVENTORY START", "INVENTORY FAILED"] and inst.state() == state  # no fence
    script("upgrade", inst, keys, tmp_path / "x2", check=True, TFAI_UPGRADE_EXPECT_COMPANIES="2")  # n as expected
    # one company with a working paper: a business row with no source document
    inst2 = r0_bare("uw", tmp_path, r0_tree)
    tpl = [t for t in inst2.ok(inst2.owner, "workpaper_template_list", company_id=inst2.cid)["templates"]
           if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    inst2.ok(inst2.owner, "workpaper_template_activate", company_id=inst2.cid, template_id="GENERIC_DRAFT_V1",
             template_sha256=tpl["sha256"])
    inst2.ok(inst2.owner, "workpaper_create", company_id=inst2.cid, template_id="GENERIC_DRAFT_V1",
             title="Synthetic summary", period_start="2026-01-01", period_end="2026-12-31")
    assert inst2.sql("SELECT count(*) FROM tfai_source_record") == [(0,)]
    state2 = inst2.state()
    res = script("upgrade", inst2, keys, tmp_path / "x3", check=False, TFAI_UPGRADE_EXPECT_COMPANIES="1")
    assert res.returncode == 1 and "UPGRADE_FAILED step=INVENTORY" in res.stderr and "E-UPGRADE-NOT-EMPTY" in res.stderr
    inv = json.loads((tmp_path / "x3" / "inventory_pre.json").read_text())
    assert (inv["companies"], inv["business_rows"]["tfai_workpaper"], inv["business_rows"]["tfai_source_record"]) == \
        (1, 1, 0)
    assert inst2.state() == state2
    res = script("upgrade", inst2, keys, tmp_path / "x4", check=False, TFAI_UPGRADE_EXPECT_COMPANIES="1",
                 TFAI_UPGRADE_FAULT="skip_unfenced_checks")
    assert res.returncode == 1 and "UPGRADE_FAILED step=FENCED_INVENTORY" in res.stderr and \
        "E-UPGRADE-NOT-EMPTY" in res.stderr
    assert not (tmp_path / "x4" / "inventory_pre.json").exists() and "INVENTORY SKIPPED_TEST" in steps(tmp_path / "x4")
    assert steps(tmp_path / "x4")[-3:] == ["BACKUP OK", "FENCED_INVENTORY START", "FENCED_INVENTORY FAILED"]
    assert inst2.state() == dict(state2, mode="MAINTENANCE")  # fenced, schema unchanged
    rb = script("rollback", inst2, keys, tmp_path / "x4", check=True)
    assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst2.state() == state2


def _prod_config(path, **change):
    """A synthetic production Worker configuration made from the release's worker/wrangler.toml."""
    text = (ROOT / "worker" / "wrangler.toml").read_text()
    vals = {"PUBLIC_ORIGIN": "https://tfai-synthetic.example.workers.dev", "DATA_CLASS": "REAL",
            "KV": "0123456789abcdef0123456789abcdef"}
    vals.update(change)
    text = re.sub(r'(?m)^PUBLIC_ORIGIN = ""', f'PUBLIC_ORIGIN = "{vals["PUBLIC_ORIGIN"]}"', text)
    text = re.sub(r'(?m)^FORMER_ORIGIN = ""', f'FORMER_ORIGIN = "{vals.get("FORMER_ORIGIN", "")}"', text)
    text = re.sub(r'(?m)^DATA_CLASS = "SYNTHETIC"', f'DATA_CLASS = "{vals["DATA_CLASS"]}"', text)
    text = text.replace('id = "REPLACE_AT_DEPLOY"', f'id = "{vals["KV"]}"')
    path.write_text(text)
    return path


@pytest.fixture
def worker_cfg():
    """A configuration file in this checkout's worker/ directory (wrangler resolves main from there), removed after."""
    path = ROOT / "worker" / f"wrangler.test-{RUN}-{secrets.token_hex(3)}.toml"
    yield path
    path.unlink(missing_ok=True)


def test_the_worker_configuration_check_refuses_an_incomplete_production_configuration(worker_cfg, tmp_path):
    """REL-R1-REV-008 (P-4): the release's production Worker configuration and its dry-run build, checked before the
    upgrade; the binding values are filled in from binding.json after it."""
    def check(*args):
        return subprocess.run([PY, str(ROOT / "release/worker_config.py"), *args], capture_output=True, text=True)
    build = tmp_path / "build"
    build.mkdir()
    (build / "index.js").write_text("// synthetic bundle\n")
    _prod_config(worker_cfg)
    ok = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--build", str(build))
    assert ok.returncode == 0 and ok.stdout.strip() == "WORKER_CONFIG_OK", ok.stderr
    cases = {"PUBLIC_ORIGIN is not an https origin": dict(PUBLIC_ORIGIN=""),
             "FORMER_ORIGIN is neither empty nor another https origin": dict(FORMER_ORIGIN="https://tfai-synthetic.example.workers.dev"),
             "DATA_CLASS is not the instance's": dict(DATA_CLASS="SYNTHETIC"),
             "[[kv_namespaces]] must bind OAUTH_KV": dict(KV="REPLACE_AT_DEPLOY")}
    for want, change in cases.items():
        _prod_config(worker_cfg, **change)
        res = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--build", str(build))
        assert res.returncode == 1 and want in res.stderr and "E-UPGRADE-WORKER-CONFIG" in res.stderr, (want, res.stderr)
        assert "0123456789abcdef" not in res.stderr + res.stdout  # never the namespace id
    _prod_config(worker_cfg)
    text = worker_cfg.read_text()
    worker_cfg.write_text(text.replace(f'SCHEMA_HEAD_MAX = "{HEAD}"', f'SCHEMA_HEAD_MAX = "{HEAD - 1}"')
                          .replace('[vars]', '[vars]\nOAUTH_KV = "0123456789abcdef0123456789abcdef"'))
    res = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--build", str(build))
    assert "SCHEMA_HEAD_MIN and SCHEMA_HEAD_MAX" in res.stderr and "not in [vars]" in res.stderr
    _prod_config(worker_cfg)
    os.utime(build / "index.js", (1, 1))  # older than worker/src
    res = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--build", str(build))
    assert res.returncode == 1 and "older than worker/src" in res.stderr
    res = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--build", str(tmp_path / "none"))
    assert res.returncode == 1 and "no bundle" in res.stderr
    away = _prod_config(tmp_path / "wrangler.production.toml")
    res = check("check", "--config", str(away), "--data-class", "REAL")
    assert res.returncode == 1 and "not in this release's worker/ directory" in res.stderr
    binding = tmp_path / "binding.json"
    binding.write_text(json.dumps({"instance_uid": "00000000-0000-4000-8000-000000000001", "contract_digest": "ab" * 32,
                                   "schema_head": HEAD, "deploy_epoch": 3, "data_class": "REAL", "mode": "NORMAL"}))
    res = check("check", "--config", str(worker_cfg), "--data-class", "REAL", "--binding", str(binding))
    assert res.returncode == 1 and "INSTANCE_UID is not the upgraded instance's" in res.stderr
    res = check("fill", "--config", str(worker_cfg), "--binding", str(binding))
    assert res.returncode == 0 and res.stdout.strip() == "WORKER_CONFIG_OK", res.stderr
    filled = worker_cfg.read_text()
    assert 'DEPLOY_EPOCH = "3"' in filled and 'CONTRACT_DIGEST = "' + "ab" * 32 + '"' in filled
    assert filled.replace('"00000000-0000-4000-8000-000000000001"', '""').replace('"' + "ab" * 32 + '"', '""') \
        .replace('DEPLOY_EPOCH = "3"', 'DEPLOY_EPOCH = "1"') == _prod_config(tmp_path / "again.toml").read_text()


def test_preflight_stops_on_a_missing_interpreter_tool_or_worker_configuration_and_finds_the_main_venv(
        r0_tree, keys, tmp_path, worker_cfg):
    """REL-R1-REV-008: each of these fails at PREFLIGHT, before the fence and with nothing changed. From a new detached
    worktree of this commit, which has no .venv of its own, the script finds the main checkout's interpreter."""
    inst = r0_bare("pf", tmp_path, r0_tree)
    state = inst.state()

    def refused(d, want, **extra):
        res = script("upgrade", inst, keys, tmp_path / d, check=False, **extra)
        assert res.returncode == 1 and "UPGRADE_FAILED step=PREFLIGHT" in res.stderr and want in res.stderr, \
            (want, res.stderr[-2000:])
        assert steps(tmp_path / d) == ["PREFLIGHT START", "PREFLIGHT FAILED"] and inst.state() == state
        return res
    refused("p1", "E-UPGRADE-PYTHON", TFAI_PYTHON=str(tmp_path / "no-venv" / "python"))
    refused("p2", "E-UPGRADE-WORKER-CONFIG: TFAI_UPGRADE_WORKER_CONFIG is not set", TFAI_UPGRADE_WORKER_CONFIG=None)
    _prod_config(worker_cfg, KV="REPLACE_AT_DEPLOY")
    refused("p3", "[[kv_namespaces]] must bind OAUTH_KV", TFAI_UPGRADE_WORKER_CONFIG=str(worker_cfg))
    _prod_config(worker_cfg)
    refused("p4", "no bundle", TFAI_UPGRADE_WORKER_CONFIG=str(worker_cfg))
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    for tool in ("git", "bash", "dirname", "date", "mkdir", "cat", "sed", "head", "env", "psql"):
        found = subprocess.run(["bash", "-c", f"command -v {tool}"], capture_output=True, text=True).stdout.strip()
        if found:
            (bin_dir / tool).symlink_to(found)
    refused("p5", "E-UPGRADE-TOOL: age is not installed", PATH=str(bin_dir))
    # a new detached worktree of this commit; without TFAI_PYTHON the main checkout's .venv is used
    if not (ROOT / ".venv/bin/python").exists():
        pytest.skip("no .venv in the main checkout to find (the CI venv lives elsewhere)")
    wt = tmp_path / "wt"
    subprocess.run(["git", "-C", str(ROOT), "worktree", "add", "--detach", str(wt), "HEAD"], check=True,
                   capture_output=True)
    try:
        res = refused("p6", "E-UPGRADE-WORKER-CONFIG: TFAI_UPGRADE_WORKER_CONFIG is not set", TFAI_PYTHON=None,
                      TFAI_UPGRADE_WORKER_CONFIG=None, cwd=wt)
        assert "E-UPGRADE-PYTHON" not in res.stderr
    finally:
        subprocess.run(["git", "-C", str(ROOT), "worktree", "remove", "--force", str(wt)], capture_output=True)


def test_rollback_from_a_detached_worktree_finds_the_interpreter_the_upgrade_used(r0_tree, keys, tmp_path):
    """REL-R1-VER-003: release/rollback.sh resolves its interpreter as release/upgrade.sh does (release/python.sh). From
    a new detached worktree without a .venv and without TFAI_PYTHON, an upgrade stopped after the fence and before the
    migration is rolled back: ROLLBACK_NOT_NEEDED, the original head, the fence off. An unusable TFAI_PYTHON stops the
    rollback with nothing changed."""
    if not (ROOT / ".venv/bin/python").exists():
        pytest.skip("no .venv in the main checkout to find (the CI venv lives elsewhere)")
    inst = r0_world("rbwt", tmp_path, r0_tree)
    other = inst.user("upg-rbwt-second")
    inst.sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
             "VALUES (%s, %s, 'CPA', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [inst.cid, other["id"]])
    state = inst.state()
    wt = tmp_path / "wt"
    subprocess.run(["git", "-C", str(ROOT), "worktree", "add", "--detach", str(wt), "HEAD"], check=True,
                   capture_output=True)
    try:
        assert not (wt / ".venv").exists()
        res = script("upgrade", inst, keys, tmp_path / "r1", check=False, cwd=wt, TFAI_PYTHON=None,
                     TFAI_UPGRADE_FAULT="skip_unfenced_checks")
        assert res.returncode == 1 and "UPGRADE_FAILED step=FENCED_INVENTORY" in res.stderr, res.stderr[-2000:]
        assert inst.state() == dict(state, mode="MAINTENANCE")  # fenced, no migration
        bad = script("rollback", inst, keys, tmp_path / "r1", check=False, cwd=wt,
                     TFAI_PYTHON=str(tmp_path / "no-venv" / "python"))
        assert bad.returncode == 1 and "E-ROLLBACK-PYTHON" in bad.stderr and inst.state()["mode"] == "MAINTENANCE"
        rb = script("rollback", inst, keys, tmp_path / "r1", check=True, cwd=wt, TFAI_PYTHON=None)
        assert "ROLLBACK_NOT_NEEDED" in rb.stdout and inst.state() == state
        assert inst.state()["schema_head"] == 4 and inst.state()["mode"] == "NORMAL"
    finally:
        subprocess.run(["git", "-C", str(ROOT), "worktree", "remove", "--force", str(wt)], capture_output=True)


def test_the_retained_branch_is_made_under_the_fence_and_a_change_meanwhile_stops_the_upgrade(r0_tree, keys, tmp_path):
    """REL-R1-VER-004: the restore point (the retained branch of plan step C) is made at RESTORE_POINT, under the fence
    and before the migration; the upgrade goes on only when the typed name matches and the restore-point digest of
    the setup, binding and business tables did not change while the branch was made."""
    inst = r0_bare("rp", tmp_path, r0_tree)
    state = inst.state()
    res = script("upgrade", inst, keys, tmp_path / "q0", check=False, TFAI_UPGRADE_RESTORE_POINT=None)
    assert res.returncode == 1 and "E-UPGRADE-RESTORE-POINT" in res.stderr and inst.state() == state
    assert steps(tmp_path / "q0") == ["PREFLIGHT START", "PREFLIGHT FAILED"]

    def waiting(d, act, answer):
        """the upgrade waiting at RESTORE_POINT; ``act`` runs while it waits, then ``answer`` is typed"""
        key, pub = keys
        env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(tmp_path / d), TFAI_BACKUP_RECIPIENT=pub,
                   TFAI_BACKUP_IDENTITY=str(key), TFAI_UPGRADE_WORKER_CONFIG="QA_SKIP",
                   TFAI_UPGRADE_RESTORE_POINT="pre-r1-upgrade", TFAI_UPGRADE_EXPECT_COMPANIES="1")
        env.pop("TFAI_SOFTWARE_COMMIT", None)
        proc = subprocess.Popen(["release/upgrade.sh"], cwd=ROOT, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        seen = []
        for line in proc.stdout:
            seen.append(line)
            if line.startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"):
                break
        assert seen and seen[-1].startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"), "".join(seen)
        assert inst.state() == dict(state, mode="MAINTENANCE")  # fenced, not migrated
        act()
        out, _ = proc.communicate(answer + "\n", timeout=600)
        return proc.returncode, "".join(seen) + out

    # what the retained branch holds (R-2): the fenced R0 with its own binding, whose fence R0's own command turns off
    def contract():
        return {k: v for k, v in json.loads(inst.manage("tfai_contract").stdout).items() if k != "mode"}

    binding = contract()

    def r0_opens_the_fence():
        assert contract() == binding
        inst.manage("tfai_maintenance", "--off")
        assert inst.state() == state and contract() == binding
        inst.manage("tfai_maintenance", "--on")

    # a wrong name: stopped before the migration; R-1
    code, out = waiting("q1", r0_opens_the_fence, "pre-r1-upgrad")
    assert code == 1 and "E-UPGRADE-RESTORE-POINT" in out and "UPGRADE_FAILED step=RESTORE_POINT" in out
    assert steps(tmp_path / "q1")[-2:] == ["RESTORE_POINT START", "RESTORE_POINT FAILED"]
    assert "ROLLBACK_NOT_NEEDED" in script("rollback", inst, keys, tmp_path / "q1", check=True).stdout
    assert inst.state() == state
    # a setup change while the branch is made (the fence keeps the application out; here the cluster superuser writes)
    code, out = waiting("q2", lambda: inst.sql("UPDATE tfai_account SET display_name = 'Changed meanwhile'"),
                        "pre-r1-upgrade")
    assert code == 1 and "E-UPGRADE-DRIFT" in out and inst.state() == dict(state, mode="MAINTENANCE")
    before = json.loads((tmp_path / "q2" / "restore_point_before.json").read_text())
    after = json.loads((tmp_path / "q2" / "restore_point_after.json").read_text())
    assert [t for t in before["tables"] if before["tables"][t] != after["tables"][t]] == ["tfai_account"]
    assert "ROLLBACK_NOT_NEEDED" in script("rollback", inst, keys, tmp_path / "q2", check=True).stdout
    assert inst.state() == state
    # nothing changes while the branch is made: the upgrade completes and records the restore point
    code, out = waiting("q3", lambda: None, "pre-r1-upgrade")
    assert code == 0 and f"UPGRADE_OK schema_head={HEAD}" in out, out[-3000:]
    done = steps(tmp_path / "q3")
    at = done.index("RESTORE_POINT START")
    assert done[at - 1:at + 4] == ["FENCED_INVENTORY OK", "RESTORE_POINT START", "RESTORE_POINT OK", "MIGRATE START",
                                   "MIGRATE OK"] and done.index("FENCE_ON OK") < at
    assert (tmp_path / "q3" / "restore_point.txt").read_text().startswith("restore_point=pre-r1-upgrade digest=")
    assert inst.state()["schema_head"] == HEAD and inst.state()["mode"] == "NORMAL"
