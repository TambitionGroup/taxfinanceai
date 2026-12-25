"""The Owner's script for production update 5 (release/R1/update5.sh and update5.py; plan TFAI-DEPLOY-R1-008, steps 1 to 5;
OPS-002, OPS-007), run from start to end against a local installation at the release of update 4, ``a775f8d``, that holds
synthetic records. What is real and what is a stand-in: tests/test_rel_r1_update1.py. Everything synthetic; no network."""
import json
import secrets
import shutil
import subprocess
import tomllib

import pytest

from .test_rel_r1_previous_release import (DEPLOYED, deployed_tree, first_tree, fourth_tree, records, rows,  # noqa: F401  (fixtures)
                                           second_tree, third_tree)
from .test_rel_r1_update4 import Desk4
from .test_wp00_upgrade import ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


class Desk5(Desk4):
    """The Owner's home directory as update 4 left it: the daily run is in the Worker configuration and SIN_KEY is set."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        super().__init__(tmp, inst, keys)
        subprocess.run([shutil.which("git"), "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1u4"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1u3/worker/wrangler.production.toml").read_text()
        for k in ("MIN", "MAX"):
            assert f'SCHEMA_HEAD_{k} = "49"' in toml
            toml = toml.replace(f'SCHEMA_HEAD_{k} = "49"', f'SCHEMA_HEAD_{k} = "55"')
        (self.home / "tfai-r1u4/worker/wrangler.production.toml").write_text(
            toml.rstrip("\n") + '\n\n[triggers]\ncrons = ["0 10 * * *"]\n')
        (self.stub / "head").write_text("55")
        (self.stub / "next_head").write_text("61")
        (self.stub / "SIN_KEY").write_text("the Owner's own key")
        self.state = self.home / ".tfai-r1u5"

    def go(self, stage, typed=""):
        return self.run(stage, typed, script="update5.sh")


@pytest.fixture
def desk(r0_tree, first_tree, second_tree, third_tree, fourth_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_world("u5" + secrets.token_hex(2), tmp_path, r0_tree)
    for name, tree in (("first", first_tree), ("second", second_tree), ("third", third_tree), ("fourth", fourth_tree),
                       ("fifth", deployed_tree)):
        script("upgrade", inst, keys, tmp_path / name, check=True, cwd=tree)
    inst.code_root = deployed_tree
    return Desk5(tmp_path, inst, keys)


def test_the_script_takes_an_installation_with_records_to_the_release_and_keeps_every_record_and_the_key(desk):
    inst = desk.inst
    state, before, held = inst.state(), rows(inst), records(inst)
    n = sum(map(len, held.values()))
    assert state["schema_head"] == 55 and n
    # ---- prepare: repeatable, nothing changed; it stops when the key of update 4 is not there
    for _ in range(2):
        rc, out = desk.go("prepare")
        assert rc == 0 and out.rstrip().endswith("U5_READY: production was not changed"), out
        assert f"inventory: 1 companies, {n} business rows" in out and "SIN_KEY is set in the Worker" in out
    (desk.stub / "SIN_KEY").rename(desk.stub / "away")
    rc, out = desk.go("prepare")
    assert rc and "U5_FAILED" in out and "SIN_KEY" in out and "U5_READY" not in out, out
    (desk.stub / "away").rename(desk.stub / "SIN_KEY")
    assert inst.state() == state and "wrangler deploy --config" not in desk.calls() and "branches create" not in desk.calls()
    # ---- update: only after the typed word
    rc, out = desk.go("update", "yes\n")
    assert rc and "U5_STOPPED: production was not changed" in out and inst.state() == state
    rc, out = desk.go("update", "UPDATE\n")
    assert rc == 0 and "U5_OK 20" in out, out
    assert out.count("OK   retained branch: ") == 4
    assert out.index("UPGRADE_OK schema_head=61") < out.index("the records are kept: 1 companies") \
        < out.index("Worker deployed") < out.index("the daily run of the calendar is set")
    # ---- the key is neither read nor changed
    assert "wrangler secret put" not in desk.calls() and (desk.stub / "SIN_KEY").read_text() == "the Owner's own key"
    # ---- the database, the retained branch and the configuration
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (61, "NORMAL") and rows(inst) == before and records(inst) == held
    assert "BACKUP OK" in steps(desk.state / "upgrade")
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-5", "br-prod", False)
    cfg = tomllib.loads((desk.home / "tfai-r1u5/worker/wrangler.production.toml").read_text())
    binding = json.loads((desk.state / "upgrade/binding.json").read_text())
    assert cfg["vars"]["CONTRACT_DIGEST"] == binding["contract_digest"] and cfg["vars"]["SCHEMA_HEAD_MAX"] == "61"
    assert cfg["triggers"] == {"crons": ["0 10 * * *"]} and cfg["kv_namespaces"] == [{"binding": "OAUTH_KV", "id": "ab" * 16}]
    # ---- a second start runs the Worker step only
    rc, out = desk.go("update")
    assert rc == 0 and "only the Worker step runs" in out and desk.calls().count("branches create") == 1, out


def test_the_script_stops_before_the_migration_when_the_branch_cannot_be_made(desk):
    inst, applied = desk.inst, desk.inst.state()["applied"]
    assert desk.go("prepare")[0] == 0
    (desk.stub / "branch_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U5_FAILED" in out and "U5_OK" not in out, out
    assert inst.state() == {"applied": applied, "schema_head": 55, "mode": "MAINTENANCE"}
    assert "wrangler deploy --config" not in desk.calls()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "already started and did not end" in out
