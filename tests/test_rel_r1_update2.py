"""The Owner's script for production update 2 (release/R1/update2.sh and update2.py; plan TFAI-DEPLOY-R1-004, steps 1 to 5;
OPS-002, OPS-007), run from start to end against a local installation at the deployed release ``cf7cb65`` that holds
synthetic records. What is real and what is a stand-in: tests/test_rel_r1_update1.py. Everything synthetic; no network."""
import json
import secrets
import shutil
import subprocess

import pytest

from .test_rel_r1_previous_release import SECOND as DEPLOYED
from .test_rel_r1_previous_release import first_tree, records, rows  # noqa: F401  (fixture)
from .test_rel_r1_previous_release import second_tree as deployed_tree  # noqa: F401  (fixture)
from .test_rel_r1_update1 import Desk
from .test_wp00_upgrade import ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


class Desk2(Desk):
    """The Owner's home directory as update 1 left it."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        super().__init__(tmp, inst, keys)
        subprocess.run([shutil.which("git"), "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1u1"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1/worker/wrangler.production.toml").read_text()
        for k in ("MIN", "MAX"):
            assert f'SCHEMA_HEAD_{k} = "36"' in toml
            toml = toml.replace(f'SCHEMA_HEAD_{k} = "36"', f'SCHEMA_HEAD_{k} = "44"')
        (self.home / "tfai-r1u1/worker/wrangler.production.toml").write_text(toml)
        (self.stub / "head").write_text("44")
        (self.stub / "next_head").write_text("48")

    def go(self, stage, typed=""):
        return self.run(stage, typed, script="update2.sh")


@pytest.fixture
def desk(r0_tree, first_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_world("u2" + secrets.token_hex(2), tmp_path, r0_tree)
    script("upgrade", inst, keys, tmp_path / "first", check=True, cwd=first_tree)
    script("upgrade", inst, keys, tmp_path / "second", check=True, cwd=deployed_tree)
    inst.code_root = deployed_tree
    return Desk2(tmp_path, inst, keys)


def test_the_script_takes_an_installation_with_records_to_the_release_and_keeps_every_record(desk):
    inst = desk.inst
    state, before, held = inst.state(), rows(inst), records(inst)
    n = sum(map(len, held.values()))
    assert state["schema_head"] == 44 and n
    # ---- prepare: repeatable, nothing changed
    for _ in range(2):
        rc, out = desk.go("prepare")
        assert rc == 0 and out.rstrip().endswith("U2_READY: production was not changed"), out
        assert f"inventory: 1 companies, {n} business rows" in out
    assert inst.state() == state and "wrangler deploy --config" not in desk.calls() and "branches create" not in desk.calls()
    # ---- update: only after the typed word
    rc, out = desk.go("update", "yes\n")
    assert rc and "U2_STOPPED: production was not changed" in out and inst.state() == state
    rc, out = desk.go("update", "UPDATE\n")
    assert rc == 0 and "UPGRADE_OK schema_head=48" in out and "U2_OK 20" in out, out
    assert out.count("OK   retained branch: ") == 4 and "FAIL" not in out
    assert out.index("UPGRADE_OK") < out.index("the records are kept: 1 companies") < out.index("Worker deployed")
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (48, "NORMAL") and rows(inst) == before and records(inst) == held
    assert "BACKUP OK" in steps(desk.home / ".tfai-r1u2/upgrade")
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-2", "br-prod", False)
    toml = (desk.home / "tfai-r1u2/worker/wrangler.production.toml").read_text()
    binding = json.loads((desk.home / ".tfai-r1u2/upgrade/binding.json").read_text())
    assert f'CONTRACT_DIGEST = "{binding["contract_digest"]}"' in toml and 'SCHEMA_HEAD_MAX = "48"' in toml
    # ---- a second start runs the Worker step only
    rc, out = desk.go("update")
    assert rc == 0 and "only the Worker step runs" in out and "U2_OK" in out and desk.calls().count("branches create") == 1


def test_a_changed_count_stops_the_script_before_the_worker(desk):
    """The counts under the fence are compared again before the new Worker is deployed."""
    assert desk.go("prepare")[0] == 0
    (desk.stub / "next_head").unlink()  # the Worker step fails: the database is updated, the Worker is not
    assert desk.go("update", "UPDATE\n")[0]
    state = desk.home / ".tfai-r1u2"
    (state / "rows_kept").unlink()
    f = state / "upgrade/inventory.json"
    inv = json.loads(f.read_text().strip().splitlines()[-1])
    inv["business_rows"]["tfai_statement"] += 1
    f.write_text(json.dumps(inv))
    (desk.stub / "next_head").write_text("48")
    deploys = desk.calls().count("wrangler deploy --config")
    rc, out = desk.go("update")
    assert rc and "U2_FAILED: a count differs" in out and "(tfai_statement)" in out and "U2_OK" not in out, out
    assert desk.calls().count("wrangler deploy --config") == deploys


def test_the_script_stops_before_the_migration_when_the_branch_cannot_be_made(desk):
    inst, applied = desk.inst, desk.inst.state()["applied"]
    assert desk.go("prepare")[0] == 0
    (desk.stub / "branch_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U2_FAILED" in out and "U2_OK" not in out, out
    assert inst.state() == {"applied": applied, "schema_head": 44, "mode": "MAINTENANCE"}
    assert "wrangler deploy --config" not in desk.calls()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "already started and did not end" in out
