"""The upgrade production takes next (release/R1, OPS-002, OPS-007): from the deployed release to this one.

tests/test_wp00_upgrade.py starts from R0. Production no longer runs R0: it was upgraded to ``0c11ea8`` (schema head
36), got its backup key, agents, backup sets and a compliance decision, and was upgraded to ``cf7cb65`` (schema head 44),
``506fdf0`` (48), ``9438300`` (49), ``a775f8d`` (55), ``d27d071`` (61), ``e3562a6`` (62),
``1fd29df`` (78) and ``d4fc44f`` (79). It holds the Owner's records. This test
builds that installation with the released commits' own files (``git archive``) and history, with synthetic records, takes the
release checked out here through ``release/upgrade.sh`` as the plan of
update 9 does (data class REAL, records present, the nightly backup in place of an archive, here with the retained branch made
under the fence), and shows that

* the schema head is this release's, with every set-up row and every record kept with its values and the next night's backup
  running;
* the retained copy (a database copied while the upgrade waits, in place of the Neon branch) is served by the deployed
  release's own code again: same binding, same data, the fence turned off by its own command, a backup night.

Everything is synthetic; no network."""
import json
import re
import secrets
import subprocess
import tarfile

import pytest

from .conftest import RUN
from operations.management.commands.tfai_upgrade_migrate import BUSINESS_TABLES

from .test_wp00_upgrade import PY, ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)
from .test_wp09a_backup import Key, bk_login, out_json

FIRST = "0c11ea87ce2d53dab39f4a35153b8ff369bc53b7"  # in production from 2026-12-22 to 2026-12-23
SECOND = "cf7cb6597869fce9fc0e6dfa4d4b0a0aa94acce5"  # in production from 2026-12-23 to 2026-12-24 (update 1)
THIRD = "506fdf016fa2a5e4bbfe6a3e44f4b8a03b61a8bd"  # in production on 2026-12-24 (update 2)
FOURTH = "94383001e4049472ef60f26eb477da238ffe235a"  # in production on 2026-12-24 (update 3)
FIFTH = "a775f8dd250bdf5eb55e8d40ce03ec94f160b2b8"  # in production from 2026-12-24 to 2026-12-25 (update 4)
SIXTH = "d27d071f9350e15879eac9c5b4be27e9229569b8"  # in production on 2026-12-25 (update 5)
SEVENTH = "e3562a66b305925b9583f40f6afc72817d0fbf13"  # in production from 2026-12-25 to 2026-12-28 (update 6)
EIGHTH = "1fd29df278de24429a3651bfb9c83eedc8408561"  # in production on 2026-12-28 (update 7)
DEPLOYED = "d4fc44f41c8e0b31d63b74cc037ffd4cc8a1beee"  # update 8, the release that update 9 starts from
SETUP = ("auth_user", "tfai_company", "tfai_membership", "tfai_account", "tfai_settings_version", "tfai_profile_version",
         "tfai_compliance_event", "tfai_connection", "tfai_agent", "tfai_agent_secret", "tfai_bk.backup_key",
         "tfai_bk.backup_set")
pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


def head_of(tree):
    return int(re.search(r'(?m)^SCHEMA_HEAD_MAX *= *"(\d+)"', (tree / "worker/wrangler.toml").read_text())[1])


def tree_of(commit, tmp_path_factory):
    """A released commit's files (``git archive``; the clone must hold it)."""
    if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{commit}^{{commit}}"]).returncode:
        pytest.fail(f"commit {commit} is not in this clone")
    tmp = tmp_path_factory.mktemp("released")
    subprocess.run(["git", "-C", str(ROOT), "archive", "-o", str(tmp / "d.tar"), commit], check=True)
    with tarfile.open(tmp / "d.tar") as t:
        t.extractall(tmp / "tree", filter="data")
    return tmp / "tree"


@pytest.fixture(scope="module")
def first_tree(tmp_path_factory):
    return tree_of(FIRST, tmp_path_factory)


@pytest.fixture(scope="module")
def second_tree(tmp_path_factory):
    return tree_of(SECOND, tmp_path_factory)


@pytest.fixture(scope="module")
def third_tree(tmp_path_factory):
    return tree_of(THIRD, tmp_path_factory)


@pytest.fixture(scope="module")
def fourth_tree(tmp_path_factory):
    return tree_of(FOURTH, tmp_path_factory)


@pytest.fixture(scope="module")
def fifth_tree(tmp_path_factory):
    return tree_of(FIFTH, tmp_path_factory)


