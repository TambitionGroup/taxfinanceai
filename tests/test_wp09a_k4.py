"""WP-09a increment C, K4: the Apps Script backup module (agent/k4/backup.js; TFAI-BDR-S3-001 §§3 to 5; FSD 1.0 FU-1,
FU-7; scenario AT-053).

Runs worker/test/k4_backup.test.mjs: the script, unchanged, in a Node vm with stand-ins for the Apps Script services and
the Owner's Drive, against the real Worker and the real K3 of an isolated synthetic instance (a synthetic OpenPGP test
key, one active and one revoked agent registered through the Operator command). Then checks in K3 what the nights left,
and checks the script itself: what it may move to the trash, what it calls and which scopes it asks for. The real-Drive
run is an Owner step (docs/runbook/TFAI_K4_Backup_Setup.md). Synthetic data only."""
import json
import os
import re
import uuid
from pathlib import Path

import pytest

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, bk_login, register_agent, touch
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parents[1]
K4 = ROOT / "agent" / "k4" / "backup.js"
NODE_TESTS = 10


@pytest.fixture(scope="module")
def kw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-k4")
    inst = Inst("k4", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-k4"), "--password-file", str(pw))
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-apps-script")
    revoked = register_agent(inst, "k4-apps-script-revoked")
    inst.manage("tfai_bk", "agent-revoke", "--agent", sig.parse_code(revoked).agent_id)
    for i in range(30):  # enough rows for many small parts
        touch(inst, f"k4-seed-{i}")
    out = tmp / "k4-summary.json"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "revoked_code": revoked, "backup_dsn": _uri(bk_login(inst)), "migrator_dsn": _uri(inst.migrator_dsn()),
               "out": str(out)}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4_FIXTURE=json.dumps(fixture)), "code": code, "out": out}
    key.close()


@pytest.mark.req("OPS-009")
def test_k4_backup_module_against_k2_and_k3(kw):
    inst = kw["inst"]
    res = run_node(kw["env"], "test/k4_backup.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {NODE_TESTS}" in res, res[-3000:]
    summary = json.loads(kw["out"].read_text(encoding="utf-8"))
    agent = sig.parse_code(kw["code"]).agent_id
    # the nights of K4 left one staged set at most at every step and no staging rows now
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED', 'UPLOADING', 'COMPLETE')") \
        == [(0,)]
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_part") == [(0,)]
    runs = [r[0] for r in inst.sql("SELECT outcome FROM tfai_bk.backup_run WHERE agent_id = %s "
                                   "AND outcome NOT IN ('PRUNE_AUTHORIZED', 'PRUNED') ORDER BY run_no", [agent])]
    assert runs == ["MATERIALIZED", "UPLOADING", "COMPLETE",                     # night 1 and its continuation
                    "RELEASED", "SKIPPED_UNCHANGED",                             # night 2
                    "MATERIALIZED", "UPLOADING",                                 # night 3, notice lost
                    "COMPLETE", "RELEASED", "SKIPPED_UNCHANGED",                 # night 4
                    "MATERIALIZED", "UPLOADING", "COMPLETE",                     # night 5
                    "REFUSED",                                                   # the forged folder
                    "RELEASED", "SKIPPED_UNCHANGED",                             # after the folder was restored
                    "SKIPPED_UNCHANGED", "SKIPPED_UNCHANGED",                    # the two retention nights
                    "SKIPPED_UNCHANGED", "SKIPPED_UNCHANGED", "SKIPPED_UNCHANGED"]  # Drive fault, retry, quiet
    refused = inst.sql("SELECT detail ->> 'code', detail ->> 'method' FROM tfai_bk.backup_run WHERE outcome = 'REFUSED'")
    assert refused == [("E-BK-DRIVE-NOT-VERIFIED", "agent_backup_release")]
    # every pruning is logged (FU-7) with the set, its date, the rule and the manifest hash, and only those: first
    # authorized before the folder was trashed, then recorded after K4 reported the trash step (W9A1-REV-001)
    pruned = inst.sql("SELECT set_id::text, detail FROM tfai_bk.backup_run WHERE outcome = 'PRUNED' ORDER BY run_no")
    assert [p[0] for p in pruned] == summary["pruned"]
    assert all(set(p[1]) == {"rule", "set_created_at", "manifest_sha256", "authorized_at"} and p[1]["rule"] for p in pruned)
    authorized = inst.sql("SELECT set_id::text, detail FROM tfai_bk.backup_run WHERE outcome = 'PRUNE_AUTHORIZED' "
                          "ORDER BY run_no")
    assert sorted(a[0] for a in authorized) == sorted(summary["pruned"])
    assert all(set(a[1]) == {"rule", "set_created_at", "manifest_sha256"} for a in authorized)
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_run a JOIN tfai_bk.backup_run p ON p.set_id = a.set_id "
                    "AND p.outcome = 'PRUNED' WHERE a.outcome = 'PRUNE_AUTHORIZED' AND a.run_no < p.run_no "
                    "AND a.detail ->> 'rule' = p.detail ->> 'rule'")[0][0] == len(summary["pruned"])
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set WHERE pruned_at IS NOT NULL")[0][0] == len(summary["pruned"])
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set WHERE prune_authorized_at IS NOT NULL AND pruned_at IS NULL") \
        == [(0,)]
    assert {a["code"] for a in summary["alerts"]} == {"E-K4-PRUNE-NOT-FOUND", "E-K4-PRUNE-MISMATCH"}
    # the FU-1 refusals of the revoked and the unknown agent are audited
    audited = dict(inst.sql("SELECT detail ->> 'code', count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' "
                            "GROUP BY 1"))
    assert audited == {"E-AGENT-REVOKED": 1, "E-AGENT-UNKNOWN": 1}


