"""The Owner's script for production update 1 (release/R1/update1.sh and update1.py; plan TFAI-DEPLOY-R1-002, steps 1 to 6;
OPS-002, OPS-007), run from start to end against a local installation at the deployed release ``0c11ea8``.

The database, the two checkouts, release/upgrade.sh and the Worker configuration check are the real ones. Neon's CLI, npm,
wrangler and curl are stand-ins: they record what the script asks of them; no network, everything synthetic."""
import datetime
import importlib.util
import json
import os
import secrets
import shutil
import subprocess

import pytest

from .test_rel_r1_previous_release import FIRST as DEPLOYED
from .test_rel_r1_previous_release import first_tree as deployed_tree  # noqa: F401  (fixture)
from .test_rel_r1_previous_release import rows
from .test_wp00_upgrade import PY, ROOT, keys, r0_bare, r0_tree, script, steps  # noqa: F401  (fixtures)

pytestmark = [pytest.mark.req("OPS-002", "OPS-007"), pytest.mark.usefixtures("bootstrapped")]
RELEASE = "cf7cb6597869fce9fc0e6dfa4d4b0a0aa94acce5"
OWNER_ENV = ("TFAI_DB_HOST", "TFAI_DB_PORT", "TFAI_DB_NAME", "TFAI_DB_PASSWORD", "TFAI_OPERATOR_DB_PASSWORD")
VERSION = "0f0f0f0f-1111-4222-8333-444444444444"

NPX = '''#!{py}
import datetime, json, os, pathlib, sys, tomllib
a = [x for x in sys.argv[1:] if x not in ("--yes", "neonctl")]
d = pathlib.Path(os.environ["STUB"])
with open(d / "calls", "a") as f:
    f.write(" ".join(a) + "\\n")
st = d / "branches.json"
opt = lambda k: a[a.index(k) + 1]
if a[0] == "wrangler":
    if "--dry-run" in a:
        out = pathlib.Path(opt("--outdir")); out.mkdir(parents=True, exist_ok=True); (out / "index.js").write_text("bundle")
    elif a[1:3] == ["deployments", "list"]:
        print("Version(s): (100%) {version}")
    elif a[1:3] == ["deployments", "status"]:
        print(json.dumps({{"versions": [{{"version_id": "{version}", "percentage": 100}}]}}))
    elif a[1] == "deploy":
        (d / "head").write_text((d / "next_head").read_text())
        crons = tomllib.loads(pathlib.Path(opt("--config")).read_text()).get("triggers", {{}}).get("crons", [])
        for cron in [] if (d / "no_schedule").exists() else crons:
            print("  schedule: " + cron)
    elif a[1:3] == ["secret", "list"]:
        print(json.dumps([{{"name": "DATABASE_URL", "type": "secret_text"}}] + [{{"name": n, "type": "secret_text"}} for n in
                         ["SIN_KEY", "PUSH_KEY"] if (d / n).exists()]))
    elif a[1:3] == ["secret", "put"]:
        value = sys.stdin.read()
        if (d / "secret_fails").exists():
            sys.exit("ERROR: the value " + value.strip() + " was refused")
        (d / a[3]).write_text(value)
    else:
        sys.exit(9)
elif a[0] == "connection-string":
    print("postgresql://neondb_owner:owner-secret@%s/db?sslmode=require" % os.environ["TFAI_DB_HOST"])
else:
    b = json.loads(st.read_text())
    if a[:2] == ["branches", "list"]:
        print(json.dumps(b))
    elif a[:2] == ["branches", "create"]:
        if (d / "branch_fails").exists():
            sys.exit("ERROR: branches limit exceeded")
        n = {{"id": "br-new", "name": opt("--name"), "parent_id": opt("--parent"), "compute": "--no-compute" not in a,
             "created_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}}
        st.write_text(json.dumps(b + [n])); print(json.dumps({{"branch": n}}))
    elif a[:2] == ["branches", "get"]:
        print(json.dumps([x for x in b if x["name"] == a[2]][0]))
    else:
        sys.exit(9)
'''
CURL = '''#!/bin/sh
printf '{"ok":true,"schema_head":%s,"bindings_ok":true,"data_class":"REAL"}' "$(cat "$STUB/head")"
'''
GIT = '''#!/bin/sh
[ "$1" = fetch ] && exit 0
exec {git} "$@"
'''