@pytest.fixture(scope="module")
def sixth_tree(tmp_path_factory):
    return tree_of(SIXTH, tmp_path_factory)


@pytest.fixture(scope="module")
def seventh_tree(tmp_path_factory):
    return tree_of(SEVENTH, tmp_path_factory)


@pytest.fixture(scope="module")
def eighth_tree(tmp_path_factory):
    return tree_of(EIGHTH, tmp_path_factory)


@pytest.fixture(scope="module")
def deployed_tree(tmp_path_factory):
    return tree_of(DEPLOYED, tmp_path_factory)


def rows(inst):
    """Every set-up row as text, so that a changed value shows and not only a changed count. A new empty column shows nothing."""
    return {t: sorted(r[0] for r in inst.sql(f"SELECT jsonb_strip_nulls(to_jsonb(x))::text FROM {t} x")) for t in SETUP}


def records(inst):
    """The rows of every business table that holds one, in the same way."""
    there = [t for t in BUSINESS_TABLES if inst.sql(f"SELECT to_regclass('{t}') IS NOT NULL")[0][0]]  # an older head has fewer
    all_ = {t: sorted(r[0] for r in inst.sql(f"SELECT jsonb_strip_nulls(to_jsonb(x))::text FROM {t} x")) for t in there}
    return {t: r for t, r in all_.items() if r}


def kept(before, after):
    """Every row of before is still there with every value it had; the columns that a later release adds do not count."""
    for table, old in before.items():
        new = [json.loads(r) for r in after.get(table, [])]
        assert len(new) == len(old), table
        for row in map(json.loads, old):
            assert any(all(k in n and n[k] == v for k, v in row.items()) for n in new), (table, row)
    return True


def night(inst, code, folder):
    """One night of the local K4 stand-in with the code of the release that serves the database."""
    return out_json(inst.manage("tfai_bk", "local-cycle", "--code-file", str(code), "--folder", str(folder),
                                TFAI_BK_LOGIN_URL=bk_login(inst)))


def with_nightly_backup(inst, tmp_path):
    """The backup key, the nightly agent and one night, made with the commands of the release that serves the database."""
    key = Key(tmp_path / "gnupg")
    try:
        inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    finally:
        key.close()
    code, folder = tmp_path / "registration_code", tmp_path / "drive"
    code.write_text(out_json(inst.manage("tfai_bk", "agent-register", "--label", "production-k4",
                                         "--backup-authority"))["registration_code"])
    first = night(inst, code, folder)
    assert first["outcome"] == "MATERIALIZED"
    return code, folder, first


def logged(out):
    return [tuple(x[:2]) for x in out["log"]]


