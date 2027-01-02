"""WP-02 increment C, K4: the Apps Script intake module (agent/k4/intake.js; FSD 1.0 FU-1, FU-2, FU-25 (3); Annex B
§§2-3; TFAI-DEC-R1A-002).

Runs worker/test/k4_intake.test.mjs: the script, unchanged and loaded with backup.js as one Apps Script project, in a
Node vm with stand-ins for the Apps Script services and the Owner's synthetic Drive, against the real Worker and the
real K3 of an isolated synthetic instance (one automation agent registered through the Operator command and bound to
two synthetic companies). The Owner's root folders and Process Inbox requests are made with the user tools. Then checks
in K3 what the runs left, and checks the script itself: what it calls, that it deletes, trashes and moves nothing, and
that the types it copies are the types K3 accepts. The real-Drive run is the Owner's step (increment D). Synthetic
data only."""
import json
import os
import re
import uuid
from pathlib import Path

import pytest

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import bk_login, register_agent
from .test_wp09a_k4 import _functions
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parents[1]
K4 = ROOT / "agent" / "k4" / "intake.js"
NODE_TESTS = 15


@pytest.fixture(scope="module")
def k4i(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp02-k4")
    inst = Inst("k4i", tmp).install().accept_inbox()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-k4i"), "--password-file", str(pw))
    code = register_agent(inst, "k4-intake-apps-script", authority=False)
    cos = {}
    for n in ("a", "b"):
        owner = inst.user(f"owner-k4i-{n}")
        inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
        cid = inst.ok(owner, "company_create", legal_name=f"CO-K4I-{n.upper()} Synthetic")["company_id"]
        assert inst.ok(owner, "agent_bind", company_id=cid)["state"] == "BOUND"
        cos[n] = {"cid": cid, "cred": inst.cred(owner)}
    for n in ("c", "d", "e", "f"):  # not bound and without roots: the one-step set-up (OD-080)
        owner = inst.user(f"owner-k4i-{n}")
        inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
        cos[n] = {"cid": inst.ok(owner, "company_create", legal_name=f"CO-K4I-{n.upper()} Synthetic")["company_id"], "cred": inst.cred(owner)}
    out = tmp / "k4i-summary.json"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "backup_dsn": _uri(bk_login(inst)), "migrator_dsn": _uri(inst.migrator_dsn()),
               "app_dsn": _uri(inst.app_dsn()), "super_dsn": inst.super_url(), "out": str(out), **cos}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4I_FIXTURE=json.dumps(fixture)), "code": code, "out": out,
           **cos}


