"""The Owner's script for production update 6 (release/R1/update6.sh and update6.py; plan TFAI-DEPLOY-R1-009, steps 1 to 6;
OPS-002, OPS-007), run from start to end against a local installation at the release of update 5, ``d27d071``, that holds
synthetic records. What is real and what is a stand-in: tests/test_rel_r1_update1.py; Node.js, which makes the key, is real.
Everything synthetic; no network."""
import json
import secrets
import shutil
import subprocess
import tomllib

import pytest

from .test_rel_r1_previous_release import (DEPLOYED, deployed_tree, fifth_tree, first_tree, fourth_tree,  # noqa: F401  (fixtures)
                                           records, rows, second_tree, third_tree)
from .test_rel_r1_update5 import Desk5
from .test_wp00_upgrade import ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]
# worker/src/push.js of the release itself reads the key and signs with it
SIGN = """
import { readFileSync } from 'node:fs';
const { pushKey, vapid } = await import(process.argv[1]);
const key = pushKey(readFileSync(process.argv[2], 'utf8'));
const header = await vapid(key, 'https://push.example.invalid', 'https://app.example.invalid', 1e12);
const [head, body, sig] = header.slice(8, header.indexOf(',')).split('.');
const pub = await crypto.subtle.importKey('raw', Buffer.from(key.publicKey, 'base64url'), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
process.stdout.write(String(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pub, Buffer.from(sig, 'base64url'), Buffer.from(`${head}.${body}`))));
"""


class Desk6(Desk5):
    """The Owner's home directory as update 5 left it."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        super().__init__(tmp, inst, keys)
        subprocess.run([shutil.which("git"), "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1u5"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1u4/worker/wrangler.production.toml").read_text()
        for k in ("MIN", "MAX"):
            assert f'SCHEMA_HEAD_{k} = "55"' in toml
            toml = toml.replace(f'SCHEMA_HEAD_{k} = "55"', f'SCHEMA_HEAD_{k} = "61"')
        (self.home / "tfai-r1u5/worker/wrangler.production.toml").write_text(toml)
        (self.stub / "head").write_text("61")
        (self.stub / "next_head").write_text("62")
        self.state = self.home / ".tfai-r1u6"
        self.key = self.state / "PUSH_KEY"

    def go(self, stage, typed=""):
        return self.run(stage, typed, script="update6.sh")


@pytest.fixture
def desk(r0_tree, first_tree, second_tree, third_tree, fourth_tree, fifth_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_world("u6" + secrets.token_hex(2), tmp_path, r0_tree)
    for name, tree in (("first", first_tree), ("second", second_tree), ("third", third_tree), ("fourth", fourth_tree),
                       ("fifth", fifth_tree), ("sixth", deployed_tree)):
        script("upgrade", inst, keys, tmp_path / name, check=True, cwd=tree)
    inst.code_root = deployed_tree
    return Desk6(tmp_path, inst, keys)


def test_the_script_sets_the_key_of_the_notifications_updates_an_installation_with_records_and_keeps_every_record(desk):
    inst = desk.inst
    state, before, held = inst.state(), rows(inst), records(inst)
    n = sum(map(len, held.values()))
    assert state["schema_head"] == 61 and n
    # ---- prepare: repeatable, nothing changed, no key made
    for _ in range(2):
        rc, out = desk.go("prepare")
        assert rc == 0 and out.rstrip().endswith("U6_READY: production was not changed"), out
        assert f"inventory: 1 companies, {n} business rows" in out
        assert "SIN_KEY is set in the Worker" in out and "PUSH_KEY is not set yet" in out
    assert inst.state() == state and not desk.key.exists()
    for call in ("wrangler deploy --config", "wrangler secret put", "branches create"):
        assert call not in desk.calls()
    # ---- update: only after the typed word
    rc, out = desk.go("update", "yes\n")
    assert rc and "U6_STOPPED: production was not changed" in out and inst.state() == state and not desk.key.exists()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc == 0 and "U6_OK 20" in out, out
    assert out.count("OK   retained branch: ") == 4
    assert out.index("PUSH_KEY is set.") < out.index("UPGRADE_OK schema_head=62") < out.index("the records are kept: 1 companies") \
        < out.index("Worker deployed") < out.index("the daily run of the calendar is set")
    # ---- the key: the same in the Worker and in the one file, readable by the Owner only, never shown; the release signs with it
    key = desk.key.read_text().strip()
    private = json.loads(key)["d"]
    assert (desk.stub / "PUSH_KEY").read_text().strip() == key and desk.key.stat().st_mode & 0o777 == 0o600
    assert private not in out and private not in desk.calls()
    assert not [f for f in desk.state.rglob("*") if f.is_file() and f != desk.key and private.encode() in f.read_bytes()]
    signed = subprocess.run([shutil.which("node"), "--input-type=module", "-e", SIGN, (desk.home / "tfai-r1u6/worker/src/push.js").as_uri(),
                             str(desk.key)], capture_output=True, text=True)
    assert signed.stdout == "true", signed.stderr
    assert (desk.stub / "SIN_KEY").read_text() == "the Owner's own key" and "secret put SIN_KEY" not in desk.calls()
    # ---- the database, the retained branch and the configuration
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (62, "NORMAL") and rows(inst) == before and records(inst) == held
    assert "BACKUP OK" in steps(desk.state / "upgrade")
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-6", "br-prod", False)
    cfg = tomllib.loads((desk.home / "tfai-r1u6/worker/wrangler.production.toml").read_text())
    binding = json.loads((desk.state / "upgrade/binding.json").read_text())
    assert cfg["vars"]["CONTRACT_DIGEST"] == binding["contract_digest"] and cfg["vars"]["SCHEMA_HEAD_MAX"] == "62"
    assert cfg["triggers"] == {"crons": ["0 10 * * *"]} and cfg["kv_namespaces"] == [{"binding": "OAUTH_KV", "id": "ab" * 16}]
    # ---- a second start runs the Worker step only
    rc, out = desk.go("update")
    assert rc == 0 and "only the Worker step runs" in out and desk.calls().count("branches create") == 1, out
    assert desk.calls().count("wrangler secret put") == 1


def test_a_key_or_a_branch_that_cannot_be_made_stops_the_script_before_the_migration(desk):
    inst, state = desk.inst, desk.inst.state()
    assert desk.go("prepare")[0] == 0
    (desk.stub / "secret_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    key = desk.key.read_text().strip()
    assert rc and "U6_FAILED: PUSH_KEY could not be set" in out and "were not changed" in out, out
    assert json.loads(key)["d"] not in out
    assert inst.state() == state and "branches create" not in desk.calls() and "wrangler deploy --config" not in desk.calls()
    # ---- the next start uses the same key; a branch that cannot be made then stops it before the migration
    (desk.stub / "secret_fails").unlink()
    (desk.stub / "branch_fails").touch()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "PUSH_KEY is set." in out and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U6_OK" not in out, out
    assert (desk.stub / "PUSH_KEY").read_text().strip() == key
    assert inst.state() == dict(state, mode="MAINTENANCE") and "wrangler deploy --config" not in desk.calls()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "already started and did not end" in out