def test_the_deployed_release_upgrades_to_this_one_and_its_retained_copy_still_runs(
        r0_tree, first_tree, second_tree, third_tree, fourth_tree, fifth_tree, sixth_tree, seventh_tree,  # noqa: F811
        eighth_tree, deployed_tree, keys, tmp_path):
    old_head, new_head = head_of(deployed_tree), head_of(ROOT)
    assert (old_head, new_head) == (79, 80)
    # ---- production's history: R0 (here with synthetic records), the upgrades of the nine releases since, each with its
    # own script, then the set-up with the deployed release's commands
    inst = r0_world("prv", tmp_path, r0_tree)
    script("upgrade", inst, keys, tmp_path / "to_first", check=True, cwd=first_tree)
    script("upgrade", inst, keys, tmp_path / "to_second", check=True, cwd=second_tree)
    script("upgrade", inst, keys, tmp_path / "to_third", check=True, cwd=third_tree)
    script("upgrade", inst, keys, tmp_path / "to_fourth", check=True, cwd=fourth_tree)
    script("upgrade", inst, keys, tmp_path / "to_fifth", check=True, cwd=fifth_tree)
    script("upgrade", inst, keys, tmp_path / "to_sixth", check=True, cwd=sixth_tree)
    script("upgrade", inst, keys, tmp_path / "to_seventh", check=True, cwd=seventh_tree)
    script("upgrade", inst, keys, tmp_path / "to_eighth", check=True, cwd=eighth_tree)
    res = script("upgrade", inst, keys, tmp_path / "first", check=True, cwd=deployed_tree)
    assert f"UPGRADE_OK schema_head={old_head}" in res.stdout
    inst.code_root = deployed_tree
    inst.manage("tfai_installation", "--edition", "PLATFORM", "--by", "Owner")
    code, folder, first = with_nightly_backup(inst, tmp_path)
    inst.manage("tfai_bk", "agent-register", "--label", "production-intake")
    paths, account, projects = inst.sql("SELECT paths, google_account, cloud_project_ids FROM tfai_compliance_event "
                                        "ORDER BY id DESC LIMIT 1")[0]
    decision = tmp_path / "decision.json"
    decision.write_text(json.dumps({
        "paths": dict(paths, AI_DRIVE_CONNECTOR="NOT_USED"), "google_account": account, "cloud_project_ids": projects,
        "documents": [{"url": "https://example.invalid/terms", "version": "2026-12-22", "sha256": "ab" * 32}],
        "lifecycle": {"accounting_retention": "statutory period", "on_disconnection": "no deletion of ledger"},
        "note": "synthetic test decision"}))
    inst.manage("tfai_compliance_decide", "--file", str(decision), "--as", inst.owner["email"])
    state, before, held = inst.state(), rows(inst), records(inst)
    assert {"tfai_statement", "tfai_txn_line", "tfai_proposal", "tfai_economic_event"} <= set(held)
    assert (state["schema_head"], state["mode"]) == (old_head, "NORMAL") and len(before["tfai_agent"]) == 2
    binding = {k: v for k, v in json.loads(inst.manage("tfai_contract").stdout).items() if k != "mode"}

    # ---- plan step D with this release: it waits under the fence while the retained copy is made
    age_key, pub = keys
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(tmp_path / "second"), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(age_key), TFAI_UPGRADE_WORKER_CONFIG="QA_SKIP",
               TFAI_UPGRADE_RESTORE_POINT="pre-r1-update-9", TFAI_UPGRADE_BACKUP="NIGHTLY")
    env.pop("TFAI_SOFTWARE_COMMIT", None)
    proc = subprocess.Popen(["release/upgrade.sh"], cwd=ROOT, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    seen = []
    for line in proc.stdout:
        seen.append(line)
        if line.startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"):
            break
    assert seen and seen[-1].startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"), "".join(seen)
    assert inst.state() == dict(state, mode="MAINTENANCE")
    db, copy = inst.db, f"tfai_test_upgprvcopy_{RUN}_{secrets.token_hex(2)}"
    with_copy = subprocess.run(["psql", inst.super_url("postgres"), "-Xqc", f'CREATE DATABASE {copy} TEMPLATE {db}'],
                               capture_output=True, text=True)
    out, _ = proc.communicate("pre-r1-update-9\n", timeout=600)
    out = "".join(seen) + out
    assert with_copy.returncode == 0, with_copy.stderr
    assert proc.returncode == 0 and f"UPGRADE_OK schema_head={new_head}" in out, out[-4000:]
    both = lambda *names: [f"{s} {v}" for s in names for v in ("START", "OK")]  # noqa: E731
    assert steps(tmp_path / "second") == both("PREFLIGHT", "ROLES", "INVENTORY", "FENCE_ON") + ["BACKUP SKIPPED_NIGHTLY"] \
        + both("FENCED_INVENTORY", "RESTORE_POINT", "MIGRATE", "SMOKE", "FENCE_OFF")
    assert json.loads((tmp_path / "second" / "nightly_backup.json").read_text())["set_id"] == first["set_id"]
    inventory = json.loads((tmp_path / "second" / "inventory.json").read_text())
    assert (inventory["result"], inventory["companies"], inventory["business_rows_total"]) == ("OK", 1, sum(map(len, held.values())))

    # ---- upgraded: only the new migrations were added, every set-up row has its values, the next night's backup runs
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (new_head, "NORMAL")
    assert set(after["applied"]) - set(state["applied"]) == {"banking.0066_real_year"}
    assert kept(before, rows(inst)) and kept(held, records(inst))
    inst.code_root = ROOT
    second = night(inst, code, folder)
    assert ("RELEASED", first["set_id"]) in logged(second) and second["outcome"] == "MATERIALIZED", second
    assert second["set_id"] != first["set_id"]

    # ---- R-2: the retained copy with the deployed release's own code
    inst.db, inst.code_root = copy, deployed_tree
    assert inst.state() == dict(state, mode="MAINTENANCE") and rows(inst) == before and records(inst) == held
    inst.manage("tfai_maintenance", "--off")
    assert inst.state() == state
    assert {k: v for k, v in json.loads(inst.manage("tfai_contract").stdout).items() if k != "mode"} == binding
    assert inst.ok(inst.owner, "company_list")["companies"]
    again = night(inst, code, folder)
    assert ("RELEASED", first["set_id"]) in logged(again), again
