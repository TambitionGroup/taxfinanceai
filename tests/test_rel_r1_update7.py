"""The Owner's script for production update 7 (release/R1/update7.sh and update7.py; plan TFAI-DEPLOY-R1-010, part A;
TFAI-DEC-NEXT-005; OPS-002, OPS-007), run from start to end against a local installation at the release of update 6,
``e3562a6``, that holds synthetic records and one nightly backup. What is real and what is a stand-in:
tests/test_rel_r1_update1.py. Everything synthetic; no network."""
import datetime
import hashlib
import importlib.util
import json
import secrets
import shutil
import subprocess
import sys
import tomllib

import pytest

from .test_rel_r1_previous_release import (DEPLOYED, deployed_tree, fifth_tree, first_tree, fourth_tree, kept,  # noqa: F401  (fixtures)
                                           records, rows, second_tree, sixth_tree, third_tree, with_nightly_backup)
from .test_rel_r1_update6 import Desk6
from .test_wp00_upgrade import ROOT, keys, r0_tree, r0_world, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]
GIT = '''#!/bin/sh
[ "$1" = fetch ] && exit 0
if [ "$1" = merge-base ]; then [ ! -e "$STUB/not_merged" ]; exit; fi
exec {git} "$@"
'''
EVENTS = ("SELECT max(at) FILTER (WHERE action = 'MAINTENANCE_ON'), max(at) FILTER (WHERE action = 'UPGRADE_MIGRATED'), "
          "count(*) FILTER (WHERE action = 'EDITION_SET') FROM tfai_audit_event")