class Desk:
    """A stand-in for the Owner's home directory, with the checkout of the deployed release as step E left it."""

    def __init__(self, tmp, inst, keys):  # noqa: F811
        self.inst, self.home, self.stub = inst, tmp / "home", tmp / "stub"
        self.home.mkdir()
        self.stub.mkdir()
        git = shutil.which("git")
        subprocess.run([git, "clone", "-q", "--shared", "--no-checkout", str(ROOT), str(self.home / "taxfinanceai")], check=True)
        subprocess.run([git, "worktree", "add", "-q", "--detach", str(self.home / "tfai-r1"), DEPLOYED],
                       cwd=self.home / "taxfinanceai", check=True)
        toml = (self.home / "tfai-r1/worker/wrangler.toml").read_text()
        for k, v in {"PUBLIC_ORIGIN": "https://tfai-synthetic.example.workers.dev", "DATA_CLASS": "REAL", "id": "ab" * 16}.items():
            old = {"PUBLIC_ORIGIN": '""', "DATA_CLASS": '"SYNTHETIC"', "id": '"REPLACE_AT_DEPLOY"'}[k]
            assert f"{k} = {old}" in toml
            toml = toml.replace(f"{k} = {old}", f'{k} = "{v}"')
        (self.home / "tfai-r1/worker/wrangler.production.toml").write_text(toml)
        state = self.home / ".tfai-r1"
        state.mkdir()
        (state / "neon_project").write_text("synthetic-project")
        shutil.copy(keys[0], state / "age.key")
        (self.stub / "branches.json").write_text(json.dumps([{"id": "br-prod", "name": "production", "default": True}]))
        (self.stub / "head").write_text("36")
        (self.stub / "next_head").write_text("44")
        bin_ = tmp / "bin"
        bin_.mkdir()
        for name, body in {"npx": NPX.format(py=PY, version=VERSION), "curl": CURL, "git": GIT.format(git=git),
                           "npm": "#!/bin/sh\nexit 0\n", "sleep": "#!/bin/sh\nexit 0\n"}.items():
            (bin_ / name).write_text(body)
            (bin_ / name).chmod(0o755)
        # only what the Owner's shell and update1.sh give: a variable that the test harness sets would hide a missing one
        # (production, 2026-12-23: prepare stopped at the inventory without TFAI_BACKUP_DB_URL)
        given = {k: v for k, v in inst.env().items() if not k.startswith(("TFAI_", "PG", "DJANGO")) or k in OWNER_ENV}
        self.env = dict(given, HOME=str(self.home), STUB=str(self.stub), TFAI_PYTHON=PY, PGSSLMODE="disable",
                        PATH=f"{bin_}:{os.environ['PATH']}")
        (self.home / "tfai-neon-env.sh").write_text("true\n")  # the Owner's own file asks for the passwords

    def run(self, stage, typed="", script="update1.sh"):
        res = subprocess.run(["bash", str(ROOT / "release/R1" / script), stage], cwd=self.home, env=self.env,
                             input=typed, capture_output=True, text=True, timeout=900)
        out = res.stdout + res.stderr
        for secret in ("TFAI_DB_PASSWORD", "TFAI_OPERATOR_DB_PASSWORD"):
            assert self.env[secret] not in out
        assert "owner-secret" not in out and "workers.dev" not in out and VERSION not in out
        return res.returncode, out

    def calls(self):
        return (self.stub / "calls").read_text()


@pytest.fixture
def desk(r0_tree, deployed_tree, keys, tmp_path):  # noqa: F811
    inst = r0_bare("u1" + secrets.token_hex(2), tmp_path, r0_tree)
    script("upgrade", inst, keys, tmp_path / "first", check=True, cwd=deployed_tree, TFAI_UPGRADE_EXPECT_COMPANIES="1")
    inst.code_root = deployed_tree
    paths, account, projects = inst.sql("SELECT paths, google_account, cloud_project_ids FROM tfai_compliance_event "
                                        "ORDER BY id DESC LIMIT 1")[0]
    f = tmp_path / "decision.json"
    f.write_text(json.dumps({"paths": dict(paths, AI_DRIVE_CONNECTOR="PERMITTED"), "google_account": account, "cloud_project_ids": projects,
                             "documents": [{"url": "https://example.invalid/terms", "version": "2026-12-22", "sha256": "ab" * 32}],
                             "lifecycle": {"accounting_retention": "statutory period", "on_disconnection": "old text"}, "note": "synthetic"}))
    inst.manage("tfai_compliance_decide", "--file", str(f), "--as", inst.owner["email"])
    return Desk(tmp_path, inst, keys)


