"""The upgrade production takes next (release/R1, OPS-002, OPS-007): from the deployed first release to this one.

tests/test_wp00_upgrade.py starts from R0. Production no longer runs R0: it was upgraded to ``0c11ea8`` (schema head
36) and then got its backup key, a backup agent, a first complete backup set, an intake agent and a compliance
decision. This test builds that installation with the deployed release's own files (``git archive``) and history, takes
the release checked out here through ``release/upgrade.sh`` as plan step D does (data class REAL, one company, no
business row, the retained branch made under the fence), and shows that

* the schema head is this release's, with every set-up row kept and the next night's backup running;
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
from .test_wp00_upgrade import PY, ROOT, keys, r0_bare, r0_tree, script, steps  # noqa: F401  (fixtures)
from .test_wp09a_backup import Key, bk_login, out_json

DEPLOYED = "0c11ea87ce2d53dab39f4a35153b8ff369bc53b7"  # in production since 2026-12-22 (release/R1 plan)
SETUP = ("auth_user", "tfai_company", "tfai_membership", "tfai_account", "tfai_settings_version", "tfai_profile_version",
         "tfai_compliance_event", "tfai_connection", "tfai_agent", "tfai_agent_secret", "tfai_bk.backup_key",
         "tfai_bk.backup_set")
pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


def head_of(tree):
    return int(re.search(r'(?m)^SCHEMA_HEAD_MAX *= *"(\d+)"', (tree / "worker/wrangler.toml").read_text())[1])


@pytest.fixture(scope="module")
def deployed_tree(tmp_path_factory):
    """The deployed release's files (``git archive`` of its commit; the clone must hold it)."""
    if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{DEPLOYED}^{{commit}}"]).returncode:
        pytest.fail(f"commit {DEPLOYED} is not in this clone")
    tmp = tmp_path_factory.mktemp("deployed")
    subprocess.run(["git", "-C", str(ROOT), "archive", "-o", str(tmp / "d.tar"), DEPLOYED], check=True)
    with tarfile.open(tmp / "d.tar") as t:
        t.extractall(tmp / "tree", filter="data")
    return tmp / "tree"


def rows(inst):
    """Every set-up row as text, so that a changed value shows and not only a changed count."""
    return {t: sorted(r[0] for r in inst.sql(f"SELECT to_jsonb(x)::text FROM {t} x")) for t in SETUP}


def night(inst, code, folder):
    """One night of the local K4 stand-in with the code of the release that serves the database."""
    return out_json(inst.manage("tfai_bk", "local-cycle", "--code-file", str(code), "--folder", str(folder),
                                TFAI_BK_LOGIN_URL=bk_login(inst)))


def logged(out):
    return [tuple(x[:2]) for x in out["log"]]


def test_the_deployed_release_upgrades_to_this_one_and_its_retained_copy_still_runs(
        r0_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    old_head, new_head = head_of(deployed_tree), head_of(ROOT)
    assert (old_head, new_head) == (36, 44)
    # ---- production's history: R0, the deployed release's own upgrade, then its set-up with its own commands
    inst = r0_bare("prv", tmp_path, r0_tree)
    res = script("upgrade", inst, keys, tmp_path / "first", check=True, cwd=deployed_tree,
                 TFAI_UPGRADE_EXPECT_COMPANIES="1")
    assert f"UPGRADE_OK schema_head={old_head}" in res.stdout
    inst.code_root = deployed_tree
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
    state, before = inst.state(), rows(inst)
    assert (state["schema_head"], state["mode"]) == (old_head, "NORMAL") and len(before["tfai_agent"]) == 2
    binding = {k: v for k, v in json.loads(inst.manage("tfai_contract").stdout).items() if k != "mode"}

    # ---- plan step D with this release: it waits under the fence while the retained copy is made
    age_key, pub = keys
    env = dict(inst.env(), TFAI_PYTHON=PY, TFAI_UPGRADE_DIR=str(tmp_path / "second"), TFAI_BACKUP_RECIPIENT=pub,
               TFAI_BACKUP_IDENTITY=str(age_key), TFAI_UPGRADE_WORKER_CONFIG="QA_SKIP",
               TFAI_UPGRADE_RESTORE_POINT="pre-r1-upgrade-2", TFAI_UPGRADE_EXPECT_COMPANIES="1")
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
    out, _ = proc.communicate("pre-r1-upgrade-2\n", timeout=600)
    out = "".join(seen) + out
    assert with_copy.returncode == 0, with_copy.stderr
    assert proc.returncode == 0 and f"UPGRADE_OK schema_head={new_head}" in out, out[-4000:]
    assert steps(tmp_path / "second") == [f"{s} {v}" for s in (
        "PREFLIGHT", "ROLES", "INVENTORY", "FENCE_ON", "BACKUP", "FENCED_INVENTORY", "RESTORE_POINT", "MIGRATE", "SMOKE",
        "FENCE_OFF") for v in ("START", "OK")]
    inventory = json.loads((tmp_path / "second" / "inventory.json").read_text())
    assert (inventory["result"], inventory["companies"], inventory["business_rows_total"]) == ("OK", 1, 0)

    # ---- upgraded: only the new migrations were added, every set-up row is as before, the next night's backup runs
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (new_head, "NORMAL")
    assert set(after["applied"]) - set(state["applied"]) == {"banking.0023_rel_r1_use", "banking.0024_rel_r1_upd",
                                                            "banking.0025_rel_r1_fix", "banking.0026_rel_r1_fck",
                                                            "banking.0027_rel_r1_rck", "banking.0028_rel_r1_nck",
                                                            "banking.0029_rel_r1_tck", "banking.0030_rel_r1_lbl"}
    assert rows(inst) == before
    inst.code_root = ROOT
    second = night(inst, code, folder)
    assert ("RELEASED", first["set_id"]) in logged(second) and second["outcome"] == "MATERIALIZED", second
    assert second["set_id"] != first["set_id"]

    # ---- R-2: the retained copy with the deployed release's own code
    inst.db, inst.code_root = copy, deployed_tree
    assert inst.state() == dict(state, mode="MAINTENANCE") and rows(inst) == before
    inst.manage("tfai_maintenance", "--off")
    assert inst.state() == state
    assert {k: v for k, v in json.loads(inst.manage("tfai_contract").stdout).items() if k != "mode"} == binding
    assert inst.ok(inst.owner, "company_list")["companies"]
    again = night(inst, code, folder)
    assert ("RELEASED", first["set_id"]) in logged(again), again