def _functions(src):
    """{function name: body} of the top-level functions of the script."""
    out, names = {}, [(m.start(), m.group(1)) for m in re.finditer(r"^function (\w+)\(", src, re.M)]
    for i, (pos, name) in enumerate(names):
        out[name] = src[pos:names[i + 1][0] if i + 1 < len(names) else len(src)]
    return out


@pytest.mark.req("NFR-013")
def test_k4_moves_to_the_trash_only_an_open_sets_bad_copy_and_a_logged_pruned_set_and_deletes_nothing_forever():
    src = K4.read_text(encoding="utf-8")
    fns = _functions(src)
    trashing = sorted(n for n, body in fns.items() if "setTrashed(" in body)
    assert trashing == ["trashSet_", "writeFile_"]
    assert src.count("setTrashed(") == 2
    # the pruned folder is trashed only after K3 authorized and logged its pruning, and only on that answer
    prune = fns["trashSet_"]
    assert prune.index("agent_backup_prune") < prune.index("'AUTHORIZED'") < prune.index("setTrashed(true)")
    assert "trashed: true" not in prune
    # the trash step is reported to K3 only after it: by retention_, after trashSet_ or for a folder found in the trash
    report = fns["reportTrashed_"]
    assert "trashed: true" in report and src.count("trashed: true") == 1
    # trashSet_ is reached only from retention_, after the folder was matched to the set K3 names
    assert [n for n, body in fns.items() if "trashSet_(" in body and n != "trashSet_"] == ["retention_"]
    assert [n for n, body in fns.items() if "reportTrashed_(" in body and n != "reportTrashed_"] == ["retention_"]
    retention = fns["retention_"]
    assert retention.index("isSetFolder_(") < retention.index("trashSet_(")
    assert retention.index("trashSet_(") < retention.rindex("reportTrashed_(")
    for forbidden in ("Drive.Files.remove", "Drive.Files.delete", "emptyTrash", "removeFile", "removeFolder",
                      "setTrashed(false)", ".remove(", "Drive.Files.update", "moveTo("):
        assert forbidden not in src, forbidden
    # one network call site, to the Worker's backup module only; no literal host
    assert src.count("UrlFetchApp.fetch(") == 1 and "/agent/v1/" in fns["k3_"]
    assert not re.search(r"https://[A-Za-z0-9]", src.replace("https://<worker host>", ""))
    # the signed tools it calls are the eight of the backup module: six for the sets, two for the Daily Log
    called = set(re.findall(r"'(agent_(?:backup|daily_log)_\w+)'", src))
    assert called == set(sig.TOOLS)
    # the scopes: the Daily Log document (increment D3), Drive, the Worker call, triggers; the reminder and the reading of the
    # mailbox (TFAI-DEC-R1C-001; read-only, desk.js alone uses it); no other service
    manifest = json.loads((K4.parent / "appsscript.json").read_text(encoding="utf-8"))
    assert manifest["oauthScopes"] == ["https://www.googleapis.com/auth/documents",
                                       "https://www.googleapis.com/auth/drive",
                                       "https://www.googleapis.com/auth/gmail.readonly",
                                       "https://www.googleapis.com/auth/script.external_request",
                                       "https://www.googleapis.com/auth/script.scriptapp",
                                       "https://www.googleapis.com/auth/script.send_mail"]
    assert manifest["dependencies"]["enabledAdvancedServices"] == [{"userSymbol": "Drive", "serviceId": "drive",
                                                                    "version": "v3"},
                                                                   {"userSymbol": "Gmail", "serviceId": "gmail", "version": "v1"}]
    # the registration code is read from Script Properties and never written to a log
    assert "console.log" not in "".join(b for n, b in fns.items() if n != "record_")