def test_the_update_script_takes_the_deployed_installation_to_the_release(desk):
    inst = desk.inst
    state, before = inst.state(), rows(inst)
    # ---- prepare: repeatable, nothing changed
    for _ in range(2):
        rc, out = desk.run("prepare")
        assert rc == 0 and out.rstrip().endswith("U1_READY: production was not changed"), out
    assert inst.state() == state and "wrangler deploy --config" not in desk.calls() and "branches create" not in desk.calls()
    rc, out = desk.run("text", "PERMIT\n")
    assert rc and "not at schema head 44" in out
    # ---- update: only after the typed word
    rc, out = desk.run("update", "yes\n")
    assert rc and "U1_STOPPED: production was not changed" in out and inst.state() == state
    rc, out = desk.run("update", "UPDATE\n")
    assert rc == 0 and "UPGRADE_OK schema_head=44" in out and "U1_OK 20" in out, out
    assert out.count("OK   retained branch: ") == 4 and "FAIL" not in out
    after = inst.state()
    assert (after["schema_head"], after["mode"]) == (44, "NORMAL") and rows(inst) == before
    assert "BACKUP OK" in steps(desk.home / ".tfai-r1u1/upgrade")
    branch = json.loads((desk.stub / "branches.json").read_text())[-1]
    assert (branch["name"], branch["parent_id"], branch["compute"]) == ("pre-r1-update-1", "br-prod", False)
    toml = (desk.home / "tfai-r1u1/worker/wrangler.production.toml").read_text()
    binding = json.loads((desk.home / ".tfai-r1u1/upgrade/binding.json").read_text())
    assert f'CONTRACT_DIGEST = "{binding["contract_digest"]}"' in toml and 'SCHEMA_HEAD_MAX = "44"' in toml
    # ---- a second start runs the Worker step only
    rc, out = desk.run("update")
    assert rc == 0 and "only the Worker step runs" in out and "U1_OK" in out and desk.calls().count("branches create") == 1
    # ---- text: a new decision that differs in the text only
    rc, out = desk.run("text", "no\n")
    assert rc and "nothing was recorded" in out
    rc, out = desk.run("text", "PERMIT\n")
    assert rc == 0 and "COMPLIANCE_DECIDED" in out and "U1_TEXT_OK" in out, out
    old, new = inst.sql("SELECT paths, google_account, cloud_project_ids, documents, lifecycle FROM tfai_compliance_event "
                        "ORDER BY id DESC LIMIT 2")[::-1]
    assert old[:4] == new[:4] and new[4]["accounting_retention"] == "statutory period"
    assert new[4]["on_disconnection"].startswith("Recording a compliance decision disconnects nothing by itself")
    plan = (ROOT / "release/R1/TFAI_R1_Update1_Deployment_Plan.md").read_text(encoding="utf-8")
    assert "> " + new[4]["on_disconnection"] in plan
    rc, out = desk.run("text")
    assert rc == 0 and "already has this text" in out


def test_the_update_script_needs_two_free_branch_places_before_anything_changes(desk):
    """REL-R1-UPD-006: the retained branch and the branch a rollback preserves (plan R-2)."""
    state, f = desk.inst.state(), desk.stub / "branches.json"
    prod = json.loads(f.read_text())
    used = lambda n: f.write_text(json.dumps(prod + [{"id": f"br-{i}", "name": f"b{i}"} for i in range(n - 1)]))  # noqa: E731
    assert desk.run("prepare")[0] == 0  # one branch: enough places
    for n in (10, 9):  # no place, one place
        used(n)
        for stage in ("prepare", "update"):
            rc, out = desk.run(stage, "UPDATE\n")
            assert rc and f"{n} of 10 branches are in use" in out and "U1_READY" not in out, out
    assert desk.inst.state() == state and "branches create" not in desk.calls()
    used(8)
    rc, out = desk.run("prepare")
    assert rc == 0 and "two free branch places" in out and "U1_READY" in out, out


def test_the_update_script_stops_before_the_migration_when_the_branch_cannot_be_made(desk):
    inst = desk.inst
    applied = inst.state()["applied"]
    assert desk.run("prepare")[0] == 0
    (desk.stub / "branch_fails").touch()
    rc, out = desk.run("update", "UPDATE\n")
    assert rc and "UPGRADE_FAILED step=RESTORE_POINT" in out and "U1_FAILED" in out and "U1_OK" not in out, out
    assert inst.state() == {"applied": applied, "schema_head": 36, "mode": "MAINTENANCE"}
    assert "wrangler deploy --config" not in desk.calls()
    rc, out = desk.run("update", "UPDATE\n")
    assert rc and "already started and did not end" in out


def test_the_update_script_does_not_start_in_the_hours_of_the_nightly_backup():
    spec = importlib.util.spec_from_file_location("update1", ROOT / "release/R1/update1.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    at = lambda s: mod.night(datetime.datetime.fromisoformat(s + "+00:00"))  # noqa: E731
    assert mod.RELEASE == RELEASE and mod.OLD == DEPLOYED
    assert [at(f"2026-12-23T{h}") for h in ("06:29", "06:30", "08:59", "09:00")] == [False, True, True, False]  # UTC-5