@pytest.mark.req("INT-016")
@pytest.mark.req("INT-018")
@pytest.mark.req("SRC-007")
@pytest.mark.req("SRC-009")
def test_k4_intake_module_against_k2_and_k3(k4i):
    inst = k4i["inst"]
    res = run_node(k4i["env"], "test/k4_intake.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {NODE_TESTS}" in res, res[-4000:]
    summary = json.loads(k4i["out"].read_text(encoding="utf-8"))
    # every request the runs took is closed; none is left running
    states = dict(inst.sql("SELECT state, count(*) FROM tfai_intake_request GROUP BY 1"))
    assert set(states) == {"DONE"}, states
    # every registration is the agent's (verifier APPS_SCRIPT), with the release digest of the script tested
    agent = sig.parse_code(k4i["code"]).agent_id
    receipts = inst.sql("SELECT DISTINCT verifier_kind, verifier_version FROM tfai_verification_receipt "
                        "WHERE source_id IN (SELECT id FROM tfai_source_record WHERE integrity_state = 'VERIFIED')")
    assert receipts == [("APPS_SCRIPT", "k4-intake-1")], receipts
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE integrity_state = 'VERIFIED'")[0][0] == \
        summary["registered"]
    assert inst.sql("SELECT count(DISTINCT agent_id) FROM tfai_native_export_receipt")[0][0] == 1
    assert inst.sql("SELECT agent_id::text FROM tfai_native_export_receipt LIMIT 1")[0][0] == agent
    # one receipt per (file, version, kind); the exports K4 made are the receipts plus the one lost before its receipt
    assert inst.sql("SELECT count(*) FROM tfai_native_export_receipt")[0][0] == summary["exports"] - 1
    assert summary["trashed"] == 0
    # no signed call of the runs was refused
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'")[0][0] == 0


@pytest.mark.req("SRC-007")
def test_k4_intake_deletes_nothing_calls_two_endpoints_and_copies_only_what_k3_accepts():
    src = K4.read_text(encoding="utf-8")
    fns = _functions(src)
    for forbidden in ("setTrashed", "Drive.Files.remove", "Drive.Files.delete", "Drive.Files.update", "emptyTrash",
                      "removeFile", "removeFolder", ".remove(", "moveTo(", "setContent", "addFile", "addFolder"):
        assert forbidden not in src, forbidden
    # Drive writes: a server-side copy (step 2) and a new artifact (N3), and since WP-03 E a derived file and a
    # workbook converted by Drive (tests/test_wp03_k4.py), all into the Processed root or its folder of the year (OD-114)
    assert src.count("Drive.Files.copy(") == 2 and "parents: [inYearFolder_(ctx, job, year)]" in fns["inCopyOf_"]
    assert src.count("Drive.Files.create(") == 4 and "parents: [inYearFolder_(ctx, job, year)]" in fns["inNative_"]
    year = fns["inYearFolder_"]
    assert "if (!year) return job.processed;" in year and "mimeType: TFAI_IN.FOLDER, parents: [job.processed] }, null," in year
    # one more makes a folder, only on K3's order in a set-up (OD-080), and has no content
    assert "mimeType: TFAI_IN.FOLDER, parents: [parent] }, null," in fns["inSetupMake_"]
    # two network call sites: the Worker's agent channel and Drive's export endpoint
    assert src.count("UrlFetchApp.fetch(") == 2
    assert "/agent/v1/" in fns["inCall_"] and "TFAI_IN.EXPORT_URL" in fns["inExport_"]
    assert set(re.findall(r"https://([A-Za-z0-9.-]+)", src)) == {"www.googleapis.com"}  # K2's host is a property
    # the signed tools it calls are the seven of the intake module and the three of WP-03 E
    called = set(re.findall(r"'(agent_[a-z_]+)'", src))
    assert called == {"agent_roots", "agent_run_requests", "agent_intake_progress", "agent_source_register",
                      "agent_native_export_record", "agent_native_source_register", "agent_report_exception",
                      "agent_parse_source", "agent_derived_register", "agent_container_close", "agent_setup"}
    # the types K4 copies are exactly the types K3 accepts (tfai_intake_media_ok, as WP-03 E redefined it with the
    # two names of a ZIP archive); K3 still decides
    sql = (ROOT / "sources" / "sql" / "wp03_formats.sql").read_text(encoding="utf-8")
    body = sql[sql.index("CREATE OR REPLACE FUNCTION public.tfai_intake_media_ok"):]
    k3 = re.findall(r"'([a-z]+/[A-Za-z0-9.+-]+)'", body[:body.index("$fn$;")])
    # the files of a bank (OFX, QBO, QFX) came with the bookkeeping (banking 0068)
    later = (ROOT / "banking" / "sql" / "bankfile_run.sql").read_text(encoding="utf-8")
    k3 += sorted(set(re.findall(r"'([a-z]+/[A-Za-z0-9.+-]+)'", later[later.index("['public.tfai_intake_media_ok(text)'"):].split("\n", 1)[0])) - set(k3))
    k4 = re.findall(r"'([a-z]+/[A-Za-z0-9.+-]+)'", src[src.index("MEDIA: ["):src.index("KINDS: {")])
    assert sorted(k3) == sorted(k4) and len(k3) == 15
    # the wake-up: HMAC compared in constant time, the nonce kept single-use, the trigger handler a literal
    wake = fns["inWake_"]
    assert "inSame_(want, b.sig)" in wake and "TFAI_IN_NONCES" in wake and "newTrigger('tfaiIntakeRun')" in wake
    assert wake.index("inSame_(") < wake.index("newTrigger(")
    # the manifest: the web app runs as the Owner and any caller may reach it (the signature is the check); the
    # scopes are unchanged by intake
    manifest = json.loads((K4.parent / "appsscript.json").read_text(encoding="utf-8"))
    assert manifest["webapp"] == {"executeAs": "USER_DEPLOYING", "access": "ANYONE_ANONYMOUS"}
    # no file name or registration code reaches a log
    assert "console.log" not in "".join(b for n, b in fns.items() if n != "inRecord_")
