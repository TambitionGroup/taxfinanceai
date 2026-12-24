"""The Owner's script for production update 4 (release/R1/update4.sh and update4.py; plan TFAI-DEPLOY-R1-007, steps 1 to 6;
OPS-002, OPS-007), run from start to end against a local installation at the release of update 3, ``9438300``, that holds
synthetic records. What is real and what is a stand-in: tests/test_rel_r1_update1.py. Everything synthetic; no network."""
import json
import re
import secrets
import shutil
import subprocess
import tomllib

import pytest

from .test_rel_r1_previous_release import (DEPLOYED, deployed_tree, first_tree, records, rows, second_tree,  # noqa: F401  (fixtures)
                                           third_tree)
from .test_rel_r1_update1 import CURL
from .test_rel_r1_update3 import Desk3
from .test_wp00_upgrade import ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]


class Desk4(Desk3):
    """The Owner's home directory as update 3 left it."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        super().__init__(tmp, inst, keys)
        subprocess.run([shutil.which("git"), "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1u3"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1u2/worker/wrangler.production.toml").read_text()
        for k in ("MIN", "MAX"):
            assert f'SCHEMA_HEAD_{k} = "48"' in toml
            toml = toml.replace(f'SCHEMA_HEAD_{k} = "48"', f'SCHEMA_HEAD_{k} = "49"')
        (self.home / "tfai-r1u3/worker/wrangler.production.toml").write_text(toml)
        (self.stub / "head").write_text("49")
        (self.stub / "next_head").write_text("55")
        (tmp / "bin/curl").write_text(CURL)
        self.state, self.key = self.home / ".tfai-r1u4", self.home / ".tfai-r1u4/SIN_KEY"

    def go(self, stage, typed=""):
        return self.run(stage, typed, script="update4.sh")


@pytest.fixture
def desk(r0_tree, first_tree, second_tree, third_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_world("u4" + secrets.token_hex(2), tmp_path, r0_tree)
    for name, tree in (("first", first_tree), ("second", second_tree), ("third", third_tree), ("fourth", deployed_tree)):
        script("upgrade", inst, keys, tmp_path / name, check=True, cwd=tree)
    inst.code_root = deployed_tree
    return Desk4(tmp_path, inst, keys)


def test_the_script_sets_the_key_updates_an_installation_with_records_and_keeps_every_record(desk):
    inst = desk.inst
    state, before, held = inst.state(), rows(inst), records(inst)
    n = sum(map(len, held.values()))
    assert state["schema_head"] == 49 and n
    # ---- prepare: repeatable, nothing changed, no key made
    for _ in range(2):
        rc, out = desk.go("prepare")
        assert rc == 0 and out.rstrip().endswith("U4_READY: production was not changed"), out
        assert f"inventory: 1 companies, {n} business rows" in out and "SIN_KEY is not set yet" in out
    assert inst.state() == state and not desk.key.exists()
    for call in ("wrangler deploy --config", "wrangler secret put", "branches create"):
        assert call not in desk.calls()
    # ---- update: only after the typed word
    rc, out = desk.go("update", "yes\n")
    assert rc and "U4_STOPPED: production was not changed" in out and inst.state() == state and not desk.key.exists()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc == 0 and "U4_OK 20" in out, out
    assert out.count("OK   retained branch: ") == 4
    assert out.index("SIN_KEY is set.") < out.index("UPGRADE_OK schema_head=55") < out.index("the records are kept: 1 companies") \
        < out.index("Worker deployed") < out.index("the daily run of the calendar is set")
    # ---- the key: 64 hexadecimal digits, the same in the Worker and in the one file, readable by the Owner only, never shown
    key = desk.key.read_text().strip()
    assert re.fullmatch(r"[0-9a-f]{64}", key) and (desk.stub / "SIN_KEY").read_text().strip() == key
    assert desk.key.stat().st_mode & 0o777 == 0o600 and key not in out and key not in desk.calls()
    assert not [f for f in desk.state.rglob("*") if f.is_file() and f != desk.key and key.encode() in f.read_bytes()]
    # ---- the database, the retained branch and the configuration
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (55, "NORMAL") and rows(inst) == before and records(inst) == held
    assert "BACKUP OK" in steps(desk.state / "upgrade")
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-4", "br-prod", False)
    cfg = tomllib.loads((desk.home / "tfai-r1u4/worker/wrangler.production.toml").read_text())
    binding = json.loads((desk.state / "upgrade/binding.json").read_text())
    assert cfg["vars"]["CONTRACT_DIGEST"] == binding["contract_digest"] and cfg["vars"]["SCHEMA_HEAD_MAX"] == "55"
    assert cfg["triggers"] == {"crons": ["0 10 * * *"]} and cfg["kv_namespaces"] == [{"binding": "OAUTH_KV", "id": "ab" * 16}]
    # ---- a second start runs the Worker step only
    rc, out = desk.go("update")
    assert rc == 0 and "only the Worker step runs" in out and desk.calls().count("branches create") == 1, out
    assert desk.calls().count("wrangler secret put") == 1


def test_a_key_that_cannot_be_set_stops_the_script_before_the_database(desk):
    inst, state = desk.inst, desk.inst.state()
    assert desk.go("prepare")[0] == 0
    (desk.stub / "secret_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    key = desk.key.read_text().strip()
    assert rc and "U4_FAILED: SIN_KEY could not be set" in out and "were not changed" in out and key not in out, out
    assert inst.state() == state and "branches create" not in desk.calls() and "wrangler deploy --config" not in desk.calls()
    # ---- the next start uses the same key; a branch that cannot be made then stops it before the migration
    (desk.stub / "secret_fails").unlink()
    (desk.stub / "branch_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "SIN_KEY is set." in out and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U4_OK" not in out, out
    assert (desk.stub / "SIN_KEY").read_text().strip() == key
    assert inst.state() == dict(state, mode="MAINTENANCE") and "wrangler deploy --config" not in desk.calls()


def test_a_key_that_is_set_already_is_kept_and_a_missing_daily_run_is_reported(desk):
    (desk.stub / "SIN_KEY").write_text("the Owner's own key")
    (desk.stub / "no_schedule").touch()
    rc, out = desk.go("prepare")
    assert rc == 0 and "SIN_KEY is set already" in out, out
    rc, out = desk.go("update", "UPDATE\n")
    assert "SIN_KEY is set already and was not changed" in out and "UPGRADE_OK schema_head=55" in out, out
    assert rc and "the daily run of the calendar is not confirmed" in out and "U4_OK" not in out, out
    assert (desk.stub / "SIN_KEY").read_text() == "the Owner's own key" and not desk.key.exists()