class Desk7(Desk6):
    """The Owner's home directory as update 6 left it: both secrets are set in the Worker."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        super().__init__(tmp, inst, keys)
        git = shutil.which("git")
        subprocess.run([git, "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1u6"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1u5/worker/wrangler.production.toml").read_text()
        for k in ("MIN", "MAX"):
            assert f'SCHEMA_HEAD_{k} = "61"' in toml
            toml = toml.replace(f'SCHEMA_HEAD_{k} = "61"', f'SCHEMA_HEAD_{k} = "62"')
        (self.home / "tfai-r1u6/worker/wrangler.production.toml").write_text(toml)
        (self.stub / "head").write_text("62")
        (self.stub / "next_head").write_text("78")
        (self.stub / "PUSH_KEY").write_text("the key of the notifications")
        (tmp / "bin/git").write_text(GIT.format(git=git))
        self.state = self.home / ".tfai-r1u7"

    def go(self, stage, typed=""):
        return self.run(stage, typed, script="update7.sh")


@pytest.fixture
def desk(r0_tree, first_tree, second_tree, third_tree, fourth_tree, fifth_tree, sixth_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_world("u7" + secrets.token_hex(2), tmp_path, r0_tree)
    for name, tree in (("first", first_tree), ("second", second_tree), ("third", third_tree), ("fourth", fourth_tree),
                       ("fifth", fifth_tree), ("sixth", sixth_tree), ("seventh", deployed_tree)):
        script("upgrade", inst, keys, tmp_path / name, check=True, cwd=tree)
    inst.code_root = deployed_tree
    with_nightly_backup(inst, tmp_path)
    return Desk7(tmp_path, inst, keys)


def test_the_script_updates_an_installation_with_records_without_an_archive_and_makes_it_the_platform(desk):
    inst = desk.inst
    state, before, held = inst.state(), rows(inst), records(inst)
    n = sum(map(len, held.values()))
    assert state["schema_head"] == 62 and n
    # ---- prepare: not before the merge; then repeatable, nothing changed
    (desk.stub / "not_merged").touch()
    rc, out = desk.go("prepare")
    assert rc and "is not in main yet; nothing was changed" in out, out
    (desk.stub / "not_merged").unlink()
    for _ in range(2):
        rc, out = desk.go("prepare")
        assert rc == 0 and out.rstrip().endswith("U7_READY: production was not changed"), out
        assert f"inventory: 1 companies, {n} business rows" in out and "the newest nightly backup is complete" in out
        assert "SIN_KEY is set in the Worker" in out and "PUSH_KEY is set in the Worker" in out
        assert "the runs of the Worker are those of the release: 0 1,4,10,22 * * * (UTC)" in out
    assert inst.state() == state and rows(inst) == before
    for call in ("wrangler deploy --config", "wrangler secret put", "branches create"):
        assert call not in desk.calls()
    # ---- update: only after the typed word
    rc, out = desk.go("update", "yes\n")
    assert rc and "U7_STOPPED: production was not changed" in out and inst.state() == state
    rc, out = desk.go("update", "UPDATE\n")
    assert rc == 0 and "U7_OK 20" in out, out
    order = [out.index(x) for x in ("UPGRADE_OK schema_head=78", "OK   way back: ", "the records are kept: 1 companies", "Worker deployed",
                                    "the installation is the platform, with one administrator; own companies: 1",
                                    "the runs of the Worker are set", "TFAI_IN_RELEASE_DIGEST: ")]
    assert order == sorted(order)
    assert hashlib.sha256((desk.home / "tfai-r1u7/agent/k4/intake.js").read_bytes()).hexdigest() in out
    # ---- the Owner's word on the backup: no archive and no branch for the release; the moment of the way back is written down
    done = steps(desk.state / "upgrade")
    assert "BACKUP SKIPPED_NIGHTLY" in done and not {"BACKUP START", "RESTORE_POINT START"} & set(done)
    assert not list(desk.state.rglob("*.age")) and "branches create" not in desk.calls()
    fence, migrated, editions = inst.sql(EVENTS)[0]
    moment = datetime.datetime.fromisoformat((desk.state / "restore_to").read_text().strip())
    assert fence < moment < migrated and editions == 1
    # ---- the database, its records and the configuration
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (78, "NORMAL") and kept(before, rows(inst)) and kept(held, records(inst))
    assert inst.sql("SELECT edition, set_by FROM tfai_installation") == [("PLATFORM", "Owner")]
    assert inst.sql("SELECT user_id FROM tfai_administrator WHERE valid_until IS NULL") == [(inst.owner["id"],)]
    cfg = tomllib.loads((desk.home / "tfai-r1u7/worker/wrangler.production.toml").read_text())
    binding = json.loads((desk.state / "upgrade/binding.json").read_text())
    assert cfg["vars"]["CONTRACT_DIGEST"] == binding["contract_digest"]
    assert (cfg["vars"]["SCHEMA_HEAD_MIN"], cfg["vars"]["SCHEMA_HEAD_MAX"]) == ("78", "78")
    assert cfg["triggers"] == {"crons": ["0 1,4,10,22 * * *"]} and cfg["kv_namespaces"] == [{"binding": "OAUTH_KV", "id": "ab" * 16}]
    assert "wrangler secret put" not in desk.calls()
    # ---- a second start runs the Worker step only and sets nothing again
    rc, out = desk.go("update")
    assert rc == 0 and "only the Worker step runs" in out and "U7_OK 20" in out, out
    assert inst.sql(EVENTS)[0][2] == 1


def test_the_script_can_make_the_retained_branch_first(desk):
    before = rows(desk.inst)
    rc, out = desk.go("prepare")
    assert rc == 0, out
    rc, out = desk.go("update-with-branch", "UPDATE\n")
    assert rc == 0 and "U7_OK 20" in out and out.count("OK   retained branch: ") == 4 and "OK   way back: " in out, out
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-7", "br-prod", False)
    done = steps(desk.state / "upgrade")
    assert "RESTORE_POINT OK" in done and "BACKUP SKIPPED_NIGHTLY" in done
    assert desk.inst.state()["schema_head"] == 78 and kept(before, rows(desk.inst))


def test_an_old_backup_too_few_places_or_a_branch_that_cannot_be_made_stops_the_script_before_the_migration(desk):
    inst, state, f = desk.inst, desk.inst.state(), desk.stub / "branches.json"
    prod = json.loads(f.read_text())
    used = lambda n: f.write_text(json.dumps(prod + [{"id": f"br-{i}", "name": f"b{i}"} for i in range(n - 1)]))  # noqa: E731
    inst.sql("UPDATE tfai_bk.backup_set SET completed_at = completed_at - interval '47 hours'")
    rc, out = desk.go("prepare")
    assert rc and "U7_FAILED: the newest complete nightly backup was confirmed 47 hours ago" in out and "U7_READY" not in out, out
    inst.sql("UPDATE tfai_bk.backup_set SET completed_at = completed_at + interval '47 hours'")
    used(10)
    rc, out = desk.go("prepare")
    assert rc and "0 free branch places, 1 needed; nothing was changed" in out, out
    used(9)
    rc, out = desk.go("prepare")
    assert rc == 0 and "U7_READY" in out, out
    rc, out = desk.go("update-with-branch", "UPDATE\n")
    assert rc and "1 free branch places, 2 needed; nothing was changed" in out, out
    assert inst.state() == state and "branches create" not in desk.calls()
    used(1)
    (desk.stub / "branch_fails").touch()
    rc, out = desk.go("update-with-branch", "UPDATE\n")
    assert rc and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U7_FAILED" in out and "U7_OK" not in out, out
    assert "the moment before the migration could not be read" in out and not (desk.state / "restore_to").exists()
    assert inst.state() == dict(state, mode="MAINTENANCE") and "wrangler deploy --config" not in desk.calls()
    rc, out = desk.go("update", "UPDATE\n")
    assert rc and "already started and did not end" in out


@pytest.fixture
def module(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(ROOT / "release/R1"))
    monkeypatch.setenv("HOME", str(tmp_path))
    for name in ("update1", "update7"):
        monkeypatch.delitem(sys.modules, name, raising=False)
    spec = importlib.util.spec_from_file_location("update7", ROOT / "release/R1/update7.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    yield mod
    sys.modules.pop("update1", None)


def test_only_the_marks_of_accepted_invoices_may_grow(module, capsys):
    """banking 0054 writes down who accepted an invoice before this version; any other count stays what it was."""
    module.UPGRADE.mkdir(parents=True)
    counts = lambda marks, lines: {"companies": 2, "setup_rows": {"tfai_account": 3}, "business_rows_total": marks + lines,  # noqa: E731
                                   "business_rows": {"tfai_invoice_mark": marks, "tfai_txn_line": lines}}
    (module.UPGRADE / "inventory.json").write_text(json.dumps(counts(4, 9)) + "\n")
    for now, more in ((counts(4, 9), 0), (counts(11, 9), 7)):
        module.inventory = lambda now=now: now
        module.same_rows()
        assert f"2 companies, 13 business rows as before the migration, and {more} new marks" in capsys.readouterr().out
    for now, name in ((counts(3, 9), "tfai_invoice_mark"), (counts(4, 10), "tfai_txn_line"), (dict(counts(4, 9), companies=1), "companies")):
        module.inventory = lambda now=now: now
        with pytest.raises(SystemExit, match=f"U7_FAILED: a count differs .*{name}"):
            module.same_rows()


def test_the_release_named_in_the_script_is_in_this_history_and_has_its_schema_head(module):
    git = lambda *a: subprocess.run(["git", "-C", str(ROOT), *a], capture_output=True, text=True)  # noqa: E731
    assert module.OLD == DEPLOYED and git("merge-base", "--is-ancestor", module.RELEASE, "HEAD").returncode == 0
    toml = tomllib.loads(git("show", f"{module.RELEASE}:worker/wrangler.toml").stdout)
    assert (toml["vars"]["SCHEMA_HEAD_MAX"], toml["triggers"]["crons"]) == (str(module.HEAD), ["0 1,4,10,22 * * *"])
